//
//  TopKeepingTextView.swift
//  Editorio
//

import Cocoa

/// The text view of the preview when its pane gets a new width.
class TopKeepingTextView: NSTextView {
    /// - Always as wide as the pane. AppKit adds the difference to the old width instead, and new
    ///   margins in the middle of that leave the text wider than the pane.
    /// - Stays at the top. AppKit keeps the first line in place, which cuts off the margin above it.
    override func setFrameSize(_ newSize: NSSize) {
        guard let clip = enclosingScrollView?.contentView, clip.documentView === self else { return super.setFrameSize(newSize) }
        let isAtTop = clip.bounds.minY <= 0
        super.setFrameSize(NSSize(width: clip.bounds.width, height: newSize.height))
        (delegate as? PreviewViewController)?.updateMargins()
        guard isAtTop, clip.bounds.minY > 0 else { return }
        clip.scroll(to: .zero)  // SCROLL-KERNEL-EXEMPT: back to the top after a change of the width, not a scroll by a person
    }
}
