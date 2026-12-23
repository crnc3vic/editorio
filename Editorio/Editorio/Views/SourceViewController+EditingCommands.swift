//
//  SourceViewController+EditingCommands.swift
//  Editorio
//
//  Extracted from SourceViewController.swift on 2026-08-24 (CONTRIBUTING.md, "File size limits"
//  ratchet — that file is grandfathered at 1,993 code lines and may not grow,
//  and the UX-01 find fix had to add `slideWindowForFind` to it).
//
//  These three command groups are a clean seam: each is a self-contained
//  selection/text transformation driven from the menu or a key equivalent, and
//  each touches only already-internal state (`lineIndex`, `highlightLanguage`)
//  plus the text view itself. Nothing else in the controller calls into them.
//
//    • Comment Toggle      — ⌘/ line and block comments.
//    • Selection Commands  — expand-selection / select-line family.
//    • Go To Line          — ⌃G panel and the jump itself.
//
//  Pure code motion; no behavioural change.
//

import Cocoa

extension NSTextView {
    /// Standard "clicked in the empty space below the text" behaviour: drop any
    /// selection, put the caret at end-of-document and take focus. Shared by
    /// the scroll view, clip view and text view `mouseDown` overrides in
    /// `SourceViewController.swift` (extracted 2026-09-29, D-080 ratchet).
    func moveCaretToEndAndFocus() {
        let endLoc = (string as NSString).length
        setSelectedRange(NSRange(location: endLoc, length: 0))
        window?.makeFirstResponder(self)
    }
}

extension SourceViewController {

    /// Toggles a single-line comment marker on every affected line.
    /// Wired to ⌘/ via `AppDelegate.setupMainMenu` Edit → Toggle Comment.
    @objc func toggleLineComment(_ sender: Any?) {
        guard let syntax = CommentSyntax.forLanguage(highlightLanguage) else {
            NSSound.beep()
            return
        }
        let result = CommentToggle.toggleLine(
            in: textView.string,
            selection: textView.selectedRange(),
            syntax: syntax
        )
        if let result = result {
            applyToggle(result)
        } else {
            NSSound.beep()
        }
    }

    /// Toggles a block comment around the current selection.
    /// Wired to ⇧⌘/ via `AppDelegate.setupMainMenu` Edit → Toggle Block Comment.
    /// Falls back to line-comment toggle when the language has no block syntax.
    @objc func toggleBlockComment(_ sender: Any?) {
        guard let syntax = CommentSyntax.forLanguage(highlightLanguage) else {
            NSSound.beep()
            return
        }
        let text = textView.string
        let selection = textView.selectedRange()

        let result: CommentToggleResult?
        if syntax.hasBlockComment {
            result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: syntax)
        } else {
            // No block syntax → fall back to line comment toggle.
            result = CommentToggle.toggleLine(in: text, selection: selection, syntax: syntax)
        }

