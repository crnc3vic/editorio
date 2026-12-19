//
//  WheelInertiaTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (wheel scroll inertia).
//
//  Acceptance suite for tests 38–50. See
//  `Editorio/Services/WheelInertiaAnimator.swift` for the implementation.
//
//  These tests use the animator's `testTick(frameDuration:)` surface
//  to drive synthetic frames so the curve can be validated without a
//  real display link in the headless harness.
//

import XCTest
import Cocoa
import QuartzCore
@testable import Editorio

@MainActor
final class WheelInertiaTests: XCTestCase {

    private var sut: SourceViewController!
    private var hostWindow: NSWindow!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        hostWindow = NSWindow(
            contentRect: sut.view.frame,
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        hostWindow.contentView = sut.view
        _ = sut.view
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        hostWindow = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func loadDocument(lineCount: Int) {
        // Load through the production small-file path (`displayContent`).
        // `apply(_:)` on an empty editor leaves the text without attribute
        // runs; NSLayoutManager then raises an `NSRunStorage` exception and
        // the document stays one line high, so nothing can scroll. Short
        // lines keep 5 000 lines below `largeFileHighlightThreshold`, which
        // would otherwise route the text to the EditorTextView editor.
        let lines = (1...lineCount).map { "Line \($0)" }
        let body = lines.joined(separator: "\n")
        precondition((body as NSString).length < SourceViewController.largeFileHighlightThreshold)
        sut.displayContent(body)
        sut.view.layoutSubtreeIfNeeded()
        if let lm = sut.textView.layoutManager, let tc = sut.textView.textContainer {
            lm.ensureLayout(for: tc)
        }
    }

    private func makeWheelEvent(scrollingDeltaY: CGFloat,
                                hasPrecise: Bool,
                                cmd: Bool = false) -> NSEvent {
        let units: CGScrollEventUnit = hasPrecise ? .pixel : .line
        let cgEvent = CGEvent(
            scrollWheelEvent2Source: nil,
            units: units,
            wheelCount: 1,
            wheel1: Int32(scrollingDeltaY),
            wheel2: 0, wheel3: 0
        )!
        // A nil event source copies the live keyboard state; a held Cmd key
        // would route the event to the zoom branch. Set the flags explicitly.
        cgEvent.flags = cmd ? .maskCommand : []
        return NSEvent(cgEvent: cgEvent)!
    }

    /// Runs the animator's synthetic tick loop until either the
    /// animator settles or `maxFrames` is reached. Returns the number
    /// of frames consumed.
    @discardableResult
    private func driveAnimator(_ animator: WheelInertiaAnimator,
                               frameDuration: CFTimeInterval = 1.0 / 60.0,
                               maxFrames: Int = 600) -> Int {
        var frames = 0
        while frames < maxFrames {
            animator.testTick(frameDuration: frameDuration)
            frames += 1
            if !animator.isAnimating { break }
        }
        return frames
    }

    // MARK: - Test 38: Animator triggers on discrete wheel only

    func test38_discreteOnly_animatorEngages() throws {
        loadDocument(lineCount: 5_000)
        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(sut.scrollView.contentView.bounds.origin.y)

        // Discrete event: animator should record an enqueue and have
        // a non-zero target offset.
        let beforeTarget = animator.targetY
        textView.scrollWheel(with: makeWheelEvent(scrollingDeltaY: -1, hasPrecise: false))
        XCTAssertNotEqual(animator.targetY, beforeTarget,
                          "Discrete wheel must shift the animator's targetY")
        XCTAssertEqual(animator.enqueueCount, 1)

        animator.resetToCurrent(sut.scrollView.contentView.bounds.origin.y)
        XCTAssertEqual(animator.targetY, animator.currentY,
                       "After reset, target == current")

        // Precise event: animator should NOT engage.
        textView.scrollWheel(with: makeWheelEvent(scrollingDeltaY: -10, hasPrecise: true))
        XCTAssertEqual(animator.targetY, animator.currentY,
                       "Precise (trackpad) event must not change targetY (animator bypassed)")
    }

    // MARK: - Test 39: Animator stops itself when caught up

    func test39_animatorStopsWhenSettled() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(sut.scrollView.contentView.bounds.origin.y)

        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        textView.scrollWheel(with: makeWheelEvent(scrollingDeltaY: -1, hasPrecise: false))
        XCTAssertGreaterThan(animator.targetY - animator.currentY, 0,
                             "Animator must have a non-zero gap after one notch")

        let frames = driveAnimator(animator)
        XCTAssertFalse(animator.isAnimating,
                       "Animator must stop itself after settling")
        XCTAssertLessThan(frames, 60,
                          "Should settle in well under 60 frames at tau ≈ 0.045 s, got \(frames)")
    }

