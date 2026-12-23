//
//  SourceMinimap.swift
//  Editorio
//
//  The source editor in the minimap: its rows, colours, selection and search hits.
//  The text is the editor's own, or the whole file where the editor holds a part of it.
//

import AppKit

@MainActor
final class SourceMinimap: MinimapSource {
    var onChange: (() -> Void)?
    weak var controller: SourceViewController?

    private var text: MinimapText?
    private var index: MinimapRowIndex?
    private var file: MemoryMappedTextFile?
    private var fences: MarkdownFenceIndex?
    private var fileFences: FileFences?
    private var rows: SourceMinimapRows?
    private var rowsKey: RowsKey?
    private let colors = MinimapSyntaxColors()
    private var buildGeneration = 0
    private var isBuilding = false
    /// The last place that the editor could tell: right after a jump it has no laid-out text at its top.
    private var lastTop: CGFloat = 0
    /// Where the last press or drag in the strip put the editor.
    private var wantedTop: CGFloat?
    private var retries = 0
    private var observers: [NSObjectProtocol] = []

    /// Up to this length the rows are counted in place: a few milliseconds.
    private static let immediateLength = 300_000
    /// A longer one keeps all cores busy: only once for each width that stays.
    private static let settledLength = 5_000_000
    private var wanted: (wrap: MinimapWrap, since: CFTimeInterval)?

    private struct RowsKey: Equatable {
        let table: ObjectIdentifier, width: Double, scale: CGFloat, pixels: Int
    }

    private let scroll = MinimapScrollObserver()

