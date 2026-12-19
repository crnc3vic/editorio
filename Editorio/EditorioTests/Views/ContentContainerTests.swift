//
//  ContentContainerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-07.
//

import XCTest
@testable import Editorio

class ContentContainerTests: XCTestCase {
    
    var container: ContentContainerViewController!
    
    override func setUp() {
        super.setUp()
        container = ContentContainerViewController()
        // Force load the view hierarchy
        _ = container.view
    }
    
    override func tearDown() {
        container = nil
        super.tearDown()
    }
    
    /// Recursively returns every NSTextField descendant of a view. The
    /// status bar uses NSStackView containers in the status bar, so flat
    /// `subviews` no longer surfaces every label.
    private func allLabels(in view: NSView) -> [NSTextField] {
        var out: [NSTextField] = []
        for sub in view.subviews {
            if let lbl = sub as? NSTextField { out.append(lbl) }
            out.append(contentsOf: allLabels(in: sub))
        }
        return out
    }
    
    /// Returns the zoom-percent label (suffix "%").
    private func zoomLabel(in bar: StatusBarView) -> NSTextField? {
        return allLabels(in: bar).first { $0.stringValue.hasSuffix("%") }
    }
    
    // MARK: - Default State
    
    func testDefaultDocumentKindIsMarkdown() {
        XCTAssertEqual(container.documentKind, .markdown)
    }
    
    func testDefaultStateShowsPreview() {
        XCTAssertFalse(container.isShowingSource)
    }
    
    // MARK: - Configure for Document Kind
    
