//
//  EditorTextView+Preview.swift
//  Editorio
//
//  The large-file preview's use of `EditorTextView`: a read-only view that
//  shows a rendered attributed string with the same stable scroll geometry
//  as the large-file source editor.
//

import AppKit

extension EditorTextView {
    /// The large-file preview's scroll view.
    static func previewScrollView() -> NSScrollView {
        let scrollView = scrollableTextView()
        (scrollView.documentView as? EditorTextView)?.isRichText = true  // rendered fonts, colours, images
        scrollView.documentView?.setAccessibilityLabel("Preview")
        return scrollView
    }

    /// Show `content` (a rendered preview) in linear time and attach the
    /// stable scroll geometry.
    ///
    /// Without the geometry, TextKit 2's height estimate swung 3.7 M–6.9 M pt
    /// between jumps on `8mb-mixed.md` and a character placed at 60 % showed
    /// the text at 73 % — what made one ⌘U round trip land at 72 % from 29 %
    /// (D-TOGGLEPOS, VM A/B 2026-10-21).
    func loadAttributedContent(_ content: NSAttributedString) {
        // Same text with other attributes (#68: images re-decoded at a new
        // width) keeps the height model, so the frame does not fall back to
        // an estimate.
        let shown = textStorage?.string
        let sameText = shown.map { ($0 as NSString).length == content.length && $0 == content.string } ?? false
        replaceAllContent(with: content)
        guard let scrollView = enclosingScrollView else { return }
        let geometry = stableGeometry ?? StableScrollGeometry(textView: self, scrollView: scrollView)
        let backing = content.string as NSString  // shares the rendered string's storage
        geometry.textSnapshot = { backing }
        if !sameText || stableGeometry == nil { geometry.contentDidReset(content.string) }
    }
}

// MARK: - Clicks in a large preview

extension EditorTextView {
    override func mouseDown(with event: NSEvent) {
        guard let interaction = previewInteraction else { return super.mouseDown(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        if wasPlainClick(event, { super.mouseDown(with: event) }) { interaction.previewClicked(at: point, in: self) }
    }

    /// `PreviewHover` sets the pointer over a preview.
    override func mouseMoved(with event: NSEvent) {
        if previewInteraction == nil { super.mouseMoved(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        previewInteraction?.previewMenu(for: event, in: self) ?? super.menu(for: event)
    }
}
