//
//  TopKeepingTextView.swift
//  Editorio
//

import Cocoa

/// AppKit keeps the first line in place when the width changes. At the very top that cuts off the margin above it.
class TopKeepingTextView: NSTextView {
    override func setFrameSize(_ newSize: NSSize) {
        let isAtTop = enclosingScrollView.map { $0.contentView.bounds.minY <= 0 } ?? false
        super.setFrameSize(newSize)
        guard isAtTop, let clip = enclosingScrollView?.contentView, clip.bounds.minY > 0 else { return }
        clip.scroll(to: .zero)  // SCROLL-KERNEL-EXEMPT: back to the top after a change of the width, not a scroll by a person
    }
}