        if let result = result {
            applyToggle(result)
        } else {
            NSSound.beep()
        }
    }

    /// Applies a `CommentToggleResult` to the text view as a single undoable edit.
    /// Lets `textDidChange` re-run the syntax highlighter, then forces the
    /// selection to the engine-computed range (overriding NSTextStorage's
    /// automatic post-edit selection adjustment).
    private func applyToggle(_ result: CommentToggleResult) {
        guard textView.shouldChangeText(in: result.replaceRange, replacementString: result.replacement) else {
            return
        }
        textView.textStorage?.replaceCharacters(in: result.replaceRange, with: result.replacement)
        textView.didChangeText()
        // Clamp defensively against a buffer that came back shorter/longer than expected.
        let newLen = (textView.string as NSString).length
        let safeLocation = max(0, min(result.newSelection.location, newLen))
        let safeLength = max(0, min(result.newSelection.length, newLen - safeLocation))
        textView.setSelectedRange(NSRange(location: safeLocation, length: safeLength))
    }

    // MARK: - Selection Commands

    /// Selects the line(s) covering the current selection. Repeated invocation
    /// extends to the next line. Wired to ⌘L via the Edit menu.
    /// Named `editorioSelectLine` to avoid collision with `NSResponder.selectLine(_:)`.
    @objc func editorioSelectLine(_ sender: Any?) {
        let newRange = LineSelector.selectLine(in: textView.string, selection: textView.selectedRange())
        textView.setSelectedRange(newRange)
        textView.scrollRangeToVisible(newRange)
    }

    /// Selects the word at the caret, or — when a selection is already present —
    /// jumps to the next occurrence of the selected text. Wired to ⌘D.
    @objc func editorioSelectNextOccurrence(_ sender: Any?) {
        let text = textView.string
        let sel = textView.selectedRange()
        if sel.length == 0 {
            let word = WordSelector.wordRange(in: text, at: sel.location)
            if word.length > 0 {
                textView.setSelectedRange(word)
                textView.scrollRangeToVisible(word)
            } else {
                NSSound.beep()
            }
            return
        }
        let needle = (text as NSString).substring(with: sel)
        guard let next = WordSelector.nextOccurrence(of: needle, in: text, after: sel.upperBound, wrap: true) else {
            NSSound.beep()
            return
        }
        // Multi-cursor extension: keep existing selections and add the next occurrence.
        // NSTextView supports this when `selectedRanges` is set with multiple values.
        if let ranges = textView.selectedRanges as? [NSRange] {
            var newRanges = ranges
            // Skip if next is already selected (e.g. wrap returns same location).
            if !newRanges.contains(where: { $0.location == next.location && $0.length == next.length }) {
                newRanges.append(next)
            }
            textView.selectedRanges = newRanges as [NSValue]
            textView.scrollRangeToVisible(next)
        } else {
            textView.setSelectedRange(next)
            textView.scrollRangeToVisible(next)
        }
    }

    /// Toggles soft line wrapping in the editor. Wired via the View menu.
    /// When wrapping is off, the text view scrolls horizontally for long lines.
    func setSoftWrap(_ enabled: Bool) {
        guard let container = textView.textContainer else { return }
        if enabled {
            container.widthTracksTextView = true
            container.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = false
            textView.autoresizingMask = [.width]
            scrollView.hasHorizontalScroller = false
        } else {
            container.widthTracksTextView = false
            container.containerSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
            textView.isHorizontallyResizable = true
            textView.autoresizingMask = [.width]
            scrollView.hasHorizontalScroller = true
        }
    }

    /// Returns the current source's detected indent style for status-bar display.
    var detectedIndentStyle: IndentationStyle {
        return IndentationDetector.detect(in: textView.string)
    }

    /// Returns the current source's detected line ending for status-bar display.
    var detectedLineEnding: LineEnding {
        return EOLDetector.detect(in: textView.string)
    }

    /// Returns the (line, column) of the current caret (1-indexed).
    /// Resolves through the canonical `LineIndex` — single source of truth.
    var caretLineColumn: (line: Int, column: Int) {
        if let editor = largeFileEditor, let stv = editor.editorView {
            return largeFileCaretLineColumn(stv.selectedRange().location)
        }
        let caret = textView.selectedRange().location
        return lineIndex.lineColumn(forOffset: caret)
    }

    /// D-087: large-file caret moves reach the status bar through the same
    /// delegate call as the small-file path (`caretLineColumn` resolves `Ln`).
    /// The selection's line span comes from two index lookups — never a scan
    /// of a multi-MB selection on every caret move.
    func largeFileEditorDidChangeSelection(_ editor: LargeFileEditorView) {
        guard let range = editor.editorView?.selectedRange() else { return }
        let lines = range.length == 0 ? 0 : largeFileCaretLineColumn(NSMaxRange(range)).line
            - largeFileCaretLineColumn(range.location).line + 1
        delegate?.sourceViewController(self, didChangeSelection: range.length, lines: lines)
    }

    /// D-087: the large-file editor's caret, always O(log n) per caret move.
    /// In-memory large documents resolve through the document's canonical
    /// `LineIndex` (kept current by the edit funnel). The memory-mapped path
    /// shows a read-only WINDOW of the file whose head alone is in the
    /// document index, so it resolves through the editor's own index over the
    /// window text and adds the window's first line.
    private func largeFileCaretLineColumn(_ offset: Int) -> (line: Int, column: Int) {
        guard let window = windowedLoadedRange, let editor = largeFileEditor else {
            return (activeDocument?.lineIndex ?? lineIndex).lineColumn(forOffset: offset)
        }
        // Index still building (≤ ~75 ms after a window load): report the
        // window's first line; `windowDidLoad` re-publishes when it is ready.
        guard let local = editor.lineColumn(forOffset: offset) else {
            return (line: window.lowerBound + 1, column: 1)
        }
        return (line: window.lowerBound + local.line, column: local.column)
    }

    /// D-087: every memory-mapped window load/slide calls this after
    /// `setContent`, so caret → line stays O(log n) and off the main thread.
    func windowDidLoad(in editor: LargeFileEditorView) {
        // The gutter shows file lines, as the status bar does, not window lines.
        editor.editorView.lineNumberRuler?.numberLines(from: windowedLoadedRange?.lowerBound ?? 0, of: windowedMMapFile?.lineCount ?? 0)
        // A window can start inside a code block: colour it from that block's opening line.
        if let mmap = windowedMMapFile, let start = windowedLoadedRange?.lowerBound, start > 0 {
            editor.findLeadingFence { mmap.fenceOpener(beforeLine: start) }
        }
        editor.editorView.fileEdgeHandler = { [weak self, weak editor] end in
            guard let self = self, let editor = editor else { return false }
            return self.moveToFileEdge(end: end, in: editor)
        }
        editor.prepareLineIndex { [weak self] in
            self?.republishSelectionMetrics()
            self?.continueMappedScroll()
        }
        // N5r (final sweep 2802cea, 3/6): the first scroll fractions after a
        // window replacement are measured against the OLD window's geometry (an
        // end-capped 25 K window read 0.08 where 0.04 was meant), and
        // `checkWindowSlide` slid the window out from under a ⌃G landing. Scroll
        // slides stand down until the new window's layout has settled.
        windowLoadGeneration &+= 1
        let generation = windowLoadGeneration
        windowJustLoaded = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self = self, self.windowLoadGeneration == generation else { return }
            self.windowJustLoaded = false
            // Review 7b3a778 F3: a jump to the window's edge made during the
            // blackout was dropped; re-evaluate from the settled position once.
            self.largeFileEditor?.republishScrollPosition()
        }
    }

    /// ⌘↑ / ⌘↓ on a memory-mapped file: the window ends are not the file's,
    /// so go to the file's first / last line the way Go To Line does (window
    /// slide, wait for the window's index, landing re-check). False (the text
    /// view moves in the window) when the window holds that end or the line
    /// scan has not finished (the file's line count is not known yet).
    private func moveToFileEdge(end: Bool, in editor: LargeFileEditorView) -> Bool {
        guard let mmap = windowedMMapFile, let window = windowedLoadedRange, mmap.isLineIndexReady,
              end ? window.upperBound < mmap.lineCount : window.lowerBound > 0 else { return false }
        let line = end ? mmap.lineCount : 1
        jumpInLargeFileEditor(editor, line: line, column: nil)
        // The jump lands while the new window's geometry is still settling
        // (the view stopped ~8 K lines short of the end, or scrolled sideways);
        // once settled, the text view's own move to that edge is exact.
        let (document, drags, turns) = (windowedDocument, mappedDrags, editor.scrollGeometry?.wheelTurns)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self, weak editor] in
            guard let self = self, let editor = editor, self.largeFileEditor === editor,
                  self.windowedDocument === document, self.mappedDrags == drags, editor.scrollGeometry?.wheelTurns == turns,  // the reader took the minimap or the wheel after this jump
                  let window = self.windowedLoadedRange,
                  end ? window.upperBound >= mmap.lineCount : window.lowerBound == 0,
                  self.largeFileCaretLineColumn(editor.editorView.selectedRange().location).line == line else { return }
            if end { editor.editorView.moveToEndOfDocument(nil) } else { editor.editorView.moveToBeginningOfDocument(nil) }
        }
        return true
    }

    /// When the line scan completes, update the status bar line count.
    func observeLineIndex(of mmapFile: MemoryMappedTextFile, document: MarkdownDocument) {
        mmapFile.onLineIndexReady = { [weak self] in
            guard let self = self else { return }
            // Reset lineIndex: the full text is too large to rebuild from;
            // the notification updates the status bar display.
            self.lineIndex.rebuild(from: "")
            NotificationCenter.default.post(name: .documentContentDidChange, object: document)
        }
    }

    /// D-080: remember where the user was in the tab being left, so the round trip brings the caret and
    /// viewport back. Runs before the container changes its layout for `document`: a new width moves the
    /// text. The large-file editor owns its own text view; not covered here.
    func rememberPlace(leavingFor document: MarkdownDocument?) {
        guard let outgoing = activeDocument, outgoing !== document, !isUsingLargeFileEditor else { return }
        EditorViewStateStore.shared.save(EditorViewState(selectedRange: textView.selectedRange(),
                                                         scrollOrigin: scrollView.contentView.bounds.origin), for: outgoing)
    }

    /// D-080: put the viewport back where this document's tab left it. Runs
    /// from `relayoutAfterUnhide(restoreScrollOrigin: true)` — TAB ACTIVATION
    /// ONLY, never split enter/exit (those must keep the viewport the user is
    /// looking at; the store holds where the tab was last *left*). Runs after
    /// the un-hidden view has its real frame and a fresh layout, the first
    /// moment the clip view can hold an offset. Clamped to the content height.
    /// No-op without remembered state (first activation) or on the large-file
    /// path (its editor is a different view).
    func restoreRememberedScrollOrigin() {
        guard !isUsingLargeFileEditor,
              let document = activeDocument,
              let state = EditorViewStateStore.shared.state(for: document),
              let documentView = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, documentView.frame.height - clip.bounds.height)
        let target = CGPoint(x: 0, y: max(0, min(state.scrollOrigin.y, maxY)))
        guard target != clip.bounds.origin else { return }
        clip.scroll(to: target)
        scrollView.reflectScrolledClipView(clip)
    }

    /// Re-publish the caret position and selection metrics to the delegate
    /// without a real selection change. D-078 (2026-09-29): entering Source
    /// (⌘U / pill / ⌘⇧V) only un-hides the text view and makes it first
    /// responder, so `NSTextViewDidChangeSelection` never fires and the status
    /// bar kept the previously shown `Ln` (another tab's line, or `Ln 1`) until
    /// the next caret move. Reproduced 14/14 in the VM.
    ///
    /// Reuses the notification handler instead of duplicating its metrics pass
    /// (and SourceViewController.swift may not grow): the handler reads only
    /// `self.textView`, never `notification.object`, and its IME flush is the
    /// one any caret move would run anyway.
    ///
    /// On the >100 K-char path the visible editor is the EditorTextView (the hidden
    /// NSTextView still holds another document's storage, so its caret would be
    /// WRONG, not stale); since D-087 that editor feeds the bar, so re-publish
    /// through it instead.
    func republishSelectionMetrics() {
        if let editor = largeFileEditor {  // D-087: the EditorTextView path feeds the bar now
            largeFileEditorDidChangeSelection(editor)
            return
        }
        textViewDidChangeSelection(Notification(name: NSTextView.didChangeSelectionNotification, object: textView))
    }

    // MARK: - Caret lines (moved from SourceViewController.swift 2026-09-29, D-091 ratchet)

    /// Returns the 1-indexed line numbers of every line that currently
    /// contains a caret (the active end of every selection). Lines fully
    /// covered by a selection are excluded so the selection paint owns
    /// the entire row (spec §2). Resolves through `lineIndex` — single
    /// source of truth.
    func currentCaretLineNumbers() -> Set<Int> {
        guard let textView = textView else { return [] }
        let nsText = textView.string as NSString
        let total = nsText.length
        let ranges: [NSRange] = (textView.selectedRanges as [NSValue]).compactMap { $0.rangeValue }
        var result: Set<Int> = []
        for range in ranges {
            // Determine the line number of the active end of the range.
            let activeIndex = max(0, min(range.location + range.length, total))
            // Skip if the entire line is covered by the selection.
            let lineRange = nsText.lineRange(for: NSRange(location: activeIndex, length: 0))
            let lineSpanIsSelected = range.length > 0
                && range.location <= lineRange.location
                && range.location + range.length >= lineRange.location + max(lineRange.length - 1, 0)
            if lineSpanIsSelected { continue }
            // 1-indexed line number via canonical LineIndex.
            result.insert(lineIndex.lineColumn(forOffset: activeIndex).line)
        }
        return result
    }

    // MARK: - Go To Line

    /// Moves the caret and scroll position to `line` (1-indexed), optionally
    /// at column `column` (1-indexed). Out-of-range lines clamp to the last line.
    /// Used by the Ctrl+G Go-to-line panel. Resolves through canonical `LineIndex`.
    /// `selecting` > 0 selects that many characters from the landing point
    /// (find: a match outside the memory-mapped window lands selected).
    func jumpTo(line: Int, column: Int? = nil, selecting length: Int = 0) {
        if let editor = largeFileEditor {  // RC-3: the visible editor on the large tiers
            jumpInLargeFileEditor(editor, line: line, column: column, length: length)
            return
        }
        let nsText = textView.string as NSString
        // Clamp `line` into 1..lineCount via canonical LineIndex.
        let safeLineIdx = max(0, min(line - 1, lineIndex.lineCount - 1))
        let lineStart = lineIndex.startOffset(forLine: safeLineIdx) ?? 0
        // Find end of this line — first \r/\n at or after lineStart.
        var lineEnd = lineStart
        while lineEnd < nsText.length {
            let c = nsText.character(at: lineEnd)
            if c == 0x0A || c == 0x0D { break }
            lineEnd += 1
        }
        let lineLen = lineEnd - lineStart
        let targetCol = max(0, min((column ?? 1) - 1, lineLen))
        let target = lineStart + targetCol
        let range = NSRange(location: target, length: min(length, lineLen - targetCol))
        textView.setSelectedRange(range)
        textView.scrollRangeToVisible(range)
    }

    /// RC-3 (2026-09-30): Go To Line on the EditorTextView path. `jumpTo` used to
    /// drive the hidden NSTextView, so on both large tiers the panel closed and
    /// the caret never moved. In-memory text resolves through the document's
    /// canonical index. A memory-mapped window first slides onto the line when
    /// it is not resident, then resolves through the window's own index — built
    /// off-main after every load, so this waits for it and never scans.
    private func jumpInLargeFileEditor(_ editor: LargeFileEditorView, line: Int, column: Int?, length: Int = 0,
                                       allowSlide: Bool = true, recheck: Bool = true, drags: UInt64? = nil) {
        let drags = drags ?? mappedDrags
        guard drags == mappedDrags else { return }  // the reader took the minimap after this jump
        mappedScrollTarget = nil  // the newest jump wins
        guard let mmap = windowedMMapFile, let window = windowedLoadedRange else {
            editor.placeCaret(line: line - 1, column: column, using: activeDocument?.lineIndex ?? lineIndex)
            republishSelectionMetrics()
            return
        }
        let target = max(0, min(line - 1, mmap.lineCount - 1))
        let retry: () -> Void = { [weak self, weak editor] in
            guard let self = self, let editor = editor else { return }
            self.jumpInLargeFileEditor(editor, line: line, column: column, length: length, allowSlide: false, recheck: recheck, drags: drags)
        }
        if allowSlide && !isMappedLineLoaded(target) {
            slideWindowForFind(toLine: target, completion: retry)
        } else if editor.placeCaret(line: target - window.lowerBound, column: column) {
            let caret = editor.editorView.selectedRange().location
            if length > 0, caret + length <= (editor.editorView.string as NSString).length {
                editor.editorView.setSelectedRange(NSRange(location: caret, length: length))
            }
            republishSelectionMetrics()
            // The view goes there by the model of the new part. Until TextKit has laid it out, the
            // view stood where the old part was, and a load for that place moved the caret's line.
            mappedScrollTarget = target
            mappedScrollColumn = (caret - (editor.contentLineIndex?.startOffset(forLine: target - window.lowerBound) ?? caret), 0)
            continueMappedScroll()
            if recheck { recheckLanding(editor, line: line, column: column, length: length, target: target) }
        } else {
            editor.prepareLineIndex(then: retry)
        }
    }

    /// N5 (RC sweep 44333c9, 5/5 on 60 MB: far → top → far landed 35–58 k lines
    /// short). A scroll-driven window slide, fired from the view position the
    /// previous jump left behind, replaced the window just after the caret was
    /// placed; the caret kept its OFFSET and so sat on another line. Once the
    /// jump has settled, if the resident window no longer holds the target
    /// while the caret is still where we put it, jump again — once, no recheck.
    private func recheckLanding(_ editor: LargeFileEditorView, line: Int, column: Int?, length: Int, target: Int) {
        let placed = editor.editorView.selectedRange()
        let (document, drags) = (windowedDocument, mappedDrags)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak editor] in
            // Same tab (the editor is shared by every mmap tab), caret untouched,
            // and the caret still on screen — a user who scrolled away is not yanked back.
            guard let self = self, let editor = editor, self.largeFileEditor === editor,
                  self.windowedDocument === document,
                  let window = self.windowedLoadedRange, !window.contains(target),
                  editor.editorView.selectedRange() == placed, editor.caretIsOnScreen() else { return }
            self.jumpInLargeFileEditor(editor, line: line, column: column, length: length, recheck: false, drags: drags)
        }
    }
}
