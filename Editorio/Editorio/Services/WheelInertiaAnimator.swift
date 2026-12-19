//
//  WheelInertiaAnimator.swift
//  Editorio
//
//  Created on 2026-05-15 (Wheel Scroll Inertia —
//  the Sublime-Smoothness pass).
//
//  Discrete-wheel interpolation layer that sits on top of the
//  `ScrollKernel` (`FastEditorScrollView.scrollBy(deltaY:source:)`).
//
//  Each discrete-wheel notch sets a *target* offset; a display-link-
//  driven animator eases the *current* offset toward the target via
//  an exponential decay with a user-tunable time constant. The kernel
//  is called once per display refresh while the animator runs, with a
//  small per-frame delta — matching the trackpad path's natural cadence.
//  Measurements of discrete wheel events motivated this layer; the
//  animator funnels every scroll through the ScrollKernel.
//
//  Trackpad / Magic Mouse precise events bypass this animator
//  entirely; AppKit's pipeline already produces continuous deltas.
//

import Cocoa
import QuartzCore

// MARK: - AnyDisplayLink

/// Cross-OS-version display-link wrapper. macOS 14+ exposes
/// `CADisplayLink` via `NSView.displayLink(target:selector:)`; macOS 13
/// has only `CVDisplayLink`. This type unifies the two so the
/// animator's logic is OS-version-agnostic.
///
/// The wrapper guarantees:
///   * `start()` resumes ticks; `invalidate()` permanently stops them.
///   * The provided closure is invoked on the **main thread** with the
///     timestamp of the current frame (in `CFTimeInterval` seconds
///     since process start). `CVDisplayLink`'s native callback runs
///     on a background thread; the wrapper marshals to main.
///   * `frameDuration` reports the display's current refresh interval
///     (~16.67 ms at 60 Hz, ~8.33 ms at 120 Hz, queried lazily).
///
/// The wrapper does not retain any view; lifetime is owned by the
/// animator. Use `invalidate()` from `deinit`.
@MainActor
final class AnyDisplayLink {

    /// Tick callback. Receives the frame's timestamp.
    private let onTick: @MainActor (CFTimeInterval) -> Void

    /// macOS 14+: a `CADisplayLink`-backed implementation. Stored as
    /// `Any` so the file compiles on the macOS 13 deployment target.
    private var caLink: Any?

    /// macOS 13: a `CVDisplayLink`-backed implementation.
    private var cvLink: CVDisplayLink?

    /// Cached frame duration in seconds. Refreshed on `start()`.
    private(set) var frameDuration: CFTimeInterval = 1.0 / 60.0

    /// True if the link has been invalidated and must not be restarted.
    private var isInvalidated: Bool = false

    /// Test instrumentation — number of `onTick` invocations since the
    /// last `start()`.
    var tickCount: Int = 0

    /// Test instrumentation — true while the link is live.
    var isRunning: Bool = false

    init(onTick: @escaping @MainActor (CFTimeInterval) -> Void) {
        self.onTick = onTick
    }

    deinit {
        // `invalidate()` must be safe to call from any thread for
        // CVDisplayLink — the underlying C API is thread-safe. The
        // CADisplayLink path is main-actor-isolated; we rely on the
        // owner having called `invalidate()` from main before deinit.
        cvLink.map { CVDisplayLinkStop($0) }
    }

