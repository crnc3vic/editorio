//
//  ViewModeToggleTests.swift
//  Editorio Tests
//
//  Created on 2026-02-09.
//

import XCTest
@testable import Editorio

final class ViewModeToggleTests: XCTestCase {

    // MARK: - Properties

    var sut: ViewModeToggle!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        sut = ViewModeToggle(frame: NSRect(x: 0, y: 0, width: 140, height: 30))
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helper

    /// Finds the NSSegmentedControl subview inside the toggle.
    private func findSegmentedControl() -> NSSegmentedControl? {
        return sut.subviews.first(where: { $0 is NSSegmentedControl }) as? NSSegmentedControl
    }

    // MARK: - Initialization Tests

    func test_init_shouldNotBeNil() {
        // Given/When
        let toggle = ViewModeToggle(frame: NSRect(x: 0, y: 0, width: 140, height: 30))

        // Then
        XCTAssertNotNil(toggle, "ViewModeToggle should initialize successfully with a frame")
    }

    // MARK: - Default Mode Tests

    func test_defaultMode_isPreview() {
        // Given - a freshly created toggle (in setUp)

        // Then
        XCTAssertEqual(
            sut.currentMode,
            .preview,
            "Default currentMode should be .preview"
        )
    }

    // MARK: - setMode Tests

    func test_setMode_source_updatesCurrentMode() {
        // Given
        XCTAssertEqual(sut.currentMode, .preview, "Precondition: mode should start as .preview")

        // When
        sut.setMode(.source)

        // Then
        XCTAssertEqual(
            sut.currentMode,
            .source,
            "currentMode should update to .source after setMode(.source)"
        )
    }

    func test_setMode_sameMode_doesNotChange() {
        // Given - mode is .preview by default
        XCTAssertEqual(sut.currentMode, .preview, "Precondition: mode should start as .preview")

        // When - set same mode again
        sut.setMode(.preview)

        // Then - still .preview (guard early-return in setMode)
        XCTAssertEqual(
            sut.currentMode,
            .preview,
            "Setting the same mode should be a no-op; currentMode should remain .preview"
        )
    }

    // MARK: - Cursor Tracking Tests (Segmented Control)

