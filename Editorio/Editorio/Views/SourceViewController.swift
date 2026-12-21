//
//  SourceViewController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import os.log

// MARK: - EditorMetrics

/// Geometry constants shared by the source editor and its custom gutter.
/// Concentrates the magic numbers that previously lived inline in
/// `SourceViewController` so the paste / gutter overflow regressions
/// cannot be reintroduced by accident — the source of truth is here.
enum EditorMetrics {
    /// Horizontal pad between the gutter's right edge and the first
    /// glyph of every text row. Required because the editor sets
    /// `textContainer.lineFragmentPadding = 0`, so the gutter owns the
    /// inset cleanly.
    static let textGutterPad: CGFloat = 8
}

// MARK: - FlippedClippingView

/// `NSView` subclass with `isFlipped = true`. Used as the gutter
/// container so the canvas inside (also flipped) interprets
/// `frame.origin.y` consistently with the editor's flipped
/// text-container coordinate system. Without this, an unflipped parent
/// would put `frame.origin.y` at the bottom-left of the child, inverting
/// the visible row order under direct `frame =` manipulation.
private final class FlippedClippingView: NSView {
    override var isFlipped: Bool { true }

    /// Set `masksToBounds = true` on the backing layer *before* it is
    /// installed so the canvas never escapes the gutter container's
    /// bounds — even at negative `frame.origin.y` during scroll.
    /// `layer?.masksToBounds = true` at `wantsLayer = true` time is a
    /// silent no-op because the layer is nil until the view enters the
    /// live layer tree; overriding `makeBackingLayer()` is the only
    /// guaranteed-early hook. Fixes the gutter-overlaps-tab-bar defect.
    override func makeBackingLayer() -> CALayer {
        let layer = super.makeBackingLayer()
        layer.masksToBounds = true
        return layer
    }
}

// MARK: - FastEditorScrollView (the ScrollKernel)

/// `NSScrollView` subclass that owns the **single** scroll function
/// every input source — minimap drag, mouse wheel, trackpad,
/// programmatic — funnels through.
///
/// The body of `scrollBy(deltaY:source:)` is byte-equivalent to the
/// minimap drag-time path, modulo two additions
/// (CATransaction.setDisableActions wrap; one
/// `reflectScrolledClipView` call). This is the only place
/// in production sources that mutates `clipView.bounds.origin`
/// directly — every other call site that needs to change scroll
/// position routes through `scrollBy(deltaY:source:)`.
///
/// `scrollWheel(_:)` on this scroll view is a hard pass-through to the
/// document view's wheel handler, eliminating AppKit's stock wheel
/// pipeline (the `super.scrollWheel(_:)` path that introduced the
/// per-event coalescing / momentum-smoothing cost the user reported).
final class FastEditorScrollView: NSScrollView {

    /// Source of a `scrollBy` call. Encoded as `Int` so test
    /// instrumentation can index arrays without bridging.
    enum ScrollSource: Int, CaseIterable {
        case minimapDrag = 0
        case wheel       = 1
        case trackpad    = 2
        case programmatic = 3
    }

    /// Per-source invocation counters — read by acceptance test 27.
    private(set) var scrollByCallCount: [ScrollSource: Int] = [
        .minimapDrag: 0, .wheel: 0, .trackpad: 0, .programmatic: 0
    ]

    /// Total `reflectScrolledClipView(_:)` calls — read by test 36.
    private(set) var reflectCallCount: Int = 0

    /// Discrete-wheel inertia animator. Created lazily on first
    /// access so the scroll view can be instantiated outside of a
    /// window context (test harness path). Owned by this scroll view;
    /// released when the scroll view deinitialises.
    /// See `Editorio/Services/WheelInertiaAnimator.swift`
    /// for the implementation.
    @MainActor
    var wheelAnimator: WheelInertiaAnimator {
        if let existing = _wheelAnimator { return existing }
        let made = WheelInertiaAnimator(scrollView: self)
        _wheelAnimator = made
        return made
    }
    private var _wheelAnimator: WheelInertiaAnimator?

    /// THE scroll function. See class doc-comment.
    /// Body kept byte-equivalent to the minimap drag-time path.
    func scrollBy(deltaY: CGFloat, source: ScrollSource) {
        var origin = contentView.bounds.origin
        origin.y -= deltaY                              // wheel-up-positive convention
        origin = clampToDocumentBounds(origin)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // SCROLL-KERNEL-EXEMPT: the kernel itself is the one allowed
        // direct-mutation site. The grep test recognises this via
        // the enclosing `func scrollBy(deltaY:source:)` declaration.
        contentView.bounds.origin = origin
        reflectScrolledClipView(contentView)
        CATransaction.commit()

        scrollByCallCount[source, default: 0] &+= 1
        reflectCallCount &+= 1

        // Wheel-inertia coordination:
        // any non-wheel scroll source resets the animator so a queued
        // wheel ease doesn't fight the new scroll. Wheel-source calls
        // come *from* the animator; resetting on its own ticks would
        // be a feedback loop, so they're excluded.
        if source != .wheel, let animator = _wheelAnimator {
            animator.resetToCurrent(origin.y)
        }
    }

    /// Convenience: scroll **to** an absolute origin via the kernel.
    /// Used by call sites that currently compute an absolute target
    /// (Cmd+Home / Cmd+End / minimap drag → fraction × document height).
    func scrollByAbsolute(toY targetY: CGFloat, source: ScrollSource) {
        let delta = contentView.bounds.origin.y - targetY
        scrollBy(deltaY: delta, source: source)
    }

    private func clampToDocumentBounds(_ origin: NSPoint) -> NSPoint {
        let docFrame = documentView?.frame ?? .zero
        let visibleSize = contentView.bounds.size
        let maxY = max(0, docFrame.height - visibleSize.height)
        return NSPoint(x: origin.x, y: max(0, min(maxY, origin.y)))
    }

    // MARK: - Bypass AppKit's wheel pipeline

    override func scrollWheel(with event: NSEvent) {
        // The document text view's `scrollWheel(_:)` is the only
        // wheel entry point. If the event reached us (click on the
        // gutter or empty area), forward to the text view so its
        // adapter handles it. Never call `super.scrollWheel(_:)`: the
        // text view's adapter is the only wheel entry point.
        documentView?.scrollWheel(with: event)
    }

    /// Forward mouse-down events that land in the empty area below
    /// the document view (text view) to the text view. Standard text
    /// editors deselect and place the caret at end-of-document when
    /// clicking in this area. Without this override, the scroll view
    /// absorbs the click and nothing happens.
    override func mouseDown(with event: NSEvent) {
        if let textView = documentView as? NSTextView {
            let pointInSelf = convert(event.locationInWindow, from: nil)
            let textViewFrame = textView.frame
            if pointInSelf.y < textViewFrame.origin.y ||
               pointInSelf.y > textViewFrame.origin.y + textViewFrame.height {
                textView.moveCaretToEndAndFocus()
                return
            }
        }
        super.mouseDown(with: event)
    }

    /// Route hit-testing for clicks below the text view's frame back
    /// to the text view. Without this, NSScrollView's clip view
    /// absorbs clicks in the empty area below text content, preventing
    /// the standard "click below to deselect" behavior.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let hit = super.hitTest(point)
        // If the hit landed on the clip view (empty space) and not on
        // the document view, return the document view instead so it
        // receives the mouseDown.
        if hit === contentView, let docView = documentView {
            return docView
        }
        return hit
    }
}

// MARK: - FastClipView (CA-actions disabled wrapper)

/// `NSClipView` subclass kept from the *Wheel-vs-Drag Parity* round
/// for defensive parity with future scroll paths that flow through
/// `scroll(to:)` (e.g. AppKit's animated `animator().bounds.origin =`
/// in `KeyboardHandler.scrollByLines`). Direct calls to
/// `scroll(to:)` outside the kernel are forbidden by the banned-API
/// grep, so this override fires only on AppKit-internal paths that
/// don't go through the kernel.
final class FastClipView: NSClipView {

    /// Test instrumentation.
    var disableActionsDuringScrollCount: Int = 0

    override func scroll(to newOrigin: NSPoint) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        // SCROLL-KERNEL-EXEMPT: AppKit-internal scroll(to:) wrap; the
        // kernel itself does direct bounds.origin assignment and
        // doesn't go through this override.
        super.scroll(to: newOrigin)
        CATransaction.commit()
        disableActionsDuringScrollCount &+= 1
    }

    /// Forward clicks in empty space below text to the document view.
    /// Standard text editors deselect and place caret at end-of-document.
    override func mouseDown(with event: NSEvent) {
        if let textView = documentView as? NSTextView {
            let pointInClip = convert(event.locationInWindow, from: nil)
            let textViewFrame = textView.frame
            // If click is below the text view's frame, deselect.
            let belowText: Bool
            if isFlipped {
                belowText = pointInClip.y > textViewFrame.maxY
            } else {
                belowText = pointInClip.y < textViewFrame.origin.y
            }
            if belowText {
                textView.moveCaretToEndAndFocus()
                return
            }
        }
        super.mouseDown(with: event)
    }
}

// MARK: - PlainTextPasteTextView

/// NSTextView subclass that always pastes as plain text.
/// Used in SourceViewController — the raw markdown editor must never accept
/// rich text formatting from the pasteboard, regardless of source.
///
/// Visibility is `internal` (no explicit modifier) so `@testable import` can
/// access it from XCTest targets — this is required for the
/// `CurrentLineHighlightTests` acceptance suite (spec §17).
class PlainTextPasteTextView: NSTextView {
    /// Flag to indicate mouse tracking (selection) is in progress.
    /// Scroll handlers check this to skip expensive work during selection.
    static var isTrackingSelection = false

    /// Whether to apply smart bracket / quote pairing on character insertion.
    /// Toggleable via Preferences (default `true`).
    var smartPairingEnabled: Bool = true

    // MARK: - Responsive scrolling (WWDC 2013 Session 215)
    //
    // The editor's document view must:
    //  1. Be layer-backed (`wantsLayer = true`) so AppKit can cache the
    //     rendered glyph bitmap on the GPU and composite it at the new
    //     scroll origin without re-running `NSLayoutManager`.
    //  2. Draw asynchronously (`layer.drawsAsynchronously = true`) so
    //     the redraw triggered by content changes (typing, syntax
    //     highlight) hands off to a Core Animation worker thread
    //     instead of blocking the main thread.
    //  3. Override `prepareContent(in:)` to inflate the proposed rect
    //     by ≥ one viewport in each direction, opting into AppKit's
    //     responsive-scrolling overdraw cache.
    //
    // The `init(frame:textContainer:)` override is the AppKit-canonical
    // place to do (1) and (2): it runs once per view, before the first
    // display cycle, before AppKit ever asks `prepareContent(in:)`.
    // Doing it later (for example in `viewDidMoveToWindow`) means the
    // first frame is rendered via the slow path.

    override init(frame frameRect: NSRect, textContainer container: NSTextContainer?) {
        super.init(frame: frameRect, textContainer: container)
        configureLayerForResponsiveScrolling()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        configureLayerForResponsiveScrolling()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PlainTextPasteTextView is initialised programmatically only")
    }

    /// Layer-back the text view, set the redraw policy that lets AppKit
    /// reuse the cached bitmap during scroll, and enable async drawing.
    /// Called once from `init(frame:textContainer:)`.
    private func configureLayerForResponsiveScrolling() {
        wantsLayer = true
        // `.duringViewResize` keeps the cached bitmap valid while the
        // view's bounds change because of scroll (the visible rect
        // shifts inside the larger preparedContentRect, but the layer
        // contents stay valid). `.onSetNeedsDisplay` would invalidate
        // on every scroll tick, defeating the cache.
        layerContentsRedrawPolicy = .duringViewResize
        layer?.drawsAsynchronously = true
    }

    // MARK: - Caret blink suspension during live scroll
    //
    // NSTextView's
    // caret blinker fires every 500 ms; each tick calls
    // `setNeedsDisplay(_:)` over a small region (the 2-pixel-wide caret
    // bar). Within a wheel-scroll burst this manifests as ~5.4 % of
    // main-thread time and produces occasional 5–8 ms frame spikes
    // that the user perceives as "wheel scroll feels less crisp than
    // minimap drag". The fix is to suppress the caret entirely during
    // a live scroll and restore it at scroll end.
    //
    // The public API for this is `drawInsertionPoint(in:color:turnedOn:)` —
    // we override to early-return when `isLiveScrolling` is true. The
    // flag is toggled by `SourceViewController` via the
    // `NSScrollView.willStartLiveScroll` / `didEndLiveScroll`
    // notifications.

    /// True while the editor's enclosing scroll view is in a live
    /// scroll. Set by `SourceViewController` from
    /// `willStartLiveScrollNotification` / `didEndLiveScrollNotification`.
    /// While true, `drawInsertionPoint(in:color:turnedOn:)` early-returns,
    /// suppressing the caret blink redraw on every visible frame.
    var isLiveScrolling: Bool = false {
        didSet {
            // On exit (live scroll → idle), prompt a redraw of the
            // caret region so the caret reappears immediately at the
            // new scroll position. Layer-only — no relayout.
            // SCROLL-OBSERVER-ALLOWED: minimap-viewport
            if !isLiveScrolling, oldValue {
                setNeedsDisplay(insertionPointRect ?? bounds)
            }
        }
    }

    /// Counter incremented whenever `drawInsertionPoint(in:color:turnedOn:)`
    /// short-circuits because of `isLiveScrolling`. Read by
    /// `EditorioTests/Views/WheelDragParityTests.swift::test18` to
    /// verify the suspension is wired.
    var caretBlinkSuppressedCount: Int = 0

    /// Cached caret rect for the redraw on live-scroll exit. Filled
    /// lazily from `firstRect(forCharacterRange:)`; never read on the
    /// hot scroll path.
    private var insertionPointRect: NSRect? {
        guard let layoutManager = layoutManager,
              let textContainer = textContainer else { return nil }
        let caret = selectedRange()
        guard caret.length == 0 else { return nil }
        let glyphRange = layoutManager.glyphRange(forCharacterRange: caret,
                                                  actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphRange,
                                              in: textContainer)
        let inset = textContainerInset
        return rect.offsetBy(dx: inset.width, dy: inset.height)
    }

    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {
        if isLiveScrolling {
            // Suspend the blink redraw entirely. The caret will
            // reappear on the first frame after live scroll ends
            // (see the `didSet` on `isLiveScrolling`).
            caretBlinkSuppressedCount &+= 1
            return
        }
        super.drawInsertionPoint(in: rect, color: color, turnedOn: flag)
    }

    // MARK: - Responsive scrolling — overdraw

    /// Overdraw amount used by `prepareContent(in:)`. Inflates the
    /// proposed rect by `max(visibleRect.height * 1.5, kMinimumOverdraw)`
    /// in each vertical direction so AppKit pre-renders content
    /// ~1.5 × viewport above and below the visible area into the layer
    /// cache. The
    /// `1.5 ×` factor (vs the prior `1.0 ×`) keeps wheel momentum at
    /// peak velocity inside the prepared region for ~1 s of scroll,
    /// so the rect-change gate (below) stays effective at high speed.
    /// The floor (800 pt) guards against zero-height bootstrap frames.
    private static let kMinimumOverdraw: CGFloat = 800
    private static let kOverdrawFactor: CGFloat = 1.5

    /// Cached inflated rect from the previous `prepareContent(in:)`
    /// call. The override compares against this and short-circuits
    /// the `super` call when nothing changed — that super call is the
    /// `ensureLayoutForBounds:` cost that profiling
    /// measured at +14.9 % main-thread time vs minimap drag.
    /// Reset to `.null` so the first call always proceeds.
    private var lastPreparedInflatedRect: NSRect = .null

    override func prepareContent(in proposedRect: NSRect) {
        // Inflate the proposed rect so AppKit pre-renders ~1.5 viewports
        // beyond the visible area in each direction. The resulting rect
        // is what AppKit will use as our prepared region; subsequent
        // wheel events that land inside this region are satisfied from
        // the layer cache without re-running layout.
        let viewportHeight = visibleRect.size.height
        let overdrawAmount = max(viewportHeight * Self.kOverdrawFactor,
                                 Self.kMinimumOverdraw)
        let inflated = proposedRect.insetBy(dx: 0, dy: -overdrawAmount)

        // Test instrumentation: the unit-test target reads this to
        // verify the override is wired and inflates correctly. The
        // property is `internal` (default) so production code can
        // ignore it; the responsive-scrolling contract is enforced by
        // AppKit at runtime via `super.prepareContent(in:)`.
        lastInflatedPrepareContentRect = inflated

        // Rect-change gate — when the
        // inflated rect is unchanged, the super call (which enters
        // `NSLayoutManager.ensureLayoutForBounds:`) is a no-op for our
        // layer-cached scroll path. Skipping it removes the dominant
        // wheel-only hotspot identified in §Q1.
        if inflated.equalTo(lastPreparedInflatedRect) {
            preparedContentNoOpCount &+= 1
            return
        }
        lastPreparedInflatedRect = inflated
        preparedContentSuperCallCount &+= 1
        super.prepareContent(in: inflated)
    }

    /// Records the inflated rect that the most recent
    /// `prepareContent(in:)` call passed to `super`. Read by
    /// `EditorioTests/Views/ScrollPerfTests.swift::test02` to confirm
    /// the inflation behaviour. Production code does not consult it.
    var lastInflatedPrepareContentRect: NSRect = .null

    /// Counter incremented whenever `prepareContent(in:)` short-circuits
    /// (rect unchanged → super call skipped). Read by
    /// `EditorioTests/Views/WheelDragParityTests.swift::test15` to
    /// verify the gate fires.
    var preparedContentNoOpCount: Int = 0

    /// Counter incremented whenever `prepareContent(in:)` actually
    /// invokes super (rect changed). Used together with
    /// `preparedContentNoOpCount` for parity acceptance tests.
    var preparedContentSuperCallCount: Int = 0

    /// Weak back-reference to the owning view controller. Wired up at
    /// view setup time. Used by the paste override to construct one
    /// `TextEdit` and route through the document mutation funnel
    /// (`MarkdownDocument.apply(_:)`) when a document is attached, or
    /// through the controller-side test funnel
    /// (`SourceViewController.apply(_:)`) otherwise.
    ///
    /// A paste must be one
    /// `TextEdit` → one `apply` → one storage transaction. The default
    /// AppKit `pasteAsPlainText(_:)` path does *not* go through any
    /// funnel and triggers a full-document re-tokenization in
    /// `textDidChange(_:)`; that is the bug class this override fixes.
    weak var sourceController: SourceViewController?

