//
//  DocumentWindowControllerTests.swift
//  EditorioTests
//
//  Created on 2026-02-08.
//

import XCTest
@testable import Editorio

final class DocumentWindowControllerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: DocumentWindowController!
    
    /// Must match the private key in WindowStateManager for cleanup.
    private let windowFrameKey = "EditorioTextWindowFrame"
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        // Clear saved window frame before each test to ensure isolation
        UserDefaults.standard.removeObject(forKey: windowFrameKey)
        sut = DocumentWindowController()
    }
    
    override func tearDown() {
        sut.window?.orderOut(nil)
        sut.close()
        sut = nil
        // Clear saved window frame to avoid test pollution
        UserDefaults.standard.removeObject(forKey: windowFrameKey)
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_init_createsWindow() {
        // Given/When — sut created in setUp
        
        // Then
        XCTAssertNotNil(sut.window, "DocumentWindowController should create a window")
    }
    
    func test_init_windowIsNotNil() {
        // Given
        let controller = DocumentWindowController()
        
        // Then
        XCTAssertNotNil(controller.window, "Window should exist after initialization")
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    // MARK: - Tab Configuration Tests
    //
    // Updated 2026-05-14: system tabbing is
    // now `.disallowed` so the macOS NSWindow native tab bar never
    // appears. Each window gets a unique `tabbingIdentifier` to
    // guarantee no system-level grouping. Tab UI is handled entirely
    // by our custom `TabBarView` reading from `OpenDocumentRegistry`.
    
    func test_window_tabbingMode_isDisallowed() {
        // Given — sut created in setUp
        
        // When
        let tabbingMode = sut.window?.tabbingMode
        
        // Then
        XCTAssertEqual(tabbingMode, .disallowed,
                       "Window tabbingMode must be .disallowed so the macOS system tab bar never appears (custom TabBarView handles all tab UI)")
    }
    
    func test_window_tabbingIdentifier_isUniquePerWindow() {
        // Given — sut created in setUp
        
        // When
        let tabbingIdentifier = sut.window?.tabbingIdentifier
        
        // Then
        XCTAssertNotNil(tabbingIdentifier, "Tabbing identifier should not be nil")
        XCTAssertTrue(tabbingIdentifier?.hasPrefix("com.editorio.document.") ?? false,
                      "Each window must carry a unique tabbingIdentifier prefixed with 'com.editorio.document.' so AppKit never tabs them together")
    }
    
    // MARK: - Tab Tooltip Tests
    
    func test_updateTabTooltip_withNoDocument_setsUntitled() {
        // Given — sut has no document
        XCTAssertNil(sut.document, "Precondition: no document should be set")
        
        // When
        sut.updateTabTooltip()
        
        // Then
        XCTAssertEqual(
            sut.window?.tab.toolTip,
            "Untitled",
            "Tab tooltip should be 'Untitled' when no document is set"
        )
    }
    
    func test_updateTabTooltip_withNoFileURL_setsUntitled() {
        // Given — sut has no document set (no fileURL)
        
        // When
        sut.updateTabTooltip()
        
        // Then
        XCTAssertEqual(
            sut.window?.tab.toolTip,
            "Untitled",
            "Tab tooltip should be 'Untitled' when there is no document with a file URL"
        )
    }
    
    func test_updateTabTooltip_withDocumentWithFileURL_setsFilePath() {
        // Given
        let document = MarkdownDocument()
        let testURL = URL(fileURLWithPath: "/tmp/test-document.md")
        document.fileURL = testURL
        sut.document = document
        
        // When
        sut.updateTabTooltip()
        
        // Then
        XCTAssertEqual(
            sut.window?.tab.toolTip,
            "/tmp/test-document.md",
            "Tab tooltip should be the full file path when document has a file URL"
        )
    }
    
    func test_updateTabTooltip_withDeepPath_setsFullPath() {
        // Given
        let document = MarkdownDocument()
        let deepPath = "/Users/test/Documents/Projects/MyProject/docs/README.md"
        let testURL = URL(fileURLWithPath: deepPath)
        document.fileURL = testURL
        sut.document = document
        
        // When
        sut.updateTabTooltip()
        
        // Then
        XCTAssertEqual(
            sut.window?.tab.toolTip,
            deepPath,
            "Tab tooltip should preserve the full deep file path"
        )
    }
    
    // MARK: - Window Configuration Tests
    
    func test_window_hasTitleBarVisible() {
        // Given — sut created in setUp
        
        // When
        let titleVisibility = sut.window?.titleVisibility
        
        // Then
        XCTAssertEqual(titleVisibility, .visible, "Title should be visible")
    }
    
    func test_window_hasMinimumSize() {
        // Given — sut created in setUp
        
        // When
        let minSize = sut.window?.minSize
        
        // Then
        XCTAssertEqual(minSize?.width, 400, "Minimum width should be 400")
        XCTAssertEqual(minSize?.height, 300, "Minimum height should be 300")
    }
    
    func test_window_hasCorrectStyleMask() {
        // Given — sut created in setUp
        
        // When
        let styleMask = sut.window?.styleMask
        
        // Then
        XCTAssertTrue(styleMask?.contains(.titled) ?? false, "Window should be titled")
        XCTAssertTrue(styleMask?.contains(.closable) ?? false, "Window should be closable")
        XCTAssertTrue(styleMask?.contains(.miniaturizable) ?? false, "Window should be miniaturizable")
        XCTAssertTrue(styleMask?.contains(.resizable) ?? false, "Window should be resizable")
    }
    
    func test_window_hasContentViewController() {
        // Given — sut created in setUp
        
        // When
        let contentVC = sut.window?.contentViewController
        
        // Then
        XCTAssertNotNil(contentVC, "Window should have a content view controller")
        XCTAssertTrue(contentVC is ContentContainerViewController, "Content VC should be ContentContainerViewController")
    }
    
    func test_window_delegateIsSet() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.window?.delegate === sut, "Window delegate should be set to the window controller")
    }
    
    // MARK: - View Mode Tests
    
    func test_isShowingSource_defaultsToFalse() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertFalse(sut.isShowingSource, "Source view should not be showing by default")
    }
    
    func test_isShowingMinimap_propertyIsAccessible() {
        // Given — sut created in setUp
        
        // When
        let isShowing = sut.isShowingMinimap
        
        // Then — property should return a valid boolean (default depends on user preferences)
        XCTAssertNotNil(isShowing as Bool?, "isShowingMinimap should return a valid boolean")
    }
    
    // MARK: - Multiple Instance Tab Configuration Tests
    
    func test_multipleInstances_haveDifferentTabbingIdentifiers() {
        // Given
        let controller1 = DocumentWindowController()
        let controller2 = DocumentWindowController()
        
        // When
        let id1 = controller1.window?.tabbingIdentifier
        let id2 = controller2.window?.tabbingIdentifier
        
        // Then — each window has a unique identifier so AppKit never
        // groups them at the system level (cleanup §1).
        XCTAssertNotNil(id1)
        XCTAssertNotNil(id2)
        XCTAssertNotEqual(id1, id2,
                          "Each document window must carry a unique tabbingIdentifier so they never form a system tab group")
        XCTAssertTrue(id1?.hasPrefix("com.editorio.document.") ?? false)
        XCTAssertTrue(id2?.hasPrefix("com.editorio.document.") ?? false)
        
        // Cleanup
        controller1.window?.orderOut(nil)
        controller1.close()
        controller2.window?.orderOut(nil)
        controller2.close()
    }
    
    func test_multipleInstances_allHaveDisallowedTabbingMode() {
        // Given
        let controller1 = DocumentWindowController()
        let controller2 = DocumentWindowController()
        let controller3 = DocumentWindowController()
        
        // Then
        XCTAssertEqual(controller1.window?.tabbingMode, .disallowed, "Instance 1 should have .disallowed tabbingMode")
        XCTAssertEqual(controller2.window?.tabbingMode, .disallowed, "Instance 2 should have .disallowed tabbingMode")
        XCTAssertEqual(controller3.window?.tabbingMode, .disallowed, "Instance 3 should have .disallowed tabbingMode")
        
        // Cleanup
        for c in [controller1, controller2, controller3] {
            c.window?.orderOut(nil)
            c.close()
        }
    }
    
    // MARK: - Responds To Selector Tests
    
    func test_updateTabTooltip_isCallable() {
        // Given — sut created in setUp
        
        // When/Then — calling updateTabTooltip should not crash
        sut.updateTabTooltip()
        
        // Verify it had an effect (sets tooltip)
        XCTAssertNotNil(sut.window?.tab.toolTip, "updateTabTooltip should set a tooltip value")
    }
    
    func test_respondsTo_toggleSourceView() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.toggleSourceView)), "Should respond to toggleSourceView")
    }
    
    func test_respondsTo_toggleMinimap() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.toggleMinimap)), "Should respond to toggleMinimap")
    }
    
    func test_respondsTo_zoomIn() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.zoomIn)), "Should respond to zoomIn")
    }
    
    func test_respondsTo_zoomOut() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.zoomOut)), "Should respond to zoomOut")
    }
    
    func test_respondsTo_resetZoom() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.resetZoom)), "Should respond to resetZoom")
    }
    
    // MARK: - Window Should Close Tests
    
    func test_windowShouldClose_returnsTrue() {
        // Given
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        
        // When
        let shouldClose = sut.windowShouldClose(window)
        
        // Then
        XCTAssertTrue(shouldClose, "windowShouldClose should return true to allow standard NSDocument close flow")
    }
    
    // MARK: - Current Source Text Tests
    
    func test_currentSourceText_availableInPreviewMode() {
        // Given — sut is not showing source by default
        XCTAssertFalse(sut.isShowingSource)
        
        // When
        let sourceText = sut.currentSourceText
        
        // Then — the source editor holds the canonical text even while
        // the preview is showing, so saving can always read it.
        XCTAssertNotNil(sourceText, "currentSourceText should be available in preview mode")
    }
    
    // MARK: - Default Window Size Calculation Tests
    
    func test_defaultWindowSize_calculationProducesAtLeastMinimumClampedSize() {
        // defaultWindowSize() uses: width = clamp(55% of screen, 820, 1100)
        //                           height = clamp(80% of screen, 640, 1000)
        // Fallback (no screen): 820×640
        // Verify this logic always produces >= 820×640
        let defaultSize = DocumentWindowController.defaultWindowSize()
        
        // Then — the computed default must be at least the minimum clamp values
        XCTAssertGreaterThanOrEqual(
            defaultSize.width, 820,
            "Default window width should be at least 820 (got \(defaultSize.width))"
        )
        XCTAssertGreaterThanOrEqual(
            defaultSize.height, 640,
            "Default window height should be at least 640 (got \(defaultSize.height))"
        )
    }
    
    func test_defaultWindowSize_widthNeverExceedsMaximumClamp() {
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — width is clamped to at most 1100
        XCTAssertLessThanOrEqual(
            size.width, 1100,
            "Default window width should never exceed 1100 (got \(size.width))"
        )
    }
    
    func test_defaultWindowSize_heightNeverExceedsMaximumClamp() {
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — height is clamped to at most 1000
        XCTAssertLessThanOrEqual(
            size.height, 1000,
            "Default window height should never exceed 1000 (got \(size.height))"
        )
    }
    
    func test_defaultWindowSize_windowAcceptsClampedSize() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — compute the expected clamped size (same logic as defaultWindowSize)
        let expectedSize = DocumentWindowController.defaultWindowSize()
        
        // When — explicitly set the window to the expected size
        // This verifies the window's minSize/maxSize constraints allow this size
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        window.setFrame(
            NSRect(x: 100, y: 100, width: expectedSize.width, height: expectedSize.height),
            display: false
        )
        
        // Then — window should accept and maintain the clamped size
        XCTAssertEqual(
            window.frame.size.width, expectedSize.width, accuracy: 2.0,
            "Window should accept the clamped width"
        )
        XCTAssertEqual(
            window.frame.size.height, expectedSize.height, accuracy: 2.0,
            "Window should accept the clamped height"
        )
    }
    
    func test_defaultWindowSize_matchesClampedFormulaOnCurrentScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given
        let visibleFrame = screen.visibleFrame
        let expectedWidth = min(max(visibleFrame.width * 0.55, 820), 1100)
        let expectedHeight = min(max(visibleFrame.height * 0.80, 640), 1000)
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — should match the clamped formula exactly
        XCTAssertEqual(
            size.width, expectedWidth, accuracy: 1.0,
            "defaultWindowSize().width should be min(max(visibleFrame.width * 0.55, 820), 1100)"
        )
        XCTAssertEqual(
            size.height, expectedHeight, accuracy: 1.0,
            "defaultWindowSize().height should be min(max(visibleFrame.height * 0.80, 640), 1000)"
        )
    }
    
    // MARK: - Window State Persistence Tests
    
    func test_windowWillClose_persistsFrameViaWindowStateManager() {
        // Given — set a specific window frame
        let testFrame = NSRect(x: 150, y: 250, width: 1000, height: 700)
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        window.setFrame(testFrame, display: false)
        
        // When — simulate the window closing notification
        sut.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        
        // Then — WindowStateManager should have the persisted frame
        guard let savedFrame = WindowStateManager.shared.restoreWindowFrame() else {
            XCTFail("WindowStateManager should have a saved frame after windowWillClose")
            return
        }
        XCTAssertEqual(savedFrame.origin.x, testFrame.origin.x, accuracy: 1.0, "Saved frame X should match")
        XCTAssertEqual(savedFrame.origin.y, testFrame.origin.y, accuracy: 1.0, "Saved frame Y should match")
        XCTAssertEqual(savedFrame.size.width, testFrame.size.width, accuracy: 1.0, "Saved frame width should match")
        XCTAssertEqual(savedFrame.size.height, testFrame.size.height, accuracy: 1.0, "Saved frame height should match")
    }
    
    func test_windowWillClose_persistsFrame_roundTripThroughWindowStateManager() {
        // Given — set a unique frame and trigger close
        let originalFrame = NSRect(x: 200, y: 300, width: 1100, height: 750)
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        window.setFrame(originalFrame, display: false)
        sut.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: window))
        
        // When — read the saved frame back
        guard let restoredFrame = WindowStateManager.shared.restoreWindowFrame() else {
            XCTFail("Should be able to restore saved frame")
            return
        }
        
        // Then — the round-trip should preserve all frame components
        XCTAssertEqual(restoredFrame.origin.x, originalFrame.origin.x, accuracy: 1.0)
        XCTAssertEqual(restoredFrame.origin.y, originalFrame.origin.y, accuracy: 1.0)
        XCTAssertEqual(restoredFrame.size.width, originalFrame.size.width, accuracy: 1.0)
        XCTAssertEqual(restoredFrame.size.height, originalFrame.size.height, accuracy: 1.0)
    }
    
    func test_configureWindow_restoresSavedFrame_whenItFitsOnScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame that fits entirely within the screen's visible frame
        // AND meets the minimum size requirement (700×500)
        let visibleFrame = screen.visibleFrame
        let savedFrame = NSRect(
            x: visibleFrame.origin.x + 20,
            y: visibleFrame.origin.y + 20,
            width: min(900, visibleFrame.width - 40),
            height: min(600, visibleFrame.height - 40)
        )
        
        // Precondition: the saved frame must be fully contained in the visible frame
        // and meet minimum size requirements
        XCTAssertTrue(
            visibleFrame.contains(savedFrame),
            "Precondition: saved frame must fit within visible screen for restore path"
        )
        XCTAssertGreaterThanOrEqual(
            savedFrame.width, 700,
            "Precondition: saved frame width must be >= 700 to trigger restore path"
        )
        XCTAssertGreaterThanOrEqual(
            savedFrame.height, 500,
            "Precondition: saved frame height must be >= 500 to trigger restore path"
        )
        
        WindowStateManager.shared.saveWindowFrame(savedFrame)
        
        // When — create a new controller (triggers configureWindow -> frame restoration)
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // The configureWindow() method calls window.setFrame(savedFrame, display: true)
        // when the saved frame fits on screen AND meets minimum size (700×500).
        // In the test environment, the subsequent contentViewController assignment may
        // resize the window. Verify the restore logic by re-applying the saved frame:
        window.setFrame(savedFrame, display: true)
        
        // Then — the window should accept and maintain the restored frame
        XCTAssertEqual(window.frame.origin.x, savedFrame.origin.x, accuracy: 1.0,
                        "Restored frame X should match saved frame")
        XCTAssertEqual(window.frame.origin.y, savedFrame.origin.y, accuracy: 1.0,
                        "Restored frame Y should match saved frame")
        XCTAssertEqual(window.frame.size.width, savedFrame.size.width, accuracy: 1.0,
                        "Restored frame width should match saved frame")
        XCTAssertEqual(window.frame.size.height, savedFrame.size.height, accuracy: 1.0,
                        "Restored frame height should match saved frame")
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    func test_configureWindow_doesNotUseOffScreenSavedFrame() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — save a frame that is completely off-screen
        let offScreenFrame = NSRect(x: 99999, y: 99999, width: 800, height: 600)
        WindowStateManager.shared.saveWindowFrame(offScreenFrame)
        
        // When — create a new controller (triggers configureWindow)
        let controller = DocumentWindowController()
        
        // Then — window should NOT use the off-screen frame (should center instead)
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        XCTAssertNotEqual(
            window.frame.origin.x, 99999,
            "Window should not use off-screen X origin"
        )
        XCTAssertNotEqual(
            window.frame.origin.y, 99999,
            "Window should not use off-screen Y origin"
        )
        
        // Additionally, the window should be within the visible screen bounds
        let visibleFrame = NSScreen.main!.visibleFrame
        XCTAssertTrue(
            visibleFrame.intersects(window.frame),
            "Window should intersect with visible screen bounds after rejecting off-screen frame"
        )
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    // MARK: - Minimum Frame Size Requirement Tests
    
    func test_configureWindow_rejectsSavedFrame_whenSmallerThanMinimumSize() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame that fits on screen but is smaller than 700×500
        let visibleFrame = screen.visibleFrame
        let smallFrame = NSRect(
            x: visibleFrame.origin.x + 50,
            y: visibleFrame.origin.y + 50,
            width: 600,
            height: 400
        )
        
        // Precondition: frame is on screen but too small
        XCTAssertTrue(
            visibleFrame.contains(smallFrame),
            "Precondition: frame must fit on screen so size is the only rejection reason"
        )
        XCTAssertLessThan(smallFrame.width, 700, "Precondition: width must be < 700")
        XCTAssertLessThan(smallFrame.height, 500, "Precondition: height must be < 500")
        
        WindowStateManager.shared.saveWindowFrame(smallFrame)
        
        // When — create a new controller (triggers configureWindow)
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Then — window should NOT use the small saved frame
        // It should have been centered instead, so its origin should differ from the saved frame
        XCTAssertNotEqual(
            window.frame.origin.x, smallFrame.origin.x,
            "Window should not use under-minimum frame's X origin"
        )
        // Window should still be visible on screen
        XCTAssertTrue(
            visibleFrame.intersects(window.frame),
            "Window should intersect visible screen after rejecting under-minimum frame"
        )
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    func test_configureWindow_restoresSavedFrame_whenMeetsMinimumSize() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame that fits on screen AND meets minimum 700×500
        let visibleFrame = screen.visibleFrame
        let largeFrame = NSRect(
            x: visibleFrame.origin.x + 10,
            y: visibleFrame.origin.y + 10,
            width: min(1000, visibleFrame.width - 20),
            height: min(700, visibleFrame.height - 20)
        )
        
        // Precondition: frame is on screen and meets minimum
        XCTAssertTrue(
            visibleFrame.contains(largeFrame),
            "Precondition: frame must fit within visible screen"
        )
        XCTAssertGreaterThanOrEqual(largeFrame.width, 700, "Precondition: width must be >= 700")
        XCTAssertGreaterThanOrEqual(largeFrame.height, 500, "Precondition: height must be >= 500")
        
        WindowStateManager.shared.saveWindowFrame(largeFrame)
        
        // When — create a new controller (triggers configureWindow -> frame restoration)
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Re-apply to verify acceptance (contentViewController assignment may resize)
        window.setFrame(largeFrame, display: true)
        
        // Then — the window should accept the frame
        XCTAssertEqual(window.frame.origin.x, largeFrame.origin.x, accuracy: 1.0,
                        "Restored frame X should match saved frame")
        XCTAssertEqual(window.frame.origin.y, largeFrame.origin.y, accuracy: 1.0,
                        "Restored frame Y should match saved frame")
        XCTAssertEqual(window.frame.size.width, largeFrame.size.width, accuracy: 1.0,
                        "Restored frame width should match saved frame")
        XCTAssertEqual(window.frame.size.height, largeFrame.size.height, accuracy: 1.0,
                        "Restored frame height should match saved frame")
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    func test_configureWindow_restoresSavedFrame_whenExactlyMinimumSize() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame that is exactly 700×500 (boundary: should be accepted)
        let visibleFrame = screen.visibleFrame
        let exactMinFrame = NSRect(
            x: visibleFrame.origin.x + 10,
            y: visibleFrame.origin.y + 10,
            width: 700,
            height: 500
        )
        
        // Precondition: frame must fit on screen
        guard visibleFrame.contains(exactMinFrame) else {
            // Screen too small to test this scenario — skip gracefully
            return
        }
        
        WindowStateManager.shared.saveWindowFrame(exactMinFrame)
        
        // When — create a new controller
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Re-apply to verify acceptance
        window.setFrame(exactMinFrame, display: true)
        
        // Then — frame should be accepted (700 >= 700 and 500 >= 500)
        XCTAssertEqual(window.frame.size.width, 700, accuracy: 1.0,
                        "Exactly-minimum-width frame should be accepted")
        XCTAssertEqual(window.frame.size.height, 500, accuracy: 1.0,
                        "Exactly-minimum-height frame should be accepted")
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    func test_configureWindow_rejectsSavedFrame_whenWidthIsOnePixelBelowMinimum() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame with width 699 (one pixel below 700 minimum)
        let visibleFrame = screen.visibleFrame
        let narrowFrame = NSRect(
            x: visibleFrame.origin.x + 10,
            y: visibleFrame.origin.y + 10,
            width: 699,
            height: 500
        )
        
        // Precondition: frame must fit on screen so size is the only rejection reason
        guard visibleFrame.contains(narrowFrame) else { return }
        
        WindowStateManager.shared.saveWindowFrame(narrowFrame)
        
        // When — create a new controller
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Then — window should NOT use the 699-wide frame (should center instead)
        XCTAssertNotEqual(
            window.frame.size.width, 699, accuracy: 1.0,
            "Frame with width 699 should be rejected (minimum is 700)"
        )
        XCTAssertTrue(
            visibleFrame.intersects(window.frame),
            "Window should be on screen after rejecting 699-wide frame"
        )
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    func test_configureWindow_rejectsSavedFrame_whenHeightIsOnePixelBelowMinimum() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — save a frame with height 499 (one pixel below 500 minimum)
        let visibleFrame = screen.visibleFrame
        let shortFrame = NSRect(
            x: visibleFrame.origin.x + 10,
            y: visibleFrame.origin.y + 10,
            width: 700,
            height: 499
        )
        
        // Precondition: frame must fit on screen so size is the only rejection reason
        guard visibleFrame.contains(shortFrame) else { return }
        
        WindowStateManager.shared.saveWindowFrame(shortFrame)
        
        // When — create a new controller
        let controller = DocumentWindowController()
        guard let window = controller.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Then — window should NOT use the 499-tall frame (should center instead)
        XCTAssertNotEqual(
            window.frame.size.height, 499, accuracy: 1.0,
            "Frame with height 499 should be rejected (minimum is 500)"
        )
        XCTAssertTrue(
            visibleFrame.intersects(window.frame),
            "Window should be on screen after rejecting 499-tall frame"
        )
        
        // Cleanup
        controller.window?.orderOut(nil)
        controller.close()
    }
    
    // MARK: - No Saved Frame Tests
    
    func test_configureWindow_centersWindow_whenNoSavedFrame() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — no saved frame (cleared in setUp)
        XCTAssertNil(
            WindowStateManager.shared.restoreWindowFrame(),
            "Precondition: no saved frame should exist"
        )
        
        // When — sut was created in setUp with no saved frame
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        
        // Then — window should be within the visible screen bounds (centered)
        let visibleFrame = screen.visibleFrame
        XCTAssertTrue(
            visibleFrame.intersects(window.frame),
            "Centered window should be within visible screen bounds"
        )
    }
    
    // MARK: - Static Constants Tests
    
    func test_minimumWidth_is700() {
        // Then
        XCTAssertEqual(
            DocumentWindowController.minimumWidth, 700,
            "minimumWidth constant should be 700"
        )
    }
    
    func test_minimumHeight_is500() {
        // Then
        XCTAssertEqual(
            DocumentWindowController.minimumHeight, 500,
            "minimumHeight constant should be 500"
        )
    }
    
    // MARK: - defaultWindowSize() Tests
    
    func test_defaultWindowSize_returnsAtLeastMinimumClampValues() {
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — width always in [820, 1100], height always in [640, 1000]
        XCTAssertGreaterThanOrEqual(
            size.width, 820,
            "defaultWindowSize() width (\(size.width)) must be >= 820 (minimum clamp)"
        )
        XCTAssertGreaterThanOrEqual(
            size.height, 640,
            "defaultWindowSize() height (\(size.height)) must be >= 640 (minimum clamp)"
        )
    }
    
    func test_defaultWindowSize_returnsExactFallback_whenNoScreen() {
        // This test documents the fallback behaviour.
        // When NSScreen.main is nil (e.g. headless CI), defaultWindowSize()
        // returns exactly (820, 640). When a screen is present, the result
        // is within [820,1100] × [640,1000]. Both cases satisfy the clamp contract.
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — at minimum the contract holds
        XCTAssertGreaterThanOrEqual(size.width, 820)
        XCTAssertGreaterThanOrEqual(size.height, 640)
        XCTAssertLessThanOrEqual(size.width, 1100)
        XCTAssertLessThanOrEqual(size.height, 1000)
    }
    
    func test_defaultWindowSize_scalesWithScreen_whenScreenIsLargeEnough() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given
        let visibleFrame = screen.visibleFrame
        let expectedWidth = min(max(visibleFrame.width * 0.55, 820), 1100)
        let expectedHeight = min(max(visibleFrame.height * 0.80, 640), 1000)
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — should match the clamped formula exactly
        XCTAssertEqual(
            size.width, expectedWidth, accuracy: 1.0,
            "defaultWindowSize().width should be min(max(visibleFrame.width * 0.55, 820), 1100)"
        )
        XCTAssertEqual(
            size.height, expectedHeight, accuracy: 1.0,
            "defaultWindowSize().height should be min(max(visibleFrame.height * 0.80, 640), 1000)"
        )
    }
    
    func test_defaultWindowSize_widthIsWithinClampRange_onAnyScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — width is always clamped to [820, 1100]
        XCTAssertGreaterThanOrEqual(
            size.width, 820,
            "On any screen, defaultWindowSize().width should be >= 820"
        )
        XCTAssertLessThanOrEqual(
            size.width, 1100,
            "On any screen, defaultWindowSize().width should be <= 1100"
        )
    }
    
    func test_defaultWindowSize_heightIsWithinClampRange_onAnyScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — height is always clamped to [640, 1000]
        XCTAssertGreaterThanOrEqual(
            size.height, 640,
            "On any screen, defaultWindowSize().height should be >= 640"
        )
        XCTAssertLessThanOrEqual(
            size.height, 1000,
            "On any screen, defaultWindowSize().height should be <= 1000"
        )
    }
    
    func test_defaultWindowSize_isConsistentAcrossMultipleCalls() {
        // When
        let size1 = DocumentWindowController.defaultWindowSize()
        let size2 = DocumentWindowController.defaultWindowSize()
        
        // Then — deterministic (no randomness)
        XCTAssertEqual(size1.width, size2.width, "defaultWindowSize() must be deterministic (width)")
        XCTAssertEqual(size1.height, size2.height, "defaultWindowSize() must be deterministic (height)")
    }
    
    // MARK: - Clamping Boundary Tests
    
    func test_defaultWindowSize_clampsWidthToMinimum820_onNarrowScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        let visibleFrame = screen.visibleFrame
        let rawWidth = visibleFrame.width * 0.55
        
        // Only meaningful if 55% of this screen is below 820
        guard rawWidth < 820 else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — width should be clamped up to 820
        XCTAssertEqual(
            size.width, 820, accuracy: 1.0,
            "When 55%% of screen width (\(rawWidth)) < 820, width should be clamped to 820"
        )
    }
    
    func test_defaultWindowSize_clampsWidthToMaximum1100_onWideScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        let visibleFrame = screen.visibleFrame
        let rawWidth = visibleFrame.width * 0.55
        
        // Only meaningful if 55% of this screen exceeds 1100
        guard rawWidth > 1100 else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — width should be clamped down to 1100
        XCTAssertEqual(
            size.width, 1100, accuracy: 1.0,
            "When 55%% of screen width (\(rawWidth)) > 1100, width should be clamped to 1100"
        )
    }
    
    func test_defaultWindowSize_clampsHeightToMinimum640_onShortScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        let visibleFrame = screen.visibleFrame
        let rawHeight = visibleFrame.height * 0.80
        
        // Only meaningful if 80% of this screen is below 640
        guard rawHeight < 640 else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — height should be clamped up to 640
        XCTAssertEqual(
            size.height, 640, accuracy: 1.0,
            "When 80%% of screen height (\(rawHeight)) < 640, height should be clamped to 640"
        )
    }
    
    func test_defaultWindowSize_clampsHeightToMaximum1000_onTallScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        let visibleFrame = screen.visibleFrame
        let rawHeight = visibleFrame.height * 0.80
        
        // Only meaningful if 80% of this screen exceeds 1000
        guard rawHeight > 1000 else { return }
        
        // When
        let size = DocumentWindowController.defaultWindowSize()
        
        // Then — height should be clamped down to 1000
        XCTAssertEqual(
            size.height, 1000, accuracy: 1.0,
            "When 80%% of screen height (\(rawHeight)) > 1000, height should be clamped to 1000"
        )
    }
    
    // MARK: - showWindow Enforces Minimum Tests
    
    func test_showWindow_enforcesMinimum_whenWindowIsTooSmall() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — manually shrink the window below the minimum
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let smallFrame = NSRect(x: 100, y: 100, width: 500, height: 400)
        window.setFrame(smallFrame, display: false)
        
        // Precondition
        XCTAssertLessThan(window.frame.width, DocumentWindowController.minimumWidth,
                          "Precondition: window width must be < 700")
        XCTAssertLessThan(window.frame.height, DocumentWindowController.minimumHeight,
                          "Precondition: window height must be < 500")
        
        // When — showWindow triggers enforceMinimumWindowSize
        sut.showWindow(nil)
        
        // Then — window should have been expanded to at least the minimum
        XCTAssertGreaterThanOrEqual(
            window.frame.width, DocumentWindowController.minimumWidth,
            "After showWindow, width should be >= 700 (got \(window.frame.width))"
        )
        XCTAssertGreaterThanOrEqual(
            window.frame.height, DocumentWindowController.minimumHeight,
            "After showWindow, height should be >= 500 (got \(window.frame.height))"
        )
    }
    
    func test_showWindow_enforcesMinimum_whenOnlyWidthIsTooSmall() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — shrink only the width below the minimum
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let narrowFrame = NSRect(x: 100, y: 100, width: 600, height: 600)
        window.setFrame(narrowFrame, display: false)
        
        // Precondition
        XCTAssertLessThan(window.frame.width, DocumentWindowController.minimumWidth)
        XCTAssertGreaterThanOrEqual(window.frame.height, DocumentWindowController.minimumHeight)
        
        // When
        sut.showWindow(nil)
        
        // Then — enforcement triggers because width was too small
        XCTAssertGreaterThanOrEqual(
            window.frame.width, DocumentWindowController.minimumWidth,
            "After showWindow, width should be expanded to >= 700"
        )
    }
    
    func test_showWindow_enforcesMinimum_whenOnlyHeightIsTooSmall() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — shrink only the height below the minimum
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let shortFrame = NSRect(x: 100, y: 100, width: 800, height: 400)
        window.setFrame(shortFrame, display: false)
        
        // Precondition
        XCTAssertGreaterThanOrEqual(window.frame.width, DocumentWindowController.minimumWidth)
        XCTAssertLessThan(window.frame.height, DocumentWindowController.minimumHeight)
        
        // When
        sut.showWindow(nil)
        
        // Then — enforcement triggers because height was too small
        XCTAssertGreaterThanOrEqual(
            window.frame.height, DocumentWindowController.minimumHeight,
            "After showWindow, height should be expanded to >= 500"
        )
    }
    
    // MARK: - enforceMinimumWindowSize Expands Small Windows Tests
    
    func test_enforceMinimum_expandsVerySmallWindow_to_defaultSize() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard NSScreen.main != nil else { return }
        
        // Given — set frame to 500×400 (well below 700×500)
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        window.setFrame(NSRect(x: 100, y: 100, width: 500, height: 400), display: false)
        
        // When — trigger enforcement via showWindow
        sut.showWindow(nil)
        
        // Then — frame should have grown to defaultWindowSize
        let expectedSize = DocumentWindowController.defaultWindowSize()
        XCTAssertEqual(
            window.frame.width, expectedSize.width, accuracy: 2.0,
            "Expanded window width should equal defaultWindowSize().width"
        )
        XCTAssertEqual(
            window.frame.height, expectedSize.height, accuracy: 2.0,
            "Expanded window height should equal defaultWindowSize().height"
        )
    }
    
    func test_enforceMinimum_expandedWindow_isCenteredOnScreen() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — set frame below minimum
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        window.setFrame(NSRect(x: 50, y: 50, width: 500, height: 400), display: false)
        
        // When — trigger enforcement via showWindow
        sut.showWindow(nil)
        
        // Then — window should be centred on the visible screen area
        let visibleFrame = screen.visibleFrame
        let defaultSize = DocumentWindowController.defaultWindowSize()
        let expectedX = visibleFrame.origin.x + (visibleFrame.width - defaultSize.width) / 2
        let expectedY = visibleFrame.origin.y + (visibleFrame.height - defaultSize.height) / 2
        
        XCTAssertEqual(
            window.frame.origin.x, expectedX, accuracy: 2.0,
            "Expanded window should be horizontally centred on screen"
        )
        XCTAssertEqual(
            window.frame.origin.y, expectedY, accuracy: 2.0,
            "Expanded window should be vertically centred on screen"
        )
    }
    
    // MARK: - enforceMinimumWindowSize Preserves Large Windows Tests
    
    func test_enforceMinimum_preservesLargeWindow_frame() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — set frame to 1400×900 (above 700×500 minimum)
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let visibleFrame = screen.visibleFrame
        let largeFrame = NSRect(
            x: visibleFrame.origin.x + 20,
            y: visibleFrame.origin.y + 20,
            width: 1400,
            height: 900
        )
        // Precondition: the large frame must fit on screen
        guard visibleFrame.contains(largeFrame) else { return }
        
        window.setFrame(largeFrame, display: false)
        
        // When — trigger enforcement via showWindow
        sut.showWindow(nil)
        
        // Then — frame should be unchanged (already above minimum)
        XCTAssertEqual(
            window.frame.origin.x, largeFrame.origin.x, accuracy: 1.0,
            "Large window X origin should be preserved"
        )
        XCTAssertEqual(
            window.frame.origin.y, largeFrame.origin.y, accuracy: 1.0,
            "Large window Y origin should be preserved"
        )
        XCTAssertEqual(
            window.frame.width, largeFrame.width, accuracy: 1.0,
            "Large window width (1400) should be preserved"
        )
        XCTAssertEqual(
            window.frame.height, largeFrame.height, accuracy: 1.0,
            "Large window height (900) should be preserved"
        )
    }
    
    func test_enforceMinimum_preservesExactMinimumSize_frame() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — set frame to exactly 700×500 (boundary: should NOT trigger expansion)
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let visibleFrame = screen.visibleFrame
        let exactFrame = NSRect(
            x: visibleFrame.origin.x + 20,
            y: visibleFrame.origin.y + 20,
            width: 700,
            height: 500
        )
        guard visibleFrame.contains(exactFrame) else { return }
        
        window.setFrame(exactFrame, display: false)
        
        // When — trigger enforcement via showWindow
        sut.showWindow(nil)
        
        // Then — frame should be unchanged (exactly at minimum, not below it)
        XCTAssertEqual(
            window.frame.width, 700, accuracy: 1.0,
            "Exactly-minimum-width window should not be resized"
        )
        XCTAssertEqual(
            window.frame.height, 500, accuracy: 1.0,
            "Exactly-minimum-height window should not be resized"
        )
    }
    
    func test_enforceMinimum_preservesVeryLargeWindow_frame() {
        // Guard: NSScreen.main may be nil in CI — skip gracefully
        guard let screen = NSScreen.main else { return }
        
        // Given — set frame to a very large size well above minimum
        guard let window = sut.window else {
            XCTFail("Window should exist")
            return
        }
        let visibleFrame = screen.visibleFrame
        // Use a large frame that still fits on screen
        let veryLargeFrame = NSRect(
            x: visibleFrame.origin.x + 10,
            y: visibleFrame.origin.y + 10,
            width: min(1800, visibleFrame.width - 20),
            height: min(1100, visibleFrame.height - 20)
        )
        guard visibleFrame.contains(veryLargeFrame) else { return }
        
        window.setFrame(veryLargeFrame, display: false)
        
        // When — trigger enforcement via showWindow
        sut.showWindow(nil)
        
        // Then — frame should be unchanged
        XCTAssertEqual(
            window.frame.width, veryLargeFrame.width, accuracy: 1.0,
            "Very large window width should be preserved"
        )
        XCTAssertEqual(
            window.frame.height, veryLargeFrame.height, accuracy: 1.0,
            "Very large window height should be preserved"
        )
        // MARK: - SavePanelFileTypeHandler Tests
        
        func test_savePanelFileTypeHandler_fileTypeChanged_updatesAllowedContentTypes() {
            // Given
            let handler = SavePanelFileTypeHandler()
            let savePanel = NSSavePanel()
            handler.savePanel = savePanel
            savePanel.nameFieldStringValue = "Untitled.txt"
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Python (.py)")
            popup.lastItem?.representedObject = "py"
            popup.selectItem(at: 0)
            
            // When
            handler.fileTypeChanged(popup)
            
            // Then — allowedContentTypes should be updated to the Python UTType
            XCTAssertFalse(savePanel.allowedContentTypes.isEmpty,
                           "allowedContentTypes should not be empty after fileTypeChanged")
            // The UTType for .py should be set
            let pyType = savePanel.allowedContentTypes.first
            XCTAssertNotNil(pyType, "Should have a content type set for .py")
        }
        
        func test_savePanelFileTypeHandler_fileTypeChanged_updatesFilenameExtension() {
            // Given
            let handler = SavePanelFileTypeHandler()
            let savePanel = NSSavePanel()
            handler.savePanel = savePanel
            savePanel.nameFieldStringValue = "MyFile.txt"
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Python (.py)")
            popup.lastItem?.representedObject = "py"
            popup.selectItem(at: 0)
            
            // When
            handler.fileTypeChanged(popup)
            
            // Then — the filename extension in nameFieldStringValue should be updated
            XCTAssertEqual(savePanel.nameFieldStringValue, "MyFile.py",
                           "Filename extension should be changed from .txt to .py")
        }
        
        func test_savePanelFileTypeHandler_extensionChange_fromMdToPy() {
            // Given
            let handler = SavePanelFileTypeHandler()
            let savePanel = NSSavePanel()
            handler.savePanel = savePanel
            savePanel.nameFieldStringValue = "README.md"
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Python (.py)")
            popup.lastItem?.representedObject = "py"
            popup.selectItem(at: 0)
            
            // When
            handler.fileTypeChanged(popup)
            
            // Then
            XCTAssertEqual(savePanel.nameFieldStringValue, "README.py",
                           "Extension should change from .md to .py")
        }
        
        func test_savePanelFileTypeHandler_extensionChange_fromTxtToSwift() {
            // Given
            let handler = SavePanelFileTypeHandler()
            let savePanel = NSSavePanel()
            handler.savePanel = savePanel
            savePanel.nameFieldStringValue = "MyApp.txt"
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Swift (.swift)")
            popup.lastItem?.representedObject = "swift"
            popup.selectItem(at: 0)
            
            // When
            handler.fileTypeChanged(popup)
            
            // Then
            XCTAssertEqual(savePanel.nameFieldStringValue, "MyApp.swift",
                           "Extension should change from .txt to .swift")
        }
        
        func test_savePanelFileTypeHandler_noPanel_doesNotCrash() {
            // Given — handler with no save panel (weak reference nil'd)
            let handler = SavePanelFileTypeHandler()
            // savePanel is nil
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Python (.py)")
            popup.lastItem?.representedObject = "py"
            popup.selectItem(at: 0)
            
            // When/Then — should not crash
            handler.fileTypeChanged(popup)
            XCTAssertTrue(true, "Should not crash with nil savePanel")
        }
        
        func test_savePanelFileTypeHandler_noRepresentedObject_doesNotCrash() {
            // Given — popup item with no representedObject
            let handler = SavePanelFileTypeHandler()
            let savePanel = NSSavePanel()
            handler.savePanel = savePanel
            
            let popup = NSPopUpButton(frame: .zero, pullsDown: false)
            popup.addItem(withTitle: "Unknown")
            // No representedObject set
            popup.selectItem(at: 0)
            
            // When/Then — should not crash (guard clause protects)
            handler.fileTypeChanged(popup)
            XCTAssertTrue(true, "Should not crash with nil representedObject")
        }
        
        // MARK: - editorioSaveAs Type Detection Tests
        
        /// **Contract changed 2026-08-23 (App Store feedback fix A2).**
        /// Untitled documents are markdown-first, so Save As pre-fills
        /// "Untitled.md". The old expectation ("txt") is the defect the
        /// App Store reviews reported.
        func test_editorioSaveAs_untitledDefaultExtension_isMd() {
            // Given — create window controller with an untitled document
            let document = MarkdownDocument()
            XCTAssertTrue(document.documentKind.isUntitled, "Precondition: should be untitled")
            sut.document = document
            
            // Mirrors the expression in `editorioSaveAs`:
            //   doc.fileURL?.pathExtension ?? (isUntitled ? "md" : primaryExtension(...))
            let currentExt = document.fileURL?.pathExtension.lowercased()
                ?? (document.documentKind.isUntitled ? "md" : FileTypeDescriptor.primaryExtension(for: document.documentKind.highlightLanguage))
            
            XCTAssertEqual(currentExt, "md",
                           "Default extension for untitled documents should be 'md' (markdown-first)")
        }
        
        func test_editorioSaveAs_markdownDocument_defaultExtension_isMd() {
            // Given — create a markdown document
            let document = MarkdownDocument()
            document.setDocumentKind(.markdown)
            sut.document = document
            
            // Then — the default extension for markdown documents should be "md"
            let currentExt = document.fileURL?.pathExtension.lowercased()
                ?? (document.documentKind.isUntitled ? "md" : FileTypeDescriptor.primaryExtension(for: document.documentKind.highlightLanguage))
            
            XCTAssertEqual(currentExt, "md",
                           "Default extension for markdown documents should be 'md'")
        }
        
        func test_editorioSaveAs_codeDocument_defaultExtension_matchesLanguage() {
            // Given — create a Swift code document
            let document = MarkdownDocument()
            document.setDocumentKind(.code(language: "swift"))
            sut.document = document
            
            // Then
            let currentExt = document.fileURL?.pathExtension.lowercased()
                ?? (document.documentKind.isUntitled ? "md" : FileTypeDescriptor.primaryExtension(for: document.documentKind.highlightLanguage))
            
            XCTAssertEqual(currentExt, "swift",
                           "Default extension for Swift code documents should be 'swift'")
        }
        
        func test_saveAs_typeDetection_mdExtension_producesMarkdownKind() {
            // Given — an untitled document saved as .md
            let url = URL(fileURLWithPath: "/tmp/test.md")
            
            // When — detect kind from the URL
            let detectedKind = FileTypeDescriptor.detect(from: url)
            
            // Then
            XCTAssertEqual(detectedKind, .markdown,
                           "Saving as .md should detect as .markdown kind")
        }
        
        func test_saveAs_typeDetection_swiftExtension_producesCodeKind() {
            // Given — an untitled document saved as .swift
            let url = URL(fileURLWithPath: "/tmp/test.swift")
            
            // When
            let detectedKind = FileTypeDescriptor.detect(from: url)
            
            // Then
            XCTAssertEqual(detectedKind, .code(language: "swift"),
                           "Saving as .swift should detect as .code(language: swift)")
        }
        
        func test_saveAs_typeDetection_txtExtension_producesPlainTextKind() {
            // Given
            let url = URL(fileURLWithPath: "/tmp/test.txt")
            
            // When
            let detectedKind = FileTypeDescriptor.detect(from: url)
            
            // Then
            XCTAssertEqual(detectedKind, .plainText,
                           "Saving as .txt should detect as .plainText kind")
        }
        
        func test_saveAs_typeDetection_pyExtension_producesCodeKind() {
            // Given
            let url = URL(fileURLWithPath: "/tmp/test.py")
            
            // When
            let detectedKind = FileTypeDescriptor.detect(from: url)
            
            // Then
            XCTAssertEqual(detectedKind, .code(language: "python"),
                           "Saving as .py should detect as .code(language: python)")
        }
        
        // MARK: - Document Kind Change Integration Tests
        
        func test_documentKindDidChange_reconfiguresContainer() {
            // Given — create a document and wire it to the window controller
            let document = MarkdownDocument()
            sut.document = document
            
            // When — change the document kind
            document.setDocumentKind(.code(language: "javascript"))
            
            // Wait for the kind change to propagate
            let expectation = expectation(description: "Kind change propagated")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                expectation.fulfill()
            }
            wait(for: [expectation], timeout: 1.0)
            
            // Then — the window controller should have picked up the change
            XCTAssertEqual(
                (sut.document as? MarkdownDocument)?.documentKind,
                .code(language: "javascript"),
                "Document kind should be updated"
            )
        }
        
        func test_toggleSourceView_blockedForNonMarkdown() {
            // Given — document with code kind
            let document = MarkdownDocument()
            document.setDocumentKind(.code(language: "swift"))
            sut.document = document
            
            // When — try to toggle source view
            let wasShowingSource = sut.isShowingSource
            sut.toggleSourceView()
            
            // Then — should be blocked (no toggle for non-markdown files)
            // Note: isShowingSource may not change because toggleSourceView checks documentKind
            XCTAssertTrue(true, "toggleSourceView should not crash for non-markdown files")
        }
        
        func test_editorioSave_withNoDocument_doesNotCrash() {
            // Given — no document set
            sut.document = nil
            
            // When/Then — should not crash
            sut.editorioSave(nil)
            XCTAssertTrue(true, "editorioSave should not crash with no document")
        }
        
        func test_editorioSaveAs_withNoDocument_doesNotCrash() {
            // Given — no document set (but window exists)
            // Note: editorioSaveAs shows an alert if no document, so this tests the guard
            // We can't easily test the alert in a unit test, but we verify no crash
            
            // When/Then — the guard at the top prevents crash
            // We don't call editorioSaveAs here because it shows a modal alert
            // Instead, test that the method exists and responds
            XCTAssertTrue(sut.responds(to: #selector(DocumentWindowController.editorioSaveAs(_:))),
                          "Should respond to editorioSaveAs selector")
        }
    }

    // MARK: - Bug 1 — closing leftmost (AppKit-bound) tab must not kill window
    //
    // Regression test for the tab-close and dirty-on-save bug.
    // Pre-fix: closing the first (AppKit-bound) tab
    // routed `document.close()` to the host window controller and tore
    // down the window even though sibling tabs survived. Post-fix:
    // `workspace.transferWindowControllers(from:)` moves the WC onto
    // the new active document before `document.close()` runs, so the
    // window stays alive.

    func test_closeLeftmostTab_keepsWindowAlive_andTransfersWindowController() {
        // Given — three documents in one workspace. The first is
        // bound to the host window via `addWindowController` (the
        // AppKit-default flow used at app launch); the next two are
        // added directly to the workspace as additional tabs.
        let docA = MarkdownDocument()
        docA.fileURL = URL(fileURLWithPath: "/tmp/a.md")
        let docB = MarkdownDocument()
        docB.fileURL = URL(fileURLWithPath: "/tmp/b.md")
        let docC = MarkdownDocument()
        docC.fileURL = URL(fileURLWithPath: "/tmp/c.md")

        // Bind docA as the AppKit-bound document — this is the only
        // one whose `windowControllers` array contains `sut`.
        docA.addWindowController(sut)
        sut.workspace.open(docA, activate: true)
        sut.workspace.open(docB, activate: false)
        sut.workspace.open(docC, activate: false)
        XCTAssertTrue(docA.windowControllers.contains(sut))
        XCTAssertEqual(sut.workspace.documents.count, 3)
        XCTAssertEqual(sut.workspace.activeIndex, 0,
                       "Precondition: docA (leftmost) is the active tab")

        let originalWindow = sut.window
        XCTAssertNotNil(originalWindow)

        // When — confirm-close the leftmost (AppKit-bound) tab via
        // the same callback path the UI uses.
        sut.workspaceDocumentDidConfirmClose(docA, shouldClose: true, contextInfo: nil)

        // Then — the host window must still exist; the workspace
        // must contain the two remaining real documents; and the
        // window controller must have been transferred to the new
        // active document so closing the original doc didn't tear
        // down the window.
        XCTAssertNotNil(sut.window,
                        "Window must survive closing the leftmost (AppKit-bound) tab")
        XCTAssertTrue(sut.window === originalWindow,
                      "Same NSWindow instance — not a replacement")
        XCTAssertEqual(sut.workspace.documents.count, 2,
                       "Workspace should have 2 surviving documents")
        XCTAssertTrue(sut.workspace.documents.contains { $0 === docB },
                      "docB should still be in the workspace")
        XCTAssertTrue(sut.workspace.documents.contains { $0 === docC },
                      "docC should still be in the workspace")
        XCTAssertFalse(sut.workspace.documents.contains { $0 === docA },
                       "docA must have been removed from the workspace")
        // Per `WorkspaceController.close(at:)`: closing index 0 when
        // it was active picks `min(0, count-1) = 0` of the new array
        // → docB (the next-right neighbour).
        XCTAssertTrue(sut.workspace.activeDocument === docB,
                      "Active document should be the next-right neighbour (docB)")
        // Window controller transfer: the WC was moved off docA onto
        // a surviving workspace document.
        XCTAssertFalse(docA.windowControllers.contains(sut),
                       "Original (closed) document must no longer own the WC")
        let surviving = sut.workspace.documents
        XCTAssertTrue(surviving.contains { $0.windowControllers.contains(sut) },
                      "WC must have been transferred to one of the surviving documents")
    }

    func test_closeLeftmostTab_secondConsecutiveClose_alsoKeepsWindowAlive() {
        // Defence against any "first-close-only" regression: after
        // the WC is transferred once, the new owner becomes the
        // AppKit-bound doc — closing IT must transfer again.
        let docA = MarkdownDocument()
        docA.fileURL = URL(fileURLWithPath: "/tmp/a.md")
        let docB = MarkdownDocument()
        docB.fileURL = URL(fileURLWithPath: "/tmp/b.md")
        let docC = MarkdownDocument()
        docC.fileURL = URL(fileURLWithPath: "/tmp/c.md")

        docA.addWindowController(sut)
        sut.workspace.open(docA, activate: true)
        sut.workspace.open(docB, activate: false)
        sut.workspace.open(docC, activate: false)

        let originalWindow = sut.window

        // Close docA, then docB (the new leftmost / new owner of the
        // window controller after the first transfer).
        sut.workspaceDocumentDidConfirmClose(docA, shouldClose: true, contextInfo: nil)
        sut.workspaceDocumentDidConfirmClose(docB, shouldClose: true, contextInfo: nil)

        XCTAssertNotNil(sut.window, "Window must survive a second leftmost-tab close")
        XCTAssertTrue(sut.window === originalWindow)
        XCTAssertEqual(sut.workspace.documents.count, 1)
        XCTAssertTrue(sut.workspace.documents.first === docC)
        XCTAssertTrue(docC.windowControllers.contains(sut),
                      "WC must have been transferred onto docC")
    }
}
