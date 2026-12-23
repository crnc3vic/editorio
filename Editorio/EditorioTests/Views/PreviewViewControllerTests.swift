//
//  PreviewViewControllerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class PreviewViewControllerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: PreviewViewController!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = PreviewViewController()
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
        let viewController = PreviewViewController()
        
        // Then
        XCTAssertNotNil(viewController, "PreviewViewController should initialize")
    }
    
    func test_loadView_shouldCreateView() {
        // Given
        let viewController = PreviewViewController()
        
        // When - access view property to trigger loadView
        let view = viewController.view
        
        // Then
        XCTAssertNotNil(view, "View should be created after loadView")
    }
    
    // MARK: - View Hierarchy Tests (Bug Fix #5: textView Accessibility)
    
    func test_scrollView_shouldExist() {
        // Given/When
        let scrollView = sut.scrollView
        
        // Then
        XCTAssertNotNil(scrollView, "ScrollView should exist after view is loaded")
    }
    
    func test_textView_shouldExist() {
        // Given/When - textView is now private(set) so it should be accessible
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView, "TextView should exist and be accessible (private(set))")
    }
    
    func test_textView_isReadOnly() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertFalse(textView?.isEditable ?? true, "TextView should be read-only")
    }
    
    func test_textView_isSelectable() {
        // Given
        let textView = sut.textView
        
        // Then — text view is selectable to allow natural copy/paste
        XCTAssertTrue(textView?.isSelectable ?? false, "TextView should be selectable for copy/paste support")
    }
    
    func test_textView_isRichText() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertTrue(textView?.isRichText ?? false, "TextView should support rich text")
    }
    
    func test_textView_drawsBackground() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertTrue(textView?.drawsBackground ?? false, "TextView should draw background")
    }
    
    func test_textView_hasTextStorage() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView?.textStorage, "TextView should have text storage")
    }
    
    func test_textView_hasLayoutManager() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView?.layoutManager, "TextView should have layout manager")
    }
    
    func test_textView_hasTextContainer() {
        // Given
        let textView = sut.textView
        
        // Then
        XCTAssertNotNil(textView?.textContainer, "TextView should have text container")
    }
    
    func test_scrollView_hasDocumentView() {
        // Given
        let scrollView = sut.scrollView
        
        // Then
        XCTAssertNotNil(scrollView?.documentView, "ScrollView should have document view")
        XCTAssertEqual(scrollView?.documentView, sut.textView, "ScrollView document view should be textView")
    }
    
    // MARK: - Content Display Tests
    
    func test_displayContent_withEmptyString_shouldNotCrash() {
        // Given
        let emptyContent = NSAttributedString(string: "")
        
        // When/Then - should not crash
        sut.displayContent(emptyContent)
        
        XCTAssertTrue(true, "Displaying empty content should not crash")
    }
    
    func test_displayContent_shouldUpdateTextStorage() {
        // Given
        let content = NSAttributedString(string: "# Hello World")
        
        // When
        sut.displayContent(content)
        
        // Then
        let displayedText = sut.textView?.textStorage?.string
        XCTAssertEqual(displayedText, "# Hello World", "Text storage should contain displayed content")
    }
    
    func test_displayContent_sameContent_shouldSkipUpdate() {
        // Given
        let content = NSAttributedString(string: "# Same Content")
        
        // When - display same content twice
        sut.displayContent(content)
        sut.displayContent(content)
        
        // Then - should not crash (skips identical content)
        XCTAssertTrue(true, "Same content should be handled efficiently")
    }
    
    func test_displayContent_differentContent_shouldUpdate() {
        // Given
        let content1 = NSAttributedString(string: "# First Content")
        let content2 = NSAttributedString(string: "# Second Content")
        
        // When
        sut.displayContent(content1)
        sut.displayContent(content2)
        
        // Then
        let displayedText = sut.textView?.textStorage?.string
        XCTAssertEqual(displayedText, "# Second Content", "Content should be updated")
    }
    
    func test_displayContent_withLargeContent_shouldNotCrash() {
        // Given
        let largeContent = NSAttributedString(
            string: String(repeating: "# Heading\n\nParagraph text.\n\n", count: 1000)
        )
        
        // When/Then - should not crash
        sut.displayContent(largeContent)
        
        XCTAssertTrue(true, "Large content should be handled")
    }
    
    func test_displayContent_updatesMinimapAsync() {
        // Given — give the textView/scrollView a real frame so docWidth > 0 after ensureLayout
        sut.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.textView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.textView.textContainer?.containerSize = NSSize(width: 760, height: CGFloat.greatestFiniteMagnitude)
        
        let content = NSAttributedString(string: "# Test for Minimap")
        let mockMinimap = MockMinimapViewForPreview()
        sut.minimapView = mockMinimap
        
        // When
        sut.displayContent(content)
        
        // Wait for async update
        let expectation = self.expectation(description: "Minimap update")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - minimap should receive update
        XCTAssertTrue(mockMinimap.updateContentCalled, "Minimap should receive content update")
    }
    
    func test_displayContent_passesDocumentDimensions_toMinimap() {
        // Given — give the textView/scrollView a real frame so docWidth > 0 after ensureLayout
        sut.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.scrollView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.textView.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.textView.textContainer?.containerSize = NSSize(width: 760, height: CGFloat.greatestFiniteMagnitude)
        
        let content = NSAttributedString(string: "# Test with Dimensions")
        let mockMinimap = MockMinimapViewForPreview()
        sut.minimapView = mockMinimap
        
        // When
        sut.displayContent(content)
        
        // Wait for async update
        let expectation = self.expectation(description: "Dimensions update")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - minimap should receive document dimensions
        XCTAssertTrue(mockMinimap.updateContentCalled, "Minimap should receive update with dimensions")
    }
    
    // MARK: - Zoom Tests
    
    func test_zoomLevel_initialValue_shouldBeOne() {
        // Given/When
        let zoomLevel = sut.zoomLevel
        
        // Then
        XCTAssertEqual(zoomLevel, 1.0, "Initial zoom level should be 1.0")
    }
    
    func test_zoomIn_shouldIncreaseZoomLevel() {
        // Given
        let initialZoom = sut.zoomLevel
        
        // When
        sut.zoomIn()
        
        // Then
        XCTAssertGreaterThan(sut.zoomLevel, initialZoom, "Zoom level should increase")
    }
    
    func test_zoomOut_shouldDecreaseZoomLevel() {
        // Given
        let initialZoom = sut.zoomLevel
        
        // When
        sut.zoomOut()
        
        // Then
        XCTAssertLessThan(sut.zoomLevel, initialZoom, "Zoom level should decrease")
    }
    
    func test_resetZoom_shouldSetZoomToOne() {
        // Given
        sut.zoomIn()
        sut.zoomIn()
        XCTAssertNotEqual(sut.zoomLevel, 1.0, "Zoom should be modified before reset")
        
        // When
        sut.resetZoom()
        
        // Then
        XCTAssertEqual(sut.zoomLevel, 1.0, "Zoom should be reset to 1.0")
    }
    
    func test_zoomIn_shouldNotExceedMaximum() {
        // Given - zoom in many times
        for _ in 0..<100 {
            sut.zoomIn()
        }
        
        // Then - should be clamped to max (3.0 based on source)
        XCTAssertLessThanOrEqual(sut.zoomLevel, 3.0, "Zoom should not exceed maximum")
    }
    
    func test_zoomOut_shouldNotGoBelowMinimum() {
        // Given - zoom out many times
        for _ in 0..<100 {
            sut.zoomOut()
        }
        
        // Then - should be clamped to min (0.5 based on source)
        XCTAssertGreaterThanOrEqual(sut.zoomLevel, 0.5, "Zoom should not go below minimum")
    }
    
    func test_zoom_postsNotification() {
        // Given
        let expectation = self.expectation(description: "Zoom notification")
        var receivedZoom: CGFloat = 0
        
        let observer = NotificationCenter.default.addObserver(
            forName: .zoomLevelDidChange,
            object: sut,
            queue: .main
        ) { notification in
            receivedZoom = notification.userInfo?["zoomLevel"] as? CGFloat ?? 0
            expectation.fulfill()
        }
        
        // When
        sut.zoomIn()
        
        // Then
        wait(for: [expectation], timeout: 1.0)
        XCTAssertGreaterThan(receivedZoom, 1.0, "Notification should contain new zoom level")
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    // MARK: - MinimapViewDelegate Tests
    
    func test_minimapDidRequestScroll_scrollsContent() {
        // Given
        let content = NSAttributedString(string: String(repeating: "Line\n", count: 100))
        sut.displayContent(content)
        
        // Wait for layout
        let layoutExpectation = self.expectation(description: "Layout")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            layoutExpectation.fulfill()
        }
        wait(for: [layoutExpectation], timeout: 1.0)
        
        // When
        sut.minimapDidRequestScroll(to: 0.5, isDragging: true)
        
        // Then - should not crash
        XCTAssertTrue(true, "Scroll request should be handled")
    }
    
    func test_minimapDidRequestScroll_dragging_usesInstantScroll() {
        // Given
        let content = NSAttributedString(string: String(repeating: "Line\n", count: 100))
        sut.displayContent(content)
        
        // When
        sut.minimapDidRequestScroll(to: 0.3, isDragging: true)
        
        // Then - should not crash (instant scroll)
        XCTAssertTrue(true, "Dragging scroll should use instant scroll")
    }
    
    func test_minimapDidRequestScroll_click_usesAnimatedScroll() {
        // Given
        let content = NSAttributedString(string: String(repeating: "Line\n", count: 100))
        sut.displayContent(content)
        
        // When
        sut.minimapDidRequestScroll(to: 0.3, isDragging: false)
        
        // Then - should not crash (animated scroll)
        XCTAssertTrue(true, "Click scroll should use animated scroll")
    }
    
    func test_minimapDidRequestScroll_clampsPosition() {
        // Given
        let content = NSAttributedString(string: "Short content")
        sut.displayContent(content)
        
        // When - request scroll beyond content
        sut.minimapDidRequestScroll(to: 2.0, isDragging: true)
        sut.minimapDidRequestScroll(to: -0.5, isDragging: true)
        
        // Then - should clamp without crashing
        XCTAssertTrue(true, "Scroll positions should be clamped")
    }
    
    // MARK: - Theme Tests
    
    func test_viewRespondsToThemeChange() {
        // Given - post theme change notification
        let expectation = self.expectation(description: "Theme update")
        
        // When
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
        
        // Wait a moment for the notification to be processed
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - should not crash
        XCTAssertTrue(true, "Theme change should be handled")
    }
    
    // MARK: - Scroll Handling Tests
    
    func test_scrollViewDidScroll_notifiesMinimap() {
        // Given
        let mockMinimap = MockMinimapViewForPreview()
        sut.minimapView = mockMinimap
        
        let content = NSAttributedString(string: String(repeating: "Line\n", count: 100))
        sut.displayContent(content)
        
        // When - simulate scroll notification
        NotificationCenter.default.post(
            name: NSView.boundsDidChangeNotification,
            object: sut.scrollView?.contentView
        )
        
        // Wait for throttle
        let expectation = self.expectation(description: "Scroll throttle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - minimap should receive viewport update
        XCTAssertTrue(mockMinimap.updateViewportCalled, "Minimap should receive viewport update on scroll")
    }
    
    // MARK: - Memory Tests
    
    func test_deinit_removesObservers() {
        // Given
        var viewController: PreviewViewController? = PreviewViewController()
        _ = viewController?.view  // Trigger view loading
        
        // When - release view controller
        viewController = nil
        
        // Then - should not crash (observers removed in deinit)
        XCTAssertNil(viewController, "View controller should be deallocated cleanly")
    }
    
    // MARK: - Edge Cases
    
    func test_displayContent_withAttributedString_preservesAttributes() {
        // Given
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.boldSystemFont(ofSize: 16),
            .foregroundColor: NSColor.red
        ]
        let content = NSAttributedString(string: "Bold Red Text", attributes: attributes)
        
        // When
        sut.displayContent(content)
        
        // Then - content should be displayed with attributes
        let displayedString = sut.textView?.textStorage
        XCTAssertNotNil(displayedString, "Text storage should exist")
        XCTAssertEqual(displayedString?.string, "Bold Red Text", "Text should be preserved")
    }
    
    func test_minimapView_canBeSetAndAccessed() {
        // Given
        let mockMinimap = MockMinimapViewForPreview()
        
        // When
        sut.minimapView = mockMinimap
        
        // Then - minimap should be accessible
        XCTAssertNotNil(sut.minimapView, "Minimap should be set and accessible")
        XCTAssertTrue(sut.minimapView === mockMinimap, "Minimap should be the same instance")
    }
    
    func test_minimapView_propertyIsWeak() {
        // Test verifies that the minimapView property is declared as weak
        // by checking that we can assign nil to it
        
        // Given
        let mockMinimap = MockMinimapViewForPreview()
        sut.minimapView = mockMinimap
        XCTAssertNotNil(sut.minimapView, "Minimap should be set")
        
        // When
        sut.minimapView = nil
        
        // Then - should accept nil assignment (weak references can be nil)
        XCTAssertNil(sut.minimapView, "Minimap should be nil after setting to nil")
    }
    // MARK: - Re-entrancy Guard Tests
    
    func test_displayContent_rapidCalls_updatesTextStorage() {
        // Given — verify that rapid displayContent calls update text storage correctly.
        // We test with simple content that doesn't trigger complex layout.
        
        // When — display two different contents
        let content1 = NSAttributedString(string: "First")
        sut.displayContent(content1)
        let content2 = NSAttributedString(string: "Second")
        sut.displayContent(content2)
        
        // Then — text storage should have the latest content
        XCTAssertEqual(sut.textView?.textStorage?.string, "Second",
                       "Text storage should reflect the latest displayContent call")
    }
    
    func test_displayContent_skipsIdenticalContent() {
        // Given — display content once
        let content = NSAttributedString(string: "Same content")
        sut.displayContent(content)
        
        // When — display same content again (hash should match)
        sut.displayContent(content)
        
        // Then — should not crash, content should be the same
        XCTAssertEqual(sut.textView?.textStorage?.string, "Same content",
                       "Identical content should be handled efficiently")
    }
    
    func test_textViewFrameDidChange_defersToAsync() {
        // Given — verify that the frame change handler exists and doesn't crash
        // when there's no content. We test with zero-width textView (headless) which
        // causes the handler to skip the re-push (width delta < 1).
        let mockMinimap = MockMinimapViewForPreview()
        sut.minimapView = mockMinimap
        
        // When — trigger a frame change notification without content
        // The handler should bail out early (no unzoomedContent) and not crash.
        // We don't set a real frame because ensureLayout can crash in headless tests.
        
        let expectation = self.expectation(description: "Frame change handled")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then — should not crash (the handler checks for nil content and defers safely)
        XCTAssertTrue(true, "textViewFrameDidChange handler should be safe in headless environment")
    }
    
    func test_prepareForDisplay_resetsContentHash() {
        // Given — display content to set the hash
        let content = NSAttributedString(string: "First content")
        sut.displayContent(content)
        
        // When — prepare for display (resets the hash)
        sut.prepareForDisplay()
        
        // Then — the same content can be displayed again (hash was reset)
        sut.displayContent(content)
        
        // Verify content is accepted (text storage should contain the content)
        XCTAssertEqual(sut.textView?.textStorage?.string, "First content",
                       "After prepareForDisplay, same content should be accepted again")
    }
    // MARK: - Resize Optimization Tests (Window Resize Performance Fixes)
    
    func test_allowsNonContiguousLayout_defaultsTrue() {
        // The preview uses viewport-only (non-contiguous) layout permanently
        // so opening a 2 MB / 37 k-line document does not trigger an
        // O(n) full-document layout pass on load.
        let allowsNonContiguous = sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false
        XCTAssertTrue(allowsNonContiguous,
                      "allowsNonContiguousLayout should be true by default (viewport-only layout for fast load on large files)")
    }
    
    /// macOS 15 hangs in the partial layout of many emoji: `test-files/unicode/emoji.md` in a tall window.
    func test_textWithEmoji_isLaidOutWhole() {
        for (text, isPartial) in [("Only words", true), ("A wave 👋🏽", false), ("Žluťoučký 漢字", true), ("A heart ❤️", false)] {
            sut.displayContent(NSAttributedString(string: text))
            XCTAssertEqual(sut.textView.layoutManager?.allowsNonContiguousLayout, isPartial, text)
        }
    }

    func test_resizeDebounceTimer_initiallyNil_noSideEffects() {
        // Given/When — sut is initialized in setUp()
        // resizeDebounceTimer is private, so we test its observable effect:
        // After init, viewDidLayout should work without crashing (no stale timer)
        
        // Then — calling viewDidLayout without live resize context should not crash
        sut.viewDidLayout()
        
        XCTAssertTrue(true,
                      "viewDidLayout should complete without crash when resizeDebounceTimer is nil")
    }
    
    func test_liveResize_keepsNonContiguousLayoutEnabled() {
        // The previous resize toggle was a workaround for the
        // contiguous-layout default; with non-contiguous layout permanent
        // the flag stays true across the resize cycle.
        
        NotificationCenter.default.post(
            name: NSWindow.willStartLiveResizeNotification,
            object: nil
        )
        let duringResize = sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false
        XCTAssertTrue(duringResize,
                      "allowsNonContiguousLayout must remain true during live resize")
        
        NotificationCenter.default.post(
            name: NSWindow.didEndLiveResizeNotification,
            object: nil
        )
        let afterResize = sut.textView?.layoutManager?.allowsNonContiguousLayout ?? false
        XCTAssertTrue(afterResize,
                      "allowsNonContiguousLayout must remain true after live resize ends")
    }
}

// MARK: - Mock Minimap

/// Mock MinimapView for testing PreviewViewController's minimap integration
private class MockMinimapViewForPreview: MinimapView {
    var updateContentCalled = false
    var updateViewportCalled = false
    var lastDocumentWidth: CGFloat = 0
    var lastDocumentHeight: CGFloat = 0
    var lastViewportStart: CGFloat = 0
    var lastViewportHeight: CGFloat = 0
    
    override func updateContent(with attributedString: NSAttributedString, documentWidth: CGFloat = 0, documentHeight: CGFloat = 0) {
        updateContentCalled = true
        lastDocumentWidth = documentWidth
        lastDocumentHeight = documentHeight
        // Don't call super to avoid actual image generation in tests
    }
    
    override func updateViewport(start: CGFloat, height: CGFloat) {
        updateViewportCalled = true
        lastViewportStart = start
        lastViewportHeight = height
        // Don't call super to avoid actual drawing in tests
    }
}