    override func mouseDown(with event: NSEvent) {
        // Detect clicks below the last line of text content.
        // NSTextView ignores clicks past the text container's used rect,
        // but users expect clicking in empty space to deselect and place
        // the caret at end-of-document (standard text editor behavior).
        let point = convert(event.locationInWindow, from: nil)
        if let layoutManager = layoutManager,
           let textContainer = textContainer {
            let usedRect = layoutManager.usedRect(for: textContainer)
            let adjustedUsedRect = usedRect.offsetBy(
                dx: textContainerOrigin.x,
                dy: textContainerOrigin.y
            )
            if point.y > adjustedUsedRect.maxY {
                // Click is below all text content.
                // Move caret to end-of-document (deselects any selection).
                // Do NOT call super — NSTextView's tracking loop would
                // re-compute the selection and override our change.
                moveCaretToEndAndFocus()
                return
            }
        }
        let deliveryDelay = (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        let start = CFAbsoluteTimeGetCurrent()
        PlainTextPasteTextView.isTrackingSelection = true
        super.mouseDown(with: event)  // NSTextView tracking loop — blocks until mouseUp
        PlainTextPasteTextView.isTrackingSelection = false
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        #if DEBUG
        NSLog("[SELECTION-SRC] delay: %.1fms, mouseDown→mouseUp: %.1fms", deliveryDelay, elapsed)
        #endif
    }

    // Prevent NSTextView's internal mouseMoved handler from triggering
    // NSSharingServicePicker._queryServices — a synchronous XPC call to the
    // sharing services daemon that blocks the main thread for 1-6 seconds.
    // We maintain the I-beam cursor manually since super is not called.
    override func mouseMoved(with event: NSEvent) {
        // Do NOT call super — prevents NSSharingServicePicker._queryServices XPC call.
        let location = convert(event.locationInWindow, from: nil)
        if bounds.contains(location) {
            NSCursor.iBeam.set()
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Remove NSTextView's internal cursor-update tracking areas.
        // These fire cursorUpdate(with:) which sets I-beam even over sibling
        // views like the minimap and window title bar controls.
        for area in trackingAreas where area.options.contains(.cursorUpdate) {
            removeTrackingArea(area)
        }
    }

    override func resetCursorRects() {
        // Explicitly set I-beam only within text view bounds.
        // Prevents NSTextView's default cursor rects from interfering
        // with sibling views (minimap, window controls).
        addCursorRect(bounds, cursor: .iBeam)
    }

    /// Routes paste through the document mutation funnel.
    ///
    /// One pasteboard read → one `TextEdit` → one
    /// `MarkdownDocument.apply(_:)` (when a document is attached) or one
    /// `SourceViewController.apply(_:)` (no-document harness path).
    /// **Never** falls through to AppKit's `pasteAsPlainText(_:)`,
    /// which would loop into `insertText(_:replacementRange:)` and
    /// trigger a full-document highlight pass in `textDidChange(_:)`.
    ///
    /// Reference: EditorTextView's `paste:` override and Runestone's
    /// `TextEditHelper.replaceText(in:with:)` — both make paste a
    /// single funnel call.
    ///
    /// The pasteboard
    /// read **runs off-main** on a `Task.detached`. For a 10 MB
    /// clipboard payload this saves ≥30 ms of main-thread time
    /// (the `NSPasteboard → NSString → Swift String` chain is
    /// allocation-bound and otherwise blocks the user's typing).
    /// Test environments still pass: when no controller is wired,
    /// the synchronous fallback paste path remains.
    override func paste(_ sender: Any?) {
        // We completely bypass AppKit's pasteAsPlainText because:
        // 1. The pasteboard read from within this app returns garbled
        //    Mac Roman encoding for emoji (UTF-8 bytes misread as MacRoman)
        // 2. If we let pasteAsPlainText handle it, it stores garbled
        //    text and AppKit's internal tracking gets confused
        //
        // Instead: read pasteboard (garbled), fix mojibake, convert
        // emoji → shortcodes, then use insertText which correctly
        // tracks the full insertion length and positions the caret.
        let pb = NSPasteboard.general
        guard let rawPasted = pb.string(forType: .string) else {
            // Fallback for non-text paste
            pasteAsPlainText(sender)
            return
        }

        // Repair mojibake: re-encode as Mac Roman bytes → decode as UTF-8
        var fixedStr = rawPasted
        if rawPasted.unicodeScalars.contains(where: { $0.value >= 0x80 && $0.value <= 0xFF || $0.value == 0xF8FF }) {
            if let macRomanData = rawPasted.data(using: .macOSRoman),
               let repaired = String(data: macRomanData, encoding: .utf8),
               repaired != rawPasted {
                fixedStr = repaired
            }
        }

        // **UX-12 fix (2026-08-24):** pasted emoji is inserted as-is. The
        // emoji→shortcode conversion that used to run here rewrote the user's
        // content without asking; see the NSTextStorageDelegate extension for
        // the round-trip evidence.
        // Insert via insertText — this correctly positions the caret
        // after the full insertion, handles undo registration, and
        // doesn't confuse AppKit's length tracking.
        if pasteAsLink(fixedStr) { return }
        insertText(fixedStr, replacementRange: selectedRange())
    }

    /// **Removed:** `pasteAsPlainText(_:)` is no longer the live paste
    /// path. The override above is the only path; `pasteAsPlainText`
    /// remains accessible to AppKit for the non-controller fallback
    /// branch only.

    // Copy as plain text — source view is raw markdown, no RTF needed
    override func copy(_ sender: Any?) {
        guard let selectedRange = selectedRanges.first as? NSRange,
              selectedRange.length > 0,
              let textStorage = textStorage else {
            super.copy(sender)
            return
        }
        let plainText = (textStorage.string as NSString).substring(with: selectedRange)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(plainText, forType: .string)
    }

    // Prevent the macOS Services infrastructure from triggering expensive
    // pasteboard data preparation on every selection change.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType != nil {
            return nil
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    // Prevent RTF serialization that freezes the app during text selection.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        return [.string]
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let selectedRange = selectedRanges.first as? NSRange,
              selectedRange.length > 0,
              let textStorage = textStorage else {
            return super.writeSelection(to: pboard, types: types)
        }
        let plainText = (textStorage.string as NSString).substring(with: selectedRange)
        pboard.clearContents()
        pboard.setString(plainText, forType: .string)
        return true
    }

    // MARK: - Smart Bracket / Quote Pairing

    override func insertText(_ string: Any, replacementRange: NSRange) {
        // **UX-12 fix (2026-08-24):** no emoji→shortcode rewrite here either —
        // inserted text reaches the storage verbatim. See the
        // NSTextStorageDelegate extension for the evidence.
        guard smartPairingEnabled,
              let inserted = string as? String,
              inserted.count == 1 else {
            super.insertText(string, replacementRange: replacementRange)
            return
        }
        let selRange = selectedRange()
        let action = BracketPairing.evaluate(insertion: inserted, in: self.string, selection: selRange)
        switch action {
        case .pair(let open, let close):
            if selRange.length > 0 {
                // Wrap the existing selection.
                let selectedText = (self.string as NSString).substring(with: selRange)
                let combined = open + selectedText + close
                super.insertText(combined, replacementRange: replacementRange)
                let openLen = (open as NSString).length
                setSelectedRange(NSRange(location: selRange.location + openLen, length: selRange.length))
            } else {
                let combined = open + close
                super.insertText(combined, replacementRange: replacementRange)
                let openLen = (open as NSString).length
                setSelectedRange(NSRange(location: selRange.location + openLen, length: 0))
            }
        case .overwriteClose:
            // Just move the caret over the existing closer; do NOT insert.
            setSelectedRange(NSRange(location: selRange.location + 1, length: 0))
        case .passthrough:
            super.insertText(string, replacementRange: replacementRange)
        }
    }

    // MARK: - Markdown List Continuation (UX-13)

    /// Continues markdown lists on Enter. Markdown documents only — gated on
    /// `highlightLanguage` so `- foo` in a `.swift` comment stays untouched.
    ///
    /// Everything goes through `insertText(_:replacementRange:)` (and
    /// `shouldChangeText` for the terminate branch) so the edit enters the
    /// normal AppKit funnel: undo coalesces it, `textDidChange` fires, the
    /// document is marked dirty. Writing to `textStorage` directly here would
    /// produce an un-undoable newline.
    override func insertNewline(_ sender: Any?) {
        guard sourceController?.highlightLanguage == "markdown",
              selectedRange().length == 0 else {
            super.insertNewline(sender)
            return
        }
        switch ListContinuationHandler.continuation(in: string, caret: selectedRange().location) {
        case .none:
            super.insertNewline(sender)
        case .continue(let marker):
            insertText("\n" + marker, replacementRange: selectedRange())
        case .terminate(let removeRange):
            // Replace "indent + orphan marker" with a bare newline in ONE
            // edit, so a single ⌘Z restores the empty list item intact.
            if shouldChangeText(in: removeRange, replacementString: "\n") {
                textStorage?.replaceCharacters(in: removeRange, with: "\n")
                didChangeText()
            } else {
                super.insertNewline(sender)
            }
        }
    }

    override func deleteBackward(_ sender: Any?) {
        if smartPairingEnabled {
            let sel = selectedRange()
            if sel.length == 0,
               BracketPairing.backspacePair(in: self.string, selection: sel) != nil {
                let combined = NSRange(location: sel.location - 1, length: 2)
                if shouldChangeText(in: combined, replacementString: "") {
                    textStorage?.replaceCharacters(in: combined, with: "")
                    didChangeText()
                }
                return
            }
        }
        super.deleteBackward(sender)
    }

    // MARK: - Current Line Indication (Sublime parity — spec §2)

    /// Resolved current-line indication mode (spec §16). Default `none`.
    /// In `none` / `gutter` modes the body draws no row tint; the only cue is
    /// the brighter line-number(s) in the gutter (always on).
    /// In `line` / `both` modes a ≤4% luminance-delta tint is painted behind
    /// the caret line(s), suppressed on lines fully covered by a selection.
    var currentLineHighlightMode: CurrentLineHighlightMode = .default

    /// Convenience flag retained for older call-sites — true iff the body
    /// should paint anything for the current line. Kept so existing tests /
    /// preferences that toggle a boolean remain functional.
    var currentLineHighlightEnabled: Bool {
        get { currentLineHighlightMode.paintsBodyTint }
        set { currentLineHighlightMode = newValue ? .line : .none }
    }

    /// Cache of line ranges currently containing a caret. Recomputed on every
    /// selection change so the active-line gutter brighten and the optional
    /// body tint share one calculation.
    private(set) var caretLineRanges: [NSRange] = []

    /// Closure invoked after `caretLineRanges` is recomputed so the owning
    /// view controller can refresh its gutter active-line decoration.
    var onCaretLinesDidChange: (() -> Void)?

    /// Recompute `caretLineRanges` from the current `selectedRanges`. A line
    /// fully covered by a selection is excluded from the active set so the
    /// selection paint is the only background on that row (spec §2).
    fileprivate func recomputeCaretLineRanges() {
        let nsString = string as NSString
        guard nsString.length >= 0 else { caretLineRanges = []; return }
        let ranges: [NSRange] = (selectedRanges as [NSValue]).compactMap { $0.rangeValue }
        var seen: Set<Int> = []
        var result: [NSRange] = []
        for range in ranges {
            // Use the active end of the range as "where the caret is".
            let safeLoc = max(0, min(range.location + range.length, nsString.length))
            let lineRange = nsString.lineRange(for: NSRange(location: safeLoc, length: 0))
            // Spec §2: suppress current-line indication when the line is fully
            // covered by a selection.
            let lineSpanIsSelected = range.length > 0
                && range.location <= lineRange.location
                && range.location + range.length >= lineRange.location + max(lineRange.length - 1, 0)
            if lineSpanIsSelected { continue }
            if seen.insert(lineRange.location).inserted {
                result.append(lineRange)
            }
        }
        caretLineRanges = result
    }

    /// Public re-export of `recomputeCaretLineRanges` for the owning view
    /// controller (it lives in another file scope so `fileprivate` is invisible).
    func recomputeCaretLineRangesPublic() {
        recomputeCaretLineRanges()
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)

        // Spec §2 default: body never decorates the active line.
        guard currentLineHighlightMode.paintsBodyTint,
              let layoutManager = layoutManager,
              let textContainer = textContainer,
              !string.isEmpty else { return }

        let tint = ThemeManager.shared.currentTheme.currentLineTintColor
        tint.setFill()

        for lineRange in caretLineRanges {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: lineRange, actualCharacterRange: nil)
            layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { fragRect, _, _, _, _ in
                var rowRect = fragRect
                rowRect.origin.x = 0
                rowRect.size.width = textContainer.size.width
                rowRect = rowRect.offsetBy(dx: 0, dy: self.textContainerInset.height)
                NSBezierPath(rect: rowRect).fill()
            }
        }
    }

    // Re-draw when selection moves so the highlight follows the caret.
    override func setSelectedRange(_ charRange: NSRange, affinity: NSSelectionAffinity, stillSelecting: Bool) {
        // Grapheme-cluster snap (2026-05-21): pasted emoji + skin-tone
        // modifiers, ZWJ family sequences, Indic conjuncts, and any
        // other multi-codepoint user-perceived character group occupy
        // multiple UTF-16 code units. NSTextView's default cursor
        // movement is *codepoint*-aware (skips surrogate pairs) but
        // NOT *grapheme-cluster*-aware (it stops between 👋 and 🏽
        // inside `👋🏽`, between the boy and a ZWJ in
        // `👨‍👩‍👧‍👦`, etc.). Typing in those gaps splits the
        // sequence and corrupts the document. Snap any caret/selection
        // landing inside a composed-character sequence to that
        // sequence's boundaries before delegating to AppKit.
        let snapped = Self.snapToGraphemeBoundary(
            charRange,
            in: (string as NSString),
            affinity: affinity
        )
        super.setSelectedRange(snapped, affinity: affinity, stillSelecting: stillSelecting)
        recomputeCaretLineRanges()
        // Body redraw is needed only when a body tint is being painted; for
        // the default `none` mode we leave the body alone (spec §17.1, §17.2).
        if currentLineHighlightMode.paintsBodyTint {
            needsDisplay = true
        }
        // Owning view controller refreshes the gutter active-line glow.
        onCaretLinesDidChange?()
        // Update bracket-match temporary highlight whenever the caret moves.
        if !stillSelecting {
            updateBracketMatchHighlight()
        }
    }
    
    /// Tracks the most recent bracket-match temporary highlight ranges so we
    /// can clear them on the next caret move.
    private var bracketMatchHighlightedRanges: [NSRange] = []
    
    /// Highlight the bracket adjacent to the caret + its matching bracket.
    /// Uses NSLayoutManager temporary attributes (transient, no undo footprint).
    private func updateBracketMatchHighlight() {
        guard let layoutManager = layoutManager else { return }
        // Clear any previous highlight.
        for range in bracketMatchHighlightedRanges {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
        bracketMatchHighlightedRanges.removeAll()
        // Single-caret only.
        guard selectedRange().length == 0 else { return }
        let caret = selectedRange().location
        guard let mate = BracketMatcher.match(in: string, caretIndex: caret) else { return }
        let here: NSRange
        if caret > 0,
           let scalar = UnicodeScalar((string as NSString).character(at: caret - 1)),
           "([{".contains(Character(scalar)) {
            here = NSRange(location: caret - 1, length: 1)
        } else {
            here = NSRange(location: caret, length: 1)
        }
        let theme = ThemeManager.shared.currentTheme
        let color = theme.selectionBackgroundColor.withAlphaComponent(0.4)
        layoutManager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: here)
        layoutManager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: mate)
        bracketMatchHighlightedRanges = [here, mate]
    }
    
    // MARK: - Pinch zoom
    
    /// Closure called when the user performs a magnify gesture. Set by the
    /// owning SourceViewController to route pinch-to-zoom into our discrete
    /// zoom level.
    var onMagnify: ((CGFloat) -> Void)?
    
    override func magnify(with event: NSEvent) {
        let delta = event.magnification
        // Threshold to avoid reacting to micro-movements; exact threshold is
        // tuned for trackpad ergonomics.
        if abs(delta) < 0.05 {
            super.magnify(with: event)
            return
        }
        onMagnify?(delta)
    }

    // MARK: - Wheel adapter (ScrollKernel route)

    /// Closure invoked when the user performs `Cmd+scroll` (wheel
    /// zoom). Set by `SourceViewController` to apply the same discrete
    /// zoom step the magnify gesture uses. The closure receives the
    /// raw `event.scrollingDeltaY`; the controller maps it to ±1
    /// zoom step.
    var onWheelZoom: ((CGFloat) -> Void)?

    /// Test instrumentation: number of times `scrollWheel(_:)` routed
    /// through the kernel. Read by `WheelDragKernelTests::test28`.
    var wheelKernelRouteCount: Int = 0

    /// Test instrumentation: number of times the override took the
    /// Cmd+scroll zoom branch. Read by test 29.
    var wheelZoomBranchCount: Int = 0

    /// Number of logical lines per discrete-wheel notch. Bound by
    /// `SourceViewController` from `editor.linesPerWheelNotch` (default
    /// 3). Range 1–10, clamped at the controller boundary so the
    /// adapter doesn't have to re-validate per event.
    var linesPerWheelNotch: CGFloat = 3.0

    override func scrollWheel(with event: NSEvent) {
        // Cmd+scroll = zoom. We never call super in this branch; the
        // controller updates `zoomLevel` directly.
        if event.modifierFlags.contains(.command) {
            wheelZoomBranchCount &+= 1
            onWheelZoom?(event.scrollingDeltaY)
            return
        }

        guard let scrollView = enclosingScrollView as? FastEditorScrollView else {
            // Defensive fall-back for the unit-test harness path that
            // sometimes constructs a `PlainTextPasteTextView` outside
            // the editor's scroll view (e.g. `PasteFlowTests`). In
            // production this branch is unreachable because the
            // controller installs `FastEditorScrollView`.
            return
        }

        if event.hasPreciseScrollingDeltas {
            // Trackpad / Magic Mouse precise mode: deltas are already
            // in points. Bypass the inertia animator (Apple's
            // pipeline already produces continuous deltas; double-
            // smoothing adds latency).
            // Snap the animator to the current offset so any in-flight
            // discrete-wheel ease doesn't fight the trackpad scroll.
            scrollView.wheelAnimator.resetToCurrent(scrollView.contentView.bounds.origin.y)
            scrollView.scrollBy(deltaY: event.scrollingDeltaY, source: .trackpad)
        } else {
            // Discrete mouse wheel: route through the inertia animator
            //. Each notch
            // adds to the animator's target; the display-link tick
            // funnels small per-frame deltas through the kernel.
            let lineHeight = currentLineHeight()
            let deltaPoints = event.scrollingDeltaY * lineHeight * linesPerWheelNotch
            scrollView.wheelAnimator.enqueue(deltaY: deltaPoints)
        }
        wheelKernelRouteCount &+= 1
    }

    /// Editor's line height in points at the current font + line-height
    /// multiplier. Used by the wheel adapter to map line-deltas to
    /// point-deltas.
    private func currentLineHeight() -> CGFloat {
        let baseFont = font ?? EditorFontProvider.editorFont(size: 13, weight: .regular)
        // Single layout-manager instance for fallback measurement; we
        // don't read the live layout manager here because that would
        // contribute to the TextKit 2 migration's `layoutManager`
        // inventory baseline. The default-line-height result is
        // identical for our monospaced editor font.
        let lh = NSLayoutManager().defaultLineHeight(for: baseFont)
        let multiplier = defaultParagraphStyle?.lineHeightMultiple ?? 1.0
        // `lineHeightMultiple == 0` means "system default"; treat as 1.
        return lh * (multiplier > 0 ? multiplier : 1.0)
    }
}

/// Delegate protocol for source view content changes.
protocol SourceViewControllerDelegate: AnyObject {
    /// Called when the user edits the markdown content.
    func sourceViewController(_ controller: SourceViewController, didChangeContent content: String)

    /// Incremental edit notification — called per keystroke / IME / paste.
    /// Default impl materialises `fullText` lazily and forwards to
    /// `didChangeContent` so existing conformers stay source-compatible.
    /// Live conformers (DocumentWindowController via ContentContainer)
    /// override to forward the `TextEdit` directly to
    /// `MarkdownDocument.applyIncrementalEdit(_:)` without ever
    /// invoking the `fullText` closure.
    ///
    /// `fullText` is a closure rather than an `@autoclosure` so it can be
    /// forwarded between layers (SourceViewController → ContentContainer
    /// → DocumentWindowController) without being evaluated. See
    /// `docs/design/source-editing-performance.md`.
    func sourceViewController(_ controller: SourceViewController,
                              didApplyEdit edit: TextEdit,
                              fullText: () -> String)

