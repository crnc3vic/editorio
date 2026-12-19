//
//  PlacingScroller.swift
//  Editorio
//
//  The vertical scroller of the TextKit 2 panes (large-file source editor and
//  preview). Its knob drives the same exact placement as the minimap
//  (`StableScrollGeometry.scroll(toFraction:)`) instead of AppKit's raw clip
//  writes: a raw far jump lands on TextKit 2's estimate of where text sits,
//  and on `test.md` (15 MB) the next wheel-up ticks then threw the reader
//  down by up to 1 M characters (6.2 sweep, 2026-10-27).
//

import AppKit

final class PlacingScroller: NSScroller {

    /// Called with the knob's 0…1 position while it is dragged; true when it
    /// placed the text (false before the height model exists).
    var onKnobTrack: ((CGFloat) -> Bool)?
    /// The reader's position (0…1) the knob shows, when the pane has one;
    /// AppKit's clip-derived value otherwise.
    var fractionProvider: (() -> CGFloat?)?

    override var doubleValue: Double {
        get { super.doubleValue }
        set { super.doubleValue = fractionProvider?().map(Double.init) ?? newValue }
    }

    override func trackKnob(with event: NSEvent) {
        guard let onKnobTrack, let window else { return super.trackKnob(with: event) }
        let knob = rect(for: .knob), slot = rect(for: .knobSlot)
        let travel = slot.height - knob.height
        guard travel > 0 else { return super.trackKnob(with: event) }
        // Offset of the grab point inside the knob, so the knob does not jump.
        let grab = convert(event.locationInWindow, from: nil).y - knob.minY
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let top = convert(next.locationInWindow, from: nil).y - grab - slot.minY
            let raw = max(0, min(1, top / travel))
            let fraction = isFlipped ? raw : 1 - raw
            if !onKnobTrack(fraction) {  // no model yet: AppKit's own clip write
                doubleValue = Double(fraction)
                (superview as? NSScrollView).map { scrollView in
                    let clip = scrollView.contentView
                    let maxY = max(0, (scrollView.documentView?.frame.height ?? 0) - clip.bounds.height)
                    // SCROLL-KERNEL-EXEMPT: the EditorTextView pane has no scroll kernel
                    clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: fraction * maxY))
                    scrollView.reflectScrolledClipView(clip)
                }
            }
            if next.type == .leftMouseUp { break }
        }
    }
}