    func start() {
        guard !isInvalidated else { return }
        guard !isRunning else { return }
        isRunning = true
        tickCount = 0
        if #available(macOS 14.0, *) {
            startCALink()
        } else {
            startCVLink()
        }
    }

    func invalidate() {
        isInvalidated = true
        isRunning = false
        if #available(macOS 14.0, *) {
            stopCALink()
        }
        if let cv = cvLink {
            CVDisplayLinkStop(cv)
        }
        cvLink = nil
        caLink = nil
    }

    // MARK: - macOS 14+ (CADisplayLink)

    @available(macOS 14.0, *)
    private func startCALink() {
        // `NSScreen.displayLink(target:selector:)` is the macOS 14
        // entry point. We don't have a target view here, but a screen
        // is enough for the editor's scroll context.
        let screen = NSScreen.main ?? NSScreen.screens.first
        guard let screen else { return }
        let link = screen.displayLink(target: self, selector: #selector(caTick(_:)))
        link.preferredFrameRateRange = .default
        link.add(to: .main, forMode: .common)
        caLink = link
        // Refresh the frame-duration estimate.
        // `targetTimestamp - timestamp` is the next-frame interval.
        // Until the first tick fires we use the screen's reported rate.
        let refresh = screen.maximumFramesPerSecond
        if refresh > 0 {
            frameDuration = 1.0 / CFTimeInterval(refresh)
        }
    }

    @available(macOS 14.0, *)
    private func stopCALink() {
        guard let link = caLink as? CADisplayLink else { return }
        link.invalidate()
    }

    @available(macOS 14.0, *)
    @objc private func caTick(_ sender: CADisplayLink) {
        guard isRunning, !isInvalidated else { return }
        // Refresh frame duration each tick; ProMotion can change rate.
        let dur = sender.targetTimestamp - sender.timestamp
        if dur > 0, dur.isFinite {
            frameDuration = dur
        }
        tickCount &+= 1
        onTick(sender.timestamp)
    }

    // MARK: - macOS 13 (CVDisplayLink)

    private func startCVLink() {
        var link: CVDisplayLink?
        let createStatus = CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard createStatus == kCVReturnSuccess, let link = link else { return }
        cvLink = link

        // Estimate frame duration from the link's nominal output period.
        let period = CVDisplayLinkGetNominalOutputVideoRefreshPeriod(link)
        if period.timeValue > 0 {
            frameDuration = CFTimeInterval(period.timeValue) / CFTimeInterval(period.timeScale)
        }

        let opaque = Unmanaged.passUnretained(self).toOpaque()
        CVDisplayLinkSetOutputCallback(link, { (_, inNow, _, _, _, displayLinkContext) -> CVReturn in
            guard let ctx = displayLinkContext else { return kCVReturnSuccess }
            let me = Unmanaged<AnyDisplayLink>.fromOpaque(ctx).takeUnretainedValue()
            // Marshal to main; CVDisplayLink callbacks fire on a
            // dedicated high-priority thread.
            let timestamp = CFTimeInterval(inNow.pointee.videoTime) / CFTimeInterval(inNow.pointee.videoTimeScale)
            DispatchQueue.main.async {
                me.cvTick(timestamp: timestamp)
            }
            return kCVReturnSuccess
        }, opaque)
        CVDisplayLinkStart(link)
    }

    private func cvTick(timestamp: CFTimeInterval) {
        guard isRunning, !isInvalidated else { return }
        tickCount &+= 1
        onTick(timestamp)
    }
}

// MARK: - WheelInertiaAnimator

/// Discrete-wheel interpolation layer. See file header.
///
/// The animator owns one `AnyDisplayLink`. The link is started on
/// `enqueue(deltaY:)` and stopped automatically when `currentY` is
/// within 0.5 pt of `targetY` — no CPU cost when idle.
///
/// All state mutation is main-actor-isolated; the display-link
/// callback is marshalled to main before invoking `tick`.
@MainActor
final class WheelInertiaAnimator {

    /// Where the visible scroll position is right now.
    private(set) var currentY: CGFloat = 0

    /// Where the user wants us to be (sum of all queued wheel notches).
    private(set) var targetY: CGFloat = 0

    /// Last frame's `currentY`, used to compute per-frame Δ for
    /// `scrollBy`.
    private var lastFrameY: CGFloat = 0

    /// Display link instance. `nil` while idle.
    private var displayLink: AnyDisplayLink?

    /// Weak ref so the animator never keeps the scroll view alive.
    private(set) weak var scrollView: FastEditorScrollView?

    /// Time constant in seconds. Smaller = snappier ease.
    /// Default 0.045 ≈ 135 ms to 99 % settled. Bound from settings
    /// (`editor.wheelInertiaTimeConstant`) at controller setup;
    /// clamped to [0.02, 0.10] at the accessor boundary.
    var timeConstant: CGFloat = 0.045

    // MARK: - Test instrumentation

    /// Total number of `tick` invocations since the last `enqueue`.
    /// Read by acceptance test 40 to validate the curve shape.
    private(set) var tickHistory: [CGFloat] = []

    /// Total `enqueue` calls.
    private(set) var enqueueCount: Int = 0

    /// True while the display link is live.
    var isAnimating: Bool {
        return displayLink?.isRunning ?? false
    }

    // MARK: - Init

    init(scrollView: FastEditorScrollView) {
        self.scrollView = scrollView
        let y = scrollView.contentView.bounds.origin.y
        self.currentY = y
        self.targetY = y
        self.lastFrameY = y
    }

    // MARK: - Public API

    /// Discrete-wheel notch entry. `deltaY` is in points (already
    /// multiplied by `linesPerWheelNotch × lineHeight` upstream). Sign
    /// matches the kernel's wheel-up-positive convention: a positive
    /// `deltaY` means "scroll content up" (visible offset increases).
    func enqueue(deltaY: CGFloat) {
        // The kernel's convention: a positive `deltaY` decreases
        // `bounds.origin.y` (scrolls up). The animator works in
        // *bounds-space* directly, so adding to `targetY` matches the
        // kernel's flipped semantics — see `tick` for the kernel call.
        // We accumulate the user's intent in bounds-space.
        let direction: CGFloat = -deltaY  // bounds.origin.y delta
        anchorToClipViewOrigin()
        targetY += direction
        targetY = clampToDocumentBounds(targetY)

        enqueueCount &+= 1

        if displayLink == nil {
            startDisplayLink()
        }
    }