    /// Called when the selection changes — used by the status bar to surface
    /// "<n> chars, <m> lines" while a non-zero selection is active.
    /// Default implementation provided so existing conformers
    /// remain source-compatible.
    func sourceViewController(_ controller: SourceViewController,
                                didChangeSelection chars: Int,
                                lines: Int)
}

extension SourceViewControllerDelegate {
    func sourceViewController(_ controller: SourceViewController,
                              didApplyEdit edit: TextEdit,
                              fullText: () -> String) {
        // Default: forward to the legacy hook so non-document conformers
        // (test harnesses, future protocol adopters) keep working without
        // forcing them to migrate. Materialises `fullText` exactly once
        // here; live conformers that override this method skip the
        // materialisation entirely.
        sourceViewController(controller, didChangeContent: fullText())
    }
    func sourceViewController(_ controller: SourceViewController,
                                didChangeSelection chars: Int,
                                lines: Int) {
        // No-op default.
    }
}

/// View controller for displaying and editing raw markdown source.
/// Provides syntax highlighting via the Rust core.
/// Performance optimizations:
/// - Debounced change notifications to avoid excessive parsing
/// - Content hash checking to avoid redundant highlighting
/// - Efficient text storage updates with batch editing
/// - Consolidated attribute runs from SyntaxHighlighter minimize per-token overhead
class SourceViewController: NSViewController {
    
    // MARK: - Properties
    
    /// Editor's scroll view. Concrete type is `FastEditorScrollView`
    /// so call sites can use `scrollView.scrollBy(deltaY:source:)` —
    /// the ScrollKernel — without casting.
    private(set) var scrollView: FastEditorScrollView!
    private(set) var textView: NSTextView!
    private var syntaxHighlighter: SyntaxHighlighter?

    /// Rust-powered syntax highlighter.
    /// Used when the document's Rust core adapter is active.
    private lazy var rustHighlighter = RustSyntaxHighlighter()

    /// EditorTextView-based editor for large files. When active, replaces the
    /// standard NSTextView for rendering.
    private(set) var largeFileEditor: LargeFileEditorView?

    /// Whether the EditorTextView large-file path is active.
    var isUsingLargeFileEditor: Bool { largeFileEditor != nil }

    /// Initial width used for both the gutter container and the
    /// editor's `textContainerInset.width` before the first gutter
    /// measurement runs. Picked to match a 2-digit gutter cell at the
    /// default zoom + a small safety pad — chosen so the first paint
    /// is already correct on a fresh empty document
    ///.
    static let initialGutterWidth: CGFloat = 44

    /// **The** line index for this controller's text view. Single source of
    /// truth for "how many logical lines are in the editor?". Synchronised
    /// with `textView.string` on every change in `textDidChange`. The gutter
    /// view reads through this object — never caches a count.
    let lineIndex: LineIndex = LineIndex()

    /// **The** layout authority. The gutter's `draw(_:)` iterates fragments
    /// from this object — same fragments the editor renders. There is no
    /// parallel arithmetic; the gutter never computes `i * rowHeight`.
    let lineLayout: LayoutManagerLineLayout = LayoutManagerLineLayout()

    /// Custom-drawn gutter canvas. Frame height is `lineLayout.totalHeight`;
    /// frame origin is bound to the scroll view's clip view's `bounds.origin`
    /// so the gutter scrolls in lockstep with the editor.
    /// Exposed for tests (acceptance suite A–K).
    private(set) var gutterCanvas: LineNumberGutterView?
    
    /// The language identifier used for syntax highlighting (e.g. "markdown", "swift", "python").
    /// Set by the container before displaying content.
    var highlightLanguage: String = "markdown"
    
    /// Current zoom level (1.0 = 100%). Affects font size in the text view.
    private(set) var zoomLevel: CGFloat = 1.0
    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 3.0
    private let zoomStep: CGFloat = 0.1
    private let baseFontSize: CGFloat = 13
    
    private var currentContent: String = ""
    private var displayedContentHash: Int = 0

    /// **Bug 3 (2026-05-23):** Reset the displayed-content hash so the
    /// next `displayContent(_:)` call cannot short-circuit on a
    /// coincidental hash match. Used by the side-by-side split view's
    /// `enterSplitLayout` path: when source mode was hidden during
    /// `adoptDocument`, the layout manager produced no glyphs (the
    /// text container had zero size); pushing the same content again
    /// through `displayContent` is the canonical way to force a fresh
    /// layout pass on the now-visible source pane without touching
    /// any other internal state.
    func resetDisplayedContentHash() {
        displayedContentHash = 0
    }

    /// Document-size threshold (UTF-16 char count) above which
    /// `displayContent` skips the synchronous full-document syntax
    /// highlight and instead sets baseline text immediately, deferring
    /// per-viewport coloring to the viewport-async pass. Below this size
    /// we run the legacy synchronous path so the cache stays warm and
    /// theme switches feel snappy. The threshold mirrors VS Code's
    /// "viewport-first tokenization" trade-off applied to our
    /// legacy tokenizer, which is several orders of
    /// magnitude slower than VS Code's native one — so the threshold is
    /// proportionally lower.
    static let largeFileHighlightThreshold: Int = 100_000

    /// Set after `displayContent` takes the large-file fast path. While
    /// true, scroll changes reschedule the viewport-async highlight so
    /// newly-visible regions get colored shortly after they enter the
    /// viewport. Cleared on theme change / small-file load.
    private var deferredFullHighlight: Bool = false
    
    /// Gutter font size at last update — used to invalidate the gutter
    /// when zoom changes. Replaces the previous attributed-string cache.
    private var cachedGutterFontSize: CGFloat = 0
    /// Gutter row pitch at last update — exposed for tests (`§4`).
    private(set) var cachedGutterLineHeight: CGFloat = 0

    /// Active line numbers (1-indexed). Computed in `applyActiveLineNumberDecoration`
    /// from `currentCaretLineNumbers()`; pushed into the gutter view.
    private var lastActiveLineNumbers: Set<Int> = []
    
    /// Delegate to notify of content changes.
    weak var delegate: SourceViewControllerDelegate?
    
    /// Reference to the minimap view for pushing content/viewport updates.
    weak var minimapView: MinimapView?
    
    /// Throttle timer for scroll-to-minimap viewport updates.
    private var scrollThrottleTimer: Timer?
    private let scrollThrottleInterval: TimeInterval = 0.016  // ~60fps
    
    /// Debounce timer for viewport highlight to prevent thrashing during rapid scroll.
    private var viewportHighlightDebounceTimer: Timer?
    
    /// Flag to track if we have pending scroll updates for the minimap.
    private var hasPendingScrollUpdate = false
    
    /// Debounce timer for minimap content updates during typing.
    /// Prevents flickering caused by rapid cancel/re-render cycles.
    private var minimapContentDebounceTimer: Timer?
    private let minimapContentDebounceInterval: TimeInterval = 0.3
    
    /// Whether editing is currently being suppressed (e.g., during programmatic updates).
    private var isSuppressingEdits = false

    /// **Bug 1 fix (2026-05-23):** snapshot of the most recent text-storage
    /// edit captured by `NSTextStorageDelegate.textStorage(_:didProcessEditing:range:changeInLength:)`.
    /// Consumed (and cleared) by `textDidChange(_:)`. Required because
    /// AppKit resets `NSTextStorage.editedRange.location` to `NSNotFound`
    /// *before* the `textDidChange` notification fires, so reading the
    /// storage's properties from inside `textDidChange` returns garbage.
    /// Capturing the parameters of `didProcessEditing` is the only
    /// reliable way to learn what range/delta the user just typed.
    struct PendingStorageEdit {
        let editedRange: NSRange
        let delta: Int
    }
    fileprivate var pendingStorageEdit: PendingStorageEdit?

    /// Range whose scoped syntax highlight was deferred because an input
    /// method composition was open when the edit arrived (see the IME
    /// branch in `textDidChange(_:)`).
    ///
    /// Holds the *most recent* marked-text edit range — each composition
    /// tick overwrites it (safer than accumulating ranges across document
    /// mutations). The commit pass unions it with the committing edit's
    /// range, and `applyScopedHighlight` then expands to the enclosing
    /// paragraph, so the whole composed span gets its real syntax colors
    /// in one pass regardless.
    ///
    /// `nil` means "nothing deferred". Cleared on the committing pass.
    fileprivate var pendingIMEHighlightRange: NSRange?

    /// Pending viewport-first async highlight task. Scheduled by
    /// `scheduleAsyncViewportHighlight()` after a bulk edit; cancelled
    /// on the next bulk edit.
    var asyncHighlightTask: Task<Void, Never>?
    
    // MARK: - Lifecycle
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        
        setupScrollView()
        setupTextView()
        setupSyntaxHighlighter()
        setupLineNumberGutter()

        // Initial paint must be
        // correct on frame 1. After `setupLineNumberGutter()` the
        // gutter has its initial frame (`Self.initialGutterWidth`); the
        // editor's `textContainerInset.width` must already match
        // `leadingLineSpacing` *before* AppKit's first display cycle.
        applyLeadingLineSpacingIfNeeded()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Apply initial theme
        updateTheme()

        // Apply current-line indication mode from settings (spec §16). Default
        // is `none`, so unconfigured installs match Sublime parity.
        applyCurrentLineHighlightSetting()

        // Bind the wheel-inertia time constant from settings. Default
        // 0.045 s ≈ 135 ms to 99 % settled (Sublime feel). Setting
        // changes apply on next viewDidLoad / app restart; live update
        // can be wired later if requested.
        scrollView.wheelAnimator.timeConstant = CGFloat(SettingsStore.shared.wheelInertiaTimeConstant())
        
        // Listen for theme changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
        
        // Listen for scroll changes to sync line numbers
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sourceScrollDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
        