    init(_ controller: SourceViewController) {
        self.controller = controller
        scroll.onChange = { [weak self] in self?.onChange?() }
        colors.onChange = { [weak self] in self?.onChange?() }
        colors.use(ThemeManager.shared.currentTheme)
        observe(NSTextStorage.didProcessEditingNotification) { [weak self] in self?.storageDidChange($0) }
        observe(NSTextView.didChangeSelectionNotification) { [weak self] note in
            guard let self, note.object as? NSView === self.textView else { return }
            self.onChange?()
        }
        observe(.themeDidChange) { [weak self] _ in
            self?.colors.use(ThemeManager.shared.currentTheme)
            self?.onChange?()
        }
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    private func observe(_ name: Notification.Name, _ body: @escaping @MainActor (Notification) -> Void) {
        observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
            guard Thread.isMainThread else { return }
            MainActor.assumeIsolated { body(note) }
        })
    }

    // MARK: - The editor

    private var editor: LargeFileEditorView? { controller?.largeFileEditor }
    private var textView: NSTextView? { editor?.editorView ?? controller?.textView }
    var scrollView: NSScrollView? { editor?.editorScrollView ?? controller?.scrollView }

    var paneWidth: CGFloat {
        guard let clip = scrollView?.contentView else { return 0 }
        // The line numbers lie over the left of the text view.
        return clip.bounds.width + (editor?.restingClipX ?? -(textView?.textContainerOrigin.x ?? 0))
    }

    private var font: NSFont {
        EditorFontProvider.editorFont(size: controller?.currentEditorFontSize() ?? 13, weight: .regular)
    }

    private var cachedLineHeight: (font: NSFont, height: CGFloat)?
    var lineHeight: CGFloat {
        let font = font
        if let cachedLineHeight, cachedLineHeight.font == font { return cachedLineHeight.height }
        let height = max(1, NSLayoutManager().defaultLineHeight(for: font))
        cachedLineHeight = (font, height)
        return height
    }

    // MARK: - The text

    /// The editor shows another text.
    func textDidReset() {
        editor?.onReset = { [weak self] in self?.textDidReset() }
        editor?.onEdit = { [weak self] in self?.textDidEdit($0, newLength: $1) }
        scroll.observe(scrollView)
        let mapped = controller?.windowedMMapFile
        if let mapped, mapped === file { onChange?(); return }  // another part of the same file
        file = mapped
        text = nil
        index = nil
        (fences, fileFences) = (nil, nil)
        lastTop = 0
        wantedTop = nil
        buildGeneration += 1
        isBuilding = false
        rows?.forget()
        colors.forget()
        onChange?()
    }

    /// `range` of the text before the edit now holds `newLength` units.
    func textDidEdit(_ range: NSRange, newLength: Int) {
        guard file == nil, let text = currentText() else { return }
        self.text = text
        index?.replace(range, newLength: newLength, in: text)
        if case .utf16(let string) = text.storage { fences?.replace(range, replacementLength: newLength, in: string) }
        rows?.forget()
        colors.didEdit(range, newLength: newLength)
        if isBuilding { isBuilding = false; buildGeneration += 1 }  // it read the text from before
        onChange?()
    }

    private func storageDidChange(_ note: Notification) {
        guard editor == nil, let storage = note.object as? NSTextStorage, storage === controller?.textView?.textStorage,
              storage.editedMask.contains(.editedCharacters) else { return }
        let edited = storage.editedRange
        textDidEdit(NSRange(location: edited.location, length: edited.length - storage.changeInLength), newLength: edited.length)
    }

    private func currentText() -> MinimapText? {
        if let file { return MinimapText(file) }
        if let editor { return MinimapText(editor.mirrorText) }
        return (controller?.textView?.textStorage?.mutableString).map { MinimapText($0) }
    }

    /// The rows at the editor's width and font. While they are counted anew the last ones stay.
    private func currentIndex() -> MinimapRowIndex? {
        guard let container = textView?.textContainer else { return index }
        let width = container.size.width - 2 * container.lineFragmentPadding
        guard width > 0 else { return index }
        let wrap = MinimapWrap(font: font, width: width)
        if let index, index.wrap.hasSameRows(as: wrap) { return index }
        guard !isBuilding, let text = currentText() else { return index }
        self.text = text
        if file == nil, text.length <= Self.immediateLength {
            index = MinimapRowIndex(text, wrap: wrap)
            fences = fences ?? Self.fences(of: text)
            return index
        }
        if text.length > Self.settledLength, !isSettled(wrap) { return index }
        build(text, wrap)
        return index
    }

    /// The width has been the same for a moment: while a window opens or changes its size, it moves in steps.
    private func isSettled(_ wrap: MinimapWrap) -> Bool {
        if wanted?.wrap.hasSameRows(as: wrap) != true { wanted = (wrap, CACurrentMediaTime()) }
        let rest = 0.1 - (CACurrentMediaTime() - (wanted?.since ?? 0))
        if rest > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + rest + 0.005) { [weak self] in self?.onChange?() } }
        return rest <= 0
    }

    private func build(_ text: MinimapText, _ wrap: MinimapWrap) {
        isBuilding = true
        buildGeneration += 1
        let generation = buildGeneration, file = file, knownFences = fences, knownFileFences = fileFences
        let snapshot: MinimapText
        if case .utf16(let string) = text.storage { snapshot = MinimapText(string.copy() as? NSString ?? "") } else { snapshot = text }
        DispatchQueue.global(qos: .userInitiated).async {
            let unit = file?.textUnitLength ?? 1
            let lines = file.map { file in file.scanQueue.sync { file.lineOffsets } } ?? []  // after the scan
            let starts = unit == 1 ? lines : lines.map { $0 / unit }
            let built = MinimapRowIndex.build(snapshot, wrap: wrap, lineStarts: starts)
            let fences = knownFences ?? Self.fences(of: snapshot)
            let fileFences = knownFileFences ?? file.map { FileFences($0, lineStarts: lines) }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.buildGeneration == generation else { return }
                (self.index, self.fences, self.fileFences, self.isBuilding) = (built, fences, fileFences, false)
                self.rows?.forget()
                self.onChange?()
            }
        }
    }

    nonisolated private static func fences(of text: MinimapText) -> MarkdownFenceIndex? {
        guard case .utf16(let string) = text.storage else { return nil }
        return MarkdownFenceIndex(string as String)
    }

    // MARK: - The reader's place

    func place() -> (documentHeight: CGFloat, top: CGFloat, height: CGFloat)? {
        scroll.observe(scrollView)
        guard let index = currentIndex(), let clip = scrollView?.contentView else { return nil }
        let height = CGFloat(index.rowCount) * lineHeight, visible = clip.bounds.height
        if let top = topRow(index) {
            let read = top * lineHeight
            // The editor stops on whole points of rows that may be higher than a plain one: less than a point is not a move.
            lastTop = wantedTop.map { abs($0 - read) < 1 ? $0 : read } ?? read
            retries = 0
        } else if retries < 6 {
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.onChange?() }
        }
        return (height, min(lastTop, max(0, height - visible)), visible)
    }

    /// The row at the top of the editor, with the part of it that is scrolled away.
    private func topRow(_ index: MinimapRowIndex) -> CGFloat? {
        guard let text, let textView, let scrollView else { return nil }
        let clip = scrollView.contentView.bounds
        if let target = controller?.mappedScrollTarget, let unit = unit(ofFileLine: target) {
            let line = index.row(containingUnit: unit, in: text)  // a jump that waits for its part of the file
            guard let place = controller?.mappedScrollColumn else { return CGFloat(line.row) }
            return CGFloat(index.row(containingUTF16: line.utf16 + place.offset, in: text).row) + place.hidden / lineHeight
        }
        let isFirst = controller?.windowedLoadedRange.map { $0.lowerBound == 0 } ?? true
        if isFirst, clip.minY <= textView.textContainerOrigin.y { return 0 }
        let isLast = controller?.windowedLoadedRange.map { $0.upperBound >= file?.lineCount ?? 0 } ?? true
        if isLast, MinimapTopLine.isAtEnd(textView, clip: clip) { return CGFloat(index.rowCount) }
        guard let top = MinimapTopLine.read(textView, clip: clip) else { return nil }
        guard let base = windowStart(index, text) else { return nil }
        return CGFloat(index.row(containingUTF16: base + top.offset, in: text).row) + top.hidden
    }

    /// Where the editor's text starts in the whole text, as a UTF-16 offset.
    private func windowStart(_ index: MinimapRowIndex, _ text: MinimapText) -> Int? {
        guard file != nil else { return 0 }
        guard let window = controller?.windowedLoadedRange else { return nil }
        if window.lowerBound == 0 { return 0 }
        return unit(ofFileLine: window.lowerBound).map { index.row(containingUnit: $0, in: text).utf16 }
    }

    private var fileUnitLength: Int { file?.textUnitLength ?? 1 }

    private func unit(ofFileLine line: Int) -> Int? { file?.byteOffset(forLine: line).map { $0 / fileUnitLength } }

    func rowMiddle(at y: CGFloat) -> CGFloat { ((y / lineHeight).rounded(.down) + 0.5) * lineHeight }

    // MARK: - Moving there

    func scroll(toTop y: CGFloat) {
        guard let controller, let index, let text, let scrollView, let textView else { return }
        let visible = scrollView.contentView.bounds.height, last = CGFloat(index.rowCount) * lineHeight - visible
        lastTop = max(0, min(y, last))
        wantedTop = lastTop
        if y >= last - 0.5 {
            if let file { return controller.scrollMappedFile(toLine: file.lineCount - 1) }
            if let editor { return editor.scrollToFraction(1) }
            if let container = textView.textContainer { textView.layoutManager?.ensureLayout(for: container) }
            textView.sizeToFit()
            return move(to: textView.frame.height - visible)
        }
        let row = max(0, y / lineHeight), whole = min(index.rowCount - 1, Int(row))
        guard let start = index.starts(of: whole..<(whole + 1), in: text).first else { return }
        if let file {
            guard let line = file.line(containingByteOffset: start.unit * fileUnitLength), let first = unit(ofFileLine: line) else { return }
            let lineStart = index.row(containingUnit: first, in: text).utf16
            return controller.scrollMappedFile(toLine: line, column: start.utf16 - lineStart, hidden: (row - CGFloat(whole)) * lineHeight)
        }
        if let editor {
            if editor.scrollGeometry?.scroll(toOffset: start.utf16, hidden: (row - CGFloat(whole)) * lineHeight) == true { return }
            SplitAnchorScroll.scroll(scrollView, documentView: textView, toOffset: start.utf16)
            return
        }
        MinimapTopLine.clipY(offset: start.utf16, hidden: row - CGFloat(whole), in: textView).map { move(to: row == 0 ? 0 : $0) }
    }

    private func move(to y: CGFloat) { controller?.scrollView.scrollByAbsolute(toY: max(0, y), source: .minimapDrag) }

    // MARK: - Drawing

    func draw(on canvas: MinimapCanvas, from y: CGFloat, pixels: MinimapPixels, between: () -> Void) {
        defer { if index == nil { between() } }
        guard let index, let text else { return }
        let rowPixels = Int((MinimapGeometry.rowHeight * pixels.backing).rounded())
        let first = Int(y / lineHeight + 0.001), skipped = Int(((y - CGFloat(first) * lineHeight) * pixels.scale).rounded())
        let count = (canvas.height + skipped + rowPixels - 1) / rowPixels
        let range = first..<min(index.rowCount, first + count)
        guard !range.isEmpty else { return between() }
        let shown = currentRows(index, pixels, rowPixels).load(range, of: index, in: text)
        guard let rows, let start = shown.first?.start.utf16, let end = shown.last?.utf16End else { return between() }

        for mark in marks(in: start..<end) { fill(mark, shown, canvas, pixels, rowPixels, skipped) }
        between()
        var runs = colors.runs(for: start..<max(start, end)) { request(for: $0, index, text) }
        var color = colors.foreground, next = runs.first?.start ?? .max
        for (line, row) in shown.enumerated() {
            let top = line * rowPixels - skipped
            for item in row.items {
                let offset = row.start.utf16 + Int(item.offset)
                while offset >= next {
                    color = runs.removeFirst().color
                    next = runs.first?.start ?? .max
                }
                canvas.draw(rows.glyph(item.glyph), x: item.x * Float(pixels.scale), row: top, color)
            }
        }
    }

    private func currentRows(_ index: MinimapRowIndex, _ pixels: MinimapPixels, _ rowPixels: Int) -> SourceMinimapRows {
        let key = RowsKey(table: ObjectIdentifier(index.wrap.table), width: index.wrap.width, scale: pixels.scale, pixels: rowPixels)
        if let rows, rowsKey == key { return rows }
        let made = SourceMinimapRows(wrap: index.wrap, rowPixels: rowPixels)
        (rows, rowsKey) = (made, key)
        return made
    }

    private func request(for range: Range<Int>, _ index: MinimapRowIndex, _ text: MinimapText) -> MinimapSyntaxColors.Request? {
        let language = controller?.highlightLanguage ?? "markdown"
        guard case .utf16(let string) = text.storage else {
            let from = index.row(containingUTF16: range.lowerBound, in: text)
            let to = index.row(containingUTF16: min(range.upperBound, index.utf16Length), in: text)
            let end = index.starts(of: to.row..<(to.row + 1), in: text).last?.unit ?? to.unit
            let line = file?.line(containingByteOffset: from.unit * fileUnitLength) ?? 0
            let start = unit(ofFileLine: line).map { index.row(containingUnit: $0, in: text) } ?? from
            let isNear = from.unit - start.unit < 8192
            return .init(start: isNear ? start.utf16 : from.utf16, text: text.string((isNear ? start : from).unit..<end),
                         opener: isNear ? fileFences?.opener(at: line) : nil, language: language)
        }
        guard let fences else { return nil }
        let start = text.lineStart(before: min(range.lowerBound, string.length))
        let from = range.lowerBound - start < 8192 ? start : range.lowerBound
        let end = min(string.length, range.upperBound)
        return .init(start: from, text: string.substring(with: NSRange(location: from, length: max(0, end - from))),
                     opener: from == start ? fences.opener(at: from, in: string) : nil, language: language)
    }

    // MARK: - Selection and search hits

    private struct Mark { let range: Range<Int>, color: MinimapColor, isSelection: Bool }

    private func marks(in range: Range<Int>) -> [Mark] {
        guard let textView, let index, let text, let base = windowStart(index, text) else { return [] }
        var found: [Mark] = []
        let selection = MinimapColor(textView.selectedTextAttributes[.backgroundColor] as? NSColor ?? .selectedTextBackgroundColor)
        for selected in textView.selectedRanges.map(\.rangeValue) where selected.length > 0 {
            let place = (base + selected.location)..<(base + NSMaxRange(selected))
            if place.overlaps(range) { found.append(Mark(range: place, color: selection, isSelection: true)) }
        }
        guard let container = controller?.parent as? ContentContainerViewController, let hits = container.findMarks(inSource: true)
        else { return found }
        let color = MinimapColor(hits.color), first = hits.ranges.firstIndex { NSMaxRange($0) > range.lowerBound } ?? hits.ranges.count
        for hit in hits.ranges[first...].prefix(while: { $0.location < range.upperBound }) {
            found.append(Mark(range: hit.location..<NSMaxRange(hit), color: color, isSelection: false))
        }
        return found
    }

    private func fill(_ mark: Mark, _ shown: [SourceMinimapRows.Row], _ canvas: MinimapCanvas, _ pixels: MinimapPixels,
                      _ rowPixels: Int, _ skipped: Int) {
        for (line, row) in shown.enumerated() where row.start.utf16 < mark.range.upperBound && row.utf16End > mark.range.lowerBound {
            let from = row.x(of: max(mark.range.lowerBound, row.start.utf16)) * pixels.scale
            let goesOn = mark.isSelection && (mark.range.upperBound > row.utf16End || (row.endsLine && mark.range.upperBound == row.utf16End))
            let to = goesOn ? CGFloat(canvas.width) : row.x(of: mark.range.upperBound) * pixels.scale
            let top = line * rowPixels - skipped
            if to > from { canvas.fill(x: from...to, rows: top..<(top + rowPixels), mark.color) }
        }
    }
}

extension MemoryMappedTextFile {
    /// Bytes per unit of the text, as `MinimapText` counts them.
    var textUnitLength: Int { encoding == .utf16LittleEndian || encoding == .utf16BigEndian ? 2 : 1 }
}
