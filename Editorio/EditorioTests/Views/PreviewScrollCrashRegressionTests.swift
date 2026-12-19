//
//  PreviewScrollCrashRegressionTests.swift
//  EditorioTests
//
//  Created on 2026-05-18.
//
//  Regression suite for the preview scroll stack overflow crash:
//
//      Exception: EXC_BAD_ACCESS (SIGSEGV) on the main-thread STACK GUARD.
//      Cause:     Infinite recursion when scrolling in preview mode.
//                 `FastEditorScrollView.scrollWheel(with:)` forwards to
//                 `documentView?.scrollWheel(with:)`. Without a custom
//                 override, `NSTextView`'s default `scrollWheel(with:)`
//                 interacts with AppKit's internal scroll machinery.
//                 At scroll bounds, the event passes back up the responder
//                 chain to `FastEditorScrollView.scrollWheel(with:)`,
//                 causing infinite recursion until the 8 MB main-thread
//                 stack is exhausted.
//      Fix:       Add `scrollWheel(with:)` override to
//                 `PlainTextCopyTextView` that routes through the scroll
//                 kernel (matching the pattern in `PlainTextPasteTextView`).
//
//  Tests exercise:
//    1.  Trackpad precise scroll events (both directions, past bounds).
//    2.  Discrete mouse wheel events.
//    3.  Rapid interleaved events to stress the responder chain.
//

import XCTest
import Cocoa
@testable import Editorio

@MainActor
final class PreviewScrollCrashRegressionTests: XCTestCase {

    // MARK: - Test 1 — Trackpad scroll down past bottom does not crash

    /// Simulates a trackpad two-finger scroll gesture that overshoots the
    /// bottom of the document. Pre-fix: stack overflow from infinite
    /// recursion. Post-fix: completes in finite time.
    func test_trackpadScrollDownPastBottom_doesNotCrash() {
        let sut = makeHostedPreviewViewController(width: 900, height: 700)
        installLongContent(into: sut)

        let events = makeTrackpadScrollGesture(
            totalDeltaY: -500,
            eventCount: 30,
            includeMomentumPhase: true
        )
        for event in events {
            sut.textView.scrollWheel(with: event)
        }

        XCTAssertTrue(true,
            "Survived trackpad scroll-down past bottom without stack overflow")
    }

    // MARK: - Test 2 — Trackpad scroll up past top does not crash

    /// Simulates a trackpad scroll that overshoots the top (rubber-band).
    func test_trackpadScrollUpPastTop_doesNotCrash() {
        let sut = makeHostedPreviewViewController(width: 900, height: 700)
        installLongContent(into: sut)

        let events = makeTrackpadScrollGesture(
            totalDeltaY: 500,
            eventCount: 30,
            includeMomentumPhase: true
        )
        for event in events {
            sut.textView.scrollWheel(with: event)
        }

        XCTAssertTrue(true,
            "Survived trackpad scroll-up past top without stack overflow")
    }

    // MARK: - Test 3 — Discrete wheel events do not crash

    /// Simulates discrete mouse-wheel notch events (no precise deltas).
    /// These route through `wheelAnimator.enqueue(deltaY:)`.
    func test_discreteWheelEvents_doNotCrash() {
        let sut = makeHostedPreviewViewController(width: 900, height: 700)
        installLongContent(into: sut)

        // Scroll down with discrete notches
        for _ in 0..<20 {
            if let ev = makeDiscreteScrollEvent(deltaY: -3) {
                sut.textView.scrollWheel(with: ev)
            }
        }

        // Scroll up with discrete notches
        for _ in 0..<20 {
            if let ev = makeDiscreteScrollEvent(deltaY: 3) {
                sut.textView.scrollWheel(with: ev)
            }
        }

        XCTAssertTrue(true,
            "Survived discrete wheel events without stack overflow")
    }

    // MARK: - Test 4 — Interleaved precise and discrete events

    /// Rapidly alternates between trackpad and discrete wheel events to
    /// stress-test the responder chain and wheel animator reset path.
    func test_interleavedPreciseAndDiscrete_doesNotCrash() {
        let sut = makeHostedPreviewViewController(width: 900, height: 700)
        installLongContent(into: sut)

        for i in 0..<40 {
            if i % 3 == 0 {
                // Discrete
                if let ev = makeDiscreteScrollEvent(deltaY: i.isMultiple(of: 2) ? -3 : 3) {
                    sut.textView.scrollWheel(with: ev)
                }
            } else {
                // Precise
                let delta: CGFloat = i.isMultiple(of: 2) ? -10 : 10
                if let ev = makePreciseScrollEvent(deltaY: delta) {
                    sut.textView.scrollWheel(with: ev)
                }
            }
        }

        XCTAssertTrue(true,
            "Survived interleaved precise/discrete events without stack overflow")
    }