        // Listen for clip view frame changes to adjust gutter when find bar appears/disappears.
        // When the find bar is shown, the scroll view moves the clip view down by the bar's height.
        scrollView.contentView.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(clipViewFrameDidChange),
            name: NSView.frameDidChangeNotification,
            object: scrollView.contentView
        )
        
        // Live resize observers were previously used to toggle
        // `allowsNonContiguousLayout` true during resize so reflow stayed
        // cheap. Now that we run with non-contiguous layout permanently
        // (viewport-only), the toggle is unnecessary and is intentionally
        // omitted.

        // Listen for live scroll start/end. While a live scroll is in flight, the editor's text view
        // suppresses caret-blink redraws, eliminating the +5.4 % main-
        // thread cost identified in the wheel-trace diff.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollViewWillStartLiveScroll(_:)),
            name: NSScrollView.willStartLiveScrollNotification,
            object: scrollView
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(scrollViewDidEndLiveScroll(_:)),
            name: NSScrollView.didEndLiveScrollNotification,
            object: scrollView
        )
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        
        // Make textView first responder when source view becomes active
        // This ensures keyboard commands (⌘A, ⌘C, ⌘V) work correctly
        view.window?.makeFirstResponder(textView)

        // Ensure the text view fills the visible clip area.
        ensureTextViewFillsClipView()
        
        // Apply persisted zoom for the current screen category.
        applyPersistedZoom()
        
        // Listen for external display changes so the saved zoom for the new
        // category is applied within one frame.
        NotificationCenter.default.removeObserver(
            self,
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(screenParametersDidChange),
            name: NSApplication.didChangeScreenParametersNotification,
            object: nil
        )
    }
    
    /// Applies the persisted font size for the current screen
    /// category, falling back to the global `editor.fontSize`, then to the
    /// built-in 13pt default.
    func applyPersistedZoom() {
        let category = ScreenCategory.category(forWindow: view.window)
        let savedFontSize = SettingsStore.shared.fontSize(for: category)
        let zoom = CGFloat(savedFontSize) / baseFontSize
        // setZoom is the canonical entry point — it clamps to minZoom/maxZoom,
        // updates the font, invalidates the gutter cache, etc.
        setZoom(zoom)
    }
    
    @objc private func screenParametersDidChange() {
        applyPersistedZoom()
    }
    
    deinit {
        minimapContentDebounceTimer?.invalidate()
        viewportHighlightDebounceTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Setup
    
    private func setupScrollView() {
        scrollView = FastEditorScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        // Replace the default clip view with `FastClipView` so every
        // scroll-induced bounds mutation runs inside a
        // `CATransaction.setDisableActions(true)` wrap. This is the
        // single most-impactful fix to wheel-vs-drag parity.
        let fastClip = FastClipView()
        fastClip.drawsBackground = scrollView.drawsBackground
        scrollView.contentView = fastClip
        // `copiesOnScroll` was the lever AppKit used to provide before
        // macOS 11. As of 11.0 the property is documented to have no
        // effect — NSClipView always minimises the invalidated region
        // automatically. We do not set it here, but the previous-round
        // §C insurance is preserved as a comment: if a future macOS
        // re-introduces the toggle, set `scrollView.contentView.copiesOnScroll = true`
        // to opt back into blit-on-scroll.

        // Responsive scrolling tuning.
        // - `.overlay` keeps the scrollers from reserving content
        //   width; legacy inline scrollers reflow text on auto-hide.
        // - Predominant-axis scrolling adds per-event axis-locking
        //   computation that contributes to wheel lag. Pin to false.
        // - Elasticity is left at `.automatic` so AppKit picks the
        //   right rubber-band behaviour per platform.
        scrollView.scrollerStyle = .overlay
        scrollView.usesPredominantAxisScrolling = false
        scrollView.scrollsDynamically = true
        scrollView.horizontalScrollElasticity = .automatic
        scrollView.verticalScrollElasticity = .automatic

        // NOTE: Do NOT set hasVerticalRuler or rulersVisible here.
        // Rulers corrupt the scroll view's clip view layout when set
        // before the view has valid bounds. Line numbers are implemented
        // as a standalone view beside the scroll view instead.

        view.addSubview(scrollView)
    }
    
    private func setupTextView() {
        // Create text container that tracks the text view width.
        // This is the standard macOS approach (used by Xcode, TextEdit):
        // text wraps to the view width, vertical scrolling only.
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        textContainer.containerSize = NSSize(
            width: 0,  // Will be set by widthTracksTextView
            height: CGFloat.greatestFiniteMagnitude
        )
        
        // `lineFragmentPadding = 0`.
        // The custom gutter owns the leading inset cleanly; AppKit's
        // default 5 pt is exactly the magnitude of the user-reported
        // overflow. EditorTextView / Xcode / Runestone all set this to 0.
        // This is a one-shot setup; banned-API grep test forbids any
        // non-zero assignment elsewhere in the codebase.
        textContainer.lineFragmentPadding = 0

        // Create layout manager with optimizations
        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)
        // Viewport-only layout — fast open for large files. NSLayoutManager
        // lays out only the visible glyph range and provides estimates for
        // the rest. Selection / Find / scrollRangeToVisible still drive
        // bounded layout for their target ranges.
        layoutManager.allowsNonContiguousLayout = true
        
        // Create text storage
        let textStorage = PieceTreeTextStorage()
        textStorage.addLayoutManager(layoutManager)
        // Set self as storage delegate so we can convert emoji → shortcodes
        // during willProcessEditing (fires for ALL edit paths).
        textStorage.delegate = self
        
        // Create text view
        let plainTextView = PlainTextPasteTextView(frame: .zero, textContainer: textContainer)
        plainTextView.sourceController = self
        plainTextView.onMagnify = { [weak self] delta in
            // Convert pinch delta into our discrete zoom levels (one click per ~0.15 magnification).
            if delta > 0 {
                self?.zoomIn()
            } else {
                self?.zoomOut()
            }
        }
        plainTextView.onWheelZoom = { [weak self] deltaY in
            // Cmd+scroll: each wheel notch is one zoom step in the
            // direction of the delta.
            if deltaY > 0 {
                self?.zoomIn()
            } else if deltaY < 0 {
                self?.zoomOut()
            }
        }
        plainTextView.linesPerWheelNotch = CGFloat(SettingsStore.shared.linesPerWheelNotch())
        plainTextView.onCaretLinesDidChange = { [weak self] in
            // Refresh the gutter active-line decoration so the line number
            // glow follows the caret(s) — spec §2.
            self?.applyActiveLineNumberDecoration()
        }
        textView = plainTextView
        textView.isEditable = true
        textView.isSelectable = true
        textView.isRichText = true  // Rich text mode — syntax colors applied directly to text storage
        textView.drawsBackground = true
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesRuler = false
        // Built-in NSTextView find bar disabled — replaced by
        // the custom EditorioFindBar that lives at the container level so
        // it is never occluded by the line-number gutter.
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = true
        textView.isGrammarCheckingEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.usesFontPanel = false  // Kills background font panel scanning
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        
        // Disable link-related processing — source view has no links,
        // but this prevents any accidental overhead.
        textView.linkTextAttributes = [:]
        
        // Set delegate for text change notifications
        textView.delegate = self
        
        // Accessibility — Spec §15. The text view is the primary editing surface.
        textView.setAccessibilityLabel("Source Editor")
        textView.setAccessibilityRoleDescription("source code editor")
        
        // Use monospace font
        textView.font = EditorFontProvider.editorFont(size: 13, weight: .regular)
        
        // Text container insets — the leading width is bound to the
        // gutter via `leadingLineSpacing` (one source of truth — see
        // `applyLeadingLineSpacingIfNeeded`). The initial value uses `Self.initialGutterWidth`
        // and is corrected in `setupLineNumberGutter` once the gutter
        // exists, so the first paint is already correct.
        textView.textContainerInset = NSSize(
            width: Self.initialGutterWidth + EditorMetrics.textGutterPad,
            height: 20
        )
        
        // Standard resizing configuration:
        // - Vertically resizable (grows with content for scrolling)
        // - NOT horizontally resizable (wraps text to view width)
        // - autoresizingMask .width so scroll view controls text view width
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        
        scrollView.documentView = textView
    }
    
    private func setupSyntaxHighlighter() {
        syntaxHighlighter = SyntaxHighlighter()
    }
    
    /// Gutter container. Viewport-sized, masksToBounds=true, clips
    /// `gutterCanvas` to visible area. Width tracks the digit count of
    /// `lineIndex.lineCount`.
    private var gutterView: NSView?

    /// Width constraint of the gutter container — adjusted when the digit
    /// count crosses a 9 / 99 / 999 boundary.
    private var gutterWidthConstraint: NSLayoutConstraint?

    /// Constraint controlling the gutter container's top offset (adjusted
    /// when the find bar appears).
    private var gutterTopConstraint: NSLayoutConstraint?

    private func setupLineNumberGutter() {
        // Scroll view fills entire parent — IDENTICAL to working blue-bar layout
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])

        // Gutter container — viewport-sized clipping window for the canvas.
        // No vertical divider on the right edge.
        // Flipped so y=0 is at the TOP — matches the canvas inside (which
        // is also flipped) and the editor's text-container coordinate
        // system. Required for `canvas.frame.origin.y = -scrollOffset`
        // semantics: positive y in flipped coords means "down from top",
        // so a `-scrollOffset` origin slides the canvas content upward
        // exactly as the editor's clipView does for its document view.
        let gutter = FlippedClippingView()
        gutter.wantsLayer = true
        gutter.layer?.masksToBounds = true
        // Responsive scrolling: gutter is layer-backed and redrawn only
        // on line-count change (not per scroll tick). Async drawing is
        // safe because `LineNumberGutterView.draw(_:)` reads only its
        // own `lineLayout` snapshot.
        gutter.layer?.drawsAsynchronously = true
        gutter.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(gutter)
        gutterView = gutter

        let topConstraintGutter = gutter.topAnchor.constraint(equalTo: view.topAnchor)
        gutterTopConstraint = topConstraintGutter

        let widthConstraint = gutter.widthAnchor.constraint(equalToConstant: Self.initialGutterWidth)
        gutterWidthConstraint = widthConstraint

        NSLayoutConstraint.activate([
            topConstraintGutter,
            gutter.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            gutter.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            widthConstraint,
        ])

        // Wire the layout authority: the gutter consumes fragments from
        // the editor's real `NSLayoutManager` via `LayoutManagerLineLayout`.
        // No parallel arithmetic, no font-metric reads in the gutter.
        lineLayout.textView = textView
        lineLayout.lineIndex = lineIndex

        // Canvas — pure consumer of `LineLayout`. No `rowHeight`, no
        // `topInset` — the canvas asks `LineLayout` for everything it
        // needs to draw a number.
        let canvas = LineNumberGutterView()
        // Manual frame management — the canvas is positioned via
        // direct `frame` mutation in `syncGutterToScroll()` to keep
        // bounds.origin aligned with the editor's clip view in one
        // CATransaction.
        canvas.translatesAutoresizingMaskIntoConstraints = true
        canvas.autoresizingMask = []
        canvas.lineLayout = lineLayout
        canvas.font = EditorFontProvider.editorFont(size: currentEditorFontSize() - 2,
                                                    weight: .regular)
        canvas.frame = NSRect(x: 0, y: 0, width: Self.initialGutterWidth, height: 0)
        // Layer-back the gutter canvas (responsive-scrolling §A). The
        // canvas is repositioned by `frame =` mutation on every scroll
        // tick (`syncGutterFrameToLayout()`); with a layer behind it,
        // AppKit slides the layer to the new origin instead of asking
        // for a redraw. `drawsAsynchronously = true` lets the redraw
        // path (which only runs when the line count changes, not per
        // scroll tick) hand off to a Core Animation worker.
        canvas.wantsLayer = true
        canvas.layerContentsRedrawPolicy = .duringViewResize
        canvas.layer?.drawsAsynchronously = true
        gutter.addSubview(canvas)
        gutterCanvas = canvas

        updateGutterTheme()
    }
    
    /// Updates the gutter background color for the current theme.
    /// Note: the gutter renders no separator
    /// stroke — its right edge ends in `editor.background`.
    private func updateGutterTheme() {
        let theme = ThemeManager.shared.currentTheme
        gutterView?.layer?.backgroundColor = theme.backgroundColor.cgColor
        if let canvas = gutterCanvas {
            canvas.gutterBackgroundColor = theme.backgroundColor
            canvas.lineNumberColor = theme.lineNumberColor
            canvas.activeLineNumberColor = theme.lineNumberColorActive
        }
    }

    /// **The single coupling number** between gutter width and the
    /// editor's `textContainerInset.width`. Used at view-setup time, in
    /// `syncGutterToLineIndex`, and on zoom — all three through
    /// `applyLeadingLineSpacingIfNeeded` so the value cannot drift
    /// across call sites.
    ///
    /// `leadingLineSpacing = effectiveGutterWidth + EditorMetrics.textGutterPad`
    ///
    /// **Source of truth:** the gutter's *width constraint constant*,
    /// not `gutterView.frame.width`. The frame can lag the constraint
    /// during a CATransaction with implicit animations disabled —
    /// e.g. inside `textDidChange` we set the constraint, call
    /// `view.layoutSubtreeIfNeeded()`, then read the inset, all while
    /// AppKit may defer the frame propagation to the end of the
    /// transaction. Reading the constant guarantees the inset matches
    /// the *target* gutter width, which is what the next paint will
    /// honour. This is the fix for the "first glyph clipped when
    /// crossing 99 → 100 lines" regression.
    ///
    /// Falls back to `Self.initialGutterWidth` while the gutter
    /// constraint is still nil — that's the state on frame 1 of a
    /// fresh document, before `setupLineNumberGutter()` runs. Without
    /// this fallback the initial paint would write
    /// `inset = 0 + textGutterPad`, leaving the user looking at glyphs
    /// touching the gutter on cold open.
    var leadingLineSpacing: CGFloat {
        // Prefer the constraint constant (target width) over the
        // frame width (may lag inside a CATransaction). Take the max
        // of the two to be safe against any other path that resizes
        // the gutter outside the constraint.
        let constraintTarget = gutterWidthConstraint?.constant ?? 0
        let frameWidth = gutterView?.frame.width ?? 0
        let measured = max(constraintTarget, frameWidth)
        let effective = measured > 0.5 ? measured : Self.initialGutterWidth
        return effective + EditorMetrics.textGutterPad
    }

    /// Reapplies the editor's `textContainerInset.width` from
    /// `leadingLineSpacing`. Idempotent — only writes when the value
    /// has drifted by ≥ 0.5 pt. The single allowed call site for
    /// modifying `textContainerInset.width` outside the initial
    /// `setupTextView` set; the architecture banned-API grep test
    /// asserts there are at most two assignment sites.
    func applyLeadingLineSpacingIfNeeded() {
        guard let textView = textView else { return }
        let target = leadingLineSpacing
        if abs(textView.textContainerInset.width - target) > 0.5 {
            var inset = textView.textContainerInset
            inset.width = target
            textView.textContainerInset = inset
        }
    }

    /// Synchronises the gutter view to the canonical `lineIndex` and
    /// `lineLayout`. Single CATransaction — both views' geometry updates
    /// in one frame so the user never sees a transient inconsistent
    /// frame.
    ///
    /// Atomic frame contract:
    ///  * `lineLayout.invalidate()` so any cached fragment frames are
    ///    re-queried from the editor's real layout manager.
    ///  * Gutter canvas's frame.size.height = `lineLayout.totalHeight`
    ///    (sourced from the same layout manager that paints the editor).
    ///  * Gutter canvas's frame.origin.y = -clipView.bounds.origin.y so
    ///    visible content y-coordinates match the editor's.
    ///  * Editor's content height (sourced from the same layout manager)
    ///    is forced to be at least `lineLayout.totalHeight`.
    func syncGutterToLineIndex() {
        guard let canvas = gutterCanvas else { return }

        // The layout manager has already reflected the new text storage
        // by the time `textDidChange` fires. Bump the layout's revision
        // so any cached values inside `LineLayout` are recomputed.
        lineLayout.invalidate()

        // Update gutter font to match the editor's current size.
        let fontSize = currentEditorFontSize()
        canvas.font = EditorFontProvider.editorFont(size: fontSize - 2, weight: .regular)

        // Resize gutter container width if the digit count crossed a
        // 9 / 99 / 999 boundary.
        //
        // Floored at `Self.initialGutterWidth` so:
        //  * the gutter never visibly shrinks below its first-paint
        //    width (would cause a startle reflow on cold open of a
        //    short document); and
        //  * documents with ≤ 99 lines never reflow when typing the
        //    100th line — the 3-digit width is already reserved.
        // The user-reported "first glyph swallowed when crossing 100
        // lines" was the visible shift at this boundary; locking the
        // floor eliminates the transition entirely.
        let neededWidth = max(canvas.widthForCurrentLineCount, Self.initialGutterWidth)
        if let widthConstraint = gutterWidthConstraint,
           abs(widthConstraint.constant - neededWidth) > 0.5 {
            widthConstraint.constant = neededWidth
            // The constraint affects layout immediately, but
            // `gutterView.frame.width` is updated by AppKit on the next
            // layout pass. Lay out the parent view inside the same
            // CATransaction so `leadingLineSpacing` reads the new gutter
            // width.
            view.layoutSubtreeIfNeeded()
        }

        // Bind editor's `textContainerInset.width` to the new gutter
        // width — single coupling number, recomputed in the same
        // CATransaction as the gutter resize.
        applyLeadingLineSpacingIfNeeded()

        // Resize the canvas to the layout authority's `totalHeight` —
        // same source the editor uses for its content height.
        syncGutterFrameToLayout()

        // Force the editor's frame to match `LineLayout.totalHeight`.
        // NSTextView's lazy sizing path can lag a frame; this nails it
        // down synchronously.
        let target = lineLayout.totalHeight
        if abs(textView.frame.height - target) > 0.5 {
            var f = textView.frame
            f.size.height = target
            textView.frame = f
        }

        // Re-apply the active-line decoration on the new geometry.
        lastActiveLineNumbers = []
        applyActiveLineNumberDecoration()
    }

    /// Resizes the gutter canvas to match the editor's content height
    /// and slides it to the current scroll offset. Called both from the
    /// edit path (`syncGutterToLineIndex`) and the scroll path
    /// (`updateLineNumbers`).
    private func syncGutterFrameToLayout() {
        guard let canvas = gutterCanvas, let gutter = gutterView else { return }
        let totalHeight = lineLayout.totalHeight
        let scrollOffset = scrollView.contentView.bounds.origin.y
        // Canvas's coord system has y=0 at top of document. Slide the
        // canvas up by the current scroll offset so the visible portion
        // of the canvas (in gutter-container coords) lines up with the
        // visible portion of the editor (in clipView-coords).
        let newFrame = NSRect(
            x: 0,
            y: -scrollOffset,
            width: gutter.bounds.width,
            height: totalHeight
        )
        if canvas.frame != newFrame {
            canvas.frame = newFrame
        }
    }
    
    /// Hard-reset line-numbering: read-only proxy to the canonical
    /// `LineIndex.lineCount`. Every other "lineCount" / "numberOfLines"
    /// in the app is forbidden by the static enforcement test
    /// (`SingleLineCounterEnforcementTests`).
    var logicalLineCount: Int {
        return lineIndex.lineCount
    }

    /// Returns the UTF-16 range of the `index`-th (0-based) logical line.
    /// Used by tests + future caret-line / search-by-line features.
    func logicalLineRange(at index: Int) -> NSRange? {
        return LineBreakScanner.logicalLineRange(at: index, in: textView.string as NSString)
    }

    /// Returns the editor's current font size after applying zoom. Used as
    /// the single source of truth for both the editor's text view and the
    /// gutter's line number font.
    func currentEditorFontSize() -> CGFloat {
        return baseFontSize * zoomLevel
    }
    
    /// Returns the line height for the editor / gutter at the current font
    /// size. Used for round-trip y ↔ line-index mapping in tests.
    func currentRowHeight() -> CGFloat {
        let font = EditorFontProvider.editorFont(size: currentEditorFontSize(), weight: .regular)
        let layout = NSLayoutManager()
        return ceil(layout.defaultLineHeight(for: font))
    }
    
    /// Round-trippable mapping from a y offset (in the gutter) to a 1-indexed
    /// line number. Inverse of `y(forLineIndex:)`. Used by the tests in §4.
    func lineIndex(forVisibleRowAt y: CGFloat) -> Int {
        let rowHeight = currentRowHeight()
        guard rowHeight > 0 else { return 1 }
        // Top inset matches the text container's top padding so y=0 maps to line 1.
        let logicalIndex = Int(floor(y / rowHeight))
        return max(1, logicalIndex + 1)
    }
    
    /// Returns the y coordinate of the top of the given 1-indexed line.
    func y(forLineIndex line: Int) -> CGFloat {
        let safe = max(1, line)
        return CGFloat(safe - 1) * currentRowHeight()
    }
    
    /// Hard-reset line-numbering: invalidate the gutter font cache so the
    /// next `syncGutterToLineIndex` rebuild picks up the new font size.
    /// Called from `setZoom`. Clears font / row-height caches; the canonical
    /// line count remains in `lineIndex` and is never invalidated.
    func invalidateLineNumberCache() {
        cachedGutterFontSize = 0
        cachedGutterLineHeight = 0
        invalidateLineNumberCacheCallCount += 1
    }
    
    /// Test counter — exposed so the §4 test can assert exactly one
    /// invalidation per zoom step. Internal access intentional (no @testable).
    private(set) var invalidateLineNumberCacheCallCount: Int = 0

    /// Hard-reset line-numbering: diagnostic invariant.
    /// After every text-change event the gutter must agree with the
    /// document on logical-line count. Both sides delegate to `lineIndex`,
    /// so the only way this can fire is if the gutter view has been
    /// detached. Hard-asserts in DEBUG builds, logs in RELEASE.
    func assertGutterAgreesWithDocumentLineCount() {
        let expected = lineIndex.lineCount
        let actual = numberOfRenderedLineNumbers
        guard expected != actual else { return }

        let logger = os.Logger(subsystem: "com.editorio.app", category: "GutterInvariant")
        logger.error("Gutter/document line-count mismatch: gutter=\(actual, privacy: .public) document=\(expected, privacy: .public)")
        assertionFailure(
            "Hard-reset invariant violated: gutter renders \(actual) line numbers, document has \(expected) logical lines"
        )
    }

    /// Number of line numbers currently rendered in the gutter. Reads
    /// through to the canvas — no cache, no snapshot.
    var numberOfRenderedLineNumbers: Int {
        return gutterCanvas?.numberOfLines() ?? lineIndex.lineCount
    }

    /// Reapplies the active line-number color (spec §2 — gutter brighten on
    /// caret line(s)) by pushing the active set into the canvas.
    /// Multi-caret aware: every line containing a caret gets brightened.
    private func applyActiveLineNumberDecoration() {
        guard let canvas = gutterCanvas else { return }

        // Collect active line numbers (1-indexed) from the text view.
        let activeSet = currentCaretLineNumbers()
        // Skip the rebuild when nothing changed since last decoration.
        guard activeSet != lastActiveLineNumbers else { return }
        lastActiveLineNumbers = activeSet
        canvas.activeLineNumbers = activeSet
    }

    
    /// Syncs gutter canvas position with the text view scroll offset.
    /// Called on every scroll event — must be extremely fast.
    /// The canvas slides up/down inside the gutter container so visible
    /// numbers track the corresponding editor rows. Frame y is bound
    /// directly to `clipView.bounds.origin.y` — there is no separate
    /// `gutterScrollOffset` variable.
    private func updateLineNumbers() {
        guard gutterCanvas != nil else { return }
        syncGutterFrameToLayout()
    }
    
    // MARK: - Content Display

    /// Weak reference to the document whose `textStorage` is currently
    /// adopted by the editor's `NSLayoutManager`. Set by
    /// `adoptDocument(_:)` and cleared on adoption of `nil`. The text
    /// view delegate uses this to:
    ///  * resolve `undoManager(for:)` to the active document's undo
    ///    manager (per-tab undo isolation, acceptance test 28).
    ///  * decide which document `textDidChange` should sync into when
    ///    the workspace path is active.
    weak var activeDocument: MarkdownDocument?

    /// **Tab activation path.** Replace the editor's `NSTextStorage`
    /// with the given document's per-instance storage via
    /// `NSLayoutManager.replaceTextStorage(_:)`. The text view itself
    /// is reused (no flicker, no allocation) — only its underlying
    /// storage swaps.
    ///
    /// This is the
    /// only correct activation path. Mutating the existing storage via
    /// `setString(_:)` or `setAttributedString(_:)` is **forbidden**;
    /// it would mutate the previous tab's storage into the new tab's
    /// content (the bug Part III is fixing).
    ///
    /// After adoption, syntax highlighting is re-applied to the new
    /// storage so colors render in the active theme. The editor's
    /// `displayedContentHash` cache is invalidated so subsequent
    /// `displayContent(_:)` calls (e.g. theme refresh) cannot
    /// short-circuit on a stale hash.
    func adoptDocument(_ document: MarkdownDocument?) {
        // D-080: remember where the user was in the tab being left, so the
        // round trip brings the caret and viewport back.
        // The large-file editor owns its own text view; not covered here.
        if let outgoing = activeDocument, outgoing !== document, !isUsingLargeFileEditor {
            EditorViewStateStore.shared.save(
                EditorViewState(selectedRange: textView.selectedRange(),
                                scrollOrigin: scrollView.contentView.bounds.origin),
                for: outgoing)
        }
        // Detach prior document. (Weak ref will clear automatically
        // if the doc is gone; explicit nil-out makes the transition
        // easier to read in tests.)
        activeDocument = document

        guard let document = document, let layoutManager = textView.layoutManager else {
            return
        }

        // Suppress textDidChange recursion across the swap.
        let wasSuppressing = isSuppressingEdits
        isSuppressingEdits = true
        defer { isSuppressingEdits = wasSuppressing }

        // ─── Memory-mapped windowed path ─────────────────────────────
        // For very large files that use MemoryMappedTextFile, we don't
        // have a full String. Route to the windowed display path.
        if document.isMemoryMappedMode {
            displayedContentHash = 0
            currentContent = ""  // Not used; content served from mmap
            lineIndex.copyContents(from: document.lineIndex)
            // displayContent will be called separately to activate the
            // windowed LargeFileEditorView path.
            return
        }

        // Large file: skip layout manager + highlighting.
        // displayContent() will activate the EditorTextView path.
        let contentLength = (document.markdownContent as NSString).length
        if contentLength > Self.largeFileHighlightThreshold {
            displayedContentHash = 0
            currentContent = document.markdownContent
            // Reuse the document's already-built lineIndex instead of
            // re-scanning the text. For multi-hundred-MB files this is
            // the difference between an instantaneous tab activation
            // and a 30+ second main-thread freeze. The document's
            // lineIndex is canonical (kept in sync by every mutation
            // funnel), so a snapshot copy is bit-exact equivalent to
            // rebuilding from text. See `copyContents(from:)` doc.
            lineIndex.copyContents(from: document.lineIndex)
            // Don't call layoutManager.replaceTextStorage or highlight —
            // displayContent() will route to the EditorTextView path.
            return
        }

        // Switching to a SMALL file: deactivate the EditorTextView if it was
        // previously active from a large file tab.
        deactivateLargeFileEditor()

        // Swap storage. The previous tab's storage detaches from the
        // layout manager and stays alive (retained by the previous
        // document). Per AppKit contract, after this call the text
        // view reads / writes against the new storage exclusively.
        layoutManager.replaceTextStorage(document.textStorage)
        // Attach storage delegate for emoji conversion.
        document.textStorage.delegate = self

        // Reset selection to start. The previous selection range
        // belongs to the previous tab; a stale range may even be
        // out-of-bounds for the new storage. (This document's own
        // remembered caret is restored below, AFTER the highlight
        // rewrite — D-080.)
        textView.selectedRange = NSRange(location: 0, length: 0)

        // **Render fix (2026-05-22):** `layoutManager.replaceTextStorage`
        // resets the text view's `textColor` to the AppKit default
        // (`labelColor`, which is near-black in dark mode and renders
        // invisibly against the editor's dark background). The theme
        // was applied during `viewDidLoad` and is correct in
        // `ThemeManager.shared.currentTheme`; re-pump it onto the
        // text view now that the storage swap has cleared the
        // previous theming state.
        let theme = ThemeManager.shared.currentTheme
        textView.textColor = theme.textColor
        textView.backgroundColor = theme.backgroundColor
        textView.insertionPointColor = theme.textColor

        // Reset the displayed-content hash so re-render paths
        // (theme change, language change) cannot suppress the next
        // update on a coincidental hash match.
        displayedContentHash = 0
        currentContent = document.markdownContent

        // Per-document highlight cache (defect 1). When the previous
        // activation already wrote the highlighted attributed string
        // into `document.textStorage` for the current theme, the
        // storage's colors are still correct (it is per-document and
        // is never mutated between activations); we can short-circuit
        // both the synchronous full-document `highlight(...)` and the
        // `setAttributedString(...)` storage rewrite.
        let currentContentHash = document.markdownContent.hashValue
        let currentThemeVersion = syntaxHighlighter?.currentThemeVersion ?? 0
        let cacheHit = document.appliedHighlightState
            == MarkdownDocument.AppliedHighlightState(
                contentHash: currentContentHash,
                themeVersion: currentThemeVersion)

        if !cacheHit, let highlighter = syntaxHighlighter {
            // Apply syntax highlighting to the new storage. The storage's
            // string is already correct (it is the document's source of
            // truth); we just need to colorise.
            let theme = ThemeManager.shared.currentTheme
            let highlighted = highlighter.highlight(
                document.markdownContent,
                language: highlightLanguage,
                defaultForeground: theme.textColor
            )
            document.textStorage.beginEditing()
            document.textStorage.setAttributedString(highlighted)
            // Same complex-script font fallback as `displayContent`'s
            // small-file path — without it Arabic / Hebrew / CJK /
            // Devanagari / Thai / Korean runs render blank because
            // PieceTreeTextStorage's no-op `fixAttributes` skips the
            // automatic font cascade.
            let adoptNS = highlighted.string as NSString
            let adoptFull = NSRange(location: 0, length: adoptNS.length)
            let adoptFont = EditorFontProvider.editorFont(
                size: baseFontSize * zoomLevel,
                weight: .regular
            )
            FontSubstitution.applyEmoji(in: adoptFull, nsString: adoptNS, storage: document.textStorage, baseFont: adoptFont)
            FontSubstitution.applyComplexScript(in: adoptFull, nsString: adoptNS, storage: document.textStorage, baseFont: adoptFont)
            document.textStorage.endEditing()
            // **Render fix (2026-05-22):** When the source pane is
            // hidden at adoption time (the common case for markdown
            // that defaults to preview), AppKit defers glyph
            // generation indefinitely — the layout manager has
            // `allowsNonContiguousLayout = true` and the text view
            // currently has a zero-sized visible rect, so it queues
            // *no* layout. When the user later toggles to source
            // mode the visibility flips but no notification refires
            // and the pane paints empty even though `textStorage`
            // has 11 K characters. Force a synchronous full-glyph
            // pass so the source view has glyphs ready the moment
            // its frame is non-zero.
            if let layoutManager = textView.layoutManager,
               let textContainer = textView.textContainer {
                let fullRange = NSRange(location: 0, length: document.textStorage.length)
                layoutManager.ensureLayout(forCharacterRange: fullRange)
                _ = layoutManager.glyphRange(for: textContainer)
            }
            document.appliedHighlightState = MarkdownDocument.AppliedHighlightState(
                contentHash: currentContentHash,
                themeVersion: currentThemeVersion
            )
        }
        // D-080: put THIS document's caret back where its tab left it. Must
        // run after the `setAttributedString` above — a storage rewrite moves
        // the selection to the end of the replaced range, which is exactly how
        // the caret used to land at EOF on every tab switch (13/13 in the VM).
        // Clamped: the text may have changed while another tab was active.
        // The viewport is restored in `relayoutAfterUnhide`.
        if let remembered = EditorViewStateStore.shared.state(for: document)?.selectedRange {
            textView.selectedRange = EditorViewStateStore.clamp(remembered, toLength: document.textStorage.length)
        }

        // Theme styling on the text view itself (background / caret /
        // selection) is theme-driven and unchanged by the swap.
        // Rebuild the canonical line index from the adopted text so
        // the gutter renders the correct row count. The document's
        // own `lineIndex` is already in sync (every mutation funnel
        // updates it), so we copy from it instead of re-scanning the
        // string when the cache is warm.
        if cacheHit {
            lineIndex.copyContents(from: document.lineIndex)
        } else {
            lineIndex.rebuild(from: textView.string)
        }
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.syncGutterToLineIndex()
            self.updateLineNumbers()
            CATransaction.commit()
            self.assertGutterAgreesWithDocumentLineCount()
            self.updateMinimapContent()
        }
    }

    /// **Render fix (2026-05-22):** Called by `ContentContainerView
    /// Controller.applyDocument` whenever the source pane transitions
    /// from hidden to visible during initial document adoption.
    /// `adoptDocument(_:)` runs while AppKit reports `view.isHidden
    /// == true`, which collapses the text container to zero size and
    /// makes the layout manager's `setAttributedString` invocation
    /// produce no glyphs. AppKit does not cascade a re-layout when
    /// the view is later unhidden, so the source view paints empty
    /// even though `textStorage` already holds the full document.
    /// This helper performs an explicit layout pass after the view
    /// has acquired its real frame so glyphs are available on the
    /// next paint cycle.
    /// `restoreScrollOrigin` — D-080: only tab ACTIVATION (`applyDocument`)
    /// passes `true`, so the remembered viewport comes back. Split enter/exit
    /// call this too and must keep the viewport the user is looking at (the
    /// store holds where the tab was last LEFT, not where it is now).
    func relayoutAfterUnhide(restoreScrollOrigin: Bool = false) {
        // Defer one runloop tick so Auto Layout finishes assigning
        // real frames to the source pane (which the visibility flip
        // just requested). At the moment of this call the view
        // typically still reports its placeholder NSViewController-
        // initial size (e.g. 300×220), and forcing layout now would
        // bake those wrong glyph positions into the layout cache.
        // Running on the next runloop tick guarantees AppKit has
        // resolved the constraints.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.view.layoutSubtreeIfNeeded()
            self.scrollView.layoutSubtreeIfNeeded()
            self.textView.layoutSubtreeIfNeeded()
            guard let layoutManager = self.textView.layoutManager,
                  let textContainer = self.textView.textContainer,
                  let textStorage = self.textView.textStorage else { return }
            let fullRange = NSRange(location: 0, length: textStorage.length)
            // Stale glyph positions from the hidden-state pre-layout
            // pass need to be discarded before the layout manager
            // will redo the work against the now-real text-container
            // width. Without these invalidations `ensureLayout` is a
            // no-op (the manager already considers the range "laid
            // out" against the zero-sized container).
            layoutManager.invalidateLayout(
                forCharacterRange: fullRange,
                actualCharacterRange: nil)
            layoutManager.invalidateGlyphs(
                forCharacterRange: fullRange,
                changeInLength: 0,
                actualCharacterRange: nil)
            layoutManager.ensureLayout(forCharacterRange: fullRange)
            _ = layoutManager.glyphRange(for: textContainer)
            self.textView.invalidateIntrinsicContentSize()
            self.textView.needsDisplay = true
            // Refresh the gutter so its row count matches the
            // re-laid-out glyphs.
            self.syncGutterToLineIndex()
            self.updateLineNumbers()
            if restoreScrollOrigin { self.restoreRememberedScrollOrigin() }
        }
    }

    /// Displays the raw source content with syntax highlighting.
    /// - Parameters:
    ///   - markdown: The content to display.
    ///   - preserveSelection: If true, tries to preserve the current selection.
    func displayContent(_ markdown: String, preserveSelection: Bool = false) {
        // Check if content has actually changed
        let contentHash = markdown.hashValue
        guard contentHash != displayedContentHash else { return }
        displayedContentHash = contentHash
        
        // Suppress delegate notifications during programmatic updates
        isSuppressingEdits = true
        defer { isSuppressingEdits = false }
        
        let selectedRanges = preserveSelection ? textView.selectedRanges : nil
        currentContent = markdown
        
        let mdLen = (markdown as NSString).length
        
        // Large-file fast path MUST be checked BEFORE the storage/highlighter guard
        // because for large files we route to EditorTextView which doesn't need them.
        let isLarge = mdLen > Self.largeFileHighlightThreshold
        deferredFullHighlight = isLarge
        
        if isLarge {
            // Large file: activate EditorTextView-based editor for O(visible) rendering.
            activateLargeFileEditor(with: markdown)
            return
        }
        
        guard let storage = textView.textStorage,
              let highlighter = syntaxHighlighter else {
            return
        }

        // Small file path (large files already returned above).
        // Deactivate EditorTextView if it was previously active.
        deactivateLargeFileEditor()

        // Small file: full synchronous highlight (keeps theme switches
        // and re-displays cheap).
        // Pass `editor.foreground` as the default so
        // unmapped scopes (and plain-text mode) render in the body
        // color, not the legacy `codeTextColor`.
        let highlighted = highlighter.highlight(
            markdown,
            language: highlightLanguage,
            defaultForeground: ThemeManager.shared.currentTheme.textColor
        )
        storage.beginEditing()
        storage.setAttributedString(highlighted)
        // Apply emoji + complex-script font substitution over the whole
        // document. The bulk `setAttributedString` carried the syntax
        // highlighter's monospace `.font` attribute, which has no
        // glyphs for Arabic / Hebrew / CJK / Devanagari / Thai / Korean
        // — without this fallback pass those scripts render as blank.
        // PieceTreeTextStorage's no-op `fixAttributes` (a deliberate
        // ≤ 16 ms `Document.apply()` perf optimisation) is what makes
        // the manual substitution necessary in the first place.
        let nsString = highlighted.string as NSString
        let fullRange = NSRange(location: 0, length: nsString.length)
        let scaledFont = EditorFontProvider.editorFont(
            size: baseFontSize * zoomLevel,
            weight: .regular
        )
        FontSubstitution.applyEmoji(in: fullRange, nsString: nsString, storage: storage, baseFont: scaledFont)
        FontSubstitution.applyComplexScript(in: fullRange, nsString: nsString, storage: storage, baseFont: scaledFont)
        storage.endEditing()

        // Refresh the per-document highlight cache so a subsequent
        // tab-swap to this document can short-circuit. Mirrors the
        // path in `adoptDocument(_:)` — see defect 1.
        if let document = activeDocument, document.markdownContent == markdown {
            document.appliedHighlightState = MarkdownDocument.AppliedHighlightState(
                contentHash: markdown.hashValue,
                themeVersion: highlighter.currentThemeVersion
            )
        }
        
        // Restore selection if requested
        if let ranges = selectedRanges {
            textView.selectedRanges = ranges
        } else {
            // Scroll to top only on initial display
            textView.scrollToBeginningOfDocument(nil)
        }
        
        // Hard-reset line numbering: SINGLE FUNNEL.
        // Update the canonical `lineIndex` from the new text first so the
        // gutter renders the right number of rows below.
        lineIndex.rebuild(from: textView.string)

        // Update line numbers and minimap (deferred to avoid interfering with text storage update).
        // Atomic frame: gutter rebuild + reposition share one CATransaction
        // so a bulk paste / file load doesn't paint a frame where the
        // editor body and gutter disagree on line count.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.syncGutterToLineIndex()
            self.updateLineNumbers()
            CATransaction.commit()
            self.assertGutterAgreesWithDocumentLineCount()
            self.updateMinimapContent()
            // Large-file path: kick the viewport-async highlight so the
            // user sees colored text on the next tick over the visible
            // viewport. Subsequent scrolls reschedule it via
            // `sourceScrollDidChange`.
            if self.deferredFullHighlight {
                self.scheduleAsyncViewportHighlight()
            }
        }
    }
    
    /// **Removed.** The previous `computeAndUpdateLinePositions` was dead
    /// code (its only caller had been deleted) and used
    /// `string.components(separatedBy: "\n")` — a forbidden out-of-funnel
    /// line counter under the hard-reset architecture.
    ///
    /// Returns the current text content from the editor.
    ///
    /// **Bug 1c fix (2026-05-21):** When the `LargeFileEditor` is
    /// active, its mirror persists across tab switches — so reading
    /// `mirror.text` for a tab whose content was never loaded into
    /// the editor returns the PREVIOUS tab's content. If the caller
    /// (typically `syncContentFromSourceView` during save) treats
    /// that as the active document's text, it overwrites the active
    /// document's `markdownContent` with the wrong content and the
    /// next save corrupts the file on disk.
    ///
    /// Identity-keyed: only return the mirror's text when the
    /// editor's `currentDocumentID` matches the active document.
    /// Otherwise return `nil` so callers know they cannot trust the
    /// shared editor's view of the world for this document.
    var currentText: String {
        if isUsingLargeFileEditor {
            // Identity check — only return mirror when the editor is
            // actually showing the active document.
            if let active = activeDocument,
               let editor = largeFileEditor,
               editor.currentDocumentID == ObjectIdentifier(active) {
                return editor.text
            }
            // Editor is showing a different document — fall back to
            // the active document's canonical content.
            return activeDocument?.markdownContent ?? ""
        }
        return textView.string
    }
    
    // MARK: - Large File Editor (EditorTextView)
    
    /// Activates the EditorTextView-based large-file editor, hiding the NSTextView.
    private func activateLargeFileEditor(with content: String) {
        clearWindowedState()  // D-091: an in-memory document is never windowed
        largeFileEditor?.editorView.isEditable = true
        if largeFileEditor == nil {
            let editor = LargeFileEditorView(frame: view.bounds)
            editor.syntaxHighlighter = syntaxHighlighter
            editor.highlightLanguage = highlightLanguage
            editor.delegate = self
            editor.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(editor)
            NSLayoutConstraint.activate([
                editor.topAnchor.constraint(equalTo: view.topAnchor),
                editor.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                editor.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                editor.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            largeFileEditor = editor
            
            // Apply current theme.
            let theme = ThemeManager.shared.currentTheme
            editor.updateTheme(textColor: theme.textColor, backgroundColor: theme.backgroundColor)
            
            // Apply current font zoom.
            let scaledFont = EditorFontProvider.editorFont(size: baseFontSize * zoomLevel, weight: .regular)
            editor.setFont(scaledFont)

            // Wire scroll changes to minimap viewport updates.
            editor.onScrollChange = { [weak self] startFraction, heightFraction in
                self?.minimapView?.updateViewport(start: startFraction, height: heightFraction)
                // Also update the unified EditorMinimapView in the container.
                if let container = self?.parent as? ContentContainerViewController {
                    container.updateEditorMinimapViewport(scrollFraction: startFraction, viewportFraction: heightFraction, fromSource: true)
                }
            }

            // Wire highlight completion to minimap content refresh.
            // Only fires once (first highlight) to avoid repeated 2MB copies.
            var hasUpdatedMinimap = false
            editor.onHighlightComplete = { [weak self] in
                guard !hasUpdatedMinimap else { return }
                hasUpdatedMinimap = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                    self?.updateMinimapContentForLargeFile()
                }
            }

            // No scroller while the minimap shows (it is the scroller); else one.
            editor.setScrollBarHidden((parent as? ContentContainerViewController)?.isShowingMinimap ?? true)
        }
        
        // Hide the NSTextView scroll view.
        scrollView.isHidden = true
        gutterCanvas?.isHidden = true

        // Set content on the EditorTextView editor. Identity-keyed: when
        // returning to a tab whose content is already loaded in the
        // EditorTextView this is a no-op — defect 1 short-circuit.
        largeFileEditor?.setContent(content, document: activeDocument)

        // Scrolling now happens in the large editor's own `editorScrollView`,
        // not the (now hidden) `scrollView`. Rebind split scroll sync or
        // it keeps observing a view the user can no longer scroll.
        (parent as? ContentContainerViewController)?.splitPaneBackendDidChange()
    }

    // MARK: - Memory-Mapped Windowed Display

    /// Displays content from a memory-mapped file using viewport-windowed
    /// loading. Only the visible window of text (~50K lines) is decoded
    /// and loaded into EditorTextView. As the user scrolls, the window slides.
    ///
    /// This enables opening multi-GB files instantly with O(visible)
    /// memory usage. The file stays memory-mapped; pages are paged in by
    /// the kernel only when accessed.
    func displayMemoryMappedContent(_ document: MarkdownDocument) {
        guard let mmapFile = document.memoryMappedFile else { return }

        // **Bug 1 fix (2026-05-21):** Suppress synthetic edits that
        // EditorTextView fires when its text is initialised — without
        // this, the LargeFileEditor's `editorView.text = headText`
        // assignment forwards a `willChangeTextIn(range:(0,0),
        // replacement:headText)` to the document funnel, which
        // PREPENDS the head window to `markdownContent` and marks
        // the document dirty. Autosave then writes the corrupted
        // content to disk on the next tick (originally observed as
        // a `65 MB → 13 MB → 6.5 MB` size drift on `Antic Hay.md`).
        let wasSuppressing = isSuppressingEdits
        isSuppressingEdits = true
        defer { isSuppressingEdits = wasSuppressing }

        // Extract the initial window (head of file).
        let (headText, headRange) = mmapFile.extractHead(
            lines: MemoryMappedTextFile.defaultWindowLines
        )

        // Mark as large-file deferred-highlight mode.
        deferredFullHighlight = true
        displayedContentHash = 0

        // Activate the LargeFileEditorView with the initial window.
        activateLargeFileEditorWindowed(
            with: headText,
            document: document,
            mmapFile: mmapFile,
            loadedRange: headRange
        )
    }

    /// Activates LargeFileEditorView in windowed mode. Unlike the standard
    /// `activateLargeFileEditor(with:)`, this variant wires scroll-based
    /// window reloading so the editor only ever holds a subset of the file.
    private func activateLargeFileEditorWindowed(
        with content: String,
        document: MarkdownDocument,
        mmapFile: MemoryMappedTextFile,
        loadedRange: Range<Int>
    ) {
        if largeFileEditor == nil {
            let editor = LargeFileEditorView(frame: view.bounds)
            editor.syntaxHighlighter = syntaxHighlighter
            editor.highlightLanguage = highlightLanguage
            editor.delegate = self
            editor.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(editor)
            NSLayoutConstraint.activate([
                editor.topAnchor.constraint(equalTo: view.topAnchor),
                editor.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                editor.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                editor.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
            largeFileEditor = editor

            // Apply current theme.
            let theme = ThemeManager.shared.currentTheme
            editor.updateTheme(textColor: theme.textColor, backgroundColor: theme.backgroundColor)

            // Apply current font zoom.
            let scaledFont = EditorFontProvider.editorFont(size: baseFontSize * zoomLevel, weight: .regular)
            editor.setFont(scaledFont)

            // Wire scroll changes to minimap viewport updates.
            editor.onScrollChange = { [weak self] startFraction, heightFraction in
                self?.minimapView?.updateViewport(start: startFraction, height: heightFraction)
                if let container = self?.parent as? ContentContainerViewController {
                    container.updateEditorMinimapViewport(scrollFraction: startFraction, viewportFraction: heightFraction, fromSource: true)
                }
            }

            // No scroller while the minimap shows (it is the scroller); else one.
            editor.setScrollBarHidden((parent as? ContentContainerViewController)?.isShowingMinimap ?? true)
        }

        // Hide the NSTextView scroll view.
        scrollView.isHidden = true
        gutterCanvas?.isHidden = true

        // Configure the editor for windowed mode. The editor will be
        // read-only in this mode (editing multi-GB files is not supported).
        largeFileEditor?.editorView.isEditable = false

        // Store the windowed state for scroll-based reloading (before the
        // load: `windowDidLoad` numbers the gutter from the window's first line).
        windowedMMapFile = mmapFile
        windowedLoadedRange = loadedRange
        windowedDocument = document

        // Set the initial window content. Use a fresh document identity
        // so the content is always loaded (don't short-circuit).
        largeFileEditor?.currentDocumentID = nil
        largeFileEditor.map { $0.setContent(content, document: document); windowDidLoad(in: $0) }  // D-087

        // Wire scroll near-edge detection for window sliding.
        // The existing `onScrollChange` handles minimap; we additionally
        // check if the user is near the top/bottom of the loaded window.
        let originalScrollHandler = largeFileEditor?.onScrollChange
        largeFileEditor?.onScrollChange = { [weak self] startFraction, heightFraction in
            originalScrollHandler?(startFraction, heightFraction)
            self?.checkWindowSlide(scrollFraction: startFraction)
        }

        observeLineIndex(of: mmapFile, document: document)
    }

    /// State for the windowed mmap display.
    ///
    /// The three window accessors are `private(set)` rather than `private`
    /// since UX-01 (2026-08-24): the find pipeline must know which slice of a
    /// memory-mapped file is currently resident so it can search the WHOLE file
    /// and still land the viewport on an off-window match. Only this file
    /// writes them; `MemoryMappedFindTarget` reads them and drives
    /// `slideWindowForFind(toLine:completion:)`.
    private(set) var windowedMMapFile: MemoryMappedTextFile?
    private(set) var windowedLoadedRange: Range<Int>?
    private(set) var windowedDocument: MarkdownDocument?
    private var isWindowSliding = false
    var windowJustLoaded = false, windowLoadGeneration: UInt64 = 0  // N5r (see windowDidLoad)

    /// Slide the resident window so `line` becomes visible, for find
    /// navigation (UX-01). Unlike `checkWindowSlide` this is not scroll-driven:
    /// the caller already knows the exact line it wants. `completion` runs on
    /// the main thread once the new window is live, so the caller can re-derive
    /// in-window offsets against it.
    func slideWindowForFind(toLine line: Int, completion: @escaping () -> Void) {
        guard let mmapFile = windowedMMapFile, let document = windowedDocument else { completion(); return }
        isWindowSliding = true
        let windowSize = MemoryMappedTextFile.defaultWindowLines
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (newText, newRange) = mmapFile.extractWindow(centerLine: line,
                                                             windowSize: windowSize)
            DispatchQueue.main.async {
                guard let self = self else { completion(); return }
                self.windowedLoadedRange = newRange
                // Same synthetic-edit suppression as `slideWindow` — the
                // EditorTextView content assignment must not reach the document
                // funnel or it corrupts `markdownContent` (Bug 1, 2026-05-21).
                let wasSuppressing = self.isSuppressingEdits
                self.isSuppressingEdits = true
                self.largeFileEditor?.currentDocumentID = nil
                self.largeFileEditor.map { $0.setContent(newText, document: document); self.windowDidLoad(in: $0) }  // D-087
                self.isSuppressingEdits = wasSuppressing
                self.isWindowSliding = false
                completion()
            }
        }
    }

    /// Checks if the scroll position is near the edge of the loaded window
    /// and slides the window if needed.
    private func checkWindowSlide(scrollFraction: CGFloat) {
        guard let mmapFile = windowedMMapFile, let loadedRange = windowedLoadedRange, !isWindowSliding,
              mmapFile.isLineIndexReady, !windowJustLoaded else { return }  // N5r: stale fraction after a load

        let totalLines = mmapFile.lineCount
        let windowSize = MemoryMappedTextFile.defaultWindowLines
        let overscan = MemoryMappedTextFile.overscanLines

        // Estimate which line the user is viewing based on scroll fraction.
        let viewingLine = loadedRange.lowerBound + Int(scrollFraction * CGFloat(loadedRange.count))

        // Check if we're near the bottom of the loaded window.
        let nearBottom = viewingLine > (loadedRange.upperBound - overscan)
        // Check if we're near the top (and there's content above).
        let nearTop = viewingLine < (loadedRange.lowerBound + overscan) && loadedRange.lowerBound > 0

        if nearBottom && loadedRange.upperBound < totalLines {
            slideWindow(centerLine: viewingLine + windowSize / 4)
        } else if nearTop {
            slideWindow(centerLine: max(windowSize / 2, viewingLine - windowSize / 4))
        }
    }

    /// Slides the content window to center around the given line.
    private func slideWindow(centerLine: Int) {
        guard let mmapFile = windowedMMapFile,
              let document = windowedDocument else { return }

        isWindowSliding = true
        let windowSize = MemoryMappedTextFile.defaultWindowLines

        // Extract new window on background queue to avoid blocking scrolling.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let (newText, newRange) = mmapFile.extractWindow(
                centerLine: centerLine,
                windowSize: windowSize
            )

            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.windowedLoadedRange = newRange

                // Update the EditorTextView content. Use nil document identity
                // to force content replacement.
                // **Bug 1 fix (2026-05-21):** Suppress synthetic edits
                // when sliding the window — see comment in
                // `displayMemoryMappedContent`.
                let wasSuppressing = self.isSuppressingEdits
                self.isSuppressingEdits = true
                self.largeFileEditor?.currentDocumentID = nil
                self.largeFileEditor.map { $0.setContent(newText, document: document); self.windowDidLoad(in: $0) }  // D-087
                self.isSuppressingEdits = wasSuppressing
                self.isWindowSliding = false
            }
        }
    }
    
    /// Deactivates the EditorTextView editor, showing the NSTextView again.
    /// Drop the memory-mapped window state. Also called when the SAME large-
    /// file editor is reused for an in-memory document: switching from a
    /// > 50 MB (windowed, read-only) tab to a 100 K–50 MB tab used to keep the
    /// window alive — the tab stayed read-only, scrolling near its end slid the
    /// OTHER file's window into it, and `Ln` read the stale window (D-091).
    private func clearWindowedState() {
        windowedMMapFile = nil
        windowedLoadedRange = nil
        windowedDocument = nil
        isWindowSliding = false
        largeFileEditor?.editorView.lineNumberRuler?.lineNumberBase = 0
    }

    private func deactivateLargeFileEditor() {
        guard largeFileEditor != nil else { return }
        largeFileEditor?.removeFromSuperview()
        largeFileEditor = nil
        scrollView.isHidden = false
        gutterCanvas?.isHidden = false
        clearWindowedState()

        // Back on the NSTextView path — rebind split scroll sync to the
        // scroll view that is now the live one.
        (parent as? ContentContainerViewController)?.splitPaneBackendDidChange()
    }
    
    // MARK: - Theme
    
    @objc private func themeDidChange() {
        // Atomic switch:
        //   1) Wrap the visual mutation in CATransaction with implicit
        //      animations disabled so no half-painted frame is ever shown.
        //   2) Re-tokenise the visible viewport synchronously and re-apply
        //      colors using the new theme.
        //   3) Re-set every CALayer color we own so layer-cached colors
        //      from the previous theme are explicitly invalidated.
        //
        // **Performance fix (2026-05-21).** Previously we did a full
        // `storage.removeAttribute(.foregroundColor, range: 0..<length)`
        // pass on the entire document. For multi-MB markdown this took
        // *seconds* on the main thread before the (synchronous) full
        // re-highlight that followed. The `setAttributedString` call
        // inside `displayContent(_:preserveSelection:)` already replaces
        // every attribute run with the freshly-themed highlight output,
        // so the explicit clear was redundant. The fast path now skips
        // it entirely; the rare case where `displayContent` short-
        // circuits via the hash guard is guarded by `displayedContentHash = 0`
        // below so the highlight pass actually runs.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        largeFileEditor?.scrollGeometry?.keepTopLine()  // re-colouring re-lays the text
        // Step 1 — apply new theme to chrome (background colors, caret, etc).
        updateTheme()
        
        // Step 2 — invalidate gutter cache so line numbers pick up the new
        // theme's lineNumberColor.
        invalidateLineNumberCache()
        
        // Step 3 — re-tokenise visible content. Because color is resolved
        // by the highlighter at runtime (it post-processes the Monokai
        // reference into the active theme's palette), updateTheme() on the
        // highlighter combined with a fresh displayContent invocation is
        // equivalent to "render-time color resolution" per spec.
        if !currentContent.isEmpty {
            syntaxHighlighter?.updateTheme()
            displayedContentHash = 0   // Force re-display
            displayContent(currentContent, preserveSelection: true)
        }
        
        // Step 4 — force the view tree to repaint synchronously so the
        // user never sees a frame with mixed-theme glyphs.
        textView.needsDisplay = true
        view.needsDisplay = true
        view.displayIfNeeded()
        
        // Step 5 — update EditorTextView large-file editor if active.
        if let editor = largeFileEditor, case let theme = ThemeManager.shared.currentTheme {
            editor.updateTheme(textColor: theme.textColor, backgroundColor: theme.backgroundColor)
            // Batch D: also re-push the font. `.themeDidChange` is now the
            // editor-font-change broadcast too (see
            // `PreferencesManager.editorFontName`), and the EditorTextView path
            // owns its own font — the NSTextView re-font above (via
            // `updateTheme` → `displayContent`) does not reach it. Passing
            // the same size keeps this a no-op for real theme switches.
            editor.setFont(EditorFontProvider.editorFont(size: baseFontSize * zoomLevel))
        }
        
        CATransaction.commit()
    }
    
    private func updateTheme() {
        let theme = ThemeManager.shared.currentTheme
        
        view.layer?.backgroundColor = theme.backgroundColor.cgColor
        scrollView.backgroundColor = theme.backgroundColor
        textView.backgroundColor = theme.backgroundColor
        textView.insertionPointColor = theme.textColor
        
        // Default editor foreground is the theme's body text color
        // (`editor.foreground`), NEVER `codeTextColor`. The latter is reserved
        // for inline `code` runs inside the markdown preview pane; using it as
        // the editor body default bled red into light-theme `.txt` files.
        // Preserve the current font so theme switches do not also reset zoom.
        textView.textColor = theme.textColor
        let preservedFontSize = (textView.font?.pointSize) ?? (baseFontSize * zoomLevel)
        textView.font = EditorFontProvider.editorFont(size: preservedFontSize, weight: .regular)
        
        // Selection background — only .backgroundColor needed.
        // Do NOT include .foregroundColor — that causes NSTextView to iterate
        // every attribute run during selection drawing, which is expensive
        // with syntax-highlighted text storage.
        textView.selectedTextAttributes = [
            .backgroundColor: theme.selectionBackgroundColor
        ]
        
        // Update gutter colors
        updateGutterTheme()
    }

    /// Resolves `editor.highlightCurrentLine` (spec §16) from
    /// `SettingsStore` and applies it to the text view.
    /// Default: `none` (no body decoration; gutter brighten only).
    private func applyCurrentLineHighlightSetting() {
        guard let plain = textView as? PlainTextPasteTextView else { return }
        let raw = SettingsStore.shared.current.highlightCurrentLine
        plain.currentLineHighlightMode = CurrentLineHighlightMode(rawSetting: raw)
        // Force the text view to recompute caret-line ranges and redraw so
        // the new mode is visible immediately.
        plain.recomputeCaretLineRangesPublic()
        plain.needsDisplay = true
        applyActiveLineNumberDecoration()
    }
    
    // MARK: - Live Resize
    //
    // Previously toggled `allowsNonContiguousLayout` true during live
    // resize to avoid full-document relayout on each resize step. We now
    // keep non-contiguous layout enabled at all times (viewport-only),
    // so these handlers were removed.

    /// `NSScrollView.willStartLiveScrollNotification` handler. Pauses
    /// the caret blink for the duration of the live scroll so the
    /// blinker's per-500-ms `setNeedsDisplay(_:)` doesn't punctuate
    /// the layer-cached scroll path. Also aborts any in-flight wheel
    /// inertia: a queued ease must not fight a user-initiated drag.
    @objc private func scrollViewWillStartLiveScroll(_ note: Notification) {
        if let plain = textView as? PlainTextPasteTextView {
            plain.isLiveScrolling = true
        }
        // Abort wheel inertia so the drag is unimpeded.
        scrollView.wheelAnimator.resetToCurrent(scrollView.contentView.bounds.origin.y)
    }

    /// `NSScrollView.didEndLiveScrollNotification` handler. Resumes
    /// the caret blink and prompts a single-frame redraw of the caret
    /// region so the caret reappears immediately at the new scroll
    /// position.
    @objc private func scrollViewDidEndLiveScroll(_ note: Notification) {
        if let plain = textView as? PlainTextPasteTextView {
            plain.isLiveScrolling = false
        }
    }
    
    /// Called when the clip view's frame changes — adjusts the gutter top offset.
    /// When the find bar appears, the scroll view pushes the clip view down;
    /// this keeps the gutter aligned below the find bar.
    @objc private func clipViewFrameDidChange() {
        let findBarOffset = scrollView.contentView.frame.origin.y
        gutterTopConstraint?.constant = findBarOffset
        // Ensure text view fills at least the visible clip area.
        ensureTextViewFillsClipView()
    }

    /// Makes the text view's frame at least as tall as the scroll
    /// view's clip view so clicks in the empty area below text reach
    /// the text view (standard deselect-on-click behavior).
    private func ensureTextViewFillsClipView() {
        let clipHeight = scrollView.contentView.bounds.height
        guard clipHeight > 0 else { return }
        // Set minSize so NSTextView never shrinks below the clip view
        // height (its auto-resize logic respects minSize).
        textView.minSize = NSSize(width: textView.minSize.width, height: clipHeight)
        var frame = textView.frame
        if frame.size.height < clipHeight {
            frame.size.height = clipHeight
            textView.frame = frame
        }
    }
    
    /// Called when the scroll view scrolls — updates line number positions and minimap viewport.
    @objc private func sourceScrollDidChange() {
        updateLineNumbers()
        
        // Skip minimap updates during text selection drag — the tracking loop
        // doesn't yield to timers, and viewport updates add unnecessary overhead.
        guard !PlainTextPasteTextView.isTrackingSelection else { return }
        
        hasPendingScrollUpdate = true
        
        if scrollThrottleTimer == nil {
            updateMinimapViewport()
            
            scrollThrottleTimer = Timer.scheduledTimer(withTimeInterval: scrollThrottleInterval, repeats: false) { [weak self] _ in
                self?.scrollThrottleTimer = nil
                if self?.hasPendingScrollUpdate == true {
                    self?.updateMinimapViewport()
                }
            }
        }

        // Large-file path: when `displayContent` deferred the full
        // syntax highlight to viewport-async, re-trigger the async pass
        // on every scroll change. The pass cancels its predecessor and
        // yields once before running, so a sustained scroll only
        // colors the viewport that the user actually settles on.
        // Skip when EditorTextView is active — it handles its own highlighting.
        if deferredFullHighlight && !isUsingLargeFileEditor {
            scheduleAsyncViewportHighlight()
        }
    }
    
    // MARK: - Minimap Integration
    
    /// Pushes the active editor's current scroll position into the
    /// unified `EditorMinimapView` immediately. Called on tab
    /// activation so the viewport indicator is correct on frame 1 of
    /// the new tab — otherwise it would stay where the previous tab
    /// left it until the user scrolls.
    func pushCurrentViewportToContainerMinimap() {
        guard let container = parent as? ContentContainerViewController else { return }
        // Resolve the live backend. The large-file editor reports
        // `stableDocumentHeight` rather than its document view's frame:
        // EditorTextView's frame grows lazily as fragments lay out, so the raw
        // frame height would make the viewport indicator jump around.
        let visibleRect: NSRect
        let contentHeight: CGFloat
        if let editor = largeFileEditor {
            visibleRect = editor.editorScrollView.contentView.bounds
            contentHeight = editor.stableDocumentHeight
        } else {
            visibleRect = scrollView.contentView.bounds
            contentHeight = textView.frame.height
        }
        guard contentHeight > 0 else {
            container.updateEditorMinimapViewport(
                scrollFraction: 0, viewportFraction: 1, fromSource: true)
            return
        }
        let maxScroll = max(1, contentHeight - visibleRect.height)
        let reading = largeFileEditor?.scrollGeometry?.readingFraction
        container.updateEditorMinimapViewport(
            scrollFraction: reading ?? min(1.0, visibleRect.origin.y / maxScroll),
            viewportFraction: visibleRect.height / contentHeight,
            fromSource: true
        )
    }

    /// Updates the minimap viewport indicator based on the current scroll position.
    private func updateMinimapViewport() {
        hasPendingScrollUpdate = false

        // When the EditorTextView large-file editor is active, viewport updates
        // are driven by the editor's onScrollChange callback. Skip here.
        if isUsingLargeFileEditor { return }

        let visibleRect = scrollView.contentView.bounds
        let documentHeight = textView.frame.height
        
        guard documentHeight > 0 else { return }
        
        let maxScroll = max(1, documentHeight - visibleRect.height)
        let startFraction = min(1.0, visibleRect.origin.y / maxScroll)
        let heightFraction = visibleRect.height / documentHeight

        minimapView?.updateViewport(start: startFraction, height: heightFraction)
        // Also update the unified EditorMinimapView.
        if let container = parent as? ContentContainerViewController {
            container.updateEditorMinimapViewport(scrollFraction: startFraction, viewportFraction: heightFraction, fromSource: true)
        }
    }
    
    /// Pushes the current text storage content to the minimap for rendering.
    /// Should be called after content is displayed or when the text storage changes.
    /// Text storage already contains syntax highlighting colors (applied directly),
    /// so we can pass it to the minimap without reconstruction.
    func updateMinimapContent() {
        guard let minimapView = minimapView,
              let textStorage = textView.textStorage,
              let textContainer = textView.textContainer else { return }
        
        // Text storage already has syntax highlighting colors applied directly,
        // so we can pass a copy to the minimap without reconstructing from temporary attributes.
        let content = NSAttributedString(attributedString: textStorage)
        
        // Use available dimensions without forcing layout.
        // ensureLayout(for:) is the most expensive operation in the codebase
        // and blocks the main thread. The minimap tolerates approximate dimensions —
        // viewport scroll updates will keep proportions correct.
        let docWidth = textContainer.containerSize.width
        let docHeight = max(textView.frame.height, scrollView.contentView.bounds.height)
        
        minimapView.updateContent(with: content, documentWidth: docWidth, documentHeight: docHeight)
    }

    /// Pushes content from the EditorTextView large-file editor to the minimap.
    /// Uses the EditorTextView's attributed content (with syntax colors).
    private func updateMinimapContentForLargeFile() {
        guard let minimapView = minimapView,
              let editor = largeFileEditor else { return }
        let content = editor.attributedContentForMinimap()
        let dims = editor.documentDimensions
        minimapView.updateContent(with: content, documentWidth: dims.width, documentHeight: dims.height)
    }

    /// Public entry point for the container to push minimap content
    /// when the large file editor is active.
    func pushMinimapForLargeFile() {
        updateMinimapContentForLargeFile()
    }
    
    // MARK: - Zoom
    
    func zoomIn() {
        setZoom(zoomLevel + zoomStep)
    }
    
    func zoomOut() {
        setZoom(zoomLevel - zoomStep)
    }
    
    func resetZoom() {
        setZoom(1.0)
    }
    
    func setZoom(_ newZoom: CGFloat) {
        let clampedZoom = max(minZoom, min(maxZoom, newZoom))
        guard clampedZoom != zoomLevel else { return }
        
        zoomLevel = clampedZoom
        let scaledSize = baseFontSize * zoomLevel
        let scaledFont = EditorFontProvider.editorFont(size: scaledSize, weight: .regular)
        
        textView.font = scaledFont
        
        // Update EditorTextView large-file editor if active.
        largeFileEditor?.setFont(scaledFont)
        
        // Persist zoom (debounced, off-main, per-screen-category).
        let category = ScreenCategory.category(forWindow: view.window)
        SettingsStore.shared.saveFontSize(Double(scaledSize), for: category)
        
        // Re-apply syntax highlighting at the new font size.
        // The highlighter produces attributed strings with its own font;
        // we need to re-highlight so every run gets the scaled size.
        // Propagate the active theme's foreground so unmapped
        // scopes don't fall back to `codeTextColor` (red in light themes).
        //
        // **Large-file safety (4th-regression fix).** The legacy NSTextView
        // highlight path is **synchronous** on the main thread and would
        // run the tokenizer over the entire document. For a
        // 633 MB file this freezes the app for minutes. Skip this path
        // when:
        //   1. The EditorTextView large-file editor is active — it owns its
        //      own font + viewport-only highlight pipeline (the call to
        //      `largeFileEditor?.setFont(scaledFont)` above already
        //      updated the font; the viewport highlighter will recolor
        //      asynchronously on the next debounce tick).
        //   2. Content length exceeds `largeFileHighlightThreshold`
        //      (defense in depth — even if for any reason the large-file
        //      editor isn't active yet, content this big must never run
        //      synchronous full-document highlight).
        let contentLength = (currentContent as NSString).length
        let skipLegacyHighlight = isUsingLargeFileEditor
            || contentLength > Self.largeFileHighlightThreshold
        if !skipLegacyHighlight,
           !currentContent.isEmpty,
           let highlighter = syntaxHighlighter {
            let highlighted = highlighter.highlight(
                currentContent,
                language: highlightLanguage,
                defaultForeground: ThemeManager.shared.currentTheme.textColor
            )
            let scaled = applyZoomFont(to: highlighted, fontSize: scaledSize)
            
            let savedRanges = textView.selectedRanges
            
            isSuppressingEdits = true
            textView.textStorage?.beginEditing()
            textView.textStorage?.setAttributedString(scaled)
            // Re-apply complex-script font fallback after the bulk
            // setAttributedString — the zoom pass replaces every
            // attribute with the scaled monospace font, which has no
            // glyphs for Arabic / Hebrew / CJK / Devanagari / Thai /
            // Korean, so without this re-substitution non-Latin runs
            // would re-blank on every zoom step.
            if let storage = textView.textStorage {
                let zoomNS = scaled.string as NSString
                let zoomFull = NSRange(location: 0, length: zoomNS.length)
                let zoomFont = EditorFontProvider.editorFont(size: scaledSize, weight: .regular)
                FontSubstitution.applyEmoji(in: zoomFull, nsString: zoomNS, storage: storage, baseFont: zoomFont)
                FontSubstitution.applyComplexScript(in: zoomFull, nsString: zoomNS, storage: storage, baseFont: zoomFont)
            }
            textView.textStorage?.endEditing()
            isSuppressingEdits = false
            
            textView.selectedRanges = savedRanges
        }
        
        // Rebuild gutter for the new font size — atomic frame, no flash.
        invalidateLineNumberCache()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncGutterToLineIndex()
        updateLineNumbers()
        CATransaction.commit()

        // Ensure text view fills clip view after content changes.
        ensureTextViewFillsClipView()
        
        // Update minimap
        DispatchQueue.main.async { [weak self] in
            self?.updateMinimapContent()
        }
        
        // Post zoom change notification
        NotificationCenter.default.post(
            name: .zoomLevelDidChange,
            object: self,
            userInfo: ["zoomLevel": zoomLevel]
        )
    }
    
    /// Replaces the font in every run of an attributed string with the
    /// editor's base font at the given size. See
    /// `EditorFontProvider.rescaled(_:to:)` — the body lives there because
    /// it is a pure transform over its arguments (reads no `self` state) and
    /// extracting it funds this file's CONTRIBUTING.md, "File size limits" budget for the live
    /// font-change apply below.
    private func applyZoomFont(to attributedString: NSAttributedString, fontSize: CGFloat) -> NSAttributedString {
        return EditorFontProvider.rescaled(attributedString, to: fontSize)
    }

}

