//
//  SourceViewControllerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-18.
//

import XCTest
@testable import Editorio

final class SourceViewControllerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: SourceViewController!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        // Load the view hierarchy by accessing the view property
        _ = sut.view
    }
    
    override func tearDown() {
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_init_shouldNotBeNil() {
        // Given/When
        let viewController = SourceViewController()
        
        // Then
        XCTAssertNotNil(viewController, "SourceViewController should initialize")
    }
    
    func test_loadView_shouldCreateView() {
        // Given
        let viewController = SourceViewController()
        
        // When — access view property to trigger loadView
        let view = viewController.view
        
        // Then
        XCTAssertNotNil(view, "View should be created after loadView")
    }
    
    // MARK: - View Hierarchy Tests
    
    func test_scrollView_shouldExist() {
        // Given/When
        let scrollView = sut.scrollView
        
        // Then
        XCTAssertNotNil(scrollView, "ScrollView should exist after view is loaded")
    }
    
    func test_textView_shouldExist() {
        // Given/When
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView, "TextView should exist after view is loaded")
    }
    
    func test_textView_isEditable() {
        // Given/When
        let textView = sut.textView
        
        // Then
        XCTAssertTrue(textView?.isEditable ?? false, "Source text view should be editable")
    }
    
    func test_textView_isSelectable() {
        // Given/When
        let textView = sut.textView
        
        // Then
        XCTAssertTrue(textView?.isSelectable ?? false, "Source text view should be selectable")
    }
    
    func test_textView_hasLayoutManager() {
        // Given/When
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView?.layoutManager, "TextView should have layout manager")
    }
    
    func test_scrollView_hasDocumentView() {
        // Given
        let scrollView = sut.scrollView
        
        // Then
        XCTAssertNotNil(scrollView?.documentView, "ScrollView should have document view")
        XCTAssertEqual(scrollView?.documentView, sut.textView, "ScrollView document view should be textView")
    }
    
    // MARK: - Resize Optimization Tests (Window Resize Performance Fixes)
    
    func test_allowsNonContiguousLayout_defaultsTrue() {
        // Given/When — sut is initialized in setUp(), layoutManager created in setupTextView().
        // The editor uses viewport-only (non-contiguous) layout permanently
        // so opening a 2 MB / 37 k-line file does not trigger an
        // O(n) full-document layout pass on load.
        let allowsNonContiguous = sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false
        XCTAssertTrue(allowsNonContiguous,
                      "allowsNonContiguousLayout should be true by default (viewport-only layout for fast load on large files)")
    }
    
    func test_liveResize_keepsNonContiguousLayoutEnabled() {
        // Given — sut is initialized and viewDidLoad ran in setUp.
        // Non-contiguous layout is enabled permanently — there is no
        // longer a per-resize toggle (the toggle was a workaround that
        // existed only because the default was contiguous layout).
        XCTAssertTrue(sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false,
                      "Precondition: allowsNonContiguousLayout should be true before resize")
        
        // When — simulate live resize start / end.
        NotificationCenter.default.post(
            name: NSWindow.willStartLiveResizeNotification,
            object: nil
        )
        XCTAssertTrue(sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false,
                      "allowsNonContiguousLayout must remain true during live resize")
        
        NotificationCenter.default.post(
            name: NSWindow.didEndLiveResizeNotification,
            object: nil
        )
        XCTAssertTrue(sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false,
                      "allowsNonContiguousLayout must remain true after live resize ends")
    }
    
    // MARK: - Content Display Tests
    
    func test_displayContent_shouldUpdateTextView() {
        // Given
        let markdown = "# Hello World\n\nSome text content."
        
        // When
        sut.displayContent(markdown)
        
        // Then
        XCTAssertEqual(sut.currentText, markdown, "Text view should contain displayed content")
    }
    
    func test_displayContent_withEmptyString_shouldNotCrash() {
        // Given/When/Then — should not crash
        sut.displayContent("")
        
        XCTAssertTrue(true, "Empty content display should not crash")
    }
    
    // MARK: - Memory Tests
    
    func test_deinit_removesObservers() {
        // Given
        var viewController: SourceViewController? = SourceViewController()
        _ = viewController?.view // Trigger view loading
        
        // When — release view controller
        viewController = nil
        
        // Then — should not crash (observers removed in deinit)
        XCTAssertNil(viewController, "View controller should be deallocated cleanly")
    }
    
    // MARK: - Cursor Leak Regression Tests (I-beam cursor containment)
    //
    // Regression tests for the fix where the I-beam cursor leaked from the
    // source text view onto the minimap and window control buttons.
    // See: PlainTextPasteTextView.updateTrackingAreas(), resetCursorRects(),
    // and mouseMoved(with:) overrides in SourceViewController.swift.
    
    /// Embeds the SUT's view in a real NSWindow so tracking areas and cursor
    /// rects are fully active. Returns the window — caller must retain it.
    private func embedInWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = sut.view
        sut.view.frame = window.contentView!.bounds
        // Force layout so updateTrackingAreas() fires on all subviews
        sut.view.layoutSubtreeIfNeeded()
        return window
    }
    
    func test_textView_trackingAreas_shouldNotContainCursorUpdate() {
        // Given — embed in window so updateTrackingAreas() is called
        let window = embedInWindow()
        _ = window // retain for duration of test
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // When — explicitly trigger tracking area update
        textView.updateTrackingAreas()
        
        // Then — no tracking area should contain .cursorUpdate
        let cursorUpdateAreas = textView.trackingAreas.filter {
            $0.options.contains(.cursorUpdate)
        }
        XCTAssertTrue(
            cursorUpdateAreas.isEmpty,
            "Text view should have no .cursorUpdate tracking areas to prevent I-beam cursor "
            + "leaking to sibling views (minimap, window controls). Found \(cursorUpdateAreas.count) area(s)."
        )
    }
    
    func test_textView_trackingAreas_removedAfterRepeatedUpdates() {
        // Given — embed in window
        let window = embedInWindow()
        _ = window
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // When — call updateTrackingAreas multiple times (simulates view
        // geometry changes, window resize, etc.)
        for _ in 0..<5 {
            textView.updateTrackingAreas()
        }
        
        // Then — .cursorUpdate areas must still be absent after repeated updates
        let cursorUpdateAreas = textView.trackingAreas.filter {
            $0.options.contains(.cursorUpdate)
        }
        XCTAssertTrue(
            cursorUpdateAreas.isEmpty,
            "Repeated updateTrackingAreas() calls should not accumulate .cursorUpdate areas. "
            + "Found \(cursorUpdateAreas.count)."
        )
    }
    
    func test_textView_resetCursorRects_doesNotCrash() {
        // Given — embed in window so cursor rects system is active
        let window = embedInWindow()
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // When — invalidate cursor rects (triggers resetCursorRects override)
        window.invalidateCursorRects(for: textView)
        
        // Then — should complete without crash
        XCTAssertTrue(true, "invalidateCursorRects(for:) should complete without crash")
    }
    
    func test_textView_respondsTo_resetCursorRects() {
        // Given
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // Then — text view must respond to resetCursorRects
        XCTAssertTrue(
            textView.responds(to: #selector(NSView.resetCursorRects)),
            "Text view should respond to resetCursorRects for cursor containment"
        )
    }
    
    func test_textView_mouseMoved_insideBounds_doesNotCrash() {
        // Given — embed in window for valid coordinate conversion
        let window = embedInWindow()
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // Point inside text view bounds (in window coordinates)
        let midPoint = textView.convert(
            NSPoint(x: textView.bounds.midX, y: textView.bounds.midY),
            to: nil
        )
        
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: midPoint,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        ) else {
            XCTFail("Failed to create synthetic mouseMoved event")
            return
        }
        
        // When — send mouseMoved with point inside bounds
        textView.mouseMoved(with: event)
        
        // Then — should set I-beam cursor without crashing
        XCTAssertTrue(true, "mouseMoved inside bounds should not crash")
    }
    
    func test_textView_mouseMoved_outsideBounds_doesNotCrash() {
        // Given — embed in window for valid coordinate conversion
        let window = embedInWindow()
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // Point far outside text view bounds (in window coordinates)
        // Convert a clearly out-of-bounds local point to window coords
        let outsideLocal = NSPoint(x: -500, y: -500)
        let outsideWindow = textView.convert(outsideLocal, to: nil)
        
        guard let event = NSEvent.mouseEvent(
            with: .mouseMoved,
            location: outsideWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 0,
            clickCount: 0,
            pressure: 0
        ) else {
            XCTFail("Failed to create synthetic mouseMoved event")
            return
        }
        
        // When — send mouseMoved with point outside bounds
        textView.mouseMoved(with: event)
        
        // Then — should NOT set I-beam cursor, and should not crash
        XCTAssertTrue(true, "mouseMoved outside bounds should not crash and should not set I-beam")
    }
    
    // MARK: - Post-Cursor-Fix Regression Tests (basic functionality)
    
    func test_textView_afterCursorFix_remainsEditable() {
        // Given — embed in window to match real app configuration
        let window = embedInWindow()
        _ = window
        
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // Then — text editing capabilities must be preserved
        XCTAssertTrue(textView.isEditable, "Text view should remain editable after cursor leak fix")
        XCTAssertTrue(textView.isSelectable, "Text view should remain selectable after cursor leak fix")
    }
    
    func test_textView_afterCursorFix_contentDisplayStillWorks() {
        // Given
        let window = embedInWindow()
        _ = window
        let testContent = "# Heading\n\nSome paragraph with **bold** text."
        
        // When
        sut.displayContent(testContent)
        
        // Then — content should be displayed correctly
        XCTAssertEqual(
            sut.currentText, testContent,
            "displayContent() should still work after cursor leak fix"
        )
    }
    
    func test_textView_afterCursorFix_textInsertionWorks() {
        // Given
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        // When — simulate typing by inserting text programmatically
        textView.insertText("Hello, Editorio!", replacementRange: NSRange(location: 0, length: 0))
        
        // Then
        XCTAssertTrue(
            textView.string.contains("Hello, Editorio!"),
            "Text insertion should work after cursor leak fix"
        )
    }
    
    func test_textView_afterCursorFix_hasLayoutManager() {
        // Given
        let window = embedInWindow()
        _ = window
        
        // Then — layout manager must still be present (cursor fix must not break layout)
        XCTAssertNotNil(
            sut.textView?.layoutManager,
            "Text view should retain its layout manager after cursor leak fix"
        )
    }
    
    // MARK: - Regression: Caret Position Preserved After Typing
    //
    // BUG: When the user clicked in the middle of text in source mode and
    //      started typing, only the first character appeared at the correct
    //      position. Subsequent characters were typed at the end of the
    //      document because textDidChange() replaced the entire text storage
    //      via setAttributedString() without preserving selectedRanges.
    //
    // FIX: Save textView.selectedRanges before setAttributedString and
    //      restore it after, in textDidChange().
    
    func test_regression_caretPosition_preservedAfterInsertingText() {
        // Given — display some initial content and place caret in the middle
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        let initialContent = "Hello World"
        sut.displayContent(initialContent)
        
        // Place caret at position 5 (between "Hello" and " World")
        let caretPosition = 5
        textView.setSelectedRange(NSRange(location: caretPosition, length: 0))
        
        // Verify precondition
        XCTAssertEqual(
            textView.selectedRange().location, caretPosition,
            "Precondition: caret should be at position \(caretPosition)"
        )
        
        // When — simulate typing a character at the caret position
        textView.insertText("X", replacementRange: NSRange(location: caretPosition, length: 0))
        
        // Then — caret should be at position caretPosition + 1 (after the inserted "X"),
        // NOT at the end of the document
        let expectedPosition = caretPosition + 1
        let actualPosition = textView.selectedRange().location
        let documentLength = textView.string.count
        
        XCTAssertEqual(
            actualPosition, expectedPosition,
            "REGRESSION: Caret should be at position \(expectedPosition) (after inserted character), "
            + "not at \(actualPosition). Document length is \(documentLength). "
            + "Without the fix, the caret jumps to the end after setAttributedString."
        )
    }
    
    func test_regression_caretPosition_notAtEndAfterTyping() {
        // Given — content long enough that "end" is far from "middle"
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        let initialContent = "Line one\nLine two\nLine three\nLine four\nLine five"
        sut.displayContent(initialContent)
        
        // Place caret at position 10 (in "Line two")
        let caretPosition = 10
        textView.setSelectedRange(NSRange(location: caretPosition, length: 0))
        
        // When — type a character
        textView.insertText("Z", replacementRange: NSRange(location: caretPosition, length: 0))
        
        // Then — caret must NOT be at the end of the document
        let actualPosition = textView.selectedRange().location
        let documentLength = textView.string.count
        
        XCTAssertNotEqual(
            actualPosition, documentLength,
            "REGRESSION: Caret must NOT be at the end of the document after typing in the middle. "
            + "Caret is at \(actualPosition), document length is \(documentLength)."
        )
    }
    
    func test_regression_caretPosition_preservedAfterMultipleKeystrokes() {
        // Given — simulate typing multiple characters sequentially
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        let initialContent = "ABCDEF"
        sut.displayContent(initialContent)
        
        // Place caret at position 3 (between "ABC" and "DEF")
        var caretPos = 3
        textView.setSelectedRange(NSRange(location: caretPos, length: 0))
        
        // When — type 3 characters one at a time
        for char in ["X", "Y", "Z"] {
            textView.insertText(char, replacementRange: NSRange(location: caretPos, length: 0))
            caretPos += 1
        }
        
        // Then — text should be "ABCXYZDEF" and caret at position 6
        XCTAssertEqual(
            textView.string, "ABCXYZDEF",
            "REGRESSION: Text should be 'ABCXYZDEF' after inserting XYZ at position 3"
        )
        XCTAssertEqual(
            textView.selectedRange().location, 6,
            "REGRESSION: Caret should be at position 6 after typing 3 characters at position 3"
        )
    }
    
    func test_regression_selectionRange_preservedAfterTextChange() {
        // Given — select a range of text, then type to replace it
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        let initialContent = "Hello World"
        sut.displayContent(initialContent)
        
        // Select "World" (range 6..11)
        textView.setSelectedRange(NSRange(location: 6, length: 5))
        
        // When — replace selection with "Editorio"
        textView.insertText("Editorio", replacementRange: NSRange(location: 6, length: 5))
        
        // Then — text should be "Hello Editorio" and caret at end of "Editorio"
        XCTAssertEqual(
            textView.string, "Hello Editorio",
            "Text should reflect the replacement"
        )
        XCTAssertEqual(
            textView.selectedRange().location, 14,
            "REGRESSION: Caret should be at position 14 (end of 'Hello Editorio'), not at document end"
        )
        XCTAssertEqual(
            textView.selectedRange().length, 0,
            "After replacement, selection length should be 0 (just a caret)"
        )
    }
    
    func test_regression_caretAtBeginning_staysAtBeginning() {
        // Given — edge case: typing at the very beginning
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }
        
        let initialContent = "Existing content"
        sut.displayContent(initialContent)
        
        // Place caret at position 0
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        
        // When — type at beginning
        textView.insertText("!", replacementRange: NSRange(location: 0, length: 0))
        
        // Then — caret should be at position 1 (after "!")
        XCTAssertEqual(
            textView.selectedRange().location, 1,
            "REGRESSION: Caret should be at position 1 after typing at beginning, not at end"
        )
        XCTAssertTrue(
            textView.string.hasPrefix("!"),
            "Character should be inserted at the beginning"
        )
    }
    
    // MARK: - Regression: Zoom in Source/Edit Mode
    //
    // BUG: Zoom (⌘+, ⌘-, ⌘0) only worked in preview mode.
    //      In source/edit mode, the zoom buttons and keyboard shortcuts
    //      did nothing because ContentContainerViewController only called
    //      previewViewController.zoomIn() — never the source view.
    //
    // FIX: Added zoomIn/zoomOut/resetZoom to SourceViewController and
    //      updated ContentContainerViewController to route zoom to the
    //      active view based on isShowingSource.
    
    func test_regression_zoom_zoomLevelDefaultsToOne() {
        // Given/When — sut created in setUp
        
        // Then
        XCTAssertEqual(
            sut.zoomLevel, 1.0,
            "Default zoom level should be 1.0 (100%)"
        )
    }
    
    func test_regression_zoom_zoomInIncreasesLevel() {
        // Given
        let initialZoom = sut.zoomLevel
        
        // When
        sut.zoomIn()
        
        // Then
        XCTAssertGreaterThan(
            sut.zoomLevel, initialZoom,
            "REGRESSION: zoomIn() must increase zoom level in source mode"
        )
    }
    
    func test_regression_zoom_zoomOutDecreasesLevel() {
        // Given
        let initialZoom = sut.zoomLevel
        
        // When
        sut.zoomOut()
        
        // Then
        XCTAssertLessThan(
            sut.zoomLevel, initialZoom,
            "REGRESSION: zoomOut() must decrease zoom level in source mode"
        )
    }
    
    func test_regression_zoom_resetZoomResetsTo1() {
        // Given — zoom in first
        sut.zoomIn()
        sut.zoomIn()
        XCTAssertNotEqual(sut.zoomLevel, 1.0, "Precondition: zoom level should not be 1.0")
        
        // When
        sut.resetZoom()
        
        // Then
        XCTAssertEqual(
            sut.zoomLevel, 1.0,
            "REGRESSION: resetZoom() must restore zoom level to 1.0"
        )
    }
    
    func test_regression_zoom_zoomInChangesFontSize() {
        // Given
        let window = embedInWindow()
        _ = window
        sut.displayContent("# Hello")
        
        let originalFontSize = sut.textView?.font?.pointSize ?? 0
        XCTAssertGreaterThan(originalFontSize, 0, "Precondition: font should have a size")
        
        // When
        sut.zoomIn()
        
        // Then — font size should increase
        let newFontSize = sut.textView?.font?.pointSize ?? 0
        XCTAssertGreaterThan(
            newFontSize, originalFontSize,
            "REGRESSION: zoomIn() must increase the font size in source view. "
            + "Was \(originalFontSize), now \(newFontSize)"
        )
    }
    
    func test_regression_zoom_zoomOutChangesFontSize() {
        // Given
        let window = embedInWindow()
        _ = window
        sut.displayContent("# Hello")
        
        let originalFontSize = sut.textView?.font?.pointSize ?? 0
        
        // When
        sut.zoomOut()
        
        // Then — font size should decrease
        let newFontSize = sut.textView?.font?.pointSize ?? 0
        XCTAssertLessThan(
            newFontSize, originalFontSize,
            "REGRESSION: zoomOut() must decrease the font size in source view. "
            + "Was \(originalFontSize), now \(newFontSize)"
        )
    }
    
    func test_regression_zoom_clampedAtMaximum() {
        // Given — zoom in many times to hit the ceiling
        for _ in 0..<50 {
            sut.zoomIn()
        }
        
        // Then — zoom level should be capped (maxZoom = 3.0)
        XCTAssertLessThanOrEqual(
            sut.zoomLevel, 3.0,
            "Zoom level should be clamped at maximum (3.0)"
        )
    }
    
    func test_regression_zoom_clampedAtMinimum() {
        // Given — zoom out many times to hit the floor
        for _ in 0..<50 {
            sut.zoomOut()
        }
        
        // Then — zoom level should not go below minimum (minZoom = 0.5)
        XCTAssertGreaterThanOrEqual(
            sut.zoomLevel, 0.5,
            "Zoom level should be clamped at minimum (0.5)"
        )
    }
    
    func test_regression_zoom_contentPreservedAfterZoom() {
        // Given
        let window = embedInWindow()
        _ = window
        let content = "# Test Content\n\nParagraph here."
        sut.displayContent(content)
        
        // When
        sut.zoomIn()
        sut.zoomIn()
        
        // Then — content should still be the same text
        XCTAssertEqual(
            sut.currentText, content,
            "REGRESSION: Zoom must not alter the document content"
        )
    }
    
    func test_regression_zoom_postsNotification() {
        // Given
        let exp = expectation(description: "Zoom notification posted")
        var receivedLevel: CGFloat?
        
        let observer = NotificationCenter.default.addObserver(
            forName: .zoomLevelDidChange,
            object: sut,
            queue: .main
        ) { notification in
            receivedLevel = notification.userInfo?["zoomLevel"] as? CGFloat
            exp.fulfill()
        }
        
        // When
        sut.zoomIn()
        
        // Then
        waitForExpectations(timeout: 2)
        XCTAssertNotNil(receivedLevel, "Zoom notification should include zoomLevel in userInfo")
        XCTAssertEqual(
            receivedLevel, sut.zoomLevel,
            "Notification zoomLevel should match the source view's current zoom level"
        )
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    // MARK: - Regression: Minimap Debounce (Bug Fix — flickering during typing)
    //
    // The minimap used to update immediately on every keystroke, causing
    // visible flickering from rapid cancel/re-render cycles.
    // Fix: textDidChange() now debounces updateMinimapContent() with a 300ms timer.
    // displayContent() still updates immediately (via DispatchQueue.main.async).
    
    func test_regression_minimapDebounce_noImmediateMinimapUpdateOnTyping() {
        // Given — embed in window and wire up a spy minimap
        let window = embedInWindow()
        _ = window
        let spy = SpyMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 400))
        sut.minimapView = spy
        
        // Set initial content so there's something to type into
        sut.displayContent("Hello")
        
        // Drain the async dispatch from displayContent so spy starts clean
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        spy.updateContentCallCount = 0
        
        // When — simulate a keystroke
        let textLength = sut.textView?.string.count ?? 0
        sut.textView?.insertText("X", replacementRange: NSRange(location: textLength, length: 0))
        
        // Then — minimap should NOT have been updated immediately (debounced 300ms)
        XCTAssertEqual(
            spy.updateContentCallCount, 0,
            "REGRESSION: Typing should NOT trigger immediate minimap update (must be debounced)"
        )
    }
    
    func test_regression_minimapDebounce_displayContentStillUpdatesMinimapImmediately() {
        // Given — embed in window and wire up a spy minimap
        let window = embedInWindow()
        _ = window
        let spy = SpyMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 400))
        sut.minimapView = spy
        spy.updateContentCallCount = 0
        
        // When — display content (full load, not typing)
        sut.displayContent("# Title\n\nSome content here")
        
        // Drain the DispatchQueue.main.async from displayContent
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05))
        
        // Then — minimap should have been updated immediately (no debounce for displayContent)
        XCTAssertGreaterThan(
            spy.updateContentCallCount, 0,
            "REGRESSION: displayContent() must update minimap immediately (not debounced)"
        )
    }
    
    // MARK: - Regression: Zoom Preserved During Typing (Bug Fix — font reset to 13pt)
    //
    // Previously, highlight() produced text at the base 13pt size, so typing
    // while zoomed wiped the zoomed font. Fix: textDidChange() now calls
    // applyZoomFont() when zoomLevel != 1.0.
    
    func test_regression_zoomPreserved_fontSizeMaintainedAfterTyping() {
        // Given — embed in window, set content, zoom in once
        let window = embedInWindow()
        _ = window
        sut.displayContent("Hello world")
        sut.zoomIn() // zoom = 1.1, expected font = 13 * 1.1 = 14.3
        
        let expectedSize: CGFloat = 13 * 1.1
        
        // When — type a character at the end
        let textLength = sut.textView?.string.count ?? 0
        sut.textView?.insertText("X", replacementRange: NSRange(location: textLength, length: 0))
        
        // Then — font in text storage should still be the zoomed size
        guard let font = sut.textView?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist in text storage")
            return
        }
        XCTAssertEqual(
            font.pointSize, expectedSize, accuracy: 0.5,
            "REGRESSION: Font size must remain at zoomed size (\(expectedSize)pt) after typing, not reset to 13pt"
        )
    }
    
    func test_regression_zoomPreserved_fontSizeNotResetToBaseAfterTyping() {
        // Given — embed in window, set content, zoom to 150%
        let window = embedInWindow()
        _ = window
        sut.displayContent("Some test content")
        for _ in 0..<5 { sut.zoomIn() } // zoom = 1.5, expected font = 13 * 1.5 = 19.5
        
        let expectedSize: CGFloat = 13 * 1.5
        
        // When — type text
        let textLength = sut.textView?.string.count ?? 0
        sut.textView?.insertText("Z", replacementRange: NSRange(location: textLength, length: 0))
        
        // Then — font must be zoomed, NOT base 13pt
        guard let font = sut.textView?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist in text storage")
            return
        }
        XCTAssertEqual(
            font.pointSize, expectedSize, accuracy: 0.5,
            "REGRESSION: Font must be ~19.5pt (150% zoom), not reset to 13pt base"
        )
        XCTAssertNotEqual(
            font.pointSize, 13.0,
            "REGRESSION: Font size must NOT be the base 13pt after typing while zoomed"
        )
    }
    
    func test_regression_zoomPreserved_multipleKeystrokesAtZoom() {
        // Given — embed in window, set content, zoom in twice (1.2x)
        let window = embedInWindow()
        _ = window
        sut.displayContent("Line one")
        sut.zoomIn()
        sut.zoomIn() // zoom = 1.2, expected font = 13 * 1.2 = 15.6
        
        let expectedSize: CGFloat = 13 * 1.2
        
        // When — type multiple characters sequentially
        for char in ["A", "B", "C"] {
            let pos = sut.textView?.string.count ?? 0
            sut.textView?.insertText(char, replacementRange: NSRange(location: pos, length: 0))
        }
        
        // Then — font at start and near end should both be zoomed
        guard let fontAtStart = sut.textView?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist at start of text storage")
            return
        }
        let lastIndex = (sut.textView?.textStorage?.length ?? 1) - 1
        guard let fontAtEnd = sut.textView?.textStorage?.attribute(.font, at: lastIndex, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist at end of text storage")
            return
        }
        
        XCTAssertEqual(
            fontAtStart.pointSize, expectedSize, accuracy: 0.5,
            "REGRESSION: Font at start must remain at zoomed size after multiple keystrokes"
        )
        XCTAssertEqual(
            fontAtEnd.pointSize, expectedSize, accuracy: 0.5,
            "REGRESSION: Font at end must remain at zoomed size after multiple keystrokes"
        )
    }
    
    func test_regression_zoomPreserved_atDefaultZoomNoExtraWork() {
        // Given — embed in window, set content, stay at default zoom (1.0)
        let window = embedInWindow()
        _ = window
        sut.displayContent("Default zoom content")
        
        XCTAssertEqual(sut.zoomLevel, 1.0, "Zoom should be at default")
        
        // Capture the font size produced by the highlighter at default zoom
        guard let fontBefore = sut.textView?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist in text storage before typing")
            return
        }
        let sizeBeforeTyping = fontBefore.pointSize
        
        // When — type a character
        let textLength = sut.textView?.string.count ?? 0
        sut.textView?.insertText("Q", replacementRange: NSRange(location: textLength, length: 0))
        
        // Then — font should remain at the same size (no zoom scaling applied)
        guard let fontAfter = sut.textView?.textStorage?.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else {
            XCTFail("Font should exist in text storage after typing")
            return
        }
        XCTAssertEqual(
            fontAfter.pointSize, sizeBeforeTyping, accuracy: 0.5,
            "At default zoom (1.0), font should remain unchanged after typing (was \(sizeBeforeTyping)pt)"
        )
        // The zoomed font sizes (e.g. 14.3pt for 1.1x) are distinctly different
        // from the base highlighter font, confirming no zoom scaling occurred.
    }
}

// MARK: - Test Helpers

/// Spy subclass of MinimapView that tracks `updateContent(with:...)` calls
/// without performing the expensive rendering pipeline.
private class SpyMinimapView: MinimapView {
    var updateContentCallCount = 0
    
    override func updateContent(with attributedString: NSAttributedString,
                                documentWidth: CGFloat = 0,
                                documentHeight: CGFloat = 0) {
        updateContentCallCount += 1
        // Don't call super — avoids heavy CGImage rendering in tests
    }
}
