//
//  EditorMinimapTrackingTests.swift
//  EditorioTests
//
//  Regression suite for Defect 2 — minimap viewport indicator
//  tracking. Verifies:
//
//    1. `EditorMinimapView.updateViewport(scrollFraction:viewport
//       Fraction:)` moves the slider to the expected y-position.
//    2. `setContent(_:)` does not leak the previous document's
//       cached scroll fraction.
//    3. `setContent(_:)` with identical content keeps the existing
//       slider position (cache short-circuit).
//    4. `pushCurrentScrollFraction` paths exposed to the controllers
//       reach the minimap.
//

import XCTest
import AppKit
@testable import Editorio

final class EditorMinimapTrackingTests: XCTestCase {

    private var sut: EditorMinimapView!

    override func setUp() {
        super.setUp()
        sut = EditorMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 600))
        sut.maxLinesForCharCellRender = 400 // structural past 400 lines on a 600 pt minimap
        // Force a layout pass so `bounds.height` is non-zero before
        // we start asserting on slider geometry.
        sut.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Slider geometry

    func test_updateViewport_movesSliderToScrollFraction() {
        // Use a doc tall enough to scroll (viewportFraction < 1).
        sut.setContent(makeMultilineDoc(lines: 200))
        sut.updateViewport(scrollFraction: 0.42, viewportFraction: 0.10)

        let slider = sliderLayer(in: sut)
        let expectedH = max(20, 0.10 * 600)
        XCTAssertEqual(slider.frame.height, expectedH, accuracy: 0.5)
        let expectedY = 0.42 * (600 - expectedH)
        XCTAssertEqual(slider.frame.origin.y, expectedY, accuracy: 0.5,
                       "Slider y must equal scrollFraction * (height - sliderHeight)")
    }

    func test_updateViewport_zeroFractionPinsSliderToTop() {
        sut.setContent(makeMultilineDoc(lines: 200))
        sut.updateViewport(scrollFraction: 0.0, viewportFraction: 0.20)
        let slider = sliderLayer(in: sut)
        XCTAssertEqual(slider.frame.origin.y, 0, accuracy: 0.5)
    }

    func test_updateViewport_oneFractionPinsSliderToBottom() {
        sut.setContent(makeMultilineDoc(lines: 200))
        sut.updateViewport(scrollFraction: 1.0, viewportFraction: 0.20)
        let slider = sliderLayer(in: sut)
        let expectedH = max(20, 0.20 * 600)
        XCTAssertEqual(slider.frame.origin.y, 600 - expectedH, accuracy: 0.5)
    }

    // MARK: - setContent + scroll cache interactions

    func test_setContent_identicalContent_keepsCachedScrollFraction() {
        sut.setContent(makeMultilineDoc(lines: 200))
        sut.updateViewport(scrollFraction: 0.30, viewportFraction: 0.10)

        let yBefore = sliderLayer(in: sut).frame.origin.y

        // Same content again — we expect a no-op for the bitmap path
        // and an `updateSlider()` call that preserves the y position.
        sut.setContent(makeMultilineDoc(lines: 200))

        let yAfter = sliderLayer(in: sut).frame.origin.y
        XCTAssertEqual(yAfter, yBefore, accuracy: 0.5,
                       "setContent with identical content must not relocate the slider")
        XCTAssertEqual(sut.currentScrollFraction, 0.30, accuracy: 0.001)
    }

    func test_setContent_newContent_resetsRenderCache() {
        sut.setContent(makeMultilineDoc(lines: 200))
        let modeA = sut.lastRenderMode

        sut.setContent(makeMultilineDoc(lines: 5_000))
        let modeB = sut.lastRenderMode
        XCTAssertNotEqual(modeA, modeB,
                          "Switching from a 200-line doc to a 5000-line doc on a 600pt minimap must change render mode")
    }

    // MARK: - Fix 1: Drag-guard regression (isDragging suppresses updateViewport slider update)

    /// During a drag, `updateViewport` must NOT move the slider — the pointer-
    /// locked drag position owns the indicator. Sending an external viewport
    /// update while dragging must be silently absorbed.
    func test_updateViewport_duringDrag_doesNotMoveSlider() {
        // Arrange — content tall enough to scroll.
        sut.setContent(makeMultilineDoc(lines: 200))
        // Establish a known slider position via a normal (non-drag) update.
        sut.updateViewport(scrollFraction: 0.10, viewportFraction: 0.20)
        let yBefore = sliderLayer(in: sut).frame.origin.y

        // Act — simulate drag start by firing mouseDown on the slider itself.
        // The slider sits at y ≈ 0.10*(600 - sliderH). We click into its centre.
        let sliderH = max(20, 0.20 * 600)   // 120
        let sliderTop = 0.10 * (600 - sliderH)   // 48
        let clickY = sliderTop + sliderH / 2       // 108
        let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 50, y: clickY),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        )!
        sut.mouseDown(with: downEvent)          // sets isDragging = true

        // While dragging, push a scroll-reported fraction that WOULD move the slider.
        sut.updateViewport(scrollFraction: 0.80, viewportFraction: 0.20)

        // Assert — the internal fractions are updated (for later reconciliation)
        XCTAssertEqual(sut.currentScrollFraction, 0.80, accuracy: 0.001,
                       "scrollFraction should be stored even during drag (needed for mouseUp reconcile)")

        // But the slider layer must NOT have jumped to 0.80 * (600 - 120) = 384.
        let yDuring = sliderLayer(in: sut).frame.origin.y
        let yExpectedForFraction080: CGFloat = 0.80 * (600 - sliderH)   // 384
        XCTAssertNotEqual(yDuring, yExpectedForFraction080, accuracy: 1.0,
                          "Fix 1: slider must NOT jump to the scroll-reported fraction during a drag")

        // The slider must still be near the position the drag left it, not yBefore
        // (mouseDown's applyDragPosition may have moved it slightly via the grab centre).
        // We only assert it is not at the 0.80 target — pointer locking is the contract.
        _ = yBefore  // Used above for establishing the pre-drag position.
    }

    /// After `mouseUp`, `updateViewport` MUST move the slider normally again.
    /// The drag-guard must be cleared by `mouseUp`.
    func test_updateViewport_afterMouseUp_movesSlider() {
        // Arrange
        sut.setContent(makeMultilineDoc(lines: 200))
        sut.updateViewport(scrollFraction: 0.10, viewportFraction: 0.20)

        let sliderH = max(20, 0.20 * 600)
        let sliderTop = 0.10 * (600 - sliderH)
        let clickY = sliderTop + sliderH / 2

        let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 50, y: clickY),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1.0
        )!
        sut.mouseDown(with: downEvent)

        // Release the drag.
        let upEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 50, y: clickY),
            modifierFlags: [],
            timestamp: 0.1,
            windowNumber: 0,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 0.0
        )!
        sut.mouseUp(with: upEvent)     // clears isDragging

        // Act — now the scroll view reports its real fraction.
        sut.updateViewport(scrollFraction: 0.65, viewportFraction: 0.20)

        // Assert — the slider MUST move to the new fraction.
        let expectedY = 0.65 * (600 - sliderH)
        let actualY = sliderLayer(in: sut).frame.origin.y
        XCTAssertEqual(actualY, expectedY, accuracy: 1.0,
                       "Fix 1 (mouseUp): after drag ends, updateViewport must move the slider normally")
    }

    // MARK: - Public push helpers reach the minimap

    func test_currentScrollFraction_isExposedAfterUpdate() {
        sut.setContent(makeMultilineDoc(lines: 100))
        sut.updateViewport(scrollFraction: 0.55, viewportFraction: 0.15)
        XCTAssertEqual(sut.currentScrollFraction, 0.55, accuracy: 0.001)
        XCTAssertEqual(sut.currentViewportFraction, 0.15, accuracy: 0.001)
    }

    // MARK: - Helpers

    private func sliderLayer(in view: EditorMinimapView) -> CALayer {
        // The minimap has exactly two sublayers: contentLayer (added
        // first) and sliderLayer (added second). We index off the
        // root layer to avoid exposing private fields just for tests.
        guard let sublayers = view.layer?.sublayers, sublayers.count >= 2 else {
            XCTFail("Minimap must have content + slider sublayers")
            return CALayer()
        }
        return sublayers[1]
    }

    private func makeMultilineDoc(lines: Int) -> String {
        return (0..<lines).map { "Line \($0)" }.joined(separator: "\n")
    }
}