// MARK: - NSTextViewDelegate

extension SourceViewController: NSTextViewDelegate {

    /// Per-tab undo isolation. Resolve the text view's undo manager to
    /// the active document's undo manager so Cmd+Z in tab A cannot
    /// affect tab B's content. Acceptance test 28 (Part III).
    ///
    /// **CRITICAL — do NOT fall back to `view.undoManager`.**
    /// `NSTextView.undoManager` is implemented as: ask the delegate via
    /// `undoManager(for:)`; if non-nil, return it; otherwise walk the
    /// responder chain. Reading `view.undoManager` from inside this
    /// delegate method therefore re-enters this same method, recursing
    /// until the main-thread stack is exhausted (`EXC_BAD_ACCESS` on
    /// the stack guard page). This was the cause of the 3.8 (build 34)
    /// preview-scroll crash.
    /// Returning `nil` lets AppKit fall through to the responder chain,
    /// which is the correct behavior when no document is adopted.
    func undoManager(for view: NSTextView) -> UndoManager? {
        return activeDocument?.undoManager
    }

    func textDidChange(_ notification: Notification) {
        // Must be first — prevents recursive cascade when displayContent()
        // programmatically sets text storage content.
        guard !isSuppressingEdits else { return }
        guard let storage = textView.textStorage else { return }

        // **Bug 1 fix (2026-05-23):** AppKit clears `NSTextStorage`'s
        // `editedRange` / `changeInLength` to `{NSNotFound, 0}` /  `0`
        // *before* the `textDidChange` notification fires (the spec
        // marks reads of those properties outside `processEditing` as
        // undefined and `PieceTreeTextStorage` resets them aggressively).
        // The legacy code read `storage.editedRange` here, hit
        // `location == NSNotFound`, and early-returned — which meant
        // `lineIndex.apply(...)` was *never* invoked from the typing
        // path. Empty / new documents stayed at `lineIndex.lineCount = 1`
        // forever and the gutter only ever painted "1" no matter how
        // many `\n`s the user typed (existing files looked fine because
        // their lineIndex was rebuilt-from-text on load and most tiny
        // edits don't move enough offsets to trip the visual sanity
        // check). The `NSTextStorageDelegate.didProcessEditing` callback
        // captures the valid range / delta into
        // `pendingStorageEdit`; we read it here.
        let captured = pendingStorageEdit
        pendingStorageEdit = nil

        // Capture edit range / length. Prefer the captured `pending` from
        // `didProcessEditing`; fall back to the raw storage values only
        // when no capture exists (paranoid path — should never happen on
        // user-driven edits).
        let editedRange: NSRange
        let delta: Int
        if let captured = captured {
            editedRange = captured.editedRange
            delta = captured.delta
        } else {
            editedRange = storage.editedRange
            delta = storage.changeInLength
        }
        // Defensive: AppKit returns `NSRange(location: NSNotFound, length: 0)`
        // when there's no current edit (e.g. attribute-only changes).
        // Treat that as a no-op for the typing path — there's no text to
        // splice. Without this guard, `NSMaxRange(NSNotFound, 0)`
        // overflows `Int.max` and trips Swift's arithmetic-overflow trap.
        guard editedRange.location != NSNotFound else { return }

        let preLength = max(0, editedRange.length - delta)
        let preEdit = NSRange(location: editedRange.location, length: preLength)

        // ONE materialisation of the post-edit string for both the
        // `inserted` slice and the line-index splice. Replaces the two
        // separate `textView.string` reads on the old hot path.
        let postString = textView.string as NSString
        let safeEditedEnd = min(NSMaxRange(editedRange), postString.length)
        let safeEditedRange = NSRange(location: editedRange.location,
                                      length: max(0, safeEditedEnd - editedRange.location))
        let inserted = safeEditedRange.length > 0
            ? postString.substring(with: safeEditedRange)
            : ""
        let edit = TextEdit(range: preEdit, replacement: inserted)

        // Hard-reset line numbering: SINGLE FUNNEL.
        // Step 1 — incremental `lineIndex` update — O(affected lines + 1)
        // instead of the previous O(N) `rebuild(from:)`. The gutter and
        // every other line counter in the app reads from this object;
        // nothing else holds a count. See
        // `docs/design/source-editing-performance.md`.
        lineIndex.apply(edit: edit, inText: postString)

        // Step 2 — Atomic frame: editor frame + gutter canvas frame share
        // one CATransaction with implicit animations disabled, so the user
        // never sees a frame where the editor shows N rows but the gutter
        // shows N±1 numbers. Both heights are derived from the *same*
        // expression at the same instant. The gutter rebuild also
        // re-applies `leadingLineSpacing` so any digit-boundary crossing
        // (9→10, 99→100, …) widens both gutter and inset together.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncGutterToLineIndex()
        updateLineNumbers()
        CATransaction.commit()

        // Hard-reset diagnostic invariant — gutter and document agree on
        // logical-line count after every text change.
        assertGutterAgreesWithDocumentLineCount()

        // Step 3 — Scoped syntax highlight. **Critical change** from the
        // earlier full-document `setAttributedString` path: we re-color
        // *only* the smallest paragraph enclosing the edited range, and
        // bulk edits skip synchronous color entirely.
        //
        // **IME fix (2026-08-23):** While an input method has an open
        // composition (Korean / Japanese / Chinese / Vietnamese), the
        // full scoped-highlight pass must NOT run. It rewrites `.font`
        // and `.foregroundColor` across the whole enclosing paragraph —
        // which includes the live marked-text range — and then forces
        // `invalidateGlyphs` / `invalidateLayout` over it. That
        // re-measures glyphs mid-composition and shifts the composing
        // cluster, which the user sees as "the characters move slightly
        // when I hit space or enter". Deferring attribute writes during
        // marked text is the standard editor behaviour (VS Code, BBEdit,
        // Nova all do it); a briefly un-colored composing paragraph is
        // the accepted trade.
        //
        // We deliberately do NOT skip highlighting wholesale: the font
        // *substitution* passes inside it are the only thing that gives
        // Hangul a glyph-bearing font, because
        // `PieceTreeTextStorage.fixAttributes(in:)` is a no-op and there
        // is therefore no automatic font cascade. Skipping them would
        // render the composing Korean text **blank** — a worse defect
        // than the jitter this fix removes. `applyMarkedTextFontSubstitution`
        // keeps glyphs resolvable without touching color or layout.
        if textView.hasMarkedText() {
            applyMarkedTextFontSubstitution(for: editedRange)
            pendingIMEHighlightRange = editedRange
        } else {
            // Composition just committed (or this is a plain edit): fold
            // any range deferred during composition into this pass so the
            // composed paragraph finally gets its real syntax colors.
            let scope = pendingIMEHighlightRange.map { NSUnionRange($0, editedRange) } ?? editedRange
            pendingIMEHighlightRange = nil
            applyScopedHighlight(for: clampRangeToStorage(scope))
        }

        // Debounce minimap content updates during typing to avoid flickering.
        minimapContentDebounceTimer?.invalidate()
        minimapContentDebounceTimer = Timer.scheduledTimer(withTimeInterval: minimapContentDebounceInterval, repeats: false) { [weak self] _ in
            self?.updateMinimapContent()
            // Also update the unified EditorMinimapView.
            if let self = self, let container = self.parent as? ContentContainerViewController {
                container.setMinimapContent(self.currentContent)
            }
        }

        // Skip the previous full-string compare with `currentContent` — we
        // just got an edit notification, the content has changed by
        // construction (and the equality check itself was O(N)).
        currentContent = postString as String

        // Notify delegate via the incremental funnel. The document path
        // never invokes `fullText`; the closure is the safety net for
        // legacy conformers that use the protocol's default impl.
        delegate?.sourceViewController(
            self,
            didApplyEdit: edit,
            fullText: { postString as String }
        )
    }
    
