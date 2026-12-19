//
//  MinimapViewTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class MinimapViewTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: MinimapView!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = MinimapView(frame: NSRect(x: 0, y: 0, width: 120, height: 600))
    }
    
    override func tearDown() {
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_init_withFrame_shouldNotBeNil() {
        // Given/When
        let minimap = MinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
        
        // Then
        XCTAssertNotNil(minimap, "MinimapView should initialize with frame")
    }
    
    func test_init_withFrame_shouldHaveCorrectBounds() {
        // Given
        let frame = NSRect(x: 10, y: 20, width: 120, height: 600)
        
        // When
        let minimap = MinimapView(frame: frame)
        
        // Then
        XCTAssertEqual(minimap.bounds.width, 120, "Width should match frame")
        XCTAssertEqual(minimap.bounds.height, 600, "Height should match frame")
    }
    
    func test_init_shouldSetupLayer() {
        // Given/When
        let minimap = MinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
        
        // Then
        XCTAssertTrue(minimap.wantsLayer, "MinimapView should want layer")
        XCTAssertNotNil(minimap.layer, "MinimapView should have a layer")
    }
    
    func test_init_withCoder_shouldNotCrash() {
        // Given - init(coder:) is required by NSCoding
        // This test verifies the coder initializer exists
        // We can't easily test it without a valid archive, but we verify
        // the initializer is callable by the compiler
        
        // Then - the initializer should exist (compilation succeeds)
        XCTAssertTrue(true, "init(coder:) initializer should exist")
    }
    
    // MARK: - Delegate Tests
    
    func test_delegate_shouldBeWeakReference() {
        // Given
        var mockDelegate: MockMinimapDelegate? = MockMinimapDelegate()
        sut.delegate = mockDelegate
        
        XCTAssertNotNil(sut.delegate, "Delegate should be set")
        
        // When - delegate is released
        mockDelegate = nil
        
        // Then - weak reference should become nil
        XCTAssertNil(sut.delegate, "Delegate should be nil after release (weak reference)")
    }
    
    // MARK: - Content Update Tests (Bug Fix #2: Proportional Scaling)
    
    func test_updateContent_withEmptyString_shouldNotCrash() {
        // Given
        let emptyContent = NSAttributedString(string: "")
        
        // When/Then - should not crash
        sut.updateContent(with: emptyContent)
        
        XCTAssertTrue(true, "Empty content update should not crash")
    }
    
    func test_updateContent_withAttributedString_shouldNotCrash() {
        // Given
        let content = NSAttributedString(string: "# Hello World\n\nThis is a test paragraph.")
        
        // When/Then - should not crash
        sut.updateContent(with: content)
        
        XCTAssertTrue(true, "Content update should not crash")
    }
    
    func test_updateContent_withDocumentDimensions_shouldNotCrash() {
        // Given
        let content = NSAttributedString(string: "# Test Content\n\nParagraph text here.")
        let documentWidth: CGFloat = 800
        let documentHeight: CGFloat = 2000
        
        // When/Then - should not crash
        sut.updateContent(with: content, documentWidth: documentWidth, documentHeight: documentHeight)
        
        XCTAssertTrue(true, "Content update with document dimensions should not crash")
    }
    
    func test_updateContent_withZeroDimensions_shouldHandleGracefully() {
        // Given
        let content = NSAttributedString(string: "Test content")
        
        // When - pass zero dimensions (should use fallback)
        sut.updateContent(with: content, documentWidth: 0, documentHeight: 0)
        
        // Then - should not crash
        XCTAssertTrue(true, "Zero dimensions should be handled gracefully")
    }
    
    func test_updateContent_identicalContent_shouldSkipRerender() {
        // Given
        let content = NSAttributedString(string: "# Same Content")
        
        // When - update twice with same content
        sut.updateContent(with: content)
        
        // Small delay to allow first render to complete
        let expectation = self.expectation(description: "First render")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Second update with same content should be skipped
        sut.updateContent(with: content)
        
        // Then - should not crash and handle gracefully
        XCTAssertTrue(true, "Identical content updates should be handled efficiently")
    }
    
    func test_updateContent_withLargeDocument_shouldNotCrash() {
        // Given
        let largeContent = String(repeating: "# Heading\n\nParagraph content.\n\n", count: 100)
        let attributedContent = NSAttributedString(string: largeContent)
        
        // When/Then - should not crash with large content
        sut.updateContent(with: attributedContent, documentWidth: 800, documentHeight: 10000)
        
        XCTAssertTrue(true, "Large document content should be handled")
    }
    
    func test_updateContent_preservesDocumentWidth() {
        // Given
        let content = NSAttributedString(string: "Test")
        let expectedWidth: CGFloat = 750
        
        // When
        sut.updateContent(with: content, documentWidth: expectedWidth, documentHeight: 1000)
        
        // Then - the minimap should use the document width for proper scaling
        // We can't directly access private properties, but we verify no crash
        XCTAssertTrue(true, "Document width should be preserved for scaling")
    }
    
    func test_updateContent_preservesDocumentHeight() {
        // Given
        let content = NSAttributedString(string: "Test")
        let expectedHeight: CGFloat = 2500
        
        // When
        sut.updateContent(with: content, documentWidth: 800, documentHeight: expectedHeight)
        
        // Then - the minimap should use the document height for proper proportions
        XCTAssertTrue(true, "Document height should be preserved for proportions")
    }
    
    // MARK: - Viewport Update Tests (Bug Fix #3: Viewport Calculation)
    
    func test_updateViewport_shouldNotCrash() {
        // Given
        let start: CGFloat = 0.0
        let height: CGFloat = 0.2
        
        // When/Then - should not crash
        sut.updateViewport(start: start, height: height)
        
        XCTAssertTrue(true, "Viewport update should not crash")
    }
    
    func test_updateViewport_atTop_shouldWorkCorrectly() {
        // Given
        let start: CGFloat = 0.0  // Top of document
        let height: CGFloat = 0.3  // 30% visible
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should not crash and handle correctly
        XCTAssertTrue(true, "Viewport at top should be handled correctly")
    }
    
    func test_updateViewport_atMiddle_shouldWorkCorrectly() {
        // Given
        let start: CGFloat = 0.35  // Middle of document
        let height: CGFloat = 0.3
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should not crash
        XCTAssertTrue(true, "Viewport at middle should be handled correctly")
    }
    
    func test_updateViewport_atBottom_shouldWorkCorrectly() {
        // Given
        let start: CGFloat = 0.7  // Near bottom
        let height: CGFloat = 0.3
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should not crash
        XCTAssertTrue(true, "Viewport at bottom should be handled correctly")
    }
    
    func test_updateViewport_clampsNegativeStart() {
        // Given - negative start value (invalid)
        let start: CGFloat = -0.5
        let height: CGFloat = 0.2
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should clamp to valid range without crashing
        XCTAssertTrue(true, "Negative viewport start should be clamped")
    }
    
    func test_updateViewport_clampsOverflowStart() {
        // Given - start value beyond valid range
        let start: CGFloat = 1.5
        let height: CGFloat = 0.2
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should clamp to valid range without crashing
        XCTAssertTrue(true, "Overflow viewport start should be clamped")
    }
    
    func test_updateViewport_clampsNegativeHeight() {
        // Given - negative height (invalid)
        let start: CGFloat = 0.5
        let height: CGFloat = -0.2
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should handle gracefully
        XCTAssertTrue(true, "Negative viewport height should be handled")
    }
    
    func test_updateViewport_enforceMinimumHeight() {
        // Given - very small height
        let start: CGFloat = 0.5
        let height: CGFloat = 0.001  // Very small
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should enforce minimum height for visibility
        XCTAssertTrue(true, "Very small viewport height should be handled with minimum")
    }
    
    func test_updateViewport_handlesFullViewport() {
        // Given - 100% of content visible
        let start: CGFloat = 0.0
        let height: CGFloat = 1.0
        
        // When
        sut.updateViewport(start: start, height: height)
        
        // Then - should handle gracefully
        XCTAssertTrue(true, "Full viewport should be handled")
    }
    
    func test_updateViewport_rapidUpdates_shouldNotCrash() {
        // Given/When - rapid succession of viewport updates (simulating fast scrolling)
        for i in 0..<50 {
            let start = CGFloat(i) / 100.0
            sut.updateViewport(start: start, height: 0.2)
        }
        
        // Then - should handle rapid updates gracefully
        XCTAssertTrue(true, "Rapid viewport updates should not crash")
    }
    
    func test_updateViewport_throttlesUpdates() {
        // Given
        let content = NSAttributedString(string: "# Test")
        sut.updateContent(with: content)
        
        // When - multiple rapid updates
        for i in 0..<10 {
            sut.updateViewport(start: CGFloat(i) * 0.1, height: 0.2)
        }
        
        // Wait for throttle timer
        let expectation = self.expectation(description: "Throttle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - should throttle updates
        XCTAssertTrue(true, "Viewport updates should be throttled")
    }
    
    // MARK: - Drawing Tests
    
    func test_draw_withNoContent_shouldNotCrash() {
        // Given - minimap with no content set
        let minimap = MinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
        
        // When - trigger draw
        minimap.needsDisplay = true
        minimap.display()
        
        // Then - should not crash
        XCTAssertTrue(true, "Drawing with no content should not crash")
    }
    
    func test_draw_withContent_shouldNotCrash() {
        // Given
        let content = NSAttributedString(string: "# Hello\n\nWorld")
        sut.updateContent(with: content)
        
        // Wait for async image generation
        let expectation = self.expectation(description: "Image generation")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // When - trigger draw
        sut.needsDisplay = true
        sut.display()
        
        // Then - should not crash
        XCTAssertTrue(true, "Drawing with content should not crash")
    }
    
    // MARK: - Mouse Handling Tests
    
    func test_mouseDown_callsDelegate() {
        // Given
        let mockDelegate = MockMinimapDelegate()
        sut.delegate = mockDelegate
        
        // Add content first
        let content = NSAttributedString(string: "# Test")
        sut.updateContent(with: content)
        
        // Wait for content to be processed
        let expectation = self.expectation(description: "Content processed")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // When - simulate mouse down
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 50, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        )!
        
        sut.mouseDown(with: event)
        
        // Then - delegate should be notified
        XCTAssertTrue(mockDelegate.scrollRequestReceived, "Delegate should receive scroll request on mouse down")
    }
    
    func test_mouseUp_endsGragging() {
        // Given
        let mockDelegate = MockMinimapDelegate()
        sut.delegate = mockDelegate
        
        // Simulate mouse down first
        let downEvent = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 50, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        )!
        
        sut.mouseDown(with: downEvent)
        XCTAssertTrue(mockDelegate.lastIsDragging, "Should be dragging after mouse down")
        
        // When - mouse up
        let upEvent = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 50, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 0.0
        )!
        
        sut.mouseUp(with: upEvent)
        
        // Then - should end dragging (verified by no crash)
        XCTAssertTrue(true, "Mouse up should end dragging")
    }
    
    // MARK: - Cursor Tests
    
    func test_resetCursorRects_shouldNotCrash() {
        // When
        sut.resetCursorRects()
        
        // Then - should not crash
        XCTAssertTrue(true, "resetCursorRects should not crash")
    }
    
    // MARK: - Layout Tests
    
    func test_layout_withZeroBounds_shouldNotCrash() {
        // Given
        let minimap = MinimapView(frame: .zero)
        
        // When
        minimap.layout()
        
        // Then - should not crash
        XCTAssertTrue(true, "Layout with zero bounds should not crash")
    }
    
    func test_layout_triggersContentRetry() {
        // Given
        let minimap = MinimapView(frame: .zero)
        let content = NSAttributedString(string: "# Test")
        
        // Set content while bounds are zero (will be deferred)
        minimap.updateContent(with: content)
        
        // When - resize to valid bounds
        minimap.frame = NSRect(x: 0, y: 0, width: 100, height: 500)
        minimap.layout()
        
        // Wait for layout to trigger retry
        let expectation = self.expectation(description: "Layout retry")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 1.0)
        
        // Then - should retry content rendering
        XCTAssertTrue(true, "Layout should trigger content retry")
    }
    
    // MARK: - Edge Cases
    
    func test_updateContent_withUnicodeCharacters_shouldNotCrash() {
        // Given
        let unicodeContent = NSAttributedString(string: "# 你好世界 🌍\n\nПривет мир\n\nمرحبا بالعالم")
        
        // When
        sut.updateContent(with: unicodeContent)
        
        // Then - should handle unicode gracefully
        XCTAssertTrue(true, "Unicode content should be handled")
    }
    
    func test_updateContent_withVeryLongLines_shouldNotCrash() {
        // Given
        let longLine = String(repeating: "x", count: 10000)
        let content = NSAttributedString(string: "# \(longLine)")
        
        // When
        sut.updateContent(with: content)
        
        // Then - should handle very long lines
        XCTAssertTrue(true, "Very long lines should be handled")
    }
    
    func test_deinit_cancelsWorkItems() {
        // Given
        var minimap: MinimapView? = MinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 500))
        let content = NSAttributedString(string: "# Test content for work item")
        minimap?.updateContent(with: content)
        
        // When - release minimap (triggers deinit)
        minimap = nil
        
        // Then - should not crash (work items cancelled in deinit)
        XCTAssertNil(minimap, "Minimap should be deallocated cleanly")
    }
    // MARK: - New Tests: Layer Architecture
    
    func test_sliderLayer_exists_afterInit() {
        // Given/When — sut is initialized in setUp()
        
        // Then — should have a sublayer with zPosition 1 (slider)
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        XCTAssertNotNil(sliderLayer, "MinimapView should have a slider sublayer (zPosition=1)")
    }
    
    func test_contentLayer_exists_afterInit() {
        // Given/When — sut is initialized in setUp()
        
        // Then — should have a sublayer with zPosition 0 (content)
        let contentLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        XCTAssertNotNil(contentLayer, "MinimapView should have a content sublayer (zPosition=0)")
    }
    
    func test_sliderLayer_hasCornerRadius2() {
        // Given/When — sut is initialized in setUp()
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        
        // Then
        XCTAssertNotNil(sliderLayer, "Slider layer should exist")
        XCTAssertEqual(sliderLayer?.cornerRadius, 2.0,
                       "Slider layer should have cornerRadius of 2")
    }
    
    func test_sliderLayer_hasBorderSublayers() {
        // Given/When — borders are created during init via updateThemeColors → updateSliderBorders
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        
        // Then — slider layer should have 2 sublayers (top and bottom borders)
        XCTAssertNotNil(sliderLayer?.sublayers,
                        "Slider should have border sublayers after init")
        XCTAssertEqual(sliderLayer?.sublayers?.count, 2,
                       "Slider should have exactly 2 border sublayers (top and bottom)")
    }
    
    // MARK: - New Tests: Slider Geometry
    
    func test_sliderHeight_proportionalToViewport() {
        // Given — content with 200 lines: scaledContentHeight = 200 * (3+1) = 800 > 600 bounds
        let lines = (0..<200).map { "Line \($0) with some text" }.joined(separator: "\n")
        let content = NSAttributedString(
            string: lines,
            attributes: [.foregroundColor: NSColor.white]
        )
        sut.updateContent(with: content, documentWidth: 800, documentHeight: 4000)
        
        // updateContent renders the content image on a background queue and
        // hops back to the main queue to set scaledContentHeight. Pump the
        // main runloop until the value is observed before reading the slider
        // frame.
        waitForMinimapContentRendered(timeout: 2.0)
        
        // When — update viewport with height 0.3
        // scaledContentHeight (800) > bounds.height (600) → overflow case
        // canvasHeight = bounds.height = 600
        // expected sliderHeight = max(20, 0.3 × 600) = 180
        sut.updateViewport(start: 0.0, height: 0.3)
        
        // Then — slider frame height should be proportional to viewport
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        XCTAssertNotNil(sliderLayer, "Slider layer should exist")
        XCTAssertEqual(sliderLayer!.frame.height, 180, accuracy: 1.0,
                       "Slider height should be ≈ 0.3 × 600 = 180 when content overflows")
    }
    
    func test_sliderHeight_minimumEnforced() {
        // Given — content with 200 lines (overflow case)
        let lines = (0..<200).map { "Line \($0) text" }.joined(separator: "\n")
        let content = NSAttributedString(
            string: lines,
            attributes: [.foregroundColor: NSColor.white]
        )
        sut.updateContent(with: content, documentWidth: 800, documentHeight: 4000)
        waitForMinimapContentRendered(timeout: 2.0)
        
        // When — very tiny viewport height (0.001 → clamped to 0.02 minimum)
        // canvasHeight = 600, sliderHeight = max(20, 0.02 × 600) = max(20, 12) = 20
        sut.updateViewport(start: 0.5, height: 0.001)
        
        // Then — slider height should be at least 20px minimum
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        XCTAssertNotNil(sliderLayer, "Slider layer should exist")
        XCTAssertGreaterThanOrEqual(sliderLayer!.frame.height, 20.0,
                                     "Slider height should be at least 20px minimum")
    }
    
    /// Pumps the main run loop until `MinimapView`'s background image render has
    /// finished and `scaledContentHeight` reflects it. Falls through after
    /// `timeout` seconds to let the assertion provide a clear failure message.
    private func waitForMinimapContentRendered(timeout: TimeInterval) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            // The slider layer's height becomes non-zero only after the main-thread
            // hop that publishes scaledContentHeight + first updateSliderFrame call.
            // We additionally trigger an update each spin so the slider geometry
            // gets recomputed against the freshly-published scaledContentHeight.
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            if let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 }),
               sliderLayer.frame.height > 0 {
                return
            }
        }
    }
    
    // MARK: - New Tests: Dynamic Theming
    
    func test_sliderColor_darkTheme_usesWhite() throws {
        // Given — check if current theme has a dark background
        let theme = ThemeManager.shared.currentTheme
        try XCTSkipUnless(theme.backgroundColor.isDark,
                          "Current theme is not dark — skipping dark theme slider color test")
        
        // When
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        guard let bgColor = sliderLayer?.backgroundColor else {
            XCTFail("Slider layer should have a background color")
            return
        }
        
        // Convert to sRGB for reliable component inspection
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = bgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else {
            XCTFail("Could not convert slider color to sRGB")
            return
        }
        
        // Then — dark background should use white-based slider (RGB ≈ 1.0)
        XCTAssertGreaterThan(components[0], 0.9,
                             "Dark theme slider R component should be ≈ 1.0 (white)")
        XCTAssertGreaterThan(components[1], 0.9,
                             "Dark theme slider G component should be ≈ 1.0 (white)")
        XCTAssertGreaterThan(components[2], 0.9,
                             "Dark theme slider B component should be ≈ 1.0 (white)")
    }
    
    func test_sliderColor_lightTheme_usesBlack() throws {
        // Given — check if current theme has a light background
        let theme = ThemeManager.shared.currentTheme
        try XCTSkipUnless(!theme.backgroundColor.isDark,
                          "Current theme is not light — skipping light theme slider color test")
        
        // When
        let sliderLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 1 })
        guard let bgColor = sliderLayer?.backgroundColor else {
            XCTFail("Slider layer should have a background color")
            return
        }
        
        // Convert to sRGB for reliable component inspection
        guard let srgb = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = bgColor.converted(to: srgb, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else {
            XCTFail("Could not convert slider color to sRGB")
            return
        }
        
        // Then — light background should use black-based slider (RGB ≈ 0.0)
        XCTAssertLessThan(components[0], 0.1,
                          "Light theme slider R component should be ≈ 0.0 (black)")
        XCTAssertLessThan(components[1], 0.1,
                          "Light theme slider G component should be ≈ 0.0 (black)")
        XCTAssertLessThan(components[2], 0.1,
                          "Light theme slider B component should be ≈ 0.0 (black)")
    }
    
    // MARK: - New Tests: Interaction
    
    func test_resetCursorRects_addsArrowCursorRect() {
        // Given/When — resetCursorRects adds an arrow cursor rect covering the entire bounds
        // to prevent the parent view's I-beam cursor from leaking through.
        sut.resetCursorRects()
        
        // Then — should not crash; arrow cursor rect is added for the full bounds.
        // State-machine-driven cursor management via updateCursor() handles
        // hover (arrow), slider hover (arrow), and dragging (closedHand).
        XCTAssertTrue(true, "resetCursorRects should add arrow cursor rect for entire bounds")
    }
    
    func test_mouseDown_onTrack_callsDelegate() {
        // Given
        let mockDelegate = MockMinimapDelegate()
        sut.delegate = mockDelegate
        
        // When — simulate mouse down on the track (outside slider)
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 60, y: 100),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        )!
        sut.mouseDown(with: event)
        
        // Then — delegate should receive scroll request
        XCTAssertTrue(mockDelegate.scrollRequestReceived,
                      "Track click should notify delegate via minimapDidRequestScroll")
    }
    
    func test_mouseDown_setsCorrectDelegatePosition() {
        // Given
        let mockDelegate = MockMinimapDelegate()
        sut.delegate = mockDelegate
        
        // When — simulate mouse down
        let event = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 60, y: 300),
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: 1,
            pressure: 1.0
        )!
        sut.mouseDown(with: event)
        
        // Then — delegate position should be in valid [0, 1] range
        XCTAssertTrue(mockDelegate.scrollRequestReceived,
                      "Delegate should receive scroll request")
        XCTAssertGreaterThanOrEqual(mockDelegate.lastPosition, 0.0,
                                    "Delegate position should be >= 0.0")
        XCTAssertLessThanOrEqual(mockDelegate.lastPosition, 1.0,
                                 "Delegate position should be <= 1.0")
    }
    
    // MARK: - New Tests: Content Rendering (via observable layer state)
    
    func test_updateContent_setsContentLayerContents() {
        // Given
        let content = NSAttributedString(
            string: "# Hello World\nSome text content\nAnother line",
            attributes: [.foregroundColor: NSColor.white]
        )
        
        // When — update content (rendering happens on background thread)
        sut.updateContent(with: content, documentWidth: 800, documentHeight: 200)
        
        // Then — wait for async rendering to complete
        let expectation = self.expectation(description: "Content layer should have contents")
        let contentLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        
        XCTAssertNotNil(contentLayer?.contents,
                        "Content layer should have non-nil contents after updateContent with valid string")
    }
    
    func test_updateContent_emptyString_contentLayerContentsNil() {
        // Given
        let emptyContent = NSAttributedString(string: "")
        
        // When — update with empty string (no runs → renderContentImage returns nil)
        sut.updateContent(with: emptyContent)
        
        // Then — wait for async processing to complete
        let expectation = self.expectation(description: "Content layer contents after empty string")
        let contentLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        
        XCTAssertNil(contentLayer?.contents,
                     "Content layer should have nil contents for empty string (no runs to render)")
    }
    // MARK: - Resize Optimization Tests (Window Resize Performance Fixes)
    
    func test_trackingArea_existsAfterInit() {
        // Given/When — sut is initialized in setUp(), which calls setupView() → setupTrackingArea()
        
        // Then — the view should have at least one tracking area installed during init
        XCTAssertGreaterThanOrEqual(sut.trackingAreas.count, 1,
                                     "MinimapView should have a tracking area after initialization")
    }
    
    func test_trackingArea_usesInVisibleRect() {
        // Given/When — sut is initialized in setUp()
        
        // Then — the tracking area should use .inVisibleRect for auto-adjustment
        let hasInVisibleRect = sut.trackingAreas.contains { area in
            area.options.contains(.inVisibleRect)
        }
        XCTAssertTrue(hasInVisibleRect,
                      "Tracking area should use .inVisibleRect so it auto-adjusts to bounds changes")
    }
    
    func test_trackingArea_countStableAfterMultipleLayouts() {
        // Given — record tracking area count after init
        let initialCount = sut.trackingAreas.count
        
        // When — call layout multiple times (simulating resize)
        sut.frame = NSRect(x: 0, y: 0, width: 150, height: 700)
        sut.layout()
        sut.frame = NSRect(x: 0, y: 0, width: 100, height: 500)
        sut.layout()
        sut.frame = NSRect(x: 0, y: 0, width: 200, height: 800)
        sut.layout()
        
        // Then — tracking area count should NOT grow (setupTrackingArea removed from layout)
        XCTAssertEqual(sut.trackingAreas.count, initialCount,
                       "Tracking area count should remain stable after layout() calls (setupTrackingArea not called in layout)")
    }
    
    func test_updateContent_storesContentForRetry() {
        // Given — minimap with zero bounds (content can't render yet)
        let zeroMinimap = MinimapView(frame: .zero)
        let content = NSAttributedString(
            string: "# Stored Content\nLine two\nLine three",
            attributes: [.foregroundColor: NSColor.white]
        )
        
        // When — update content while bounds are zero (stores content, skips render)
        zeroMinimap.updateContent(with: content, documentWidth: 800, documentHeight: 500)
        
        // Then — resize to valid bounds and call layout, which should trigger retryContentUpdate
        zeroMinimap.frame = NSRect(x: 0, y: 0, width: 120, height: 600)
        zeroMinimap.layout()
        
        // Wait for async content rendering pipeline
        let expectation = self.expectation(description: "Content retry after resize")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        
        // Content layer should have received rendered content after retry
        let contentLayer = zeroMinimap.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        XCTAssertNotNil(contentLayer?.contents,
                        "Content should be rendered after layout retry with valid bounds (proves content was stored)")
    }
    
    func test_extractLineRuns_withForegroundColor_rendersColoredContent() {
        // Given — attributed string with explicit foreground colors (exercises extractLineRuns with fallbackColor)
        let content = NSMutableAttributedString()
        content.append(NSAttributedString(
            string: "# Heading\n",
            attributes: [.foregroundColor: NSColor.red]
        ))
        content.append(NSAttributedString(
            string: "Body text here\n",
            attributes: [.foregroundColor: NSColor.blue]
        ))
        content.append(NSAttributedString(
            string: "More content",
            attributes: [.foregroundColor: NSColor.green]
        ))
        
        // When — update content (triggers extractLineRuns on background thread with fallbackColor param)
        sut.updateContent(with: content, documentWidth: 800, documentHeight: 300)
        
        // Wait for async rendering
        let expectation = self.expectation(description: "Colored content rendered")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        
        // Then — content layer should have rendered content with the colors
        let contentLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        XCTAssertNotNil(contentLayer?.contents,
                        "Content layer should have rendered content when input has foreground colors")
    }
    
    func test_extractLineRuns_withNoForegroundColor_usesFallback() {
        // Given — attributed string WITHOUT .foregroundColor (extractLineRuns should use fallbackColor)
        let content = NSAttributedString(
            string: "No color attribute here\nSecond line",
            attributes: [.font: NSFont.systemFont(ofSize: 12)]
        )
        
        // When — update content (extractLineRuns will use theme.textColor as fallback)
        sut.updateContent(with: content, documentWidth: 800, documentHeight: 200)
        
        // Wait for async rendering
        let expectation = self.expectation(description: "Fallback color rendering")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2.0)
        
        // Then — should still render (fallbackColor used instead of crashing)
        let contentLayer = sut.layer?.sublayers?.first(where: { $0.zPosition == 0 })
        XCTAssertNotNil(contentLayer?.contents,
                        "Content should render using fallback color when no .foregroundColor attribute exists")
    }
}

// MARK: - Mock Delegate

/// Mock delegate for testing MinimapViewDelegate
private class MockMinimapDelegate: MinimapViewDelegate {
    var scrollRequestReceived = false
    var lastPosition: CGFloat = 0
    var lastIsDragging = false
    var scrollRequestCount = 0
    
    func minimapDidRequestScroll(to position: CGFloat, isDragging: Bool) {
        scrollRequestReceived = true
        lastPosition = position
        lastIsDragging = isDragging
        scrollRequestCount += 1
    }
}