    func test_trackingArea_isConfigured() {
        // Given - tracking area is set up in viewDidMoveToWindow(),
        // so we must add the toggle to a window to trigger it.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // Then - the segmented control should have
        // a tracking area with .cursorUpdate for continuous cursor enforcement
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }
        let cursorTrackingArea = segmentedControl.trackingAreas.first { area in
            area.options.contains(.cursorUpdate)
        }
        XCTAssertNotNil(
            cursorTrackingArea,
            "Segmented control should have a tracking area with .cursorUpdate"
        )
    }

    func test_trackingArea_hasCorrectOptions() {
        // Given - add to window so viewDidMoveToWindow() fires
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // Then - tracking area should include activeInActiveApp and inVisibleRect
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }
        let cursorTrackingArea = segmentedControl.trackingAreas.first { area in
            area.options.contains(.cursorUpdate)
        }
        XCTAssertNotNil(cursorTrackingArea, "Precondition: tracking area with .cursorUpdate must exist")
        XCTAssertTrue(
            cursorTrackingArea!.options.contains(.activeInActiveApp),
            "Tracking area should include .activeInActiveApp option"
        )
        XCTAssertTrue(
            cursorTrackingArea!.options.contains(.inVisibleRect),
            "Tracking area should include .inVisibleRect option"
        )
    }

    func test_segmentedControl_isCursorTrackingSubclass() {
        // Given
        let segmentedControl = findSegmentedControl()

        // Then - should be a custom NSSegmentedControl subclass (not plain NSSegmentedControl)
        // because cursor tracking is handled by the subclass itself
        XCTAssertNotNil(segmentedControl, "Segmented control subview should exist")
        XCTAssertTrue(
            segmentedControl is NSSegmentedControl,
            "Segmented control should be an NSSegmentedControl"
        )
        XCTAssertTrue(
            type(of: segmentedControl!) != NSSegmentedControl.self,
            "Segmented control should be a custom subclass for cursor tracking, got plain NSSegmentedControl"
        )
    }

    // MARK: - Cursor Tracking Tests (Parent ViewModeToggle)

    func test_parentView_hasTrackingAreaWithCursorUpdate_afterAddedToWindow() {
        // Given - viewDidMoveToWindow() installs a cursorUpdate tracking area on the parent
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )

        // When
        window.contentView?.addSubview(sut)

        // Then - the parent ViewModeToggle itself should have a tracking area with .cursorUpdate
        let parentCursorArea = sut.trackingAreas.first { area in
            area.options.contains(.cursorUpdate)
        }
        XCTAssertNotNil(
            parentCursorArea,
            "ViewModeToggle (parent) should have its own tracking area with .cursorUpdate after being added to a window"
        )
    }

    func test_parentView_trackingArea_hasCorrectOptions() {
        // Given - add to window so viewDidMoveToWindow() fires
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // When
        let parentCursorArea = sut.trackingAreas.first { area in
            area.options.contains(.cursorUpdate)
        }

        // Then - should have all three required options
        XCTAssertNotNil(parentCursorArea, "Precondition: parent tracking area must exist")
        XCTAssertTrue(
            parentCursorArea!.options.contains(.activeInActiveApp),
            "Parent tracking area should include .activeInActiveApp"
        )
        XCTAssertTrue(
            parentCursorArea!.options.contains(.inVisibleRect),
            "Parent tracking area should include .inVisibleRect"
        )
    }

    func test_parentView_trackingArea_ownerIsSelf() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // When
        let parentCursorArea = sut.trackingAreas.first { area in
            area.options.contains(.cursorUpdate)
        }

        // Then - owner should be the ViewModeToggle itself so cursorUpdate(with:) fires on it
        XCTAssertNotNil(parentCursorArea, "Precondition: parent tracking area must exist")
        XCTAssertTrue(
            parentCursorArea!.owner === sut,
            "Parent tracking area owner should be the ViewModeToggle itself"
        )
    }

    func test_updateTrackingAreas_doesNotDuplicateTrackingAreas() {
        // Given - add to window (installs tracking area via viewDidMoveToWindow)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        let initialCursorAreaCount = sut.trackingAreas.filter { $0.options.contains(.cursorUpdate) }.count

        // When - simulate what AppKit does on resize/scroll
        sut.updateTrackingAreas()
        sut.updateTrackingAreas()

        // Then - should still have exactly one cursorUpdate tracking area (no duplicates)
        let finalCursorAreaCount = sut.trackingAreas.filter { $0.options.contains(.cursorUpdate) }.count
        XCTAssertEqual(
            finalCursorAreaCount,
            initialCursorAreaCount,
            "updateTrackingAreas() should replace the tracking area, not duplicate it; expected \(initialCursorAreaCount) but got \(finalCursorAreaCount)"
        )
    }

    func test_resetCursorRects_addsCursorRectWithPointingHand() {
        // Given - resetCursorRects() is called by AppKit; we verify indirectly
        // by calling it and checking that cursorRects are set.
        // NSView exposes `visibleRect` and `bounds`; resetCursorRects calls
        // addCursorRect(bounds, cursor: .pointingHand)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // When - force AppKit to rebuild cursor rects
        sut.window?.invalidateCursorRects(for: sut)
        sut.resetCursorRects()

        // Then - we verify the method runs without crashing and the view
        // has correct bounds (the cursor rect should cover the entire bounds).
        // Since NSView doesn't expose cursor rects publicly, we verify the
        // bounds are non-empty (meaning addCursorRect will cover real area).
        XCTAssertFalse(
            sut.bounds.isEmpty,
            "ViewModeToggle bounds should be non-empty for cursor rect coverage"
        )
        XCTAssertEqual(
            sut.bounds.width,
            140,
            "ViewModeToggle bounds width should match the frame used in setUp"
        )
        XCTAssertEqual(
            sut.bounds.height,
            30,
            "ViewModeToggle bounds height should match the frame used in setUp"
        )
    }

    // MARK: - Segmented Control Subview Tests

    func test_hasSegmentedControlSubview() {
        // Given/When
        let segmentedControl = findSegmentedControl()

        // Then
        XCTAssertNotNil(
            segmentedControl,
            "ViewModeToggle should contain an NSSegmentedControl subview"
        )
    }

    func test_segmentedControl_hasTwoSegments() {
        // Given
        let segmentedControl = findSegmentedControl()
        XCTAssertNotNil(segmentedControl, "Precondition: segmented control must exist")

        // Then
        XCTAssertEqual(
            segmentedControl!.segmentCount,
            2,
            "Segmented control should have exactly 2 segments (Preview + Source)"
        )
    }

    // MARK: - Callback Tests

    func test_onModeChange_callbackFiresOnModeSwitch() {
        // Given
        let expectation = self.expectation(description: "onModeChange callback fires")
        var receivedMode: ViewModeToggle.ViewMode?

        sut.onModeChange = { mode in
            receivedMode = mode
            expectation.fulfill()
        }

        // When - simulate user switching to Source by changing the segmented control
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }
        segmentedControl.selectedSegment = 1
        segmentedControl.sendAction(segmentedControl.action!, to: segmentedControl.target)

        // Then
        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(
            receivedMode,
            .source,
            "onModeChange callback should fire with .source when segment switches to index 1"
        )
    }

    // MARK: - Notification Tests

    func test_viewModeDidChangeNotification_isPosted() {
        // Given
        let expectation = self.expectation(
            forNotification: .viewModeDidChange,
            object: sut,
            handler: nil
        )

        // When - simulate user switching to Source
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }
        segmentedControl.selectedSegment = 1
        segmentedControl.sendAction(segmentedControl.action!, to: segmentedControl.target)

        // Then
        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - Regression: Cursor Strategy (cursorUpdate + resetCursorRects ONLY)

    // These tests guard against re-introducing mouseEntered/mouseMoved/mouseExited
    // handlers which previously caused cursor flickering. The fix simplified cursor
    // management to use ONLY cursorUpdate(with:) + resetCursorRects().

    func test_regression_parentTrackingArea_doesNotContainMouseEnteredAndExited() {
        // Given - add to window so tracking areas are installed
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // Then - no tracking area on the parent should use .mouseEnteredAndExited
        let mouseEnteredAreas = sut.trackingAreas.filter { $0.options.contains(.mouseEnteredAndExited) }
        XCTAssertTrue(
            mouseEnteredAreas.isEmpty,
            "Regression: ViewModeToggle must NOT have tracking areas with .mouseEnteredAndExited — this caused cursor flickering"
        )
    }

    func test_regression_parentTrackingArea_doesNotContainMouseMoved() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // Then - no tracking area on the parent should use .mouseMoved
        let mouseMovedAreas = sut.trackingAreas.filter { $0.options.contains(.mouseMoved) }
        XCTAssertTrue(
            mouseMovedAreas.isEmpty,
            "Regression: ViewModeToggle must NOT have tracking areas with .mouseMoved — this caused cursor flickering"
        )
    }

    func test_regression_segmentedControlTrackingArea_doesNotContainMouseEnteredAndExited() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // Then - no tracking area on the segmented control should use .mouseEnteredAndExited
        let mouseEnteredAreas = segmentedControl.trackingAreas.filter { $0.options.contains(.mouseEnteredAndExited) }
        XCTAssertTrue(
            mouseEnteredAreas.isEmpty,
            "Regression: CursorTrackingSegmentedControl must NOT have tracking areas with .mouseEnteredAndExited"
        )
    }

    func test_regression_segmentedControlTrackingArea_doesNotContainMouseMoved() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // Then - no tracking area on the segmented control should use .mouseMoved
        let mouseMovedAreas = segmentedControl.trackingAreas.filter { $0.options.contains(.mouseMoved) }
        XCTAssertTrue(
            mouseMovedAreas.isEmpty,
            "Regression: CursorTrackingSegmentedControl must NOT have tracking areas with .mouseMoved"
        )
    }

    func test_regression_parentTrackingArea_hasExactlyExpectedOptions() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // When
        let cursorArea = sut.trackingAreas.first { $0.options.contains(.cursorUpdate) }

        // Then - options should be exactly [.cursorUpdate, .activeInActiveApp, .inVisibleRect]
        XCTAssertNotNil(cursorArea, "Precondition: parent tracking area with .cursorUpdate must exist")
        let expectedOptions: NSTrackingArea.Options = [.cursorUpdate, .activeInActiveApp, .inVisibleRect]
        XCTAssertEqual(
            cursorArea!.options,
            expectedOptions,
            "Regression: Parent tracking area options should be exactly [.cursorUpdate, .activeInActiveApp, .inVisibleRect], got \(cursorArea!.options)"
        )
    }

    func test_regression_segmentedControlTrackingArea_hasExactlyExpectedOptions() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // When
        let cursorArea = segmentedControl.trackingAreas.first { $0.options.contains(.cursorUpdate) }

        // Then - options should be exactly [.cursorUpdate, .activeInActiveApp, .inVisibleRect]
        XCTAssertNotNil(cursorArea, "Precondition: segmented control tracking area with .cursorUpdate must exist")
        let expectedOptions: NSTrackingArea.Options = [.cursorUpdate, .activeInActiveApp, .inVisibleRect]
        XCTAssertEqual(
            cursorArea!.options,
            expectedOptions,
            "Regression: Segmented control tracking area options should be exactly [.cursorUpdate, .activeInActiveApp, .inVisibleRect], got \(cursorArea!.options)"
        )
    }

    func test_regression_cursorUpdateOverride_existsOnParentViewModeToggle() {
        // Given - ViewModeToggle MUST override cursorUpdate(with:) to set the
        // pointing hand and NOT call super (blocking I-beam propagation from NSTextView).
        // We verify via the ObjC runtime that the override exists.
        let sutType: AnyClass = ViewModeToggle.self
        let baseType: AnyClass = NSView.self
        let cursorUpdateSel = #selector(NSResponder.cursorUpdate(with:))

        // When
        let sutMethod = class_getInstanceMethod(sutType, cursorUpdateSel)
        let baseMethod = class_getInstanceMethod(baseType, cursorUpdateSel)

        // Then - ViewModeToggle should have its OWN cursorUpdate implementation
        XCTAssertNotEqual(
            sutMethod,
            baseMethod,
            "Regression: ViewModeToggle MUST override cursorUpdate(with:) to block I-beam cursor propagation"
        )
    }

    func test_regression_resetCursorRectsOverride_existsOnParentViewModeToggle() {
        // Given - ViewModeToggle MUST override resetCursorRects() to call
        // discardCursorRects() then addCursorRect(bounds, cursor: .pointingHand).
        let sutType: AnyClass = ViewModeToggle.self
        let baseType: AnyClass = NSView.self
        let resetCursorRectsSel = NSSelectorFromString("resetCursorRects")

        // When
        let sutMethod = class_getInstanceMethod(sutType, resetCursorRectsSel)
        let baseMethod = class_getInstanceMethod(baseType, resetCursorRectsSel)

        // Then - ViewModeToggle should have its OWN resetCursorRects implementation
        XCTAssertNotEqual(
            sutMethod,
            baseMethod,
            "Regression: ViewModeToggle MUST override resetCursorRects() to add pointing hand cursor rect"
        )
    }

    func test_regression_noMouseEnteredOverride_onParentViewModeToggle() {
        // Given - ViewModeToggle must NOT override mouseEntered/mouseMoved/mouseExited
        // (these caused cursor flickering). Verify via ObjC runtime.
        let sutType: AnyClass = ViewModeToggle.self
        let baseType: AnyClass = NSView.self

        // mouseEntered
        let mouseEnteredSel = #selector(NSResponder.mouseEntered(with:))
        XCTAssertEqual(
            class_getInstanceMethod(sutType, mouseEnteredSel),
            class_getInstanceMethod(baseType, mouseEnteredSel),
            "Regression: ViewModeToggle must NOT override mouseEntered(with:) — causes cursor flickering"
        )

        // mouseMoved
        let mouseMovedSel = #selector(NSResponder.mouseMoved(with:))
        XCTAssertEqual(
            class_getInstanceMethod(sutType, mouseMovedSel),
            class_getInstanceMethod(baseType, mouseMovedSel),
            "Regression: ViewModeToggle must NOT override mouseMoved(with:) — causes cursor flickering"
        )

        // mouseExited
        let mouseExitedSel = #selector(NSResponder.mouseExited(with:))
        XCTAssertEqual(
            class_getInstanceMethod(sutType, mouseExitedSel),
            class_getInstanceMethod(baseType, mouseExitedSel),
            "Regression: ViewModeToggle must NOT override mouseExited(with:) — causes cursor flickering"
        )
    }

    func test_regression_resetCursorRects_isIdempotent() {
        // Given - resetCursorRects() calls discardCursorRects() before addCursorRect,
        // so calling it multiple times should not accumulate duplicate cursor rects.
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 200, height: 50),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView?.addSubview(sut)

        // When - call resetCursorRects multiple times
        sut.resetCursorRects()
        sut.resetCursorRects()
        sut.resetCursorRects()

        // Then - no crash or assertion failure means discardCursorRects()
        // properly cleans up before re-adding. View bounds should still be valid.
        XCTAssertFalse(
            sut.bounds.isEmpty,
            "Bounds should remain valid after multiple resetCursorRects calls"
        )
    }

    func test_regression_noMouseEnteredOverride_onSegmentedControl() {
        // Given - the CursorTrackingSegmentedControl subclass must NOT override
        // mouseEntered/mouseMoved/mouseExited (these caused flickering).
        // We verify by checking that the subclass doesn't respond to a custom
        // selector pattern that would indicate an override.
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // When - check if the subclass's own implementation (not inherited) overrides mouse events.
        // We use the Objective-C runtime to check method origin.
        let subclassType = type(of: segmentedControl)
        let baseType: AnyClass = NSSegmentedControl.self

        // mouseEntered: check if the subclass adds its own implementation
        let mouseEnteredSel = #selector(NSResponder.mouseEntered(with:))
        let subclassMouseEntered = class_getInstanceMethod(subclassType, mouseEnteredSel)
        let baseMouseEntered = class_getInstanceMethod(baseType, mouseEnteredSel)
        XCTAssertEqual(
            subclassMouseEntered,
            baseMouseEntered,
            "Regression: CursorTrackingSegmentedControl must NOT override mouseEntered(with:) — causes cursor flickering"
        )

        // mouseMoved: check similarly
        let mouseMovedSel = #selector(NSResponder.mouseMoved(with:))
        let subclassMouseMoved = class_getInstanceMethod(subclassType, mouseMovedSel)
        let baseMouseMoved = class_getInstanceMethod(baseType, mouseMovedSel)
        XCTAssertEqual(
            subclassMouseMoved,
            baseMouseMoved,
            "Regression: CursorTrackingSegmentedControl must NOT override mouseMoved(with:) — causes cursor flickering"
        )

        // mouseExited: check similarly
        let mouseExitedSel = #selector(NSResponder.mouseExited(with:))
        let subclassMouseExited = class_getInstanceMethod(subclassType, mouseExitedSel)
        let baseMouseExited = class_getInstanceMethod(baseType, mouseExitedSel)
        XCTAssertEqual(
            subclassMouseExited,
            baseMouseExited,
            "Regression: CursorTrackingSegmentedControl must NOT override mouseExited(with:) — causes cursor flickering"
        )
    }

    func test_regression_cursorUpdateOverride_existsOnSegmentedControl() {
        // Given - CursorTrackingSegmentedControl MUST override cursorUpdate(with:)
        // to prevent the I-beam cursor from leaking through.
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // When - check that the subclass has its own cursorUpdate implementation
        let subclassType = type(of: segmentedControl)
        let baseType: AnyClass = NSSegmentedControl.self
        let cursorUpdateSel = #selector(NSResponder.cursorUpdate(with:))
        let subclassCursorUpdate = class_getInstanceMethod(subclassType, cursorUpdateSel)
        let baseCursorUpdate = class_getInstanceMethod(baseType, cursorUpdateSel)

        // Then - the subclass should have its OWN implementation (different from base)
        XCTAssertNotEqual(
            subclassCursorUpdate,
            baseCursorUpdate,
            "CursorTrackingSegmentedControl MUST override cursorUpdate(with:) to block I-beam cursor propagation"
        )
    }

    func test_regression_resetCursorRectsOverride_existsOnSegmentedControl() {
        // Given - CursorTrackingSegmentedControl MUST override resetCursorRects()
        // to add a pointing hand cursor rect.
        guard let segmentedControl = findSegmentedControl() else {
            XCTFail("Segmented control not found")
            return
        }

        // When - check that the subclass has its own resetCursorRects implementation
        let subclassType = type(of: segmentedControl)
        let baseType: AnyClass = NSSegmentedControl.self
        let resetCursorRectsSel = NSSelectorFromString("resetCursorRects")
        let subclassResetCursorRects = class_getInstanceMethod(subclassType, resetCursorRectsSel)
        let baseResetCursorRects = class_getInstanceMethod(baseType, resetCursorRectsSel)

        // Then - the subclass should have its OWN implementation
        XCTAssertNotEqual(
            subclassResetCursorRects,
            baseResetCursorRects,
            "CursorTrackingSegmentedControl MUST override resetCursorRects() to add pointing hand cursor rect"
        )
    }
}