    /// Snap the animator to the given `y` (in bounds-space) and stop
    /// any in-flight animation. Call this before any non-wheel scroll
    /// (drag, programmatic, find-next, font change, document open) so
    /// queued wheel inertia doesn't fight the new scroll.
    func resetToCurrent(_ y: CGFloat) {
        currentY = y
        targetY = y
        lastFrameY = y
        stopDisplayLink()
        tickHistory.removeAll(keepingCapacity: true)
    }

    // MARK: - Test surfaces

    /// Drive one synthetic frame for unit tests. Used by
    /// `WheelInertiaTests` so the curve can be validated without a
    /// real display link.
    func testTick(frameDuration: CFTimeInterval) {
        runOneFrame(frameDuration: frameDuration)
    }

    // MARK: - Internal

    private func startDisplayLink() {
        guard displayLink == nil else { return }
        lastFrameY = currentY
        let link = AnyDisplayLink { [weak self] _ in
            guard let self else { return }
            self.runOneFrame(frameDuration: self.displayLink?.frameDuration ?? (1.0 / 60.0))
        }
        displayLink = link
        link.start()
    }

    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
    }

    private func runOneFrame(frameDuration: CFTimeInterval) {
        guard let scrollView else { stopDisplayLink(); return }

        // The previous frame's kernel call may have been clamped, or
        // another path may have moved the clip view since then.
        anchorToClipViewOrigin()

        // Time-based smoothing: alpha = 1 - exp(-Δt / τ).
        // Tau is clamped at the field boundary so we don't have to
        // re-validate per frame.
        let tau = max(0.005, timeConstant) // floor at 5 ms to avoid div-by-zero
        let alpha = CGFloat(1.0 - exp(-frameDuration / CFTimeInterval(tau)))
        let next = currentY + (targetY - currentY) * alpha

        let frameDelta = next - lastFrameY  // bounds-space Δ for this frame
        // Kernel takes wheel-up-positive deltas; bounds-space Δ has the
        // opposite sign. Negate once on the way out.
        scrollView.scrollBy(deltaY: -frameDelta, source: .wheel)

        currentY = next
        lastFrameY = next
        tickHistory.append(next)

        // Settled: stop the link. We deliberately do *not* snap
        // `currentY` to `targetY` here — doing so would make the
        // final tick produce a `tickHistory` step larger than the
        // previous ease step, breaking the monotonic-decrease
        // contract (acceptance test 40). The remaining gap is by
        // construction < 0.5 pt of bounds-space (sub-pixel at every
        // backing scale factor), so the visible offset is already
        // at the target for all practical purposes.
        if abs(targetY - currentY) < 0.5 {
            // Exception at the document's top and bottom: land exactly
            // on the edge from the real origin, so the sub-point gap
            // (and the anchor's 1 pt tolerance) never leaves the view
            // a hair short of the true top or bottom.
            let maxY = clampToDocumentBounds(.greatestFiniteMagnitude)
            if targetY <= 0 || targetY >= maxY {
                scrollView.scrollByAbsolute(toY: targetY, source: .wheel)
                currentY = scrollView.contentView.bounds.origin.y
                lastFrameY = currentY
            }
            stopDisplayLink()
        }
    }

    /// Moves the animator's frame of reference onto the clip view's
    /// real `bounds.origin.y`, keeps the distance still to go
    /// (`targetY - currentY`), and clamps the target to the document.
    ///
    /// Why: `currentY` / `targetY` are absolute bounds-space values,
    /// but the kernel takes *relative* deltas. Any scroll that is not
    /// an animator tick — `scrollRangeToVisible` (typing, click,
    /// Find), split-view sync, `NSClipView.scroll(to:)`, a resize, or
    /// a kernel clamp that cut a tick short — moves the real origin
    /// without telling the animator. Without this re-anchor the two
    /// drift apart by a fixed offset, and the clamp in `enqueue` then
    /// stops the real view that offset short of the true top or
    /// bottom: the "wheel stops at a false limit, scroller drag goes
    /// past" bug (`WheelFalseLimitTests`).
    ///
    /// A shift below 1 pt is ignored so clip-view pixel rounding can
    /// not accumulate into the target.
    private func anchorToClipViewOrigin() {
        guard let scrollView else { return }
        let realY = scrollView.contentView.bounds.origin.y
        let shift = realY - currentY
        if abs(shift) >= 1.0 {
            currentY = realY
            lastFrameY = realY
            targetY += shift
        }
        targetY = clampToDocumentBounds(targetY)
    }

    private func clampToDocumentBounds(_ y: CGFloat) -> CGFloat {
        guard let scrollView, let docView = scrollView.documentView else { return y }
        let maxY = max(0, docView.frame.height - scrollView.contentView.bounds.height)
        return max(0, min(maxY, y))
    }
}
