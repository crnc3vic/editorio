//
//  PreviewMinimap.swift
//  Editorio
//
//  The rendered text in the minimap, by the same rules as the source: a row of body
//  text is two points high, a heading is larger as in the preview, and a picture is a
//  small picture.
//

import AppKit

@MainActor
final class PreviewMinimap: MinimapSource {
    var onChange: (() -> Void)?
    weak var controller: PreviewViewController?

    private var rows: PreviewRows?
    private var layoutKey: LayoutKey?
    /// The rows that are wanted next, and since when.
    private var wanted: (key: LayoutKey, since: CFTimeInterval)?
    private var isBuilding = false
    /// How often the whole text was laid out.
    private(set) var buildCount = 0
    private var content: NSAttributedString?
    private var glyphs: MinimapGlyphs?
    private var items: [Int: [Item]] = [:]
    private var images: [ObjectIdentifier: CGImage] = [:]
    private var lastTop: CGFloat = 0
    private var retries = 0
    private var observers: [NSObjectProtocol] = []

    private struct LayoutKey: Equatable {
        let content: ObjectIdentifier, width: CGFloat, zoom: CGFloat
    }

    private struct Item {
        let x: CGFloat
        let offset: Int
        var glyph: MinimapGlyph?
        var color: MinimapColor
        var background: MinimapColor?
        var image: InlineImageAttachment?
        /// To the next character, for a background.
        var width: CGFloat
    }

    private let scroll = MinimapScrollObserver()