    // MARK: - Test 5 — Short document (content fits in viewport) does not crash

    /// The original user report was on a short document where the content
    /// fits entirely in the viewport. All scroll hits bounds immediately.
    func test_shortDocument_scrollDoesNotCrash() {
        let sut = makeHostedPreviewViewController(width: 900, height: 700)
        // Install minimal content that fits in viewport
        let shortContent = NSAttributedString(
            string: "Hello, World!\nShort doc.",
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        sut.textView.textStorage?.setAttributedString(shortContent)
        sut.view.layoutSubtreeIfNeeded()

        // Scroll in both directions — all hits bounds
        let downEvents = makeTrackpadScrollGesture(
            totalDeltaY: -200, eventCount: 15, includeMomentumPhase: true)
        for event in downEvents {
            sut.textView.scrollWheel(with: event)
        }

        let upEvents = makeTrackpadScrollGesture(
            totalDeltaY: 200, eventCount: 15, includeMomentumPhase: true)
        for event in upEvents {
            sut.textView.scrollWheel(with: event)
        }

        XCTAssertTrue(true,
            "Survived scroll on short document without stack overflow")
    }

    // MARK: - Helpers

    private func makeHostedPreviewViewController(width: CGFloat,
                                                 height: CGFloat) -> PreviewViewController {
        let sut = PreviewViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        _ = sut.view
        let host = NSWindow(
            contentRect: sut.view.frame,
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        host.contentView = sut.view
        sut.view.layoutSubtreeIfNeeded()
        // Retain the window for the test's lifetime via objc-assoc.
        objc_setAssociatedObject(
            sut,
            &Self.hostWindowKey,
            host,
            .OBJC_ASSOCIATION_RETAIN
        )
        return sut
    }

    private static var hostWindowKey: UInt8 = 0

    /// Installs enough attributed content to overflow a 700pt viewport.
    private func installLongContent(into sut: PreviewViewController) {
        let lines = (0..<200).map { "Line \($0): Lorem ipsum dolor sit amet, consectetur adipiscing elit." }
        let content = NSAttributedString(
            string: lines.joined(separator: "\n"),
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        sut.textView.textStorage?.setAttributedString(content)
        sut.view.layoutSubtreeIfNeeded()
        if let lm = sut.textView.layoutManager, let tc = sut.textView.textContainer {
            lm.ensureLayout(for: tc)
        }
    }

    /// Build a sequence of precise (trackpad) scroll events including
    /// momentum tail, matching the pattern in
    /// `PreviewScrollUndoManagerCrashTests`.
    private func makeTrackpadScrollGesture(totalDeltaY: CGFloat,
                                           eventCount: Int,
                                           includeMomentumPhase: Bool) -> [NSEvent] {
        var events: [NSEvent] = []
        let active = max(1, Int(Double(eventCount) * 0.6))
        let momentum = includeMomentumPhase ? eventCount - active : 0

        // Active phase
        for i in 0..<active {
            let t = CGFloat(i) / CGFloat(max(1, active - 1))
            let weight = 1.0 - abs(2.0 * t - 1.0) + 0.2
            let frac = weight / CGFloat(active)
            let delta = totalDeltaY * frac * 0.6
            if let ev = makePreciseScrollEvent(deltaY: delta) {
                events.append(ev)
            }
        }

        // Momentum tail
        if momentum > 0 {
            for i in 0..<momentum {
                let decay = pow(0.85, Double(i))
                let delta = totalDeltaY * 0.4 * CGFloat(decay) / CGFloat(momentum)
                if let ev = makePreciseScrollEvent(deltaY: delta) {
                    events.append(ev)
                }
            }
        }
        return events
    }

    /// Synthesise a precise (trackpad-style) scroll event via CGEvent.
    private func makePreciseScrollEvent(deltaY: CGFloat) -> NSEvent? {
        guard let cg = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .pixel,
            wheelCount: 1,
            wheel1: Int32(deltaY.rounded()),
            wheel2: 0,
            wheel3: 0
        ) else {
            return nil
        }
        return NSEvent(cgEvent: cg)
    }

    /// Synthesise a discrete (mouse-wheel notch) scroll event via CGEvent.
    private func makeDiscreteScrollEvent(deltaY: Int32) -> NSEvent? {
        guard let cg = CGEvent(
            scrollWheelEvent2Source: nil,
            units: .line,
            wheelCount: 1,
            wheel1: deltaY,
            wheel2: 0,
            wheel3: 0
        ) else {
            return nil
        }
        return NSEvent(cgEvent: cg)
    }
}