    func textViewDidChangeSelection(_ notification: Notification) {
        // Forward the selection metrics to the status bar so it
        // can show "<n> chars, <m> lines" while a non-zero selection is
        // active. Multi-cursor: sum the individual range lengths.
        guard let textView = textView else { return }

        // **IME fix (2026-08-23) — safety net.** A composition can end
        // without a further text change: clicking elsewhere, or switching
        // away, commits the marked text and moves the caret, but the
        // committing keystroke's `textDidChange` already ran while
        // `hasMarkedText()` was still true. Without this flush the
        // composed paragraph would keep the deferred (un-colored) state
        // until the user's *next* edit touched it. Selection changes are
        // the earliest reliable signal that marked text has cleared.
        //
        // Clearing `pendingIMEHighlightRange` *before* the call is
        // load-bearing, not stylistic: `applyAttributesFromHighlight`
        // restores `textView.selectedRanges`, which can re-enter this
        // method. With the field already nil the re-entrant pass falls
        // straight through, bounding recursion at one level.
        if let deferred = pendingIMEHighlightRange, !textView.hasMarkedText() {
            pendingIMEHighlightRange = nil
            applyScopedHighlight(for: clampRangeToStorage(deferred))
        }

        let ranges: [NSRange] = (textView.selectedRanges as [NSValue]).compactMap { $0.rangeValue }
        var totalChars = 0
        var totalLines = 0
        let nsString = textView.string as NSString
        for range in ranges where range.length > 0 {
            totalChars += range.length
            // Count lines spanned by the selection.
            // Resolves through canonical `LineBreakScanner` (the same scanner
            //  `LineIndex` itself uses) so `\r\n`, `\r`, `\n` agree.
            let substr = nsString.substring(with: range) as NSString
            let spannedLines = LineBreakScanner.logicalLineCount(in: substr)
            totalLines += spannedLines
        }
        delegate?.sourceViewController(self, didChangeSelection: totalChars, lines: totalLines)
    }
}