    init(_ controller: PreviewViewController) {
        self.controller = controller
        scroll.onChange = { [weak self] in self?.onChange?() }
        observers = [
            NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification, object: nil, queue: nil) { [weak self] note in
                guard Thread.isMainThread else { return }
                let view = note.object as? NSView
                MainActor.assumeIsolated { if view === self?.textView { self?.onChange?() } }
            }
        ]
    }

    deinit { observers.forEach(NotificationCenter.default.removeObserver) }

    // MARK: - The preview

    private var textView: NSTextView? { controller?.largePreviewTextView ?? controller?.textView }
    var scrollView: NSScrollView? { controller?.largePreviewScrollView ?? controller?.scrollView }
    var paneWidth: CGFloat { scrollView?.contentView.bounds.width ?? 0 }

    private var cachedLineHeight: (size: CGFloat, height: CGFloat) = (0, 1)
    var lineHeight: CGFloat {
        let preferences = PreferencesManager.shared, size = preferences.fontSize * (controller?.zoomLevel ?? 1)
        if cachedLineHeight.size != size {
            cachedLineHeight = (size, NSLayoutManager().defaultLineHeight(for: .systemFont(ofSize: size)))
        }
        return max(1, cachedLineHeight.height + (preferences.lineSpacing - 1) * preferences.fontSize)
    }

    /// The rows of the text on show. While they are laid out anew the last ones stay, with their text.
    private func currentRows() -> PreviewRows? {
        guard let controller, let shown = controller.unzoomedContent, let textView, let container = textView.textContainer else { return rows }
        let padding = container.lineFragmentPadding, width = container.size.width - 2 * padding
        guard width > 0, width < 100_000 else { return rows }
        let key = LayoutKey(content: ObjectIdentifier(shown), width: width, zoom: controller.zoomLevel)
        if wanted?.key != key { wanted = (key, CACurrentMediaTime()) }
        guard key != layoutKey, let storage = textView.textStorage else { return rows }
        guard !isBuilding, isSettled(key) else { return rows }  // one at a time: each lays out the whole text
        isBuilding = true
        buildCount += 1
        let text = storage.copy() as? NSAttributedString ?? shown
        let usesTextKit2 = textView is EditorTextView
        DispatchQueue.global(qos: .userInitiated).async {
            let built = PreviewRows.build(text, width: width, padding: padding, usesTextKit2: usesTextKit2)
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.isBuilding = false
                if self.wanted?.key.content == key.content {
                    (self.rows, self.content, self.layoutKey) = (built, text, key)
                    (self.items, self.images) = ([:], [:])
                }
                self.onChange?()  // goes on to newer rows, if the text or the width has changed since
            }
        }
        return rows
    }

    /// A new text is laid out at once; a new width when it has been the same for a moment.
    private func isSettled(_ key: LayoutKey) -> Bool {
        guard let layoutKey, layoutKey.content == key.content else { return true }
        let rest = 0.1 - (CACurrentMediaTime() - (wanted?.since ?? 0))
        if rest > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + rest + 0.005) { [weak self] in self?.onChange?() } }
        return rest <= 0
    }

    // MARK: - The reader's place

    func place() -> (documentHeight: CGFloat, top: CGFloat, height: CGFloat)? {
        scroll.observe(scrollView)
        guard let rows = currentRows(), let textView, let clip = scrollView?.contentView.bounds else { return nil }
        if clip.minY <= textView.textContainerOrigin.y {
            lastTop = 0
        } else if MinimapTopLine.isAtEnd(textView, clip: clip) {
            lastTop = rows.height
        } else if let line = MinimapTopLine.read(textView, clip: clip), !rows.rows.isEmpty {
            let row = rows.rows[rows.index(containing: line.offset)]
            (lastTop, retries) = (row.y + line.hidden * row.height, 0)
        } else if retries < 6 {
            retries += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.016) { [weak self] in self?.onChange?() }
        }
        return (rows.height, min(lastTop, max(0, rows.height - clip.height)), clip.height)
    }

    func rowMiddle(at y: CGFloat) -> CGFloat {
        guard let rows, !rows.rows.isEmpty, y < rows.height else { return y }
        let row = rows.rows[rows.index(at: y)]
        return row.y + row.height / 2
    }

    func scroll(toTop y: CGFloat) {
        guard let rows, !rows.rows.isEmpty, let textView, let scrollView else { return }
        let visible = scrollView.contentView.bounds.height
        lastTop = max(0, min(y, rows.height - visible))
        if y >= rows.height - visible - 0.5 {
            if let large = textView as? EditorTextView {
                if large.stableGeometry?.scrollToDocumentEnd() == true { return }
            } else if let container = textView.textContainer {
                textView.layoutManager?.ensureLayout(for: container)
                textView.sizeToFit()
            }
            return SplitAnchorScroll.writeAbsoluteY(max(0, textView.frame.height - visible), to: scrollView)
        }
        let row = rows.rows[rows.index(at: y)]
        let hidden = row.height > 0 ? max(0, y - row.y) / row.height : 0
        if let large = textView as? EditorTextView {
            if large.stableGeometry?.scroll(toOffset: row.start, hidden: hidden * row.height) == true { return }
            SplitAnchorScroll.scroll(scrollView, documentView: textView, toOffset: row.start)
            return
        }
        MinimapTopLine.clipY(offset: row.start, hidden: hidden, in: textView)
            .map { SplitAnchorScroll.writeAbsoluteY(y == 0 ? 0 : $0, to: scrollView) }
    }

    // MARK: - Drawing

    func draw(on canvas: MinimapCanvas, from y: CGFloat, pixels: MinimapPixels, between: () -> Void) {
        guard let rows, let content else { return between() }
        if glyphs?.scale != pixels.scale { (glyphs, items, images) = (MinimapGlyphs(scale: pixels.scale), [:], [:]) }
        let range = rows.range(from: y, to: y + CGFloat(canvas.height) / pixels.scale)
        let origin = (y * pixels.scale).rounded()
        items = items.filter { range.contains($0.key) }
        let shown = range.map { index -> (row: PreviewRows.Row, top: Int, height: Int, items: [Item]) in
            let row = rows.rows[index]
            let top = (row.y * pixels.scale).rounded(), bottom = ((row.y + row.height) * pixels.scale).rounded()
            let height = max(1, Int(bottom - top))
            let known = items[index] ?? makeItems(row, height, content, rows)
            items[index] = known
            return (row, Int(top - origin), height, known)
        }
        for (row, top, height, items) in shown {
            for item in items {
                guard let background = item.background else { continue }
                let left = (row.x + item.x) * pixels.scale
                canvas.fill(x: left...max(left, left + item.width * pixels.scale), rows: top..<(top + height), background)
            }
        }
        let shownText = (shown.first?.row.start ?? 0)..<(shown.last?.row.end ?? 0)
        for mark in marks(in: shownText) {
            for (row, top, height, items) in shown where row.start < mark.range.upperBound && row.end > mark.range.lowerBound {
                let inside = items.filter { mark.range.contains($0.offset) }
                guard let first = inside.first, let last = inside.last else { continue }
                let goesOn = mark.isSelection && mark.range.upperBound >= row.end
                let right = goesOn ? CGFloat(canvas.width) : (row.x + last.x + last.width) * pixels.scale
                let left = (row.x + first.x) * pixels.scale
                canvas.fill(x: left...max(left, right), rows: top..<(top + height), mark.color)
            }
        }
        between()
        for (row, top, height, items) in shown {
            for item in items {
                let x = (row.x + item.x) * pixels.scale
                if let image = item.image {
                    draw(image, on: canvas, x: x, top: top, height: height, pixels)
                } else if let glyph = item.glyph {
                    canvas.draw(glyph, x: Float(x), row: top, item.color)
                }
            }
        }
    }

    private func makeItems(_ row: PreviewRows.Row, _ pixelRows: Int, _ content: NSAttributedString, _ rows: PreviewRows) -> [Item] {
        guard let glyphs, row.end > row.start, row.end <= content.length else { return [] }
        let text = NSMutableAttributedString(attributedString: content.attributedSubstring(from: NSRange(location: row.start, length: row.end - row.start)))
        PreviewLine.giveImagesTheirSize(in: text, width: layoutKey?.width ?? 0)
        let plain = MinimapColor(ThemeManager.shared.currentTheme.textColor)
        let line = CTLineCreateWithAttributedString(text)
        var found: [Item] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run), range = CTRunGetStringRange(run)
            guard count > 0 else { continue }
            let attributes = text.attributes(at: range.location, effectiveRange: nil)
            let fontValue = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName]
            var codes = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            var widths = [CGSize](repeating: .zero, count: count), offsets = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &codes)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetAdvances(run, CFRange(), &widths)
            CTRunGetStringIndices(run, CFRange(), &offsets)
            let color = (attributes[.foregroundColor] as? NSColor).map(MinimapColor.init) ?? plain
            let background = (attributes[.backgroundColor] as? NSColor).map(MinimapColor.init)
            let image = attributes[.attachment] as? InlineImageAttachment
            for index in 0..<count {
                let isText = image == nil && fontValue != nil
                let glyph = isText ? glyphs.glyph(codes[index], font: fontValue as! CTFont, baseline: row.baseline, rows: pixelRows) : nil
                found.append(Item(x: places[index].x, offset: row.start + offsets[index], glyph: glyph, color: color,
                                  background: background, image: image, width: widths[index].width))
            }
        }
        return found
    }

    /// A picture is drawn once at its size in the minimap.
    private func draw(_ image: InlineImageAttachment, on canvas: MinimapCanvas, x: CGFloat, top: Int, height: Int, _ pixels: MinimapPixels) {
        let size = image.fittedBounds(lineWidth: layoutKey?.width ?? 0).size
        let width = max(1, Int(size.width * pixels.scale))
        let key = ObjectIdentifier(image)
        if images[key] == nil {
            let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                    space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)
            guard let context, let cell = image.attachmentCell as? StripAttachmentCell else { return }
            context.interpolationQuality = .medium
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            cell.draw(withFrame: NSRect(x: 0, y: 0, width: width, height: height), in: nil)
            NSGraphicsContext.restoreGraphicsState()
            images[key] = context.makeImage()
        }
        images[key].map { canvas.draw($0, x: Int(x), row: top) }
    }

    private struct Mark { let range: Range<Int>, color: MinimapColor, isSelection: Bool }

    private func marks(in range: Range<Int>) -> [Mark] {
        guard let textView else { return [] }
        let selection = MinimapColor(textView.selectedTextAttributes[.backgroundColor] as? NSColor ?? .selectedTextBackgroundColor)
        var found = textView.selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
            .map { Mark(range: $0.location..<NSMaxRange($0), color: selection, isSelection: true) }
        guard let container = controller?.parent as? ContentContainerViewController, let hits = container.findMarks(inSource: false) else { return found }
        let color = MinimapColor(hits.color), first = hits.ranges.firstIndex { NSMaxRange($0) > range.lowerBound } ?? hits.ranges.count
        found += hits.ranges[first...].prefix { $0.location < range.upperBound }
            .map { Mark(range: $0.location..<NSMaxRange($0), color: color, isSelection: false) }
        return found
    }
}
