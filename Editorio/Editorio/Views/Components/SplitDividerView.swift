//
//  SplitDividerView.swift
//  Editorio
//
//  Extracted from ContentContainerViewController.swift on 2026-08-23
//  (CONTRIBUTING.md, "File size limits" — the container is a grandfathered monolith and may
//  not grow; this self-contained view is one of its clean seams).
//

import Cocoa

// MARK: - SplitDividerView (Bug 3 — 2026-05-23)

/// Thin draggable divider between the source and preview panes when
/// `ContentContainerViewController.isSplitView == true`. The view
/// captures mouse-down + drag events and forwards horizontal deltas
/// to its owner via the `onDrag` closure. The cursor switches to
/// `resizeLeftRight` while the mouse is inside the bounds.
final class SplitDividerView: NSView {

    /// Preferred (and minimum) width in points. The drag area is the
    /// full visible width — narrow enough to not waste editing space
    /// but wide enough to be easy to grab on a Retina display.
    static let preferredWidth: CGFloat = 6

    /// Drag callback. Receives the horizontal pixel delta from the
    /// previous drag event (positive = mouse moved right). The owner
    /// translates this into a split-fraction change via
    /// `ContentContainerViewController.adjustSplitFractionByDelta(_:)`.
    var onDrag: ((CGFloat) -> Void)?

    /// Called once when the drag gesture ends (mouse up). Separate from
    /// `onDrag` so the owner can persist the settled divider position
    /// exactly once instead of writing settings.json on every one of the
    /// dozens of deltas a single drag produces.
    var onDragEnd: (() -> Void)?

    /// Cached previous `locationInWindow.x` for delta calculation
    /// during a drag session. Reset in `mouseDown(with:)`.
    private var lastDragX: CGFloat = 0

    /// True between `mouseDown` and `mouseUp` while at least one drag
    /// event was delivered. Guards `onDragEnd` so a plain click on the
    /// divider (no movement) does not trigger a settings write.
    private var didDrag = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        wantsLayer = true
        layer?.backgroundColor = NSColor.separatorColor.cgColor
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .resizeLeftRight)
    }

    override func mouseDown(with event: NSEvent) {
        lastDragX = event.locationInWindow.x
        didDrag = false
    }

    override func mouseDragged(with event: NSEvent) {
        let currentX = event.locationInWindow.x
        let delta = currentX - lastDragX
        lastDragX = currentX
        didDrag = true
        onDrag?(delta)
    }

    override func mouseUp(with event: NSEvent) {
        guard didDrag else { return }
        didDrag = false
        onDragEnd?()
    }
}