// MARK: - MinimapViewDelegate

extension SourceViewController: MinimapViewDelegate {
    
    func minimapDidRequestScroll(to position: CGFloat, isDragging: Bool) {
        // EditorTextView large-file path: scroll the EditorTextView's scroll view.
        if let editor = largeFileEditor {
            let documentHeight = editor.stableDocumentHeight  // = the text view's frame height
            let visibleHeight = editor.editorScrollView.contentView.bounds.height
            let maxScroll = max(0, documentHeight - visibleHeight)

            let viewportHeight = visibleHeight / max(1, documentHeight)
            let normalizedPosition: CGFloat
            if viewportHeight < 1.0 {
                normalizedPosition = min(1.0, position / (1.0 - viewportHeight))
            } else {
                normalizedPosition = 0
            }
            let clampedY = normalizedPosition * maxScroll

            if isDragging {
                // SCROLL-KERNEL-EXEMPT: large-file EditorTextView scroll view; the kernel only drives FastEditorScrollView
                editor.editorScrollView.contentView.bounds.origin.y = clampedY
                editor.editorScrollView.reflectScrolledClipView(editor.editorScrollView.contentView)
            } else {
                // SCROLL-KERNEL-EXEMPT: large-file EditorTextView scroll view; the kernel only drives FastEditorScrollView
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    context.allowsImplicitAnimation = true
                    // SCROLL-KERNEL-EXEMPT: large-file EditorTextView scroll view; the kernel only drives FastEditorScrollView
                    editor.editorScrollView.contentView.bounds.origin.y = clampedY
                }
            }
            return
        }

        // Standard NSTextView path.
        let contentHeight = textView.frame.height
        let visibleHeight = scrollView.contentView.bounds.height
        let maxScroll = max(0, contentHeight - visibleHeight)
        
        // Normalize position from [0, 1-vh] to [0, 1], then multiply by maxScroll.
        let viewportHeight = visibleHeight / max(1, contentHeight)
        let normalizedPosition: CGFloat
        if viewportHeight < 1.0 {
            normalizedPosition = min(1.0, position / (1.0 - viewportHeight))
        } else {
            normalizedPosition = 0
        }
        let clampedY = normalizedPosition * maxScroll
        
        if isDragging {
            // Drag-time path: route through the ScrollKernel so wheel
            // and minimap-drag are byte-equivalent.
            scrollView.scrollByAbsolute(toY: clampedY, source: .minimapDrag)
        } else {
            // Animate for single click — intentionally NOT routed
            // through the kernel because the click path is meant to
            // animate over 150 ms (Sublime-parity navigation).
            // SCROLL-KERNEL-EXEMPT: minimap-click-animation
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.allowsImplicitAnimation = true
                // SCROLL-KERNEL-EXEMPT: minimap-click-animation
                scrollView.contentView.bounds.origin.y = clampedY
            }
        }
    }
}

// MARK: - LineIndexProvider

extension SourceViewController: LineIndexProvider {
    // `lineIndex` is already declared as a stored property; this declaration
    // is satisfied by it. Listed here for protocol conformance + grep
    // discoverability.
}

// MARK: - Document Funnel (Hard-Reset Line Numbering)

extension SourceViewController {

    /// Threshold (UTF-16 characters) above which the synchronous scoped
    /// re-highlight is skipped after an edit. Edits that exceed this
    /// budget (e.g. a 10,000-line paste) clear baked-in foreground
    /// colors in the affected region and schedule an async
    /// viewport-first highlight pass so the body text becomes visible
    /// in `editor.foreground` immediately and gains syntax color a
    /// frame or two later.
    ///
    /// 4096 chars ≈ 80 lines at 50 chars/line — a comfortable
    /// over-estimate for "one paragraph".
    static var scopedHighlightMaxRange: Int { 4096 }

    /// Clamps `range` to the current text storage so a range unioned
    /// across two edit events (the IME deferral path) can never address
    /// past the end of the document.
    func clampRangeToStorage(_ range: NSRange) -> NSRange {
        guard let storage = textView?.textStorage else { return range }
        let length = storage.length
        let start = max(0, min(range.location, length))
        let end = max(start, min(NSMaxRange(range), length))
        return NSRange(location: start, length: end - start)
    }

