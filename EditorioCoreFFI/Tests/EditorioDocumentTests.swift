import XCTest
@testable import EditorioCoreFFI

final class EditorioDocumentTests: XCTestCase {
    
    // MARK: - Helpers
    
    private func createTempFile(content: String) -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent(UUID().uuidString + ".md")
        try! content.data(using: .utf8)!.write(to: url)
        return url
    }
    
    // MARK: - Open/Close
    
    func testOpenSmallFile() throws {
        let url = createTempFile(content: "# Hello\n\nWorld\n")
        let doc = try EditorioDocument(path: url.path)
        
        XCTAssertEqual(doc.byteLength, 15)
        XCTAssertEqual(doc.lineCount, 4)
        XCTAssertFalse(doc.isDirty)
        
        doc.close()
    }
    
    func testOpenNonexistentFile() {
        XCTAssertThrowsError(try EditorioDocument(path: "/nonexistent/file.md"))
    }
    
    // MARK: - Text Extraction
    
    func testTextInByteRange() throws {
        let url = createTempFile(content: "Hello, World!")
        let doc = try EditorioDocument(path: url.path)
        
        let text = doc.textInByteRange(0..<5)
        XCTAssertEqual(text, "Hello")
        
        let text2 = doc.textInByteRange(7..<12)
        XCTAssertEqual(text2, "World")
    }
    
    func testTextInLineRange() throws {
        let url = createTempFile(content: "Line 0\nLine 1\nLine 2\n")
        let doc = try EditorioDocument(path: url.path)
        
        let text = doc.textInLineRange(1..<2)
        XCTAssertEqual(text, "Line 1\n")
    }
    
    // MARK: - Editing
    
    func testEdit() throws {
        let url = createTempFile(content: "Hello World")
        let doc = try EditorioDocument(path: url.path)
        XCTAssertFalse(doc.isDirty)
        
        let success = doc.edit(byteRange: 6..<11, newText: "Rust")
        XCTAssertTrue(success)
        XCTAssertTrue(doc.isDirty)
        
        let text = doc.textInByteRange(0..<doc.byteLength)
        XCTAssertEqual(text, "Hello Rust")
    }
    
    func testInsert() throws {
        let url = createTempFile(content: "HelloWorld")
        let doc = try EditorioDocument(path: url.path)
        
        doc.insert(at: 5, text: " ")
        let text = doc.textInByteRange(0..<doc.byteLength)
        XCTAssertEqual(text, "Hello World")
    }
    
    func testDelete() throws {
        let url = createTempFile(content: "Hello World")
        let doc = try EditorioDocument(path: url.path)
        
        doc.delete(byteRange: 5..<11)
        let text = doc.textInByteRange(0..<doc.byteLength)
        XCTAssertEqual(text, "Hello")
    }
    
    // MARK: - Line/Byte Conversions
    
    func testLineToByte() throws {
        let url = createTempFile(content: "Line 0\nLine 1\nLine 2\n")
        let doc = try EditorioDocument(path: url.path)
        
        XCTAssertEqual(doc.lineToByte(0), 0)
        XCTAssertEqual(doc.lineToByte(1), 7)
        XCTAssertEqual(doc.lineToByte(2), 14)
    }
    
    func testByteToLine() throws {
        let url = createTempFile(content: "Line 0\nLine 1\nLine 2\n")
        let doc = try EditorioDocument(path: url.path)
        
        XCTAssertEqual(doc.byteToLine(0), 0)
        XCTAssertEqual(doc.byteToLine(7), 1)
        XCTAssertEqual(doc.byteToLine(14), 2)
    }
    
    // MARK: - Block Index
    
    func testBlockIndex() throws {
        let url = createTempFile(content: "# Title\n\nParagraph.\n\n## Sub\n")
        let doc = try EditorioDocument(path: url.path)
        
        XCTAssertEqual(doc.blockCount, 0)
        
        doc.buildBlockIndex()
        XCTAssertTrue(doc.blockCount > 0)
        
        let blocks = doc.blocksInRange(0..<doc.byteLength)
        XCTAssertFalse(blocks.isEmpty)
        XCTAssertEqual(blocks[0].kind, .heading1)
    }
    
    // MARK: - Highlighting
    
    func testHighlights() throws {
        let url = createTempFile(content: "# Title\n\nSome **bold** text.\n")
        let doc = try EditorioDocument(path: url.path)
        
        let highlights = doc.highlights(byteRange: 0..<doc.byteLength)
        XCTAssertFalse(highlights.isEmpty)
        
        // Should have at least a heading highlight
        let headingSpans = highlights.filter { $0.kind == .markdownHeading }
        XCTAssertFalse(headingSpans.isEmpty)
    }
    
    // MARK: - Scroll Sync
    
    func testScrollSync() throws {
        let url = createTempFile(content: "# A\n\nPara 1\n\n# B\n\nPara 2\n")
        let doc = try EditorioDocument(path: url.path)
        doc.buildBlockIndex()
        
        let blockIdx = doc.byteToBlockIndex(0)
        XCTAssertEqual(blockIdx, 0)
        
        let byteOffset = doc.blockIndexToByte(0)
        XCTAssertEqual(byteOffset, 0)
    }
    
    // MARK: - Unicode
    
    func testUnicode() throws {
        let content = "# 你好世界\n\nこんにちは 🌍\n"
        let url = createTempFile(content: content)
        let doc = try EditorioDocument(path: url.path)
        
        XCTAssertEqual(doc.byteLength, content.utf8.count)
        
        let text = doc.textInByteRange(0..<doc.byteLength)
        XCTAssertEqual(text, content)
    }
    
    // MARK: - Canonical Fixture
    
    func testCanonicalFixtureIfAvailable() throws {
        let path = ProcessInfo.processInfo.environment["EDITORIO_FIXTURE"] ?? ""
        guard !path.isEmpty, FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Canonical fixture not available")
        }
        
        let start = CFAbsoluteTimeGetCurrent()
        let doc = try EditorioDocument(path: path)
        let openTime = CFAbsoluteTimeGetCurrent() - start
        
        XCTAssertTrue(openTime < 2.0, "Open took \(openTime)s — should be under 2s")
        XCTAssertTrue(doc.byteLength > 10_000_000) // Should be ~15 MB
        
        // Build block index
        let indexStart = CFAbsoluteTimeGetCurrent()
        doc.buildBlockIndex()
        let indexTime = CFAbsoluteTimeGetCurrent() - indexStart
        
        XCTAssertTrue(indexTime < 3.0, "Index build took \(indexTime)s — should be under 3s")
        XCTAssertTrue(doc.blockCount > 1000)
        
        // Viewport query
        let vpStart = CFAbsoluteTimeGetCurrent()
        let text = doc.textInByteRange(0..<4096)
        let vpTime = CFAbsoluteTimeGetCurrent() - vpStart
        
        XCTAssertTrue(vpTime < 0.1, "Viewport query took \(vpTime)s")
        XCTAssertNotNil(text)
        XCTAssertFalse(text!.isEmpty)
        
        doc.close()
    }
}