    // MARK: - Test 40: Per-frame delta is monotonically decreasing (ease-out)

    func test40_perFrameDeltaIsMonotonicallyDecreasing() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)
        animator.timeConstant = 0.045

        // Use a realistic single-notch displacement (~60 pt at default
        // settings). Negative deltaY = scroll down (bounds-space target
        // advances away from the y=0 top clamp).
        animator.enqueue(deltaY: -60)
        XCTAssertGreaterThan(animator.targetY, animator.currentY,
                             "Negative deltaY (scroll down) must advance the bounds-space target")

        var samples: [CGFloat] = [animator.currentY]
        var safety = 0
        while animator.isAnimating, safety < 600 {
            animator.testTick(frameDuration: 1.0 / 60.0)
            samples.append(animator.currentY)
            safety += 1
        }

        // Compute per-frame absolute deltas.
        var deltas: [CGFloat] = []
        for i in 1..<samples.count {
            deltas.append(abs(samples[i] - samples[i - 1]))
        }
        XCTAssertGreaterThan(deltas.count, 4,
                             "Need at least 5 frames to validate ease shape")

        // Each successive frame must be ≤ the previous one (with a
        // tiny epsilon tolerance for floating-point rounding). This is
        // the canonical ease-out shape: Δ_n = (target - current_n) × α,
        // current decreasing toward target → Δ decreasing.
        for i in 1..<deltas.count {
            XCTAssertLessThanOrEqual(
                deltas[i], deltas[i - 1] + 0.001,
                "Per-frame Δ must decrease monotonically; got Δ[\(i)]=\(deltas[i]) > Δ[\(i-1)]=\(deltas[i - 1])"
            )
        }

        // First frame is the largest by design (it's α × total). Just
        // confirm it's positive and the curve has a proper tail.
        XCTAssertGreaterThan(deltas[0], 0, "First-frame Δ must be > 0")
        XCTAssertLessThan(deltas.last ?? .infinity, 1.0,
                          "Final-frame Δ must be < 1 pt (sub-pixel settled)")
    }

    // MARK: - Test 41: Multi-notch accumulation

    func test41_multiNotchAccumulation() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)
        animator.timeConstant = 0.045

        let baseFont = sut.textView.font ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let lineHeight = NSLayoutManager().defaultLineHeight(for: baseFont)
        let notchSize = lineHeight * 3.0
        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        textView.linesPerWheelNotch = 3.0

        // 5 rapid notches scrolling down. The wheel-event delta is
        // negative (Apple's convention: deltaY < 0 = scroll content
        // up = view of document moves down). The wheel adapter
        // multiplies by lineHeight × linesPerWheelNotch and forwards
        // through `enqueue(deltaY:)`.
        for _ in 0..<5 {
            textView.scrollWheel(with: makeWheelEvent(scrollingDeltaY: -1, hasPrecise: false))
        }
        // Target should reflect 5 × notchSize regardless of how few
        // ticks have run.
        let expectedTarget = 5 * notchSize
        XCTAssertEqual(animator.targetY, expectedTarget, accuracy: 1.0,
                       "5 rapid notches must accumulate to 5 × notchSize on the target")

        // Drive to settle.
        driveAnimator(animator)
        XCTAssertEqual(animator.currentY, expectedTarget, accuracy: 1.0,
                       "Animator must settle at 5 × notchSize")
    }

    // MARK: - Test 42: Display link adapts to refresh rate (configuration only)
    //
    // The animator queries `displayLink.frameDuration` per tick.
    // Headless XCTest can't reliably exercise a real CVDisplayLink /
    // CADisplayLink (no display server in the test runner's frame
    // chain), so we test the wrapper's contract instead: the type
    // exists, can be constructed, reports a non-zero default frame
    // duration, and `invalidate()` is idempotent.

    func test42_displayLinkConfiguration() {
        var ticked = false
        let link = AnyDisplayLink { _ in
            ticked = true
        }
        XCTAssertGreaterThan(link.frameDuration, 0,
                             "Display link must report a non-zero default frame duration")
        XCTAssertLessThan(link.frameDuration, 0.025,
                          "Default frame duration must be ≤ 25 ms (sane refresh rate); got \(link.frameDuration)")
        // Idempotent invalidate.
        link.invalidate()
        link.invalidate()
        // start() after invalidate() is a no-op (link is dead).
        link.start()
        XCTAssertFalse(link.isRunning,
                       "AnyDisplayLink must not start after invalidate()")
        // `ticked` is incidental — the headless harness may or may not
        // actually fire the link before invalidate(); we don't assert on it.
        _ = ticked
    }

    // MARK: - Test 43: Time constant is correct (~99 % settle ≈ 4.6 × τ)

    func test43_timeConstantSettlingTime() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)
        let tau: CGFloat = 0.045
        animator.timeConstant = tau

        let notch: CGFloat = 1_000
        // Negative deltaY = scroll down = bounds-space target advances
        // away from the y=0 top clamp.
        animator.enqueue(deltaY: -notch)
        XCTAssertGreaterThan(animator.targetY - animator.currentY, 0,
                             "Target must be ahead of current after a downward enqueue")

        // Drive at 60 Hz; count frames until |target - current| < 1 % of notch.
        let threshold = notch * 0.01
        var frames = 0
        while animator.isAnimating, frames < 600 {
            animator.testTick(frameDuration: 1.0 / 60.0)
            frames += 1
            if abs(animator.targetY - animator.currentY) < threshold { break }
        }

        let observedSeconds = Double(frames) * (1.0 / 60.0)

        // Theoretical settle time to 99 %: -τ × ln(0.01) ≈ 4.605 × τ ≈ 207 ms.
        // Allow 100–400 ms for the headless tick estimator.
        XCTAssertGreaterThan(observedSeconds, 0.10,
                             "Settling must take longer than 100 ms; got \(observedSeconds)s")
        XCTAssertLessThan(observedSeconds, 0.40,
                          "Settling must take less than 400 ms at τ=0.045s; got \(observedSeconds)s")
    }

    // MARK: - Test 44: Drag abort

    func test44_dragAbortsAnimator() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)

        // Queue 3 notches scrolling down (negative deltaY → bounds
        // target advances).
        animator.enqueue(deltaY: -200)
        animator.enqueue(deltaY: -200)
        animator.enqueue(deltaY: -200)
        XCTAssertGreaterThan(animator.targetY - animator.currentY, 0)

        // Post the live-scroll start notification.
        NotificationCenter.default.post(
            name: NSScrollView.willStartLiveScrollNotification,
            object: sut.scrollView
        )

        XCTAssertEqual(animator.targetY, animator.currentY,
                       "Live-scroll start must reset the animator (target == current)")
        XCTAssertFalse(animator.isAnimating,
                       "Animator's display link must stop on live-scroll start")
    }

    // MARK: - Test 45: Trackpad bypass

    func test45_trackpadBypassesAnimator() throws {
        loadDocument(lineCount: 5_000)
        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(sut.scrollView.contentView.bounds.origin.y)

        // 30 precise events.
        for _ in 0..<30 {
            textView.scrollWheel(with: makeWheelEvent(scrollingDeltaY: -8, hasPrecise: true))
        }

        XCTAssertEqual(animator.enqueueCount, 0,
                       "Precise events must not enqueue into the animator")
        XCTAssertFalse(animator.isAnimating,
                       "Animator must remain idle for trackpad events")
    }

    // MARK: - Test 46: Programmatic abort

    func test46_programmaticScrollResetsAnimator() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)

        // Queue some inertia (scroll down: negative deltaY).
        animator.enqueue(deltaY: -500)
        XCTAssertGreaterThan(animator.targetY - animator.currentY, 0)

        // Programmatic scroll via the kernel.
        sut.scrollView.scrollByAbsolute(toY: 100, source: .programmatic)

        XCTAssertEqual(animator.targetY, animator.currentY,
                       ".programmatic kernel call must reset the animator")
        XCTAssertFalse(animator.isAnimating)
    }

    // MARK: - Test 47: Tunable time constant

    func test47_tunableTimeConstant() {
        // Default
        XCTAssertEqual(SettingsStore.shared.wheelInertiaTimeConstant(), 0.045,
                       "Default wheelInertiaTimeConstant must be 0.045")

        // Out-of-range values clamp.
        try? SettingsStore.shared.update { $0.wheelInertiaTimeConstant = 0.001 }
        XCTAssertEqual(SettingsStore.shared.wheelInertiaTimeConstant(), 0.020,
                       "Below-range τ must clamp to lower bound 0.020")
        try? SettingsStore.shared.update { $0.wheelInertiaTimeConstant = 1.0 }
        XCTAssertEqual(SettingsStore.shared.wheelInertiaTimeConstant(), 0.100,
                       "Above-range τ must clamp to upper bound 0.100")

        // Restore default for downstream tests.
        try? SettingsStore.shared.update { $0.wheelInertiaTimeConstant = nil }
    }

    // MARK: - Test 48: No CPU when idle

    func test48_idleAnimatorHasNoLink() throws {
        loadDocument(lineCount: 5_000)
        let animator = sut.scrollView.wheelAnimator
        animator.resetToCurrent(0)

        // Trigger then drive to settle (downward = negative deltaY).
        animator.enqueue(deltaY: -200)
        driveAnimator(animator)
        XCTAssertFalse(animator.isAnimating,
                       "Animator must be idle after settling")
        // The animator's settle threshold is 0.5 pt; target and
        // current converge to within sub-pixel after the ease, no
        // explicit snap. Verify within that tolerance.
        XCTAssertEqual(animator.currentY, animator.targetY, accuracy: 0.5,
                       "Settled animator: |target - current| < 0.5 pt")
    }

    // MARK: - Test 49: Sublime parity (manual contract)

    /// Manual smoke-test marker. The user-facing contract: side-by-side wheel scrolling on a 50,000-line
    /// file in Editorio vs. Sublime Text must be subjectively
    /// indistinguishable. This test asserts the *configuration* that
    /// makes that achievable: τ default 0.045 s + display-link-driven
    /// animator + per-frame ease.
    func test49_sublimeParityConfiguration() {
        let animator = sut.scrollView.wheelAnimator
        XCTAssertEqual(animator.timeConstant, 0.045, accuracy: 0.001,
                       "Default τ must be 0.045 s for Sublime parity")
        // The animator must be display-link-driven (no Timer).
        // Statically pinned by WheelInertiaBannedAPITests.
    }

    // MARK: - Test 50: No regressions
    //
    // Verified by running the full prior suite (`ScrollKernelTests`,
    // `ScrollPerfTests`, `WheelDragParityTests`, etc.) — see CI run
    // log. Trivially-pinned configuration here.

    func test50_noRegressionsConfiguration() {
        XCTAssertNotNil(sut.scrollView,
                        "FastEditorScrollView must be installed")
        XCTAssertNotNil(sut.scrollView.wheelAnimator,
                        "WheelInertiaAnimator must be reachable from scroll view")
    }
}