    func testConfigureForCodeHidesPreview() {
        container.configure(for: .code(language: "javascript"))
        XCTAssertTrue(container.previewViewController?.view.isHidden ?? false)
        XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true)
        XCTAssertTrue(container.isShowingSource)
    }
    
    func testConfigureForPlainTextHidesPreview() {
        container.configure(for: .plainText)
        XCTAssertTrue(container.previewViewController?.view.isHidden ?? false)
        XCTAssertTrue(container.isShowingSource)
    }
    
    func testConfigureForMarkdownKeepsPreviewVisible() {
        // Markdown is the default, so preview should stay visible
        container.configure(for: .markdown)
        XCTAssertFalse(container.isShowingSource)
    }
    
    // MARK: - Toggle Guards
    
    func testToggleSourceViewBlockedForCodeFiles() {
        container.configure(for: .code(language: "python"))
        let wasShowingSource = container.isShowingSource
        container.toggleSourceView()
        // Should not change — toggle is blocked for code files
        XCTAssertEqual(container.isShowingSource, wasShowingSource)
    }
    
    func testToggleMinimapWorksForCodeFiles() {
        container.configure(for: .code(language: "swift"))
        let wasShowingMinimap = container.isShowingMinimap
        container.toggleMinimap()
        // Minimap toggle should work for all file types including code files
        XCTAssertNotEqual(container.isShowingMinimap, wasShowingMinimap)
    }
    
    // MARK: - Display Code Content
    
    func testDisplayCodeContentUpdatesSourceView() {
        container.configure(for: .code(language: "javascript"))
        container.displayCodeContent("const x = 42;")
        // displayCodeContent defers to the next run-loop iteration for layout safety
        let expectation = expectation(description: "Content displayed")
        DispatchQueue.main.async {
            expectation.fulfill()
        }
        waitForExpectations(timeout: 1)
        XCTAssertEqual(container.sourceViewController?.currentText, "const x = 42;")
    }
    
    // MARK: - Status Bar Tests
    
    func testStatusBarExists() {
        // The statusBar property should be set after view loads
        XCTAssertNotNil(
            container.statusBar,
            "statusBar property should not be nil after view loads"
        )
    }
    
    func testStatusBarIsVisible() {
        // StatusBar should always be visible (unlike old ZoomControlBar)
        XCTAssertFalse(
            container.statusBar?.isHidden ?? true,
            "statusBar should not be hidden — it is always visible"
        )
    }
    
    func testStatusBarIsSubviewOfContainerView() {
        // The status bar should be a subview of the container's main view
        let statusBar = container.statusBar
        XCTAssertNotNil(statusBar)
        XCTAssertTrue(
            container.view.subviews.contains(statusBar!),
            "statusBar should be a subview of the container view"
        )
    }
    
    func testZoomIn_updatesStatusBarZoomLevel() {
        // Given — capture the zoom label before
        let statusBar = container.statusBar!
        let zoomLbl = zoomLabel(in: statusBar)
        XCTAssertNotNil(zoomLbl, "Precondition: zoom percent label must exist")
        
        // When
        container.zoomIn()
        
        // Then — the zoom level label should have been updated
        // After zoomIn, the percentage should change from the initial "100%"
        XCTAssertNotNil(zoomLbl, "Zoom label should still exist after zoomIn")
        // The label should reflect the previewViewController's zoom level
        if let previewZoom = container.previewViewController?.zoomLevel {
            let expectedPercent = "\(Int(round(previewZoom * 100)))%"
            XCTAssertEqual(
                zoomLbl?.stringValue, expectedPercent,
                "Status bar zoom label should match preview zoom level after zoomIn()"
            )
        }
    }
    
    func testZoomOut_updatesStatusBarZoomLevel() {
        // Given
        let statusBar = container.statusBar!
        let zoomLbl = zoomLabel(in: statusBar)
        XCTAssertNotNil(zoomLbl, "Precondition: zoom percent label must exist")
        
        // When
        container.zoomOut()
        
        // Then
        if let previewZoom = container.previewViewController?.zoomLevel {
            let expectedPercent = "\(Int(round(previewZoom * 100)))%"
            XCTAssertEqual(
                zoomLbl?.stringValue, expectedPercent,
                "Status bar zoom label should match preview zoom level after zoomOut()"
            )
        }
    }
    
    func testResetZoom_updatesStatusBarZoomLevel() {
        // Given — zoom in first, then reset
        container.zoomIn()
        
        // When
        container.resetZoom()
        
        // Then
        let statusBar = container.statusBar!
        let zoomLbl = zoomLabel(in: statusBar)
        XCTAssertEqual(
            zoomLbl?.stringValue, "100%",
            "After resetZoom(), status bar should display '100%'"
        )
    }
    
    func testConfigureForCode_setsDocumentType() {
        // When
        container.configure(for: .code(language: "javascript"))
        
        // Then
        let statusBar = container.statusBar!
        let labels = allLabels(in: statusBar)
        let docTypeLabel = labels.first { $0.stringValue == "JavaScript" }
        XCTAssertEqual(
            docTypeLabel?.stringValue, "JavaScript",
            "configure(for: .code(language: \"javascript\")) should set document type to 'JavaScript'"
        )
    }
    
    func testConfigureForPlainText_setsDocumentType() {
        // When
        container.configure(for: .plainText)
        
        // Then
        let statusBar = container.statusBar!
        let labels = allLabels(in: statusBar)
        let docTypeLabel = labels.first { $0.stringValue == "Plain Text" }
        XCTAssertEqual(
            docTypeLabel?.stringValue, "Plain Text",
            "configure(for: .plainText) should set document type to 'Plain Text'"
        )
    }
    
    func testDefaultDocumentType_isMarkdown() {
        // The default document kind is .markdown, so the status bar should show "Markdown"
        let statusBar = container.statusBar!
        let labels = allLabels(in: statusBar)
        let docTypeLabel = labels.first { $0.stringValue == "Markdown" }
        XCTAssertEqual(
            docTypeLabel?.stringValue, "Markdown",
            "Default document type in status bar should be 'Markdown'"
        )
        // MARK: - Reconfigure Tests (Dynamic Type Switching)
        
        func testReconfigureForMarkdown_showsPreview_hidesSource_showsToggle() {
            // Given — start in a non-markdown state
            container.configure(for: .code(language: "javascript"))
            XCTAssertTrue(container.isShowingSource, "Precondition: should be in source mode")
            
            // When — reconfigure to markdown
            container.reconfigure(for: .markdown)
            
            // Then — preview visible, source hidden, toggle visible
            XCTAssertFalse(container.previewViewController?.view.isHidden ?? true,
                           "Preview should be visible for markdown")
            XCTAssertTrue(container.sourceViewController?.view.isHidden ?? false,
                          "Source should be hidden for markdown")
            XCTAssertFalse(container.isShowingSource,
                           "isShowingSource should be false for markdown")
            XCTAssertEqual(container.documentKind, .markdown,
                           "documentKind should be .markdown")
            
            // Check view mode toggle is visible (find it in view hierarchy)
            let toggle = container.view.subviews.first(where: { $0 is ViewModeToggle })
            XCTAssertFalse(toggle?.isHidden ?? true,
                           "View mode toggle should be visible for markdown")
        }
        
        func testReconfigureForCode_hidesPreview_showsSource_hidesToggle() {
            // Given — start in markdown state (default)
            XCTAssertEqual(container.documentKind, .markdown, "Precondition: default is markdown")
            
            // When — reconfigure to code
            container.reconfigure(for: .code(language: "swift"))
            
            // Then — preview hidden, source visible, toggle hidden
            XCTAssertTrue(container.previewViewController?.view.isHidden ?? false,
                          "Preview should be hidden for code")
            XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true,
                           "Source should be visible for code")
            XCTAssertTrue(container.isShowingSource,
                          "isShowingSource should be true for code")
            XCTAssertEqual(container.documentKind, .code(language: "swift"))
            
            // Check view mode toggle is hidden
            let toggle = container.view.subviews.first(where: { $0 is ViewModeToggle })
            XCTAssertTrue(toggle?.isHidden ?? false,
                          "View mode toggle should be hidden for code files")
        }
        
        func testReconfigureForUntitled_hidesPreview_showsSource_hidesToggle() {
            // Given — start in markdown state (default)
            XCTAssertEqual(container.documentKind, .markdown, "Precondition: default is markdown")
            
            // When — reconfigure to untitled
            container.reconfigure(for: .untitled)
            
            // Then — preview hidden, source visible, toggle hidden
            XCTAssertTrue(container.previewViewController?.view.isHidden ?? false,
                          "Preview should be hidden for untitled")
            XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true,
                           "Source should be visible for untitled")
            XCTAssertTrue(container.isShowingSource,
                          "isShowingSource should be true for untitled")
            XCTAssertEqual(container.documentKind, .untitled)
            
            // Check view mode toggle is hidden
            let toggle = container.view.subviews.first(where: { $0 is ViewModeToggle })
            XCTAssertTrue(toggle?.isHidden ?? false,
                          "View mode toggle should be hidden for untitled files")
        }
        
        func testReconfigureForPlainText_hidesPreview_showsSource_hidesToggle() {
            // When — reconfigure to plain text
            container.reconfigure(for: .plainText)
            
            // Then
            XCTAssertTrue(container.previewViewController?.view.isHidden ?? false,
                          "Preview should be hidden for plain text")
            XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true,
                           "Source should be visible for plain text")
            XCTAssertTrue(container.isShowingSource,
                          "isShowingSource should be true for plain text")
            
            let toggle = container.view.subviews.first(where: { $0 is ViewModeToggle })
            XCTAssertTrue(toggle?.isHidden ?? false,
                          "View mode toggle should be hidden for plain text")
        }
        
        func testReconfigure_resetsContentHash_allowsFreshContent() {
            // Given — display some content first to set the hash
            container.displayContent(
                NSAttributedString(string: "# Hello"),
                rawMarkdown: "# Hello"
            )
            
            // When — reconfigure for a different kind
            container.reconfigure(for: .code(language: "python"))
            
            // Then — content hash is reset, so the same raw markdown can be displayed again
            // We verify by calling displayCodeContent which uses the content hash
            container.displayCodeContent("# Hello")
            
            // Wait for deferred display
            let expectation = expectation(description: "Content displayed")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                expectation.fulfill()
            }
            waitForExpectations(timeout: 1)
            
            // If content hash wasn't reset, the above would be a no-op
            XCTAssertEqual(container.sourceViewController?.currentText, "# Hello",
                           "Content should be accepted after reconfigure resets the hash")
        }
        
        func testReconfigure_fromUntitledToMarkdown_switchesLayout() {
            // Given — configure for untitled first
            container.configure(for: .untitled)
            XCTAssertTrue(container.isShowingSource)
            
            // When — reconfigure to markdown (e.g., after Save As with .md)
            container.reconfigure(for: .markdown)
            
            // Then — should show preview layout
            XCTAssertFalse(container.isShowingSource, "Should switch to preview mode for markdown")
            XCTAssertFalse(container.previewViewController?.view.isHidden ?? true,
                           "Preview should become visible")
        }
        
        func testReconfigure_updatesStatusBarDocumentType() {
            // When
            container.reconfigure(for: .code(language: "python"))
            
            // Then
            let statusBar = container.statusBar!
            let labels = statusBar.subviews.compactMap { $0 as? NSTextField }
            let docTypeLabel = labels.first {
                !$0.stringValue.hasPrefix("Ln") && !$0.stringValue.hasSuffix("%")
            }
            XCTAssertEqual(docTypeLabel?.stringValue, "Python",
                           "reconfigure should update status bar document type")
        }
        
        // MARK: - Configure for Untitled
        
        func testConfigureForUntitled_hidesPreview() {
            container.configure(for: .untitled)
            XCTAssertTrue(container.previewViewController?.view.isHidden ?? false,
                          "Preview should be hidden for untitled")
            XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true,
                           "Source should be visible for untitled")
            XCTAssertTrue(container.isShowingSource)
        }
        
        func testConfigureForUntitled_setsDocumentKind() {
            container.configure(for: .untitled)
            XCTAssertEqual(container.documentKind, .untitled)
        }
        
        func testConfigureForUntitled_hidesViewModeToggle() {
            container.configure(for: .untitled)
            let toggle = container.view.subviews.first(where: { $0 is ViewModeToggle })
            XCTAssertTrue(toggle?.isHidden ?? false,
                          "View mode toggle should be hidden for untitled")
        }
        
        func testToggleSourceView_blockedForUntitledFiles() {
            container.configure(for: .untitled)
            let wasShowingSource = container.isShowingSource
            container.toggleSourceView()
            XCTAssertEqual(container.isShowingSource, wasShowingSource,
                           "Toggle should be blocked for untitled files")
        }
    }
    
    // MARK: - Resize Optimization Tests (Window Resize Performance Fixes)
    
    func test_trackingAreaExists_afterViewDidAppear() {
        // Given — container is initialized
        
        // When — simulate viewDidAppear (installs tracking area)
        container.viewDidAppear()
        
        // Then — the main content view (the one with tracking areas) should have one.
        // After the sidebar refactor, mainContentView is no longer the first subview.
        let contentView = container.view.subviews.first { !$0.trackingAreas.isEmpty }
        XCTAssertNotNil(contentView, "Container should have a content subview with tracking areas")
        
        let hasTrackingArea = (contentView?.trackingAreas.count ?? 0) > 0
        XCTAssertTrue(hasTrackingArea,
                      "Content view should have a tracking area after viewDidAppear")
    }
    
    func test_trackingArea_usesInVisibleRect() {
        // Given — container is initialized
        
        // When — simulate viewDidAppear (installs tracking area)
        container.viewDidAppear()
        
        // Then — tracking area should use .inVisibleRect for auto-adjustment
        let contentView = container.view.subviews.first { !$0.trackingAreas.isEmpty }
        let hasInVisibleRect = contentView?.trackingAreas.contains { area in
            area.options.contains(.inVisibleRect)
        } ?? false
        XCTAssertTrue(hasInVisibleRect,
                      "Tracking area should use .inVisibleRect so it auto-adjusts without reinstalling on layout")
    }
    
    func test_viewDidLayout_doesNotReinstallTrackingArea() {
        // Given — simulate viewDidAppear to install tracking area
        container.viewDidAppear()
        
        let contentView = container.view.subviews.first { !$0.trackingAreas.isEmpty }
        let countAfterAppear = contentView?.trackingAreas.count ?? 0
        XCTAssertGreaterThan(countAfterAppear, 0, "Precondition: tracking area should exist after viewDidAppear")
        
        // When — call viewDidLayout multiple times (simulating resize)
        container.viewDidLayout()
        container.viewDidLayout()
        container.viewDidLayout()
        
        // Then — tracking area count should NOT grow (installMouseTrackingArea removed from viewDidLayout)
        let countAfterLayouts = contentView?.trackingAreas.count ?? 0
        XCTAssertEqual(countAfterLayouts, countAfterAppear,
                       "Tracking area count should remain stable after viewDidLayout() calls (not reinstalled on layout)")
    }

    // MARK: - Fix 4: applyDocument respects persisted source/preview mode

    /// Helper that builds a markdown-kind document for Fix 4 tests.
    /// `MarkdownDocument()` starts with `documentKind == .untitled`; we
    /// must advance it to `.markdown` for the `supportsPreview` branch in
    /// `applyDocument` to fire at all.
    private func makeMarkdownDocument(content: String, mode: TabDisplayMode) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        // Promote to .markdown so documentKind.supportsPreview == true.
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(content)
        doc.preferredDisplayMode = mode
        return doc
    }

    /// When a markdown document has its display mode pinned to `.source`,
    /// `applyDocument(_:)` must flip the container to source mode — NOT
    /// leave it in the default preview mode that `reconfigure(for:)` sets.
    ///
    /// Regression: before Fix 4, `applyDocument` called `reconfigure(for:)`
    /// which always defaulted to `isShowingSource = false` for `.markdown`,
    /// and never checked `TabModel.persistedDisplayMode(for:)`.
    func test_applyDocument_withPersistedSourceMode_isShowingSourceTrue() {
        // Arrange — a markdown document with its display mode pinned to .source.
        let doc = makeMarkdownDocument(content: "# Hello\n\nbody\n", mode: .source)

        // Precondition: default state should be preview (false).
        XCTAssertFalse(container.isShowingSource,
                       "Precondition: fresh container defaults to preview (isShowingSource == false)")

        // Act
        container.applyDocument(doc)

        // Assert — the container must have flipped to source mode.
        XCTAssertTrue(container.isShowingSource,
                      "Fix 4: applyDocument must read persistedDisplayMode and set isShowingSource=true for a doc pinned to .source")
        XCTAssertFalse(container.previewViewController?.view.isHidden == false
                        && container.sourceViewController?.view.isHidden == false,
                       "Fix 4: only one of preview/source views should be visible at a time")
        XCTAssertTrue(container.sourceViewController?.view.isHidden == false,
                      "Fix 4: sourceViewController.view must be visible when isShowingSource is true")
    }

    /// Complement: when a document has its mode pinned to `.preview`,
    /// `applyDocument` must remain in (or restore) preview mode.
    func test_applyDocument_withPersistedPreviewMode_isShowingSourceFalse() {
        // Arrange — a markdown document pinned to .preview.
        // Must be .markdown kind so the supportsPreview branch fires.
        let doc = makeMarkdownDocument(content: "# Preview\n\nsome content\n", mode: .preview)

        // Act
        container.applyDocument(doc)

        // Assert
        XCTAssertFalse(container.isShowingSource,
                       "Fix 4: applyDocument must keep isShowingSource=false for a doc pinned to .preview")
    }
}
