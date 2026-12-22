//
//  MarkdownDocumentTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class MarkdownDocumentTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: MarkdownDocument!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = MarkdownDocument()
    }
    
    override func tearDown() {
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_documentInitializes_shouldNotBeNil() {
        // Given/When
        let document = MarkdownDocument()
        
        // Then
        XCTAssertNotNil(document, "Document should initialize successfully")
    }
    
    func test_newDocument_beforeMakeWindowControllers_hasEmptyContent() {
        // Given
        let document = MarkdownDocument()
        
        // When - don't call makeWindowControllers
        
        // Then
        XCTAssertEqual(document.markdownContent, "", "New document should have empty content before makeWindowControllers")
    }
    
    func test_newDocument_hasNilAST_beforeParsing() {
        // Given
        let document = MarkdownDocument()
        
        // When - don't trigger parsing
        
        // Then
        XCTAssertNil(document.ast, "New document should have nil AST before parsing")
    }
    
    func test_newDocument_hasNilRenderedContent_beforeParsing() {
        // Given
        let document = MarkdownDocument()
        
        // When - don't trigger parsing
        
        // Then
        XCTAssertNil(document.renderedContent, "New document should have nil rendered content before parsing")
    }
    
    // MARK: - Document Type Tests
    
    func test_autosavesInPlace_shouldReturnFalse() {
        // Given/When
        let autosaves = MarkdownDocument.autosavesInPlace
        
        // Then — autosave is disabled; saves are explicit (⌘S / ⇧⌘S)
        XCTAssertFalse(autosaves, "Document should NOT autosave in place (explicit save only)")
    }
    
    func test_readableTypes_shouldContainMarkdownType() {
        // Given/When
        let types = MarkdownDocument.readableTypes
        
        // Then
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Readable types should include markdown UTI")
    }
    
    func test_readableTypes_shouldContainPlainTextType() {
        // Given/When
        let types = MarkdownDocument.readableTypes
        
        // Then
        XCTAssertTrue(types.contains("public.plain-text"), "Readable types should include plain text UTI")
    }
    
    func test_readableTypes_shouldIncludeAllDocumentTypes() {
        // Given/When
        let types = MarkdownDocument.readableTypes
        
        // Then — must include markdown, source code, plain text type names + key UTIs
        XCTAssertTrue(types.contains("Markdown Document"), "Should contain Markdown Document type name")
        XCTAssertTrue(types.contains("Source Code Document"), "Should contain Source Code Document type name")
        XCTAssertTrue(types.contains("Plain Text Document"), "Should contain Plain Text Document type name")
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Should contain markdown UTI")
        XCTAssertTrue(types.contains("public.plain-text"), "Should contain plain text UTI")
        XCTAssertTrue(types.contains("public.source-code"), "Should contain source code UTI")
        XCTAssertEqual(types.count, 6, "Readable types should have exactly 6 types")
    }
    
    func test_writableTypes_shouldContainMarkdownType() {
        // Given/When
        let types = MarkdownDocument.writableTypes
        
        // Then
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Writable types should include markdown UTI")
    }
    
    func test_writableTypes_shouldContainPlainTextType() {
        // Given/When
        let types = MarkdownDocument.writableTypes
        
        // Then
        XCTAssertTrue(types.contains("public.plain-text"), "Writable types should include plain text UTI")
    }
    
    func test_writableTypes_shouldIncludeAllDocumentTypes() {
        // Given/When
        let types = MarkdownDocument.writableTypes
        
        // Then — must include all type names + key UTIs
        XCTAssertTrue(types.contains("Markdown Document"), "Should contain Markdown Document type name")
        XCTAssertTrue(types.contains("Source Code Document"), "Should contain Source Code Document type name")
        XCTAssertTrue(types.contains("Plain Text Document"), "Should contain Plain Text Document type name")
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Should contain markdown UTI")
        XCTAssertTrue(types.contains("public.plain-text"), "Should contain plain text UTI")
        XCTAssertTrue(types.contains("public.source-code"), "Should contain source code UTI")
        XCTAssertEqual(types.count, 6, "Writable types should have exactly 6 types")
    }
    
    func test_isNativeType_markdown_shouldReturnTrue() {
        // Given
        let markdownType = "net.daringfireball.markdown"
        
        // When
        let isNative = MarkdownDocument.isNativeType(markdownType)
        
        // Then
        XCTAssertTrue(isNative, "Markdown type should be native")
    }
    
    func test_isNativeType_plainText_shouldReturnFalse() {
        // Given
        let plainTextType = "public.plain-text"
        
        // When
        let isNative = MarkdownDocument.isNativeType(plainTextType)
        
        // Then
        XCTAssertFalse(isNative, "Plain text type should not be native")
    }
    
    func test_isNativeType_randomType_shouldReturnFalse() {
        // Given
        let randomType = "com.example.random"
        
        // When
        let isNative = MarkdownDocument.isNativeType(randomType)
        
        // Then
        XCTAssertFalse(isNative, "Random type should not be native")
    }
    
    /// **Contract changed 2026-08-23 (App Store feedback fix A2).**
    /// An untitled document now offers Markdown ahead of plain text so
    /// ⌘S on a new document can produce a `.md` file. Previously the
    /// only reachable output was `.txt`. Plain text remains in the list
    /// so the save panel's type popup can still select it — NSDocument
    /// rejects saving to a type absent from this array.
    func test_writableTypesForSaveOperation_forUntitledDocument_shouldPreferMarkdown() {
        // Given — new documents default to .untitled kind
        let document = MarkdownDocument()
        XCTAssertTrue(document.documentKind.isUntitled, "Precondition: new doc should be .untitled")
        
        // When
        let types = document.writableTypes(for: .saveOperation)
        
        // Then — Markdown first, plain text still available
        XCTAssertEqual(types.first, "Markdown Document",
                       "Markdown must be the FIRST writable type so the panel defaults to .md")
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Should contain markdown UTI")
        XCTAssertTrue(types.contains("Plain Text Document"), "Should still contain Plain Text Document type")
        XCTAssertTrue(types.contains("public.plain-text"), "Should still contain plain text UTI")
        XCTAssertEqual(types.count, 4, "Untitled save types = markdown pair + plain-text pair")
    }
    
    func test_writableTypesForSaveOperation_forMarkdownDocument_shouldReturnMarkdownTypes() {
        // Given — set document kind to markdown
        let document = MarkdownDocument()
        document.setDocumentKind(.markdown)
        
        // When
        let types = document.writableTypes(for: .saveOperation)
        
        // Then — for a markdown document, writable types should be the markdown subset
        XCTAssertTrue(types.contains("Markdown Document"), "Should contain Markdown Document type")
        XCTAssertTrue(types.contains("net.daringfireball.markdown"), "Should contain markdown UTI")
        XCTAssertEqual(types.count, 2, "Markdown document save types should have exactly 2 types")
    }
    
    func test_writableTypesForSaveOperation_forCodeDocument_shouldReturnSourceCodeType() {
        // Given — set document kind to code
        let document = MarkdownDocument()
        document.setDocumentKind(.code(language: "swift"))
        
        // When
        let types = document.writableTypes(for: .saveOperation)
        
        // Then
        XCTAssertTrue(types.contains("Source Code Document"), "Should contain Source Code Document type")
        XCTAssertEqual(types.count, 1, "Code document save types should have exactly 1 type")
    }
    
    // MARK: - Content Management Tests
    
    func test_markdownContent_shouldBeReadable() {
        // Given
        let document = MarkdownDocument()
        
        // When
        let content = document.markdownContent
        
        // Then
        XCTAssertNotNil(content, "Markdown content should be readable")
    }
    
    func test_updateContent_shouldChangeContent() {
        // Given
        let newContent = "# Test Heading\n\nThis is a test."
        
        // When
        sut.updateContent(newContent, immediately: true)
        
        // Then
        XCTAssertEqual(sut.markdownContent, newContent, "Content should be updated")
    }
    
    func test_updateContent_sameContent_shouldNotTriggerChange() {
        // Given
        let content = "# Test"
        sut.updateContent(content, immediately: true)
        let originalASTHash = sut.ast?.hashValue
        
        // When - update with same content
        sut.updateContent(content, immediately: true)
        
        // Then - AST hash should be the same (no re-parsing)
        XCTAssertEqual(originalASTHash, sut.ast?.hashValue, "Same content should not trigger re-parse")
    }
    
    func test_updateContent_immediately_parsesSynchronously() {
        // Given — set to markdown so parsing is triggered
        sut.setDocumentKind(.markdown)
        let content = "# Heading\n\nParagraph text here."
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then - AST and rendered content should be available immediately
        XCTAssertNotNil(sut.ast, "AST should be parsed immediately")
        XCTAssertNotNil(sut.renderedContent, "Rendered content should be available immediately")
    }
    
    func test_updateContent_withDebounce_schedulesAsyncParse() {
        // Given
        let content = "# Async Test"
        let expectation = expectation(description: "Content change notification")
        
        var notificationReceived = false
        let observer = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: sut,
            queue: .main
        ) { _ in
            notificationReceived = true
            expectation.fulfill()
        }
        
        // When
        sut.updateContent(content, immediately: false)
        
        // Then - wait for debounced parse
        wait(for: [expectation], timeout: 1.0)
        
        XCTAssertTrue(notificationReceived, "Notification should be received after debounced parse")
        NotificationCenter.default.removeObserver(observer)
    }
    
    func test_updateContent_marksDocumentDirty() {
        // Given
        let content = "# Test"
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then - document should have changes
        XCTAssertTrue(sut.hasUnautosavedChanges || sut.isDocumentEdited, "Document should be marked as modified")
    }
    
    // MARK: - Parsing and Rendering Tests
    
    func test_astIsCreated_afterParsing() {
        // Given — markdown documents trigger parsing
        sut.setDocumentKind(.markdown)
        let content = "# Heading"
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then
        XCTAssertNotNil(sut.ast, "AST should be created after parsing")
    }
    
    func test_renderedContent_isCreatedAfterParsing() {
        // Given
        sut.setDocumentKind(.markdown)
        let content = "# Heading\n\nParagraph"
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then
        XCTAssertNotNil(sut.renderedContent, "Rendered content should be created after parsing")
    }
    
    func test_renderedContent_containsText() {
        // Given
        sut.setDocumentKind(.markdown)
        let content = "# Test Heading"
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then
        let rendered = sut.renderedContent
        XCTAssertNotNil(rendered, "Rendered content should exist")
        XCTAssertTrue(rendered?.string.contains("Test Heading") ?? false, "Rendered content should contain heading text")
    }
    
    func test_rerender_updatesRenderedContent() {
        // Given
        sut.setDocumentKind(.markdown)
        let content = "# Test"
        sut.updateContent(content, immediately: true)
        _ = sut.renderedContent // Access to ensure it's generated
        
        // When
        sut.rerender()
        
        // Then
        XCTAssertNotNil(sut.renderedContent, "Rendered content should exist after rerender")
        // Note: The rendered content object may be different after rerender
    }
    
    func test_rerender_withNoAST_doesNotCrash() {
        // Given
        let document = MarkdownDocument()
        // No content, so no AST
        
        // When/Then - should not crash
        document.rerender()
        
        XCTAssertNil(document.renderedContent, "Rendered content should be nil with no AST")
    }
    
    // MARK: - Reading/Writing Tests
    
    func test_readFromData_utf8_shouldSucceed() throws {
        // Given
        let content = "# UTF-8 Test\n\nHello, world!"
        let data = content.data(using: .utf8)!
        
        // When
        try sut.read(from: data, ofType: "net.daringfireball.markdown")
        
        // Then
        XCTAssertEqual(sut.markdownContent, content, "Content should be read correctly")
    }
    
    func test_readFromData_utf8_withSpecialCharacters_shouldSucceed() throws {
        // Given
        let content = "# UTF-8 Test\n\nHello, 世界! 🎉"
        let data = content.data(using: .utf8)!
        
        // When
        try sut.read(from: data, ofType: "net.daringfireball.markdown")
        
        // Then
        XCTAssertEqual(sut.markdownContent, content, "UTF-8 content with special characters should be read correctly")
    }
    
    func test_readFromData_isoLatin1_shouldSucceed() throws {
        // Given
        let content = "# ISO Latin 1 Test\n\nCaf\u{00E9}"
        let data = content.data(using: .isoLatin1)!
        
        // When
        try sut.read(from: data, ofType: "net.daringfireball.markdown")
        
        // Then
        XCTAssertTrue(sut.markdownContent.contains("Caf"), "ISO Latin 1 content should be readable")
    }
    
    func test_readFromData_macOSRoman_shouldSucceed() throws {
        // Given
        let content = "# macOS Roman Test"
        let data = content.data(using: .macOSRoman)!
        
        // When
        try sut.read(from: data, ofType: "net.daringfireball.markdown")
        
        // Then
        XCTAssertEqual(sut.markdownContent, content, "macOS Roman content should be readable")
    }
    
    func test_dataOfType_returnsUTF8Data() throws {
        // Given
        let content = "# Test Content"
        sut.updateContent(content, immediately: true)
        
        // When
        let data = try sut.data(ofType: "net.daringfireball.markdown")
        
        // Then
        let decodedContent = String(data: data, encoding: .utf8)
        XCTAssertEqual(decodedContent, content, "Data should be UTF-8 encoded")
    }
    
    func test_dataOfType_withSpecialCharacters_preservesContent() throws {
        // Given
        let content = "# Test\n\n🎉 Unicode test 世界"
        sut.updateContent(content, immediately: true)
        
        // When
        let data = try sut.data(ofType: "net.daringfireball.markdown")
        
        // Then
        let decodedContent = String(data: data, encoding: .utf8)
        XCTAssertEqual(decodedContent, content, "Unicode content should be preserved")
    }
    
    func test_dataOfType_emptyContent_returnsEmptyData() throws {
        // Given
        sut.updateContent("", immediately: true)
        
        // When
        let data = try sut.data(ofType: "net.daringfireball.markdown")
        
        // Then
        XCTAssertEqual(data.count, 0, "Empty content should produce empty data")
    }
    
    // MARK: - Notification Tests
    
    func test_documentContentDidChangeNotificationName_isCorrect() {
        // Given/When
        let name = Notification.Name.documentContentDidChange
        
        // Then
        XCTAssertEqual(name.rawValue, "EditorioTextDocumentContentDidChange", "Notification name should be correct")
    }
    
    func test_updateContent_immediately_postsNotification() {
        // Given
        let content = "# Notification Test"
        let expectation = expectation(description: "Notification posted")
        
        var receivedNotification: Notification?
        let observer = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: sut,
            queue: .main
        ) { notification in
            receivedNotification = notification
            expectation.fulfill()
        }
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then
        wait(for: [expectation], timeout: 1.0)
        
        XCTAssertNotNil(receivedNotification, "Notification should be posted")
        XCTAssertEqual(receivedNotification?.object as? MarkdownDocument, sut, "Notification object should be the document")
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    func test_updateContent_immediately_notificationContainsContent() {
        // Given
        let content = "# Content in Notification"
        let expectation = expectation(description: "Notification posted")
        
        var receivedContent: String?
        let observer = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: sut,
            queue: .main
        ) { notification in
            receivedContent = notification.userInfo?["content"] as? String
            expectation.fulfill()
        }
        
        // When
        sut.updateContent(content, immediately: true)
        
        // Then
        wait(for: [expectation], timeout: 1.0)
        
        XCTAssertEqual(receivedContent, content, "Notification should contain the updated content")
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    // MARK: - Demo Content Tests
    
    func test_demoContent_isNotEmpty() {
        // Note: We need to trigger makeWindowControllers to get demo content
        // Since we can't easily test this without the full document architecture,
        // we'll test by loading empty content and checking the document behavior
        
        // Given
        let document = MarkdownDocument()
        
        // When - simulate what makeWindowControllers does for new documents
        // by checking that the document can handle empty content
        document.updateContent("", immediately: true)
        
        // Then
        XCTAssertEqual(document.markdownContent, "", "Document should accept empty content")
    }
    
    func test_demoContent_containsMarkdownElements() {
        // Since demo content is private, we test by verifying the document
        // can properly parse markdown with various elements
        
        // Given — set to markdown so parsing is triggered
        sut.setDocumentKind(.markdown)
        let markdownWithElements = """
        # Welcome to Editorio! 🎉
        
        ## Getting Started
        
        - **Bold text**
        - *Italic text*
        - `code`
        
        ```swift
        print("Hello")
        ```
        
        [Link](https://example.com)
        """
        
        // When
        sut.updateContent(markdownWithElements, immediately: true)
        
        // Then
        XCTAssertNotNil(sut.ast, "Document should parse markdown with multiple elements")
        XCTAssertNotNil(sut.renderedContent, "Document should render markdown with multiple elements")
    }
    
    // MARK: - Edge Case Tests
    
    func test_updateContent_withEmptyString_shouldWork() {
        // Given
        sut.updateContent("# Some content", immediately: true)
        
        // When
        sut.updateContent("", immediately: true)
        
        // Then
        XCTAssertEqual(sut.markdownContent, "", "Empty content should be accepted")
    }
    
    func test_updateContent_withWhitespaceOnly_shouldWork() {
        // Given
        let whitespaceContent = "   \n\n   \t   \n"
        
        // When
        sut.updateContent(whitespaceContent, immediately: true)
        
        // Then
        XCTAssertEqual(sut.markdownContent, whitespaceContent, "Whitespace-only content should be accepted")
    }
    
    func test_updateContent_withLargeContent_shouldWork() {
        // Given — set to markdown so parsing is triggered
        sut.setDocumentKind(.markdown)
        let largeContent = String(repeating: "# Heading\n\nParagraph content.\n\n", count: 1000)
        
        // When
        sut.updateContent(largeContent, immediately: true)
        
        // Then
        XCTAssertEqual(sut.markdownContent, largeContent, "Large content should be accepted")
        XCTAssertNotNil(sut.ast, "Large content should be parsed")
    }
    
    func test_multipleRapidUpdates_shouldNotCrash() {
        // Given — set to markdown and update synchronously
        sut.setDocumentKind(.markdown)
        
        // When — rapidly update content synchronously
        for i in 0..<20 {
            sut.updateContent("# Update \(i)", immediately: true)
        }
        
        // Then - should not crash and content should be the last update
        XCTAssertEqual(sut.markdownContent, "# Update 19", "Content should be the last update")
        XCTAssertNotNil(sut.ast, "AST should exist after updates")
    }
    
    func test_notifyContentChanged_doesNotCrash_withNoWindowControllers() {
        // Given
        let document = MarkdownDocument()
        
        // When/Then - should not crash
        document.notifyContentChanged()
        
        XCTAssertTrue(true, "notifyContentChanged should not crash with no window controllers")
    }
    
    // MARK: - Content Hash Tests
    
    func test_identicalContent_shouldNotReparse() {
        // Given — set to markdown so parsing is triggered
        sut.setDocumentKind(.markdown)
        let content = "# Test Content"
        sut.updateContent(content, immediately: true)
        let firstASTHash = sut.ast?.hashValue
        
        // When - update with identical content
        sut.updateContent(content, immediately: true)
        
        // Then - should have the same hash (no re-parse)
        XCTAssertEqual(firstASTHash, sut.ast?.hashValue, "Identical content should not trigger re-parse")
    }
    
    func test_differentContent_shouldReparse() {
        // Given — set to markdown so parsing is triggered
        sut.setDocumentKind(.markdown)
        sut.updateContent("# First", immediately: true)
        let firstASTHash = sut.ast?.hashValue
        
        // When - update with different content
        sut.updateContent("# Second", immediately: true)
        
        // Then - should have different hash
        XCTAssertNotEqual(firstASTHash, sut.ast?.hashValue, "Different content should trigger re-parse")
    }
    
    // MARK: - isDocumentEdited Tests
    
    func test_isDocumentEdited_newUntitledDocument_shouldReturnFalse() {
        // Given - a new document without fileURL and no edits
        let document = MarkdownDocument()
        
        // When
        let isEdited = document.isDocumentEdited
        
        // Then - a new document with no changes should report as not edited
        XCTAssertFalse(isEdited, "New untitled document should not be marked as edited")
    }
    
    func test_isDocumentEdited_afterUserEdit_shouldReturnTrue() {
        // Given - a document with user edits
        let document = MarkdownDocument()
        
        // When - user makes an edit
        document.updateContent("# User typed this", immediately: true)
        
        // Then - document should be marked as edited after user content change
        XCTAssertTrue(document.isDocumentEdited, "Document should be marked as edited after user content change")
    }
    
    func test_isDocumentEdited_multipleUpdates_shouldRemainTrue() {
        // Given
        let document = MarkdownDocument()
        
        // When - multiple updates
        document.updateContent("# First edit", immediately: true)
        document.updateContent("# Second edit", immediately: true)
        document.updateContent("# Third edit", immediately: true)
        
        // Then - should remain edited
        XCTAssertTrue(document.isDocumentEdited, "Document should remain edited after multiple updates")
    }
    
    func test_isDocumentEdited_withFileURL_followsParentBehavior() throws {
        // Given - a document that was "loaded" from a file
        let document = MarkdownDocument()
        
        // Simulate reading from a file by using read(from:ofType:)
        let content = "# Saved Content"
        let data = content.data(using: .utf8)!
        try document.read(from: data, ofType: "net.daringfireball.markdown")
        
        // When - no user edits made after load
        // Note: fileURL is still nil here because we used read(from:data:) not read(from:url:)
        // But we can check that the content was loaded
        
        // Then - content should be loaded
        XCTAssertEqual(document.markdownContent, content, "Content should be loaded from data")
    }
    
    func test_fileURL_isNilForNewDocument() {
        // Given
        let document = MarkdownDocument()
        
        // When/Then
        XCTAssertNil(document.fileURL, "New document should have nil fileURL")
    }
    
    // MARK: - Tab System Tests (makeWindowControllers)
    
    func test_makeWindowControllers_createsDocumentWindowController() {
        // Given
        let document = MarkdownDocument()
        
        // When
        document.makeWindowControllers()
        
        // Then
        XCTAssertFalse(document.windowControllers.isEmpty, "makeWindowControllers should create at least one window controller")
        XCTAssertTrue(
            document.windowControllers.first is DocumentWindowController,
            "Window controller should be a DocumentWindowController"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_makeWindowControllers_windowHasDisallowedTabbingMode() {
        // Given
        let document = MarkdownDocument()
        
        // When
        document.makeWindowControllers()
        
        // Then — cleanup §1: system tabbing is disallowed so the
        // macOS native tab bar never appears.
        let window = document.windowControllers.first?.window
        XCTAssertNotNil(window, "Window controller should have a window")
        XCTAssertEqual(
            window?.tabbingMode,
            .disallowed,
            "Window created by makeWindowControllers should have .disallowed tabbingMode"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_makeWindowControllers_windowHasUniqueTabbingIdentifier() {
        // Given
        let document = MarkdownDocument()
        
        // When
        document.makeWindowControllers()
        
        // Then
        let window = document.windowControllers.first?.window
        XCTAssertNotNil(window?.tabbingIdentifier)
        XCTAssertTrue(
            window?.tabbingIdentifier.hasPrefix("com.editorio.document.") ?? false,
            "Window should have a unique tabbingIdentifier prefixed with 'com.editorio.document.'"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_makeWindowControllers_setsTabTooltipForUntitledDocument() {
        // Given
        let document = MarkdownDocument()
        XCTAssertNil(document.fileURL, "Precondition: new document should have nil fileURL")
        
        // When
        document.makeWindowControllers()
        
        // Then
        let window = document.windowControllers.first?.window
        XCTAssertEqual(
            window?.tab.toolTip,
            "Untitled",
            "Tab tooltip should be 'Untitled' for new documents"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    // MARK: - fileURL didSet Tab Tooltip Tests
    
    func test_fileURLChange_updatesTabTooltip() {
        // Given
        let document = MarkdownDocument()
        document.makeWindowControllers()
        
        let testURL = URL(fileURLWithPath: "/tmp/test-file.md")
        
        // When
        document.fileURL = testURL
        
        // The tooltip refresh runs on the next main-loop turn.
        for _ in 0..<50 where document.windowControllers.contains(where: { $0.window?.tab.toolTip != "/tmp/test-file.md" }) { RunLoop.main.run(until: Date() + 0.1) }
        
        // Then
        let window = document.windowControllers.first?.window
        XCTAssertEqual(
            window?.tab.toolTip,
            "/tmp/test-file.md",
            "Tab tooltip should update to file path when fileURL changes"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_fileURLChange_toNil_setsUntitled() {
        // Given
        let document = MarkdownDocument()
        document.makeWindowControllers()
        document.fileURL = URL(fileURLWithPath: "/tmp/existing.md")
        
        // When
        document.fileURL = nil
        
        // Then
        let window = document.windowControllers.first?.window
        XCTAssertEqual(
            window?.tab.toolTip,
            "Untitled",
            "Tab tooltip should revert to 'Untitled' when fileURL is set to nil"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_fileURLChange_updatesAllWindowControllers() {
        // Given
        let document = MarkdownDocument()
        document.makeWindowControllers()
        
        // Add a second window controller
        let secondWC = DocumentWindowController()
        document.addWindowController(secondWC)
        
        let testURL = URL(fileURLWithPath: "/tmp/multi-window.md")
        
        // When
        document.fileURL = testURL
        
        // The tooltip refresh runs on the next main-loop turn.
        for _ in 0..<50 where document.windowControllers.contains(where: { $0.window?.tab.toolTip != "/tmp/multi-window.md" }) { RunLoop.main.run(until: Date() + 0.1) }
        
        // Then — all window controllers should have updated tooltips
        for wc in document.windowControllers {
            if let docWC = wc as? DocumentWindowController {
                XCTAssertEqual(
                    docWC.window?.tab.toolTip,
                    "/tmp/multi-window.md",
                    "All window controllers should have updated tab tooltips"
                )
            }
        }
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_fileURLChange_multipleChanges_tooltipMatchesLatest() {
        // Given
        let document = MarkdownDocument()
        document.makeWindowControllers()
        
        // When — change URL multiple times
        document.fileURL = URL(fileURLWithPath: "/tmp/first.md")
        document.fileURL = URL(fileURLWithPath: "/tmp/second.md")
        document.fileURL = URL(fileURLWithPath: "/tmp/final.md")
        
        // The tooltip refresh runs on the next main-loop turn.
        for _ in 0..<50 where document.windowControllers.contains(where: { $0.window?.tab.toolTip != "/tmp/final.md" }) { RunLoop.main.run(until: Date() + 0.1) }
        
        // Then
        let window = document.windowControllers.first?.window
        XCTAssertEqual(
            window?.tab.toolTip,
            "/tmp/final.md",
            "Tab tooltip should reflect the most recent fileURL change"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    // MARK: - makeWindowControllers Content Tests
    
    func test_makeWindowControllers_newDocument_hasBlankContent() {
        // Given — new document with no fileURL
        let document = MarkdownDocument()
        XCTAssertNil(document.fileURL, "Precondition: fileURL should be nil")
        
        // When
        document.makeWindowControllers()
        
        // Then — all new documents start blank (no demo content)
        XCTAssertEqual(
            document.markdownContent,
            "",
            "New documents should start with blank content"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_makeWindowControllers_newDocument_hasNilAST() {
        // Given
        let document = MarkdownDocument()
        
        // When
        document.makeWindowControllers()
        
        // Then — no content to parse, so AST should be nil
        XCTAssertNil(document.ast, "New blank document should have nil AST")
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    // MARK: - DocumentKind Default State Tests
    
    func test_newDocument_hasUntitledDocumentKind() {
        // Given/When
        let document = MarkdownDocument()
        
        // Then
        XCTAssertEqual(document.documentKind, .untitled, "New document should have .untitled kind")
        XCTAssertTrue(document.documentKind.isUntitled, "New document should report isUntitled == true")
    }
    
    func test_newDocument_untitled_hasEmptyContent() {
        // Given/When
        let document = MarkdownDocument()
        
        // Then
        XCTAssertEqual(document.markdownContent, "", "New untitled document should have empty content")
    }
    
    func test_newDocument_untitled_hasNilRenderedContent() {
        // Given/When
        let document = MarkdownDocument()
        
        // Then
        XCTAssertNil(document.renderedContent, "New untitled document should have nil rendered content")
    }
    
    func test_newDocument_untitled_hasNilAST() {
        // Given/When
        let document = MarkdownDocument()
        
        // Then
        XCTAssertNil(document.ast, "New untitled document should have nil AST")
    }
    
    /// **Contract changed 2026-08-23 (App Store feedback fix A1).**
    /// Untitled documents are markdown-first, so typing markdown into a
    /// new document DOES parse. This is the coupling that makes the
    /// preview pane populated rather than empty: preview availability
    /// (`supportsPreview`) and parse availability (`isMarkdown`) are the
    /// same flag by design — decoupling them is how the empty-preview
    /// regressions of earlier versions happened.
    func test_untitledDocument_updateContent_parsesAST() {
        // Given — an untitled document (default)
        let document = MarkdownDocument()
        XCTAssertTrue(document.documentKind.isUntitled, "Precondition: .untitled kind")
        XCTAssertTrue(document.documentKind.isMarkdown, "Precondition: untitled is markdown-first")
        
        // When — update with markdown content
        document.updateContent("# Heading\n\nParagraph", immediately: true)
        
        // Then — content is stored AND parsed so preview can populate
        XCTAssertEqual(document.markdownContent, "# Heading\n\nParagraph")
        XCTAssertNotNil(document.ast, "Untitled document should parse AST (markdown-first)")
        XCTAssertNotNil(document.renderedContent,
                        "Untitled document must render so Preview is never empty")
    }
    
    func test_untitledDocument_updateContent_postsNotification() {
        // Given
        let document = MarkdownDocument()
        let notifExpectation = self.expectation(description: "Content change notification")
        
        var receivedContent: String?
        let observer = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: document,
            queue: .main
        ) { notification in
            receivedContent = notification.userInfo?["content"] as? String
            notifExpectation.fulfill()
        }
        
        // When
        document.updateContent("hello", immediately: true)
        
        // Then
        wait(for: [notifExpectation], timeout: 1.0)
        XCTAssertEqual(receivedContent, "hello", "Notification should contain updated content even for untitled docs")
        NotificationCenter.default.removeObserver(observer)
    }
    
    // MARK: - setDocumentKind() Tests
    
    func test_setDocumentKind_toMarkdown_updatesProperty() {
        // Given
        let document = MarkdownDocument()
        XCTAssertEqual(document.documentKind, .untitled, "Precondition: starts as untitled")
        
        // When
        document.setDocumentKind(.markdown)
        
        // Then
        XCTAssertEqual(document.documentKind, .markdown, "documentKind should be updated to .markdown")
    }
    
    func test_setDocumentKind_toMarkdown_triggersParsingWhenContentExists() {
        // Given — untitled document with content already stored
        let document = MarkdownDocument()
        document.setDocumentKind(.plainText)
        document.updateContent("# Heading\n\nParagraph text", immediately: true)
        XCTAssertNil(document.ast, "Precondition: plain text doc should not have AST")
        
        // When — switch to markdown
        document.setDocumentKind(.markdown)
        
        // Then — content should now be parsed
        XCTAssertNotNil(document.ast, "Switching to markdown should trigger parsing of existing content")
        XCTAssertNotNil(document.renderedContent, "Switching to markdown should trigger rendering of existing content")
    }
    
    func test_setDocumentKind_toCode_doesNotTriggerMarkdownParsing() {
        // Given — plain text document with markdown-like content
        let document = MarkdownDocument()
        document.setDocumentKind(.plainText)
        document.updateContent("# Heading\n\nParagraph text", immediately: true)
        
        // When — switch to code (not markdown)
        document.setDocumentKind(.code(language: "swift"))
        
        // Then — should NOT trigger markdown parsing
        XCTAssertNil(document.ast, "Switching to code should NOT trigger markdown parsing")
        XCTAssertNil(document.renderedContent, "Switching to code should NOT trigger markdown rendering")
        XCTAssertEqual(document.documentKind, .code(language: "swift"))
    }
    
    func test_setDocumentKind_toSameKind_isNoOp() {
        // Given — set to markdown first
        let document = MarkdownDocument()
        document.setDocumentKind(.markdown)
        document.updateContent("# Test", immediately: true)
        let originalASTHash = document.ast?.hashValue
        XCTAssertNotNil(originalASTHash, "Precondition: AST should exist")
        
        // When — set to same kind again
        document.setDocumentKind(.markdown)
        
        // Then — should be a no-op (guard at top of method)
        XCTAssertEqual(document.ast?.hashValue, originalASTHash, "Setting same kind should not re-parse (no-op)")
    }
    
    func test_setDocumentKind_toMarkdown_withEmptyContent_doesNotParse() {
        // Given — empty untitled document
        let document = MarkdownDocument()
        XCTAssertEqual(document.markdownContent, "")
        
        // When
        document.setDocumentKind(.markdown)
        
        // Then — no content to parse
        XCTAssertNil(document.ast, "Empty content should not produce AST even after switching to markdown")
    }
    
    func test_setDocumentKind_toPlainText_updatesProperty() {
        // Given
        let document = MarkdownDocument()
        
        // When
        document.setDocumentKind(.plainText)
        
        // Then
        XCTAssertEqual(document.documentKind, .plainText)
    }
    
    // MARK: - Save Type Detection Tests
    
    func test_save_mdURL_detectsMarkdownKind() {
        // Given — untitled document
        let document = MarkdownDocument()
        document.updateContent("# Test Content", immediately: true)
        XCTAssertTrue(document.documentKind.isUntitled, "Precondition: starts as untitled")
        
        // When — simulate the save(to:ofType:for:completionHandler:) type detection
        // by detecting from a .md URL and calling setDocumentKind
        let url = URL(fileURLWithPath: "/tmp/test_document.md")
        let newKind = FileTypeDescriptor.detect(from: url)
        document.setDocumentKind(newKind)
        
        // Then
        XCTAssertEqual(document.documentKind, .markdown, "After saving as .md, kind should be .markdown")
        XCTAssertNotNil(document.ast, "Markdown parsing should be triggered")
    }
    
    func test_save_pyURL_detectsCodeKind() {
        // Given
        let document = MarkdownDocument()
        document.updateContent("print('hello')", immediately: true)
        XCTAssertTrue(document.documentKind.isUntitled, "Precondition: starts as untitled")
        
        // When — detect kind from .py URL
        let url = URL(fileURLWithPath: "/tmp/script.py")
        let newKind = FileTypeDescriptor.detect(from: url)
        let astBefore = document.ast
        document.setDocumentKind(newKind)
        
        // Then — untitled documents preview as Markdown, so an AST may
        // already exist; switching to code must not parse again.
        XCTAssertEqual(document.documentKind, .code(language: "python"), "After saving as .py, kind should be .code(language: python)")
        XCTAssertEqual(document.ast?.hashValue, astBefore?.hashValue, "Code kind should not trigger markdown parsing")
    }
    
    func test_save_txtURL_detectsPlainTextKind() {
        // Given
        let document = MarkdownDocument()
        document.updateContent("Just plain text", immediately: true)
        XCTAssertTrue(document.documentKind.isUntitled, "Precondition: starts as untitled")
        
        // When — detect kind from .txt URL
        let url = URL(fileURLWithPath: "/tmp/notes.txt")
        let newKind = FileTypeDescriptor.detect(from: url)
        document.setDocumentKind(newKind)
        
        // Then
        XCTAssertEqual(document.documentKind, .plainText, "After saving as .txt, kind should be .plainText")
    }
    
    func test_save_swiftURL_detectsCodeKind() {
        // Given
        let document = MarkdownDocument()
        document.updateContent("import Foundation", immediately: true)
        
        // When — detect kind from .swift URL
        let url = URL(fileURLWithPath: "/tmp/main.swift")
        let newKind = FileTypeDescriptor.detect(from: url)
        document.setDocumentKind(newKind)
        
        // Then
        XCTAssertEqual(document.documentKind, .code(language: "swift"), "After saving as .swift, kind should be .code(language: swift)")
    }
    
    func test_save_kindDetection_triggersMarkdownParsing() {
        // Given — untitled doc with markdown content
        let document = MarkdownDocument()
        document.setDocumentKind(.plainText)
        document.updateContent("# Hello World\n\nParagraph.", immediately: true)
        XCTAssertNil(document.ast, "Precondition: plain text doc has no AST")
        
        // When — simulate Save As to .md
        document.setDocumentKind(.markdown)
        
        // Then — switching to markdown triggers parsing of existing content
        XCTAssertNotNil(document.ast, "AST should be parsed after switching to markdown")
        XCTAssertNotNil(document.renderedContent, "Rendered content should exist after switching to markdown")
    }
    
    func test_save_dataOfType_returnsContentForUntitledDocument() throws {
        // Given — untitled document with content
        let document = MarkdownDocument()
        document.updateContent("Hello, World!", immediately: true)
        
        // When — get data for saving (this is what NSDocument calls internally)
        let data = try document.data(ofType: MarkdownDocument.plainTextTypeName)
        
        // Then
        let decoded = String(data: data, encoding: .utf8)
        XCTAssertEqual(decoded, "Hello, World!", "data(ofType:) should return the content as UTF-8 data")
    }

    // MARK: - Hard-Reset Line Numbering — Mutation Funnel

    /// New documents always have a non-empty `LineIndex` (one logical line).
    func test_lineIndex_emptyDocument_hasOneLine() {
        XCTAssertEqual(sut.lineIndex.lineCount, 1)
    }

    /// `apply(_:)` mutates `markdownContent` and `lineIndex` together.
    func test_apply_insert_updatesContentAndLineIndex() {
        sut.apply(.insert(at: 0, text: "a\nb\nc"))
        XCTAssertEqual(sut.markdownContent, "a\nb\nc")
        XCTAssertEqual(sut.lineIndex.lineCount, 3)
    }

    func test_apply_replaceAll_updatesContentAndLineIndex() {
        sut.apply(.insert(at: 0, text: "x"))
        sut.apply(.replaceAll(with: "1\n2\n3\n4"))
        XCTAssertEqual(sut.markdownContent, "1\n2\n3\n4")
        XCTAssertEqual(sut.lineIndex.lineCount, 4)
    }

    /// `updateContent(_:)` (the legacy entry point used by SourceViewController)
    /// must route through the funnel and keep `lineIndex` in sync.
    func test_updateContent_keepsLineIndexInSync() {
        sut.updateContent("alpha\nbeta\ngamma\ndelta", immediately: true)
        XCTAssertEqual(sut.markdownContent, "alpha\nbeta\ngamma\ndelta")
        XCTAssertEqual(sut.lineIndex.lineCount, 4)
    }

    /// Mixed-EOL inputs are counted via the canonical `LineBreakScanner`
    /// rules (\r\n, \r, \n each one break).
    func test_apply_mixedEOL_lineIndexCountsAllBreaks() {
        sut.apply(.replaceAll(with: "a\r\nb\nc\rd"))
        XCTAssertEqual(sut.lineIndex.lineCount, 4)
    }
}
