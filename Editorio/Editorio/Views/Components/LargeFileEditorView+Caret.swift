//
//  LargeFileEditorView+Caret.swift
//  Editorio
//
//  Go To Line on the large-file editor (RC-3/RC-4, 2026-09-30), plus per-document
//  caret memory for the ONE editor every large tab shares (RC-6). Extracted from
//  LargeFileEditorView.swift (§6 ratchet: that file sat at 386/400).
//

import AppKit

extension LargeFileEditorView {

    /// RC-3 (Go To Line): caret to 0-based `line` / 1-based `column` of the
    /// current content via `index` (the document's for in-memory text, the
    /// window's own otherwise), scrolled into view. False while no index is ready.
    @discardableResult
    func placeCaret(line: Int, column: Int?, using index: LineIndex? = nil) -> Bool {
        guard let index = index ?? contentLineIndex else { return false }
        let length = mirrorText.length
        let row = max(0, min(line, index.lineCount - 1))
        let start = min(index.startOffset(forLine: row) ?? 0, length)
        var lineEnd = max(start, min(index.startOffset(forLine: row + 1).map { $0 - 1 } ?? length, length))
        if lineEnd > start, lineEnd < length, mirrorText.character(at: lineEnd - 1) == 0x0D { lineEnd -= 1 }  // CRLF
        let range = NSRange(location: min(start + max(0, (column ?? 1) - 1), lineEnd), length: 0)
        editorView.setSelectedRange(range)
        revealCaret(range)
        return true
    }

    /// RC-4: TextKit 2 lays out lazily, so one scroll lands on ESTIMATED
    /// fragment heights (caret 11–378 lines off-screen, 6/6 in the VM; an arrow
    /// key fixed it, because the text view re-reveals after its layout pass). The
    /// coarse scroll targets the zero-length anchor (the text view lays out the
    /// whole range it is asked to reveal); the settle passes then measure the
    /// ANCHOR's laid-out frame and centre it (clamped to the document end, x
    /// pinned to 0 — the gutter-compensated rect shifted the text ~1.5 chars),
    /// until it has been inside the viewport on two passes in a row. Converging
    /// on the clip origin was not
    /// enough: TextKit 2 later swaps its height estimate for the real fragments
    /// above the caret, which moves the caret ~35,000 pt WITHOUT moving the clip
    /// (review fbee54d F1, instrumented). At most 8 passes, 30 ms apart; the
    /// geometry is one fragment, never the selection.
    fileprivate func revealCaret(_ selection: NSRange) {
        editorView.scrollRangeToVisible(NSRange(location: selection.location, length: 0))
        settleCaret(selection, passesLeft: 8, quiet: 0, expectedOrigin: nil)
    }

