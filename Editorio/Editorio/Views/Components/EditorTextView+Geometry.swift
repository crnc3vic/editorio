//
//  EditorTextView+Geometry.swift
//  Editorio
//
//  Frame height, the post-viewport-layout hook and document-end placement for
//  `EditorTextView`. The stable height and end placement are owned by
//  `StableScrollGeometry`; this file is the view's side of that contract.
//

import AppKit

extension EditorTextView {

    // MARK: - Viewport hook

    /// Run `observer` after every viewport layout pass (main thread).
    ///
    /// NSTextView stays the viewport controller's delegate (it keeps
    /// per-pass state there, so the delegate must not be replaced); the
    /// observers run after each pass, once it has returned (see
    /// `EditorTextView.notifyViewportObservers()`).
    func addViewportLayoutObserver(_ observer: @escaping () -> Void) {
        viewportObservers.append(observer)
    }

    func viewportDidLayout() {
        lineNumberRuler?.needsDisplay = true
        for observer in viewportObservers { observer() }
    }

    // MARK: - Frame

    override func setFrameSize(_ newSize: NSSize) {
        var size = newSize
        // The text always wraps at the pane. AppKit takes a point off the width at each new height, so a
        // scroll through a long text wrapped it anew over and over.
        if let scrollView = enclosingScrollView, scrollView.documentView === self {
            size.width = max(0, scrollView.contentView.bounds.width + scrollView.restingClipX)
        }
        let widthChanged = abs(size.width - frame.width) > 0.5
        if widthChanged { stableGeometry?.keepTopLine() }
        if let height = stableHeight?() {
            size.height = max(height, enclosingScrollView?.contentView.bounds.height ?? 0)
        }
        super.setFrameSize(size)
        if widthChanged { onWidthChange?() }
    }

    // MARK: - Read-only key handling

    /// In the read-only preview / memory-mapped source, Home and End move like
    /// ⌘↑ / ⌘↓ (a synthesized End can arrive without its character, so these
    /// four keys act by key code); Page Up / Down scroll.
    override func keyDown(with event: NSEvent) {
        guard !isEditable, isSelectable else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 119: moveToEndOfDocument(nil)
        case 115: moveToBeginningOfDocument(nil)
        case 121: scrollPageDown(nil)
        case 116: scrollPageUp(nil)
        default: if previewInteraction?.previewTyped(event) != true { super.keyDown(with: event) }
        }
    }

    // MARK: - Document end

    // ⌘↓ / ⇧⌘↓: AppKit moves the caret and scrolls; the stable frame then
    // takes the end TextKit laid out, and the clip goes to it.
    override func moveToEndOfDocument(_ sender: Any?) {
        if fileEdgeHandler?(true) == true { return }
        super.moveToEndOfDocument(sender)
        moveCaretIfReadOnly(to: textLength)
        stableGeometry?.scrollToDocumentEnd()
    }

    override func moveToEndOfDocumentAndModifySelection(_ sender: Any?) {
        super.moveToEndOfDocumentAndModifySelection(sender)
        stableGeometry?.scrollToDocumentEnd()
    }

    override func moveToBeginningOfDocument(_ sender: Any?) {
        if fileEdgeHandler?(false) == true { return }
        stableGeometry?.forgetPlace()  // a wheel turn just before this must not bring its text back
        super.moveToBeginningOfDocument(sender)
        stableGeometry?.forgetPlace()
        moveCaretIfReadOnly(to: 0)
    }

    /// Read-only, AppKit's document-edge moves scroll but can leave the caret
    /// (and so the status bar's `Ln`) on the line it was on.
    private func moveCaretIfReadOnly(to offset: Int) {
        guard !isEditable, isSelectable, selectedRange() != NSRange(location: offset, length: 0) else { return }
        setSelectedRange(NSRange(location: offset, length: 0))
    }

    /// End scrolls only (no caret move).
    override func scrollToEndOfDocument(_ sender: Any?) {
        if stableGeometry?.scrollToDocumentEnd() != true { super.scrollToEndOfDocument(sender) }
    }
}

extension EditorTextView {
    /// Bring `range` on screen. Far targets go through the stable geometry
    /// (line placed a few rows below the top, no layout of the text in
    /// between); AppKit's `scrollRangeToVisible` lays out everything from
    /// the current position to the target, which took a minute for a match
    /// 11 MB away in a 15 MB file. Near targets keep AppKit's minimal scroll.
    func revealCharacterRange(_ range: NSRange) {
        if let visible = viewportCharacterRange,
           NSIntersectionRange(visible, range).length > 0 || NSLocationInRange(range.location, visible) {
            scrollRangeToVisible(range)
            return
        }
        guard let geometry = stableGeometry, let lineY = geometry.y(forOffset: range.location),
              let target = geometry.offset(atY: max(0, lineY - 4 * max(1, font?.pointSize ?? 13))),
              geometry.scroll(toOffset: target) else {
            scrollRangeToVisible(range)
            return
        }
    }
}
