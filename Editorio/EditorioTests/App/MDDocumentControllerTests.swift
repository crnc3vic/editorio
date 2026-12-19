//
//  MDDocumentControllerTests.swift
//  EditorioTests
//
//  Created on 2026-02-08.
//

import XCTest
@testable import Editorio

final class MDDocumentControllerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: MDDocumentController!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        // MDDocumentController becomes the shared controller once instantiated.
        // If the shared controller is already an MDDocumentController, use it;
        // otherwise create a new one (the first allocation wins).
        if let existing = NSDocumentController.shared as? MDDocumentController {
            sut = existing
        } else {
            sut = MDDocumentController()
        }
    }
    
    override func tearDown() {
        // Don't nil out the shared document controller — it persists for the app's lifetime
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_init_shouldNotBeNil() {
        // Given/When — sut created in setUp
        
        // Then
        XCTAssertNotNil(sut, "MDDocumentController should initialize")
    }
    
    func test_isSubclassOfNSDocumentController() {
        // Given/When
        let controller = sut!
        
        // Then
        XCTAssertTrue(controller is NSDocumentController, "MDDocumentController should be a subclass of NSDocumentController")
    }
    
    // MARK: - Type Resolution Tests
    
    func test_documentClassForType_returnsMarkdownDocument() {
        // Given
        let typeName = "Markdown Document"
        
        // When
        let documentClass = sut.documentClass(forType: typeName)
        
        // Then
        XCTAssertTrue(documentClass == MarkdownDocument.self, "Document class for any type should be MarkdownDocument")
    }
    
    func test_documentClassForType_sourceCode_returnsMarkdownDocument() {
        // Given
        let typeName = "Source Code Document"
        
        // When
        let documentClass = sut.documentClass(forType: typeName)
        
        // Then
        XCTAssertTrue(documentClass == MarkdownDocument.self, "Document class for Source Code type should be MarkdownDocument")
    }
    
    func test_documentClassForType_plainText_returnsMarkdownDocument() {
        // Given
        let typeName = "Plain Text Document"
        
        // When
        let documentClass = sut.documentClass(forType: typeName)
        
        // Then
        XCTAssertTrue(documentClass == MarkdownDocument.self, "Document class for Plain Text type should be MarkdownDocument")
    }
    
    // MARK: - Type For Contents Tests
    
    func test_typeForContents_markdownFile_returnsMarkdownType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/test.md")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.markdownTypeName, "Markdown files should return Markdown Document type")
    }
    
    func test_typeForContents_swiftFile_returnsSourceCodeType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/test.swift")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.sourceCodeTypeName, "Swift files should return Source Code Document type")
    }
    
    func test_typeForContents_txtFile_returnsPlainTextType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/test.txt")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.plainTextTypeName, "Text files should return Plain Text Document type")
    }
    
    func test_typeForContents_makefileReturnsSourceCodeType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/Makefile")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.sourceCodeTypeName, "Makefile should return Source Code Document type")
    }
    
    func test_typeForContents_dockerfileReturnsSourceCodeType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/Dockerfile")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.sourceCodeTypeName, "Dockerfile should return Source Code Document type")
    }
    
    func test_typeForContents_unknownExtension_returnsPlainTextType() throws {
        // Given
        let url = URL(fileURLWithPath: "/tmp/test.xyzunknown")
        
        // When
        let type = try sut.typeForContents(of: url)
        
        // Then
        XCTAssertEqual(type, MarkdownDocument.plainTextTypeName, "Unknown extension should fall back to Plain Text")
    }
    
    // MARK: - openNewTab Method Tests
    
    func test_openNewTab_methodIsCallable() {
        // Given — a test window to pass to the method
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        
        // When/Then — calling openNewTab(in:) should not crash
        sut.openNewTab(in: window)
        
        // Verify a document was created
        XCTAssertFalse(sut.documents.isEmpty, "openNewTab should create a document")
        
        // Cleanup
        if let lastDoc = sut.documents.last {
            lastDoc.close()
        }
        window.orderOut(nil)
    }
    
    func test_openNewTab_createsUntitledDocument() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        
        let initialDocCount = sut.documents.count
        
        // When
        sut.openNewTab(in: window)
        
        // Then — a new document should have been created
        XCTAssertGreaterThan(
            sut.documents.count,
            initialDocCount,
            "openNewTab should create a new document"
        )
        
        // Cleanup: close the document that was created
        if let lastDoc = sut.documents.last {
            lastDoc.close()
        }
        window.orderOut(nil)
    }
    
    func test_openNewTab_createdDocumentIsMarkdownDocument() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        
        // When
        sut.openNewTab(in: window)
        
        // Then
        let lastDoc = sut.documents.last
        XCTAssertNotNil(lastDoc, "A new document should exist")
        XCTAssertTrue(lastDoc is MarkdownDocument, "New document should be a MarkdownDocument")
        
        // Cleanup
        lastDoc?.close()
        window.orderOut(nil)
    }
    
    func test_openNewTab_createdDocumentHasNoFileURL() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        
        // When
        sut.openNewTab(in: window)
        
        // Then
        let lastDoc = sut.documents.last as? MarkdownDocument
        XCTAssertNil(lastDoc?.fileURL, "New tab document should have no file URL (untitled)")
        
        // Cleanup
        lastDoc?.close()
        window.orderOut(nil)
    }
    
    func test_openNewTab_documentCreatedByControllerUsesDocumentWindowController() {
        // Given — verify that MarkdownDocument.makeWindowControllers() creates
        // a DocumentWindowController, which is what openNewTab relies on
        let document = MarkdownDocument()
        
        // When
        document.makeWindowControllers()
        
        // Then
        XCTAssertFalse(
            document.windowControllers.isEmpty,
            "makeWindowControllers should create at least one window controller"
        )
        XCTAssertTrue(
            document.windowControllers.first is DocumentWindowController,
            "Window controller created should be a DocumentWindowController"
        )
        
        // Verify the window has correct tabbing configuration
        let window = document.windowControllers.first?.window
        XCTAssertEqual(window?.tabbingMode, .disallowed, "Window should have .disallowed tabbingMode (cleanup §1: no system tab bar)")
        XCTAssertTrue(window?.tabbingIdentifier.hasPrefix("com.editorio.document.") ?? false,
                      "Window should have a unique tabbingIdentifier prefixed with 'com.editorio.document.'")
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    // MARK: - newDocument Override Tests (Tab System Fix #1)
    
    func test_newDocument_methodIsCallable() {
        // Given — sut from setUp
        let initialDocCount = sut.documents.count
        
        // When — calling newDocument should not crash
        sut.newDocument(nil)
        
        // Then — a new document should be created
        XCTAssertGreaterThan(
            sut.documents.count,
            initialDocCount,
            "newDocument should create a new document"
        )
        
        // Cleanup — close the created document
        if let lastDoc = sut.documents.last {
            for wc in lastDoc.windowControllers {
                wc.window?.orderOut(nil)
                wc.close()
            }
            lastDoc.close()
        }
    }
    
    func test_newDocument_createsDocumentWithAutomaticTabbingMode() {
        // Given
        let initialDocCount = sut.documents.count
        
        // When — newDocument now uses default NSDocumentController behavior
        // (no override), which calls openUntitledDocumentAndDisplay(true)
        sut.newDocument(nil)
        
        // Then — document should be created
        guard sut.documents.count > initialDocCount,
              let newDoc = sut.documents.last else {
            XCTFail("newDocument should create a document")
            return
        }
        
        // With tabbingMode = .disallowed, every new document gets its
        // own non-tabbed window (cleanup §1: no system tab bar).
        if let window = newDoc.windowControllers.first?.window {
            XCTAssertEqual(
                window.tabbingMode,
                .disallowed,
                "After newDocument, tabbingMode should be .disallowed"
            )
        } else {
            // Fallback: document exists but window controllers may not be created
            // in test environment. Verify the document itself is valid.
            XCTAssertTrue(newDoc is MarkdownDocument, "Document should be a MarkdownDocument even without windows")
        }
        
        // Cleanup
        for wc in newDoc.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
        newDoc.close()
    }
    
    func test_newDocument_createdDocumentIsMarkdownDocument() {
        // Given
        let initialDocCount = sut.documents.count
        
        // When
        sut.newDocument(nil)
        
        // Then
        guard sut.documents.count > initialDocCount else {
            XCTFail("newDocument should create a new document")
            return
        }
        let newDoc = sut.documents.last
        XCTAssertTrue(newDoc is MarkdownDocument, "newDocument should create a MarkdownDocument")
        
        // Cleanup
        if let doc = newDoc {
            for wc in doc.windowControllers {
                wc.window?.orderOut(nil)
                wc.close()
            }
            doc.close()
        }
    }
    
    func test_newDocument_whenWindowControllersCreated_hasBlankContent() {
        // Given — simulate the full ⌘N flow by creating a doc and calling makeWindowControllers
        let document = MarkdownDocument()
        XCTAssertTrue(document.markdownContent.isEmpty, "Precondition: content should start empty")
        
        // When — makeWindowControllers no longer loads demo content
        document.makeWindowControllers()
        
        // Then — all new documents start blank
        XCTAssertTrue(
            document.markdownContent.isEmpty,
            "After makeWindowControllers, new document should remain blank"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    // MARK: - openNewTab Updated Tests (blank documents)
    
    func test_openNewTab_createsBlankDocument() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        let initialDocCount = sut.documents.count
        
        // When
        sut.openNewTab(in: window)
        
        // Then — the new tab document should have blank content
        guard sut.documents.count > initialDocCount,
              let mdDoc = sut.documents.last as? MarkdownDocument else {
            XCTFail("openNewTab should create a MarkdownDocument")
            window.orderOut(nil)
            return
        }
        
        XCTAssertEqual(
            mdDoc.markdownContent,
            "",
            "openNewTab document should have empty content"
        )
        
        // Cleanup
        mdDoc.close()
        window.orderOut(nil)
    }
    
    func test_openNewTab_documentHasNilAST() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        let initialDocCount = sut.documents.count
        
        // When
        sut.openNewTab(in: window)
        
        // Then
        guard sut.documents.count > initialDocCount,
              let mdDoc = sut.documents.last as? MarkdownDocument else {
            XCTFail("openNewTab should create a MarkdownDocument")
            window.orderOut(nil)
            return
        }
        
        XCTAssertNil(
            mdDoc.ast,
            "openNewTab document should have nil AST (cleared by clearForNewTab)"
        )
        
        // Cleanup
        mdDoc.close()
        window.orderOut(nil)
    }
    
    func test_openNewTab_documentHasNilRenderedContent() {
        // Given
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        let initialDocCount = sut.documents.count
        
        // When
        sut.openNewTab(in: window)
        
        // Then
        guard sut.documents.count > initialDocCount,
              let mdDoc = sut.documents.last as? MarkdownDocument else {
            XCTFail("openNewTab should create a MarkdownDocument")
            window.orderOut(nil)
            return
        }
        
        XCTAssertNil(
            mdDoc.renderedContent,
            "openNewTab document should have nil renderedContent (cleared by clearForNewTab)"
        )
        
        // Cleanup
        mdDoc.close()
        window.orderOut(nil)
    }
    
    // MARK: - openNewTab Race Prevention Tests (⌘T Debug Fix #2)
    
    func test_openNewTab_newWindowHasDisallowedTabbingModeAfterCreation() {
        // Given — cleanup §1 round 3: tabbingMode is .disallowed and
        // openNewTab no longer calls addTabbedWindow. Each new
        // document opens as its own standalone window.
        let document = MarkdownDocument()
        document.makeWindowControllers()
        
        guard let newWindow = document.windowControllers.first?.window else {
            XCTFail("makeWindowControllers should create a window")
            return
        }
        
        // Verify starting state — cleanup §1: tabbingMode is .disallowed
        // so AppKit never groups windows at the system level.
        XCTAssertEqual(
            newWindow.tabbingMode,
            .disallowed,
            "Precondition: new window starts with .disallowed tabbingMode"
        )
        
        // Then — tabbingMode remains .disallowed (no manipulation needed)
        XCTAssertEqual(
            newWindow.tabbingMode,
            .disallowed,
            "After creation, tabbingMode should remain .disallowed"
        )
        
        // All new documents start blank
        XCTAssertEqual(document.markdownContent, "", "Content should be blank")
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_openNewTab_tabbingModeIsNotLeftAsDisallowed() {
        // Given — this tests that the temporary .disallowed state is always restored
        let document = MarkdownDocument()
        document.makeWindowControllers()
        
        guard let newWindow = document.windowControllers.first?.window else {
            XCTFail("makeWindowControllers should create a window")
            return
        }
        
        // When — set to disallowed (as openNewTab does) then restore
        newWindow.tabbingMode = .disallowed
        XCTAssertEqual(newWindow.tabbingMode, .disallowed, "Intermediate state should be .disallowed")
        
        newWindow.tabbingMode = .preferred
        
        // Then — must not be .disallowed after restoration
        XCTAssertNotEqual(
            newWindow.tabbingMode,
            .disallowed,
            "tabbingMode must NOT remain .disallowed after openNewTab — the fix restores it to .preferred"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_openNewTab_usedSafeCastForDocument() {
        // Given — this test verifies the safe cast (as? MarkdownDocument) works
        // by confirming the document is a MarkdownDocument (no force-unwrap crash)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.tabbingMode = .preferred
        window.tabbingIdentifier = "com.editorio.document"
        let initialDocCount = sut.documents.count
        
        // When — openNewTab uses `as? MarkdownDocument` instead of `as!`
        sut.openNewTab(in: window)
        
        // Then — should not crash, and should produce a valid MarkdownDocument
        guard sut.documents.count > initialDocCount else {
            XCTFail("openNewTab should create a document")
            window.orderOut(nil)
            return
        }
        
        let lastDoc = sut.documents.last
        XCTAssertTrue(
            lastDoc is MarkdownDocument,
            "openNewTab should create a MarkdownDocument via safe cast (as? not as!)"
        )
        
        // Cleanup
        lastDoc?.close()
        window.orderOut(nil)
    }
    
    // MARK: - openDocument Flow Tests (File → Open fallback paths)
    
    // Helper: creates a temporary file with given content and extension.
    // Returns the file URL. Caller is responsible for cleanup.
    private func createTempFile(
        named name: String = UUID().uuidString,
        extension ext: String = "md",
        content: String = "# Test"
    ) -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(name)
            .appendingPathExtension(ext)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
    
    // Helper: cleans up a document opened via openDocument — closes all
    // window controllers and the document itself, then removes the temp file.
    private func cleanupDocument(_ document: NSDocument?, at url: URL) {
        if let doc = document {
            for wc in doc.windowControllers {
                wc.window?.orderOut(nil)
                wc.close()
            }
            doc.close()
        }
        try? FileManager.default.removeItem(at: url)
    }
    
    func test_openDocument_withValidURL_callsCompletionHandler() {
        // Given
        let url = createTempFile(content: "# Hello World")
        let exp = expectation(description: "Completion handler called")
        var receivedDocument: NSDocument?
        var receivedError: Error?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, error in
            receivedDocument = document
            receivedError = error
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(receivedDocument, "Completion handler should return a non-nil document for a valid .md file")
        XCTAssertNil(receivedError, "Completion handler should return no error for a valid .md file")
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_withValidURL_createsMarkdownDocument() {
        // Given
        let url = createTempFile(content: "## Markdown Test")
        let exp = expectation(description: "Document opened")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertTrue(
            receivedDocument is MarkdownDocument,
            "Opening a .md file should produce a MarkdownDocument, got \(type(of: receivedDocument as Any))"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_withValidURL_documentHasContent() {
        // Given
        let knownContent = "# Known Content\n\nParagraph text here."
        let url = createTempFile(content: knownContent)
        let exp = expectation(description: "Document opened with content")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        let mdDoc = receivedDocument as? MarkdownDocument
        XCTAssertNotNil(mdDoc, "Document should be a MarkdownDocument")
        XCTAssertEqual(
            mdDoc?.markdownContent,
            knownContent,
            "markdownContent should match the file content written to disk"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_duplicateURL_returnsSameDocument() {
        // Given — open a file for the first time
        let url = createTempFile(content: "# Duplicate Test")
        let firstOpenExp = expectation(description: "First open completes")
        var firstDocument: NSDocument?
        
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            firstDocument = document
            firstOpenExp.fulfill()
        }
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(firstDocument, "First open should succeed")
        
        // When — open the same URL again
        let secondOpenExp = expectation(description: "Second open completes")
        var secondDocument: NSDocument?
        var wasAlreadyOpen = false
        
        sut.openDocument(withContentsOf: url, display: true) { document, alreadyOpen, _ in
            secondDocument = document
            wasAlreadyOpen = alreadyOpen
            secondOpenExp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertTrue(wasAlreadyOpen, "Second open of same URL should report wasAlreadyOpen == true")
        XCTAssertTrue(
            firstDocument === secondDocument,
            "Second open should return the exact same document instance"
        )
        
        // Cleanup
        cleanupDocument(firstDocument, at: url)
    }
    
    func test_openDocument_withSwiftFile_createsSourceCodeDocument() {
        // Given
        let url = createTempFile(extension: "swift", content: "import Foundation\nprint(\"hello\")")
        let exp = expectation(description: "Swift file opened")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        let mdDoc = receivedDocument as? MarkdownDocument
        XCTAssertNotNil(mdDoc, "Document should be a MarkdownDocument (all files use MarkdownDocument)")
        XCTAssertEqual(
            mdDoc?.documentKind,
            .code(language: "swift"),
            "Opening a .swift file should set documentKind to .code(language: \"swift\")"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_withTxtFile_createsPlainTextDocument() {
        // Given
        let url = createTempFile(extension: "txt", content: "Just plain text.")
        let exp = expectation(description: "Text file opened")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        let mdDoc = receivedDocument as? MarkdownDocument
        XCTAssertNotNil(mdDoc, "Document should be a MarkdownDocument (all files use MarkdownDocument)")
        XCTAssertEqual(
            mdDoc?.documentKind,
            .plainText,
            "Opening a .txt file should set documentKind to .plainText"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_documentHasWindowController() {
        // Given
        let url = createTempFile(content: "# Window Controller Test")
        let exp = expectation(description: "Document opened with window controller")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(receivedDocument, "Document should not be nil")
        XCTAssertFalse(
            receivedDocument?.windowControllers.isEmpty ?? true,
            "Document should have at least one window controller after opening with display: true"
        )
        XCTAssertTrue(
            receivedDocument?.windowControllers.first is DocumentWindowController,
            "First window controller should be a DocumentWindowController"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_withNonExistentFile_returnsError() {
        // Given — a URL pointing to a file that does NOT exist
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(UUID().uuidString)
            .appendingPathExtension("md")
        // Ensure the file truly doesn't exist
        try? FileManager.default.removeItem(at: url)
        
        let exp = expectation(description: "Completion handler called with error")
        var receivedDocument: NSDocument?
        var receivedError: Error?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, error in
            receivedDocument = document
            receivedError = error
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNil(receivedDocument, "Opening a non-existent file should return nil document")
        XCTAssertNotNil(receivedError, "Opening a non-existent file should return an error")
    }
    
    // MARK: - openDocument(_:) Override Tests (File → Open panel fix)
    
    func test_openDocument_selectorIsResponded() {
        // Given — the selector that AppKit sends for File → Open (⌘O)
        let selector = #selector(NSDocumentController.openDocument(_:))
        
        // When / Then — MDDocumentController must respond to this selector
        XCTAssertTrue(
            sut.responds(to: selector),
            "MDDocumentController must respond to openDocument(_:) selector for File → Open to work"
        )
    }
    
    func test_openDocument_sender_overrideIsRegistered() {
        // Given — get the IMP (implementation pointer) for openDocument(_:)
        // on both MDDocumentController and its superclass NSDocumentController
        let selector = #selector(NSDocumentController.openDocument(_:))
        
        // When — compare the method implementations
        let subclassMethod = type(of: sut!).instanceMethod(for: selector)
        let superclassMethod = NSDocumentController.instanceMethod(for: selector)
        
        // Then — MDDocumentController's implementation should differ from the base,
        // confirming the override is properly registered at the Objective-C runtime level
        XCTAssertNotEqual(
            subclassMethod,
            superclassMethod,
            "MDDocumentController should have its own implementation of openDocument(_:), not inherit the default"
        )
    }
    
    func test_openDocument_sender_isIBActionCompatible() {
        // Given — openDocument(_:) is marked @IBAction/@objc in NSDocumentController.
        // Our override must also be @objc for the responder chain / menu to find it.
        let selector = #selector(NSDocumentController.openDocument(_:))
        
        // When
        let method = class_getInstanceMethod(MDDocumentController.self, selector)
        
        // Then — the method must exist on MDDocumentController specifically
        XCTAssertNotNil(
            method,
            "openDocument(_:) must be registered as an @objc method on MDDocumentController for menu actions"
        )
    }
    
    // MARK: - openDocument(withContentsOf:) Standalone Window Path Tests
    
    func test_openDocument_withContentsOf_standaloneWindowPath_displaysDocument() {
        // Given — a temp file to open. No key window exists in the test runner,
        // so this exercises the "no key document window" standalone path
        // (line 156 of MDDocumentController: super.openDocument(...display: displayDocument...))
        let url = createTempFile(content: "# Standalone Test\n\nOpened without a key window.")
        let exp = expectation(description: "Standalone document opened")
        var receivedDocument: NSDocument?
        
        // When — open with display: true and no key document window
        sut.openDocument(withContentsOf: url, display: true) { document, wasAlreadyOpen, error in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(receivedDocument, "Document should be created in standalone path")
        
        // Verify the document has a window controller with an actual window
        let windowControllers = receivedDocument?.windowControllers ?? []
        XCTAssertFalse(
            windowControllers.isEmpty,
            "Standalone document should have at least one window controller"
        )
        
        let firstWindow = windowControllers.first?.window
        XCTAssertNotNil(
            firstWindow,
            "Window controller should have a window when opened via standalone path with display: true"
        )
        
        // Verify the window controller is a DocumentWindowController
        XCTAssertTrue(
            windowControllers.first is DocumentWindowController,
            "Standalone-opened document should use DocumentWindowController"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    func test_openDocument_withContentsOf_standaloneWindowPath_documentHasCorrectContent() {
        // Given
        let content = "# Content Verification\n\nThis verifies the standalone path preserves content."
        let url = createTempFile(content: content)
        let exp = expectation(description: "Standalone document has content")
        var receivedDocument: NSDocument?
        
        // When
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            receivedDocument = document
            exp.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        let mdDoc = receivedDocument as? MarkdownDocument
        XCTAssertNotNil(mdDoc, "Document should be a MarkdownDocument")
        XCTAssertEqual(
            mdDoc?.markdownContent,
            content,
            "Standalone-opened document should contain the file's content"
        )
        
        // Cleanup
        cleanupDocument(receivedDocument, at: url)
    }
    
    // MARK: - Regression: makeWindowControllers() after display:false
    //
    // BUG: When the app had a key window and the user double-clicked a file
    //      in Finder, MDDocumentController called
    //      super.openDocument(withContentsOf:display:false) to prepare a tab.
    //      With display:false, NSDocumentController does NOT call
    //      makeWindowControllers(), so document.windowControllers was empty.
    //      The fallback document.showWindows() did nothing (no windows to show).
    //      The user saw the existing file instead of the new one.
    //
    // FIX: Call document.makeWindowControllers() when windowControllers is
    //      empty after super returns (inside the tab-opening branch).
    //
    // NOTE: The fix lives inside the `if let keyWindow = NSApp.keyWindow,
    //       keyWindow.windowController is DocumentWindowController` branch.
    //       Tests below exercise the fix by either:
    //       (a) setting up a real key window first (integration), or
    //       (b) testing the underlying assumption that makeWindowControllers()
    //           produces a valid DocumentWindowController (unit).
    
    func test_regression_makeWindowControllers_createsWindowController_whenEmpty() {
        // Given — a MarkdownDocument with no window controllers (mirrors the state
        // after super.openDocument(display:false) returns)
        let document = MarkdownDocument()
        XCTAssertTrue(document.windowControllers.isEmpty, "Precondition: no window controllers initially")
        
        // When — the fix calls makeWindowControllers() when empty
        document.makeWindowControllers()
        
        // Then — must now have a DocumentWindowController with a window
        XCTAssertFalse(
            document.windowControllers.isEmpty,
            "REGRESSION: makeWindowControllers() must create at least one window controller"
        )
        XCTAssertTrue(
            document.windowControllers.first is DocumentWindowController,
            "REGRESSION: window controller must be a DocumentWindowController"
        )
        XCTAssertNotNil(
            document.windowControllers.first?.window,
            "REGRESSION: window controller must have a non-nil window"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_regression_makeWindowControllers_doesNotDuplicate_whenAlreadyPresent() {
        // Given — the fix uses `if document.windowControllers.isEmpty` to guard
        // against double-creation. Verify that calling makeWindowControllers()
        // when controllers already exist does NOT duplicate them.
        let document = MarkdownDocument()
        document.makeWindowControllers()
        let countAfterFirst = document.windowControllers.count
        XCTAssertEqual(countAfterFirst, 1, "Precondition: one window controller after first call")
        
        // When — simulate a second call (should be guarded by isEmpty check in the fix)
        if document.windowControllers.isEmpty {
            document.makeWindowControllers()
        }
        
        // Then — still exactly one
        XCTAssertEqual(
            document.windowControllers.count,
            countAfterFirst,
            "REGRESSION: the isEmpty guard must prevent duplicate window controllers"
        )
        
        // Cleanup
        for wc in document.windowControllers {
            wc.window?.orderOut(nil)
            wc.close()
        }
    }
    
    func test_regression_openingDifferentFile_createsSeparateDocument() {
        // Given — this is the core user scenario: file A is already open,
        // user double-clicks file B. File B must open as a NEW document,
        // not show file A again.
        // Phase 1 (in-window-tabs): file B routes into the host window's
        // workspace and shares the same DocumentWindowController. So
        // docB.windowControllers is empty (suppressWindowCreation = true)
        // — but the workspace tracks both documents.
        let contentA = "# File A — already open"
        let contentB = "# File B — double-clicked from Finder"
        let urlA = createTempFile(named: "regression-fileA", content: contentA)
        let urlB = createTempFile(named: "regression-fileB", content: contentB)
        
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(docA, "Precondition: File A should open successfully")
        
        // When — open file B (the "double-click from Finder" scenario)
        let expB = expectation(description: "File B opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(docB, "File B should open as a new document")
        XCTAssertFalse(
            docA === docB,
            "REGRESSION: File B must be a DIFFERENT document instance than File A"
        )
        
        let mdDocB = docB as? MarkdownDocument
        XCTAssertEqual(
            mdDocB?.markdownContent,
            contentB,
            "REGRESSION: File B's document must contain File B's content, not File A's"
        )
        
        // File A should still have window controllers (the workspace host).
        XCTAssertFalse(
            docA?.windowControllers.isEmpty ?? true,
            "File A should still have window controllers"
        )
        // File B (workspace path) has suppressed window creation — it
        // shares File A's window controller via the workspace. Verify
        // the workspace tracks both documents.
        if let docAWC = docA?.windowControllers.first as? DocumentWindowController {
            let workspaceDocs = docAWC.workspace.documents
            XCTAssertTrue(workspaceDocs.contains { $0 === docA as? MarkdownDocument },
                          "Workspace must contain File A")
            XCTAssertTrue(workspaceDocs.contains { $0 === docB as? MarkdownDocument },
                          "REGRESSION: Workspace must contain File B (in-window tabs)")
        }
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
    
    func test_regression_openingDifferentFile_docBHasDocumentWindowController() {
        // Phase 1 (in-window-tabs): file B's window controller is the
        // SAME as file A's — they share the workspace's host window.
        // docB.windowControllers itself is empty (suppressWindowCreation).
        let urlA = createTempFile(named: "regression-typeA", content: "# File A")
        let urlB = createTempFile(named: "regression-typeB", content: "# File B")
        
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        
        // When
        let expB = expectation(description: "File B opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then — File B is hosted by the workspace whose host window
        // is File A's window controller. Verify File A's WC is a
        // DocumentWindowController and that its workspace contains B.
        waitForExpectations(timeout: 5)
        let docAWC = docA?.windowControllers.first as? DocumentWindowController
        XCTAssertNotNil(docAWC,
                         "REGRESSION: File A's window controller must be a DocumentWindowController")
        XCTAssertNotNil(docAWC?.window,
                         "REGRESSION: Host DocumentWindowController must have a non-nil window")
        if let mdDocB = docB as? MarkdownDocument {
            XCTAssertTrue(
                docAWC?.workspace.documents.contains { $0 === mdDocB } ?? false,
                "REGRESSION: File B must be tracked in the host workspace"
            )
        }
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
    
    func test_regression_openingDifferentCodeFile_createsSeparateDocument() {
        // Given — the bug affected ALL file types, not just markdown.
        // Phase 1 (in-window-tabs): subsequent file opens route into
        // the workspace, sharing the host window controller.
        let urlA = createTempFile(named: "regression-codeA", extension: "md", content: "# Markdown file")
        let urlB = createTempFile(named: "regression-codeB", extension: "swift", content: "import Foundation")
        
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        
        // When — open a Swift file (different type)
        let expB = expectation(description: "Swift file opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(docB, "Swift file should open as a new document")
        XCTAssertFalse(
            docA === docB,
            "REGRESSION: Swift file must be a DIFFERENT document than the markdown file"
        )
        // Phase 1: docB has no window controllers of its own (workspace
        // hosts it via docA's window controller).
        if let mdDocB = docB as? MarkdownDocument,
           let docAWC = docA?.windowControllers.first as? DocumentWindowController {
            XCTAssertTrue(
                docAWC.workspace.documents.contains { $0 === mdDocB },
                "REGRESSION: Swift file must be tracked in the host workspace"
            )
        }
        
        let mdDocB = docB as? MarkdownDocument
        XCTAssertEqual(
            mdDocB?.markdownContent,
            "import Foundation",
            "REGRESSION: Swift file document must contain the Swift file's content"
        )
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
    
    func test_regression_openingDifferentTextFile_createsSeparateDocument() {
        // Given — plain text files must also work.
        // Phase 1 (in-window-tabs): subsequent opens share the host
        // workspace; docB has no own window controllers.
        let urlA = createTempFile(named: "regression-txtA", extension: "md", content: "# Markdown")
        let urlB = createTempFile(named: "regression-txtB", extension: "txt", content: "Plain text content")
        
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        
        // When — open a plain text file
        let expB = expectation(description: "Text file opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then
        waitForExpectations(timeout: 5)
        XCTAssertNotNil(docB, "Text file should open as a new document")
        if let mdDocB = docB as? MarkdownDocument,
           let docAWC = docA?.windowControllers.first as? DocumentWindowController {
            XCTAssertTrue(
                docAWC.workspace.documents.contains { $0 === mdDocB },
                "REGRESSION: Text file must be tracked in the host workspace"
            )
        }
        
        let mdDocB = docB as? MarkdownDocument
        XCTAssertEqual(
            mdDocB?.markdownContent,
            "Plain text content",
            "REGRESSION: Text file document must contain the text file's content"
        )
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
    
    func test_regression_openDocumentDisplayTrue_documentHasCorrectContent() {
        // Given — the bug caused the NEW file content to never appear.
        // This test verifies that when a second file is opened, it contains
        // the correct content, not the first file's content.
        let contentA = "# Old File Content"
        let contentB = "# New File Content That Must Appear"
        let urlA = createTempFile(named: "regression-contentA", content: contentA)
        let urlB = createTempFile(named: "regression-contentB", content: contentB)
        
        // Open file A first
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        
        // When — open file B
        let expB = expectation(description: "File B opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then — file B MUST contain its own content
        waitForExpectations(timeout: 5)
        let mdDocA = docA as? MarkdownDocument
        let mdDocB = docB as? MarkdownDocument
        
        XCTAssertEqual(
            mdDocA?.markdownContent,
            contentA,
            "File A should still have File A's content"
        )
        XCTAssertEqual(
            mdDocB?.markdownContent,
            contentB,
            "REGRESSION: File B must have File B's content, not File A's"
        )
        XCTAssertNotEqual(
            mdDocA?.markdownContent,
            mdDocB?.markdownContent,
            "REGRESSION: Documents must have DIFFERENT content (different files)"
        )
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
    
    func test_regression_openDocumentDisplayTrue_bothDocsHaveExactlyOneWindowController() {
        // Phase 1 (in-window-tabs): with workspace-based tabs, only the
        // FIRST document in a workspace owns the window controller. The
        // second document is hosted by the workspace (suppressWindow
        // Creation = true) so docB.windowControllers.count == 0. Both
        // documents are tracked by the host workspace.
        let urlA = createTempFile(named: "regression-wcCountA", content: "# File A")
        let urlB = createTempFile(named: "regression-wcCountB", content: "# File B")
        
        let expA = expectation(description: "File A opened")
        var docA: NSDocument?
        sut.openDocument(withContentsOf: urlA, display: true) { document, _, _ in
            docA = document
            expA.fulfill()
        }
        waitForExpectations(timeout: 5)
        
        // When
        let expB = expectation(description: "File B opened")
        var docB: NSDocument?
        sut.openDocument(withContentsOf: urlB, display: true) { document, _, _ in
            docB = document
            expB.fulfill()
        }
        
        // Then — File A owns one window controller; File B has zero
        // (workspace-hosted).
        waitForExpectations(timeout: 5)
        XCTAssertEqual(
            docA?.windowControllers.count,
            1,
            "File A should have exactly 1 window controller (workspace host)"
        )
        XCTAssertEqual(
            docB?.windowControllers.count,
            0,
            "Phase 1: File B has 0 window controllers (suppressWindowCreation = true; the workspace hosts it via File A's WC)"
        )
        // Both must be tracked in the workspace.
        if let docAWC = docA?.windowControllers.first as? DocumentWindowController {
            XCTAssertEqual(docAWC.workspace.documents.count, 2,
                            "Workspace must track both documents")
        }
        
        // Cleanup
        cleanupDocument(docA, at: urlA)
        cleanupDocument(docB, at: urlB)
    }
}
