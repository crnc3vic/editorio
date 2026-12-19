//
//  MouseLineTracker.swift
//  Editorio
//
//  Created on 2026-08-24.
//
//  Hover-line reporting for the status bar: the tracking area that delivers
//  `mouseMoved`, and the hit-test that turns a window point into a 1-based
//  line number in whichever text view is currently visible.
//
//  Extracted from `ContentContainerViewController` (which is over its
//  structural cap, CONTRIBUTING.md, "File size limits") as the offset for the UX-06 scroll-carry and
//  focus work landing in the same change. The region was already a closed
//  unit: it reads two text views and writes one status-bar label, sharing no
//  other container state.
//

import Cocoa

/// Owns the container's mouse-moved tracking area and the point→line lookup.
///
/// The container keeps the `NSResponder.mouseMoved` override (only a responder
/// in the chain receives it) and forwards here, so this type stays free of
/// responder-chain concerns and is directly unit-testable.
final class MouseLineTracker {

    /// The installed area, retained so a re-install can remove the old one.
    /// Leaving a stale area attached is not cosmetic: each one keeps
    /// delivering `mouseMoved`, so N re-layouts means N events per motion.
    private var trackingArea: NSTrackingArea?

    /// Install (or re-install) the tracking area on `contentView`, owned by
    /// `owner` — the responder whose `mouseMoved(with:)` should fire.
    ///
    /// `.inVisibleRect` keeps the area correct across live resize without
    /// re-registration; `.activeInActiveApp` means a background window does
    /// not spend main-thread time on hover math nobody can see.
    func install(on contentView: NSView, owner: AnyObject) {
        if let existing = trackingArea {
            contentView.removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: contentView.bounds,
            options: [.mouseMoved, .activeInActiveApp, .inVisibleRect],
            owner: owner,
            userInfo: nil
        )
        contentView.addTrackingArea(area)
        trackingArea = area
    }

    /// 1-based line number under `pointInWindow` in `textView`, or 0 when the
    /// point is outside the view (callers treat 0 as "leave the label alone").
    ///
    /// Static and taking the resolved view so the whole calculation is
    /// testable without a window or a tracking area.
    ///
    /// DEPRECATED (2026-08-24 → no replacement; status bar `Ln` is caret-only)
    /// UX-16 made the status bar report the *caret* line, which is what every
    /// mainstream editor shows, so nothing consumes a hover line any more and
    /// this has zero callers. Kept (not deleted) per CONTRIBUTING.md §7: removal is
    /// its own task (D-031).
    static func lineNumber(at pointInWindow: NSPoint, in textView: NSTextView?) -> Int {
        guard let tv = textView else { return 0 }

        let pointInTextView = tv.convert(pointInWindow, from: nil)
        guard tv.bounds.contains(pointInTextView) else { return 0 }

        let charIndex = tv.characterIndexForInsertion(at: pointInTextView)
        let string = tv.string
        guard !string.isEmpty else { return 1 }

        // `characterIndexForInsertion` can return one past the end (the
        // insertion point after the final character), so clamping is required
        // before the prefix walk.
        let clampedIndex = min(charIndex, string.count)
        return string.prefix(clampedIndex).reduce(1) { count, char in
            char == "\n" ? count + 1 : count
        }
    }
}
