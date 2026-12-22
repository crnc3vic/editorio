//
//  TopKeepingTextView.swift
//  Editorio
//

import Cocoa

/// A text view that is always as wide as its pane, unless its lines do not wrap.
/// AppKit adds the difference to the old width instead. While the sidebar slides in, that leaves
/// the text wider than the pane, and AppKit scrolls sideways to the end of the selection.
class PaneWideTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        guard !isHorizontallyResizable, let clip = enclosingScrollView?.contentView, clip.documentView === self else {
            return super.setFrameSize(newSize)
        }
        super.setFrameSize(NSSize(width: clip.bounds.width, height: newSize.height))
    }
}

/// The text view of the preview when its pane gets a new width. New margins in the middle of a
/// resize must not change the width, and the view stays at the top: AppKit keeps the first line
/// in place, which cuts off the margin above it.
class TopKeepingTextView: PaneWideTextView {
    override func setFrameSize(_ newSize: NSSize) {
        guard let clip = enclosingScrollView?.contentView, clip.documentView === self else { return super.setFrameSize(newSize) }
        let isAtTop = clip.bounds.minY <= 0
        super.setFrameSize(newSize)
        (delegate as? PreviewViewController)?.updateMargins()
        guard isAtTop, clip.bounds.minY > 0 else { return }
        clip.scroll(to: .zero)  // SCROLL-KERNEL-EXEMPT: back to the top after a change of the width, not a scroll by a person
    }
}