    /// Stops when the user moved the caret, the content changed, or the user
    /// scrolled since the previous pass (review F5 — never yank a wheel back).
    fileprivate func settleCaret(_ selection: NSRange, passesLeft: Int, quiet: Int, expectedOrigin: NSPoint?) {
        let generation = contentLineIndexGeneration
        // SCROLL-KERNEL-EXEMPT: large-file EditorTextView caret settle, reads the offset to stand down on user scroll
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self = self, passesLeft > 0, self.contentLineIndexGeneration == generation,
                  self.editorView.selectedRange() == selection else { return }
            let clip = self.editorScrollView.contentView
            if let expected = expectedOrigin, abs(clip.bounds.origin.y - expected.y) > 0.5 { return }
            self.editorView.needsLayout = true
            self.editorView.layoutSubtreeIfNeeded()
            let tlm = self.editorView.textKit2LayoutManager
            guard let location = tlm.location(tlm.documentRange.location, offsetBy: selection.location) else { return }
            let caret = NSTextRange(location: location)
            tlm.ensureLayout(for: caret)
            guard let frame = tlm.textSegmentFrame(in: caret, type: .standard) else { return }
            let bounds = clip.bounds
            // No x test: with the line-number ruler over the clip, x rests at minus the gutter width.
            let inside = frame.minY >= bounds.minY && frame.maxY <= bounds.maxY
            if inside && quiet >= 1 {  // measured inside twice: converged
                self.verifyCaretVisible(selection, after: [0.25, 0.6, 1.2], origin: clip.bounds.origin)
                return
            }
            if !inside {
                let maxY = max(0, self.editorView.frame.height - bounds.height)  // NSClipView does not clamp
                clip.scroll(to: NSPoint(x: self.restingClipX, y: min(maxY, max(0, frame.midY - bounds.height / 2))))
                self.editorScrollView.reflectScrolledClipView(clip)
            }
            self.settleCaret(selection, passesLeft: passesLeft - 1, quiet: inside ? quiet + 1 : 0,
                             expectedOrigin: clip.bounds.origin)
        }
    }

    /// N1 (RC sweep 6b28a95, 10 MB 5/6): after convergence the viewport
    /// highlighter and TextKit 2's late height corrections can still move the
    /// caret out (~400–750 lines). Re-check a few times over ~1 s; a check that
    /// finds the caret outside restarts the settle. Every check stands down if
    /// the user moved the caret or scrolled since convergence.
    fileprivate func verifyCaretVisible(_ selection: NSRange, after delays: [TimeInterval], origin: NSPoint) {
        guard let delay = delays.first else { return }
        let generation = contentLineIndexGeneration
        // SCROLL-KERNEL-EXEMPT: large-file EditorTextView caret settle, reads the offset to stand down on user scroll
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self = self, self.contentLineIndexGeneration == generation,
                  self.editorView.selectedRange() == selection else { return }
            let clip = self.editorScrollView.contentView
            guard abs(clip.bounds.origin.y - origin.y) <= 0.5 else { return }  // user scrolled
            let tlm = self.editorView.textKit2LayoutManager
            guard let location = tlm.location(tlm.documentRange.location, offsetBy: selection.location) else { return }
            let caret = NSTextRange(location: location)
            tlm.ensureLayout(for: caret)
            guard let frame = tlm.textSegmentFrame(in: caret, type: .standard) else { return }
            if frame.minY >= clip.bounds.minY && frame.maxY <= clip.bounds.maxY {
                self.verifyCaretVisible(selection, after: Array(delays.dropFirst()), origin: origin)
            } else {
                self.settleCaret(selection, passesLeft: 4, quiet: 0, expectedOrigin: nil)
            }
        }
    }

    /// The caret's laid-out line lies inside the visible clip.
    func caretIsOnScreen() -> Bool {
        let tlm = editorView.textKit2LayoutManager
        guard let location = tlm.location(tlm.documentRange.location, offsetBy: editorView.selectedRange().location),
              let frame = tlm.textSegmentFrame(in: NSTextRange(location: location), type: .standard) else { return false }
        let bounds = editorScrollView.contentView.bounds
        return frame.maxY > bounds.minY && frame.minY < bounds.maxY
    }

    // MARK: - RC-6: per-document caret on the shared editor

    /// Largest selection a tab round trip restores intact (chars AND rows —
    /// the selection cost scales with line fragments; see restoreCaret).
    static let maxRestoredSelection = 16 * 1024
    static let maxRestoredSelectionRows = 2_000

    /// The content setter keeps the PREVIOUS caret offset, so with one
    /// editor shared by every large tab each tab came back with the other tab's
    /// caret (a typed key landed on line 8 instead of 33, VM 2/2 both ways; 5.7
    /// too). Saved on the way out, restored on the way in — only when the content
    /// is the one it was saved against (a memory-mapped tab reloads its head
    /// window, which may not be the window the caret belonged to).
    func rememberCaret() {
        guard let document = loadedDocument else { return }
        EditorViewStateStore.shared.saveLargeEditorCaret(
            RememberedCaret(range: editorView.selectedRange(), signature: contentSignature()), for: document)
    }

    func restoreCaret() {
        var range = NSRange(location: 0, length: 0)
        if let document = loadedDocument, let saved = EditorViewStateStore.shared.largeEditorCaret(for: document),
           saved.signature == contentSignature() {
            range = EditorViewStateStore.clamp(saved.range, toLength: mirrorText.length)
            // Review 21801ae F1: restoring a ⌘A selection cost 3.2 s of main
            // thread on 40 K rows (measured; the cost is inside the text view — a
            // mutant with no reveal at all took the same time). Selections over
            // `maxRestoredSelection` come back as a caret at their start.
            if range.length > Self.maxRestoredSelection || rowCount(in: range) > Self.maxRestoredSelectionRows {
                range.length = 0
            }
        }
        editorView.setSelectedRange(range)
        if range.location > 0 || range.length > 0 {
            revealCaret(editorView.selectedRange())  // review F2: the real (possibly non-empty) selection
        } else {
            // Review F8: a fresh tab starts at the top, not at the previous tab's offset.
            // SCROLL-KERNEL-EXEMPT: large-file EditorTextView caret settle, reads the offset to stand down on user scroll
            editorScrollView.contentView.scroll(to: NSPoint(x: restingClipX, y: 0))
            editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        }
    }

    /// Line breaks in `range` — O(range), only ever called with ≤ 16 K chars.
    private func rowCount(in range: NSRange) -> Int {
        var rows = 0
        for i in range.location..<NSMaxRange(range) where mirrorText.character(at: i) == 0x0A { rows += 1 }
        return rows
    }

    /// Cheap identity of the loaded text: its length plus its first 256 UTF-16
    /// units (tells a memory-mapped file's head window from a later one).
    private func contentSignature() -> Int {
        let head = mirrorText.substring(to: min(256, mirrorText.length))
        return mirrorText.length &* 31 &+ head.hashValue
    }
}