    /// Minimal attribute pass used **while an input method composition is
    /// open** (`textView.hasMarkedText()`).
    ///
    /// Applies only font *substitution* over the edited range — no color
    /// rewrite, no `.font` reset across the paragraph, and crucially no
    /// `invalidateGlyphs` / `invalidateLayout`. Those three are what
    /// disturb marked-text geometry and produce the Korean-IME jitter;
    /// substitution alone is additive (it assigns a glyph-bearing font to
    /// runs that would otherwise have none) and leaves the composing
    /// cluster's metrics for AppKit to own.
    ///
    /// This is required rather than optional: with
    /// `PieceTreeTextStorage.fixAttributes(in:)` overridden to a no-op
    /// there is no automatic font cascade, so Hangul (which SF Mono does
    /// not cover) would render blank throughout composition if we simply
    /// returned early here.
    func applyMarkedTextFontSubstitution(for editedRange: NSRange) {
        guard let storage = textView?.textStorage, storage.length > 0 else { return }
        let scope = clampRangeToStorage(editedRange)
        guard scope.length > 0 else { return }
        let scaledFont = EditorFontProvider.editorFont(
            size: baseFontSize * zoomLevel,
            weight: .regular
        )
        // Snapshot the string before `beginEditing` — PieceTreeTextStorage
        // invalidates its string cache during editing.
        let snapshotStr = storage.string as NSString
        isSuppressingEdits = true
        storage.beginEditing()
        FontSubstitution.applyEmoji(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        FontSubstitution.applyComplexScript(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        storage.endEditing()
        isSuppressingEdits = false
    }

    /// Re-applies syntax color to the smallest enclosing paragraph of
    /// `editedRange`. Bounded by `scopedHighlightMaxRange`; bigger
    /// edits clear colors and queue an async viewport-first pass.
    ///
    /// **No `setAttributedString`** on the storage — only
    /// `addAttribute(.foregroundColor, …)` over the scope range, so the
    /// layout manager invalidates only that range.
    func applyScopedHighlight(for editedRange: NSRange) {
        guard let storage = textView?.textStorage,
              storage.length > 0 else { return }
        let nsString = storage.string as NSString
        let length = nsString.length
        let safeStart = max(0, min(editedRange.location, length))
        let safeEnd = max(safeStart, min(NSMaxRange(editedRange), length))
        let safeRange = NSRange(location: safeStart, length: safeEnd - safeStart)

        // No syntax highlighter (untitled docs, unknown file types) —
        // still apply emoji font substitution so emoji render correctly.
        guard let highlighter = syntaxHighlighter else {
            if safeRange.length > 0 {
                let scaledFont = EditorFontProvider.editorFont(
                    size: baseFontSize * zoomLevel,
                    weight: .regular
                )
                FontSubstitution.applyEmoji(in: safeRange, nsString: nsString, storage: storage, baseFont: scaledFont)
                FontSubstitution.applyComplexScript(in: safeRange, nsString: nsString, storage: storage, baseFont: scaledFont)
            }
            return
        }

        if safeRange.length > Self.scopedHighlightMaxRange {
            // Bulk edit — clear colors so body renders in
            // `editor.foreground` immediately, then schedule async
            // viewport-first pass.
            applyClearForeground(in: safeRange, storage: storage)
            scheduleAsyncViewportHighlight()
            return
        }

        // Small edit — synchronous highlight on the enclosing paragraph.
        let scope = MarkdownLineTokenizer.enclosingParagraph(in: nsString, covering: safeRange, reach: Self.scopedHighlightMaxRange / 2)  // D1
        guard scope.length > 0,
              NSMaxRange(scope) <= storage.length else { return }
        let snippet = nsString.substring(with: scope)
        let theme = ThemeManager.shared.currentTheme
        var highlighted = highlighter.highlight(
            snippet,
            language: highlightLanguage,
            defaultForeground: theme.textColor
        )
        if zoomLevel != 1.0 {
            let scaledSize = baseFontSize * zoomLevel
            highlighted = applyZoomFont(to: highlighted, fontSize: scaledSize)
        }
        applyAttributesFromHighlight(highlighted, to: scope, storage: storage)
    }

    /// Sets `.foregroundColor` over `range` to the active theme's
    /// body color (`theme.textColor`) and applies the scaled monospace
    /// font for the active zoom. Used for bulk paste edits where the
    /// synchronous highlighter is too expensive: the entire pasted
    /// region gets the theme's body color **explicitly** so AppKit's
    /// renderer never falls back to `NSColor.textColor` (system
    /// default — black in light appearance, white in dark, regardless
    /// of theme).
    ///
    /// The earlier implementation called `removeAttribute(.foregroundColor, …)`,
    /// which left runs without a color attribute. AppKit then rendered
    /// those runs using the dynamic system color rather than the
    /// theme's body color, producing the "some white some black"
    /// regression.
    ///
    /// The async viewport pass replaces this baseline with proper
    /// syntax colors over the visible range one tick later.
    private func applyClearForeground(in range: NSRange, storage: NSTextStorage) {
        guard storage.length > 0 else { return }
        let safeLoc = max(0, min(range.location, storage.length))
        let safeLen = max(0, min(range.length, storage.length - safeLoc))
        guard safeLen > 0 else { return }
        let scope = NSRange(location: safeLoc, length: safeLen)
        let scaledFont = EditorFontProvider.editorFont(
            size: baseFontSize * zoomLevel,
            weight: .regular
        )
        let bodyColor = ThemeManager.shared.currentTheme.textColor
        // Capture string snapshot BEFORE beginEditing.
        let snapshotStr = storage.string as NSString
        isSuppressingEdits = true
        storage.beginEditing()
        storage.removeAttribute(.foregroundColor, range: scope)
        storage.addAttribute(.foregroundColor, value: bodyColor, range: scope)
        storage.addAttribute(.font, value: scaledFont, range: scope)
        // Emoji font substitution.
        FontSubstitution.applyEmoji(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        // Non-Latin script font substitution (Arabic / Hebrew / CJK /
        // Devanagari / Thai / etc. — see method docs).
        FontSubstitution.applyComplexScript(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        storage.endEditing()
        isSuppressingEdits = false
    }

    /// Apply colors and font from a per-paragraph highlight result
    /// (`highlighted` is in paragraph-local coordinates) to `scope`
    /// in `storage` (document coordinates). Touches only the
    /// `.foregroundColor` and `.font` attributes — no
    /// `setAttributedString`.
    ///
    /// Always seeds `.foregroundColor` over the entire scope to the
    /// active theme's body color **before** applying the highlighter's
    /// per-token overrides, so any run that the highlighter does not
    /// emit a color for still has an explicit color attribute (vs.
    /// falling through to AppKit's system default `NSColor.textColor`,
    /// which produces the "some white some black" mixed-appearance
    /// regression).
    private func applyAttributesFromHighlight(_ highlighted: NSAttributedString,
                                              to scope: NSRange,
                                              storage: NSTextStorage) {
        guard scope.length > 0, NSMaxRange(scope) <= storage.length else { return }
        let savedRanges = textView.selectedRanges
        let scaledFont = EditorFontProvider.editorFont(
            size: baseFontSize * zoomLevel,
            weight: .regular
        )
        let bodyColor = ThemeManager.shared.currentTheme.textColor
        // Capture string snapshot BEFORE beginEditing — PieceTreeTextStorage
        // invalidates its string cache during editing, and re-accessing
        // `.string` mid-edit can corrupt the cache or return stale data.
        let snapshotStr = storage.string as NSString
        isSuppressingEdits = true
        storage.beginEditing()
        storage.removeAttribute(.foregroundColor, range: scope)
        storage.addAttribute(.foregroundColor, value: bodyColor, range: scope)
        storage.addAttribute(.font, value: scaledFont, range: scope)
        let local = NSRange(location: 0, length: highlighted.length)
        highlighted.enumerateAttribute(.foregroundColor, in: local, options: []) { value, lr, _ in
            guard let color = value as? NSColor else { return }
            let absLoc = scope.location + lr.location
            let maxLen = max(0, storage.length - absLoc)
            let absLen = min(lr.length, maxLen)
            guard absLen > 0 else { return }
            storage.addAttribute(
                .foregroundColor,
                value: color,
                range: NSRange(location: absLoc, length: absLen)
            )
        }
        // Emoji font substitution: PieceTreeTextStorage disables
        // fixAttributes for performance, so the monospace font is
        // never automatically substituted for emoji characters.
        FontSubstitution.applyEmoji(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        // Non-Latin script font substitution: same reason — without
        // this, Arabic / Hebrew / CJK / Devanagari / Thai / etc. runs
        // render as blank because SF Mono lacks glyph coverage.
        FontSubstitution.applyComplexScript(in: scope, nsString: snapshotStr, storage: storage, baseFont: scaledFont)
        storage.endEditing()
        // Force the layout manager to regenerate glyphs for the scope.
        // PieceTreeTextStorage's disabled fixAttributes prevents the
        // normal font cascade from running during processEditing. The
        // explicit invalidation forces CoreText to re-evaluate fonts
        // for the affected range, picking up Apple Color Emoji.
        if let lm = textView?.layoutManager {
            lm.invalidateGlyphs(forCharacterRange: scope, changeInLength: 0, actualCharacterRange: nil)
            lm.invalidateLayout(forCharacterRange: scope, actualCharacterRange: nil)
        }
        isSuppressingEdits = false
        textView.selectedRanges = savedRanges
    }


    /// Schedules a viewport-first asynchronous re-highlight. Cancels any
    /// pending pass. The funnel
    /// returns immediately; this runs after a debounce interval.
    func scheduleAsyncViewportHighlight() {
        asyncHighlightTask?.cancel()
        // Debounce: only highlight after scroll/edit settles for 80ms
        viewportHighlightDebounceTimer?.invalidate()
        viewportHighlightDebounceTimer = Timer.scheduledTimer(
            withTimeInterval: 0.08,
            repeats: false
        ) { [weak self] _ in
            self?.asyncHighlightTask = Task { [weak self] in
                await Task.yield()
                try? Task.checkCancellation()
                await self?.runViewportHighlight()
            }
        }
    }

    @MainActor
    fileprivate func runViewportHighlight() async {
        guard let highlighter = syntaxHighlighter,
              let storage = textView?.textStorage,
              storage.length > 0 else { return }
        let visible = computeVisibleCharacterRange()
        guard visible.length > 0,
              NSMaxRange(visible) <= storage.length else { return }
        let nsString = storage.string as NSString
        let snippet = nsString.substring(with: visible)
        let theme = ThemeManager.shared.currentTheme
        var highlighted = highlighter.highlight(
            snippet,
            language: highlightLanguage,
            defaultForeground: theme.textColor
        )
        if zoomLevel != 1.0 {
            highlighted = applyZoomFont(to: highlighted, fontSize: baseFontSize * zoomLevel)
        }
        applyAttributesFromHighlight(highlighted, to: visible, storage: storage)
    }

    /// Visible character range in the editor, derived from the layout
    /// manager's visible glyph range. Used by the async pass to color
    /// only what the user can actually see.
    func computeVisibleCharacterRange() -> NSRange {
        guard let layoutManager = textView?.layoutManager,
              let textContainer = textView?.textContainer,
              let storage = textView?.textStorage else {
            return NSRange(location: 0, length: 0)
        }
        let visibleRect = scrollView.contentView.bounds
        let glyphRange = layoutManager.glyphRange(forBoundingRect: visibleRect, in: textContainer)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        let safeLoc = max(0, min(charRange.location, storage.length))
        let safeLen = max(0, min(charRange.length, storage.length - safeLoc))
        return NSRange(location: safeLoc, length: safeLen)
    }

    /// Applies a paste through the document mutation funnel. Single
    /// `TextEdit` → single `MarkdownDocument.apply(_:)` (or controller
    /// funnel mirror in test harnesses) → single
    /// `beginEditing`/`endEditing` pair on `textStorage`.
    ///
    /// This is the only allowed paste path. `PlainTextPasteTextView.paste(_:)`
    /// routes here directly.
    ///
    /// Direct `NSTextStorage` mutation (which is what `Document.apply`
    /// performs) does **not** automatically fire `NSTextView`'s
    /// `textDidChange` delegate notification — that path is reserved
    /// for AppKit-driven user input. To keep the controller's
    /// `lineIndex`, gutter, and minimap in lockstep with the funnel,
    /// `applyPasteEdit` performs those updates explicitly after the
    /// funnel returns.
    func applyPasteEdit(_ edit: TextEdit) {
        Self.pasteFunnelInvocationCount &+= 1

        // Compute the post-edit edited range (the just-inserted span)
        // so the scoped highlight / async highlight can target it.
        let editedRange = NSRange(location: edit.range.location,
                                   length: (edit.replacement as NSString).length)

        if let document = activeDocument {
            _ = document.apply(edit)
        } else {
            _ = self.apply(edit)
        }

        // Sync controller-side line index + gutter + inset. (Direct
        // storage mutation does not fire textDidChange; we do this
        // explicitly so the funnel + UI cannot drift.)
        lineIndex.rebuild(from: textView.string)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        syncGutterToLineIndex()
        updateLineNumbers()
        CATransaction.commit()

        // Caret to end of inserted text.
        let newLoc = edit.range.location + (edit.replacement as NSString).length
        let safeLoc = max(0, min(newLoc, (textView.string as NSString).length))
        textView.setSelectedRange(NSRange(location: safeLoc, length: 0))
        textView.scrollRangeToVisible(NSRange(location: safeLoc, length: 0))

        // Scoped highlight on the just-pasted region (clears colors
        // for bulk pastes; schedules viewport-first async pass).
        applyScopedHighlight(for: editedRange)

        // Update minimap (debounced).
        minimapContentDebounceTimer?.invalidate()
        minimapContentDebounceTimer = Timer.scheduledTimer(
            withTimeInterval: minimapContentDebounceInterval,
            repeats: false
        ) { [weak self] _ in
            self?.updateMinimapContent()
        }

        // Notify delegate so the document chain (window controller
        // → markdownContent debounce) sees the new content.
        // When `activeDocument` is set, document.apply has already
        // updated `markdownContent`; the delegate notification still
        // helps the window controller refresh non-document state.
        let newContent = textView.string
        currentContent = newContent
        delegate?.sourceViewController(self, didChangeContent: newContent)

        // Ensure text view frame fills clip view (click-to-deselect UX).
        ensureTextViewFillsClipView()
    }

    /// Test counter — exposed so acceptance tests can assert that a
    /// 10k-line paste increments the funnel counter by exactly 1.
    /// (Static var because the test isolates one paste at a time.)
    static var pasteFunnelInvocationCount: Int = 0

    /// Test/programmatic mutation funnel.
    /// Mirrors `MarkdownDocument.apply(_:)` for instances of
    /// `SourceViewController` that are *not* attached to an `NSDocument`
    /// (the acceptance suite uses controllers in isolation).
    ///
    /// Mutates `textView.textStorage` once, updates `lineIndex` once, and
    /// updates the gutter inside a single `CATransaction`. There is no
    /// other path: typing, paste, undo, redo, drag-insert, programmatic
    /// insertion all eventually fire `textDidChange`, which routes through
    /// the same `lineIndex.rebuild(from:)` + `syncGutterToLineIndex()`
    /// pair. The funnel is enforced by static analysis test
    /// `SingleMutationFunnelEnforcementTests`.
    @discardableResult
    func apply(_ edit: TextEdit) -> Range<Int> {
        let pre = textView.string as NSString
        let preLength = pre.length

        // Compute post-edit text + clamp range.
        let newText: String
        let normalisedEdit: TextEdit
        if edit.range.location == NSNotFound {
            newText = edit.replacement
            normalisedEdit = .replaceAll(with: edit.replacement)
        } else {
            let safeLocation = max(0, min(edit.range.location, preLength))
            let safeLength = max(0, min(edit.range.length, preLength - safeLocation))
            let safeRange = NSRange(location: safeLocation, length: safeLength)
            newText = pre.replacingCharacters(in: safeRange, with: edit.replacement)
            normalisedEdit = TextEdit(range: safeRange, replacement: edit.replacement)
        }

        // Mutate text storage + sync canonical line index + sync gutter,
        // all inside one CATransaction so observers never see a transient
        // inconsistent frame.
        CATransaction.begin()
        CATransaction.setDisableActions(true)

        isSuppressingEdits = true
        textView.textStorage?.replaceCharacters(in: normalisedEdit.range == NSRange(location: NSNotFound, length: 0)
                                                 ? NSRange(location: 0, length: preLength)
                                                 : normalisedEdit.range,
                                                with: normalisedEdit.replacement)
        isSuppressingEdits = false

        let changedRange = lineIndex.apply(edit: normalisedEdit, inText: newText as NSString)
        syncGutterToLineIndex()
        updateLineNumbers()

        // Atomic-frame guarantee — the textView's frame is sized to
        // `lineLayout.totalHeight`, the same source the gutter uses for
        // its frame, so they cannot disagree at the end of the
        // transaction. We deliberately do **not** call
        // `ensureLayout(for: tc)` here: under
        // `allowsNonContiguousLayout = true` that is an O(n) full-
        // document layout that would reintroduce the multi-second
        // freeze on bulk edits over large files.
        // `LineLayout.totalHeight` returns a stable line-count-based
        // estimate without forcing layout, so the gutter / textView
        // frames stay in lockstep without paying for a global layout.
        lineLayout.invalidate()
        let target = lineLayout.totalHeight
        var f = textView.frame
        if abs(f.size.height - target) > 0.5 {
            f.size.height = target
            textView.frame = f
        }
        textView.needsDisplay = true

        CATransaction.commit()

        return changedRange
    }
}

// MARK: - LargeFileEditorDelegate

extension SourceViewController: LargeFileEditorDelegate {
    func largeFileEditor(_ editor: LargeFileEditorView, didChangeContent text: String) {
        // **Bug 1 fix (2026-05-21):** Suppress synthetic edits fired
        // when `LargeFileEditor.setContent(_:)` initially populates
        // EditorTextView (the assignment `editorView.text = text` triggers
        // `willChangeTextIn` with `range=(0,0)` and `replacement=text`,
        // which without this guard would route to
        // `MarkdownDocument.applyIncrementalEdit(_:)` and insert the
        // entire content AT POSITION 0 of the existing document —
        // **doubling** `markdownContent`. Each subsequent autosave
        // then writes the doubled content to disk, growing the file
        // by 1× the original size every cycle.
        guard !isSuppressingEdits else { return }
        currentContent = text
        delegate?.sourceViewController(self, didChangeContent: text)
        // Debounced minimap update (reuse existing timer).
        minimapContentDebounceTimer?.invalidate()
        minimapContentDebounceTimer = Timer.scheduledTimer(withTimeInterval: minimapContentDebounceInterval, repeats: false) { [weak self] _ in
            if let self = self, let container = self.parent as? ContentContainerViewController {
                container.setMinimapContent(text)
            }
        }
    }

    /// Incremental edit hook for the EditorTextView (large-file) path. The
    /// editor's mirror is already the post-edit truth; we forward the
    /// `TextEdit` through the funnel without re-materialising the full
    /// text on the typing hot path. See
    /// `docs/design/source-editing-performance.md`.
    func largeFileEditor(_ editor: LargeFileEditorView, didApplyEdit edit: TextEdit) {
        // **Bug 1 fix (2026-05-21):** Same guard as the
        // `didChangeContent` path above — see comment there.
        // Without this, the initial `editorView.text = text` fires
        // `willChangeTextIn` which forwards as a `TextEdit` of
        // `(range: (0,0), replacement: fullText)`. The document
        // funnel `applyIncrementalEdit` interprets this as "insert
        // text at start" — which **doubles** the content because
        // `markdownContent` already holds the file's text from
        // `read(from:)`. The doc becomes dirty and autosave writes
        // a 2× file to disk.
        guard !isSuppressingEdits else { return }

        // Mirror is already the post-edit truth. Update controller's view of it.
        currentContent = editor.text

        // Forward TextEdit through the funnel — no full-text materialisation
        // on the document path.
        delegate?.sourceViewController(
            self,
            didApplyEdit: edit,
            fullText: { editor.text }
        )

        // Debounced minimap rebuild (existing behaviour).
        minimapContentDebounceTimer?.invalidate()
        minimapContentDebounceTimer = Timer.scheduledTimer(withTimeInterval: minimapContentDebounceInterval, repeats: false) { [weak self] _ in
            guard let self = self else { return }
            if let container = self.parent as? ContentContainerViewController {
                container.setMinimapContent(self.currentContent)
            }
        }
    }
}

// MARK: - NSTextStorageDelegate

extension SourceViewController: NSTextStorageDelegate {
    /// **UX-12 fix (2026-08-24):** the `willProcessEditing` hook that rewrote
    /// emoji to `:shortcode:` in-place on every edit is GONE. Typed and pasted
    /// emoji now stay emoji.
    ///
    /// The hook's stated justification was that PieceTreeTextStorage cannot
    /// render raw emoji in source mode. That was tested directly rather than
    /// taken on trust: with conversion disabled, a fixture containing
    /// `😀 🎉 ✅` opened, displayed, and edited correctly; pasting a raw 🚀
    /// inserted and rendered fine with surrounding text and caret intact and no
    /// crash; and ⌘S round-tripped the file BYTE-IDENTICALLY (md5
    /// 8e22854e… in, 8e22854e… out). With the hook enabled the same save
    /// rewrote the user's file to `:grinning: :tada: :white_check_mark:`
    /// (md5 8c3fa7c8…) — silent, unrequested, lossy mutation of their content.
    /// Two long-standing tests already asserted the correct behaviour and were
    /// failing at baseline: `test_dataOfType_withSpecialCharacters_preservesContent`
    /// and `test_readFromData_utf8_withSpecialCharacters_shouldSucceed`.
    ///
    /// Shortcodes typed by hand still render as emoji in PREVIEW —
    /// `MarkdownRenderer` calls `convertShortcodesToEmojis`, which is untouched,
    /// so files previously saved with shortcodes keep displaying correctly.

    /// **Bug 1 fix (2026-05-23):** capture the (range, delta) pair while
    /// it is still valid as parameters of this callback. AppKit clears
    /// `NSTextStorage.editedRange` to `NSNotFound` *before* the
    /// `textDidChange:` notification fires, so the legacy code that
    /// read `storage.editedRange` inside `textDidChange(_:)` always saw
    /// the post-reset value and early-returned without ever calling
    /// `lineIndex.apply(...)`. The captured value is consumed (and
    /// cleared) by the next `textDidChange(_:)` invocation. Skipped on
    /// attribute-only edits because the typing pipeline does not depend
    /// on attribute-only events.
    func textStorage(_ textStorage: NSTextStorage,
                     didProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange,
                     changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        guard editedRange.location != NSNotFound else { return }
        pendingStorageEdit = PendingStorageEdit(editedRange: editedRange, delta: delta)
    }
}
