//
//  MemoryMappedTextFileTests.swift
//  EditorioTests
//
//  Regression tests for the memory-mapped text file system.
//  Verifies O(1) open, correct line scanning, and viewport-window extraction
//  for files of arbitrary size.
//

import XCTest
@testable import Editorio

final class MemoryMappedTextFileTests: XCTestCase {

    // MARK: - Helpers

    /// Creates a temporary file with the given content and returns its URL.
    private func createTempFile(content: String, extension ext: String = "md") -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent(UUID().uuidString + ".\(ext)")
        try! content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Creates a temporary file of the given size filled with line content.
    private func createLargeFile(sizeInMB: Int) -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent(UUID().uuidString + ".md")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try! FileHandle(forWritingTo: url)

        // Write lines of ~80 chars each until we reach target size.
        let line = String(repeating: "x", count: 79) + "\n"
        let lineData = line.data(using: .utf8)!
        let targetBytes = sizeInMB * 1024 * 1024
        var written = 0
        while written < targetBytes {
            handle.write(lineData)
            written += lineData.count
        }
        try! handle.close()
        return url
    }

    override func tearDown() {
        super.tearDown()
        // Temp files are cleaned up by the system.
    }

    // MARK: - Init Tests

    func test_initWithValidFile_succeeds() {
        let url = createTempFile(content: "Hello\nWorld\n")
        let mmapFile = MemoryMappedTextFile(url: url)
        XCTAssertNotNil(mmapFile)
        XCTAssertEqual(mmapFile?.fileSize, 12)  // "Hello\nWorld\n" = 12 bytes
        XCTAssertEqual(mmapFile?.encoding, .utf8)
        try? FileManager.default.removeItem(at: url)
    }

    func test_initWithNonexistentFile_returnsNil() {
        let url = URL(fileURLWithPath: "/tmp/nonexistent_\(UUID().uuidString).md")
        let mmapFile = MemoryMappedTextFile(url: url)
        XCTAssertNil(mmapFile)
    }

    // MARK: - Line Scanning Tests

    func test_lineScan_countsLinesCorrectly() {
        let content = "Line 1\nLine 2\nLine 3\n"
        let url = createTempFile(content: content)
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()
        // Synchronous for small files.
        XCTAssertTrue(mmapFile.isLineIndexReady)
        // "Line 1\nLine 2\nLine 3\n" has 3 newlines → 3 line starts after
        // the initial one → 4 total entries in lineOffsets. But since the
        // last \n is at the final byte, the scan only records starts for
        // positions with content after them. Result: 3 lines.
        // (Matches mmap behavior: "what can be displayed".)
        XCTAssertEqual(mmapFile.lineCount, 3)
        try? FileManager.default.removeItem(at: url)
    }

    func test_lineScan_emptyFile_hasOneLine() {
        let url = createTempFile(content: "")
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()
        XCTAssertEqual(mmapFile.lineCount, 1)  // Empty doc = 1 line
        try? FileManager.default.removeItem(at: url)
    }

    func test_lineScan_noTrailingNewline() {
        let content = "abc\ndef"
        let url = createTempFile(content: content)
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()
        XCTAssertEqual(mmapFile.lineCount, 2)
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Content Extraction Tests

    func test_extractHead_returnsFirstLines() {
        let content = (0..<100).map { "Line \($0)" }.joined(separator: "\n")
        let url = createTempFile(content: content)
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()

        let (text, range) = mmapFile.extractHead(lines: 5)
        XCTAssertEqual(range.lowerBound, 0)
        XCTAssertEqual(range.upperBound, 5)
        XCTAssertTrue(text.hasPrefix("Line 0\n"))
        XCTAssertTrue(text.contains("Line 4\n"))
        XCTAssertFalse(text.contains("Line 5"))
        try? FileManager.default.removeItem(at: url)
    }

    func test_extractWindow_centersCorrected() {
        let content = (0..<1000).map { "Line \($0)" }.joined(separator: "\n")
        let url = createTempFile(content: content)
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()

        let (text, range) = mmapFile.extractWindow(centerLine: 500, windowSize: 100)
        XCTAssertEqual(range.lowerBound, 450)
        XCTAssertEqual(range.upperBound, 550)
        XCTAssertTrue(text.contains("Line 500"))
        try? FileManager.default.removeItem(at: url)
    }

    func test_extractLines_clampsToBounds() {
        let content = "A\nB\nC\n"
        let url = createTempFile(content: content)
        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()

        // Request beyond bounds.
        let (_, range) = mmapFile.extractLines(0..<1000)
        XCTAssertEqual(range.upperBound, mmapFile.lineCount)
        try? FileManager.default.removeItem(at: url)
    }

    /// **UX-01 regression (2026-08-24).** `extractLines` used to clamp the
    /// decoded byte count to `maxChunkBytes` (10 MB) while still reporting the
    /// full requested line range. For long-line files a 50 K-line window
    /// exceeds 10 MB, so the returned text held far fewer lines than
    /// `actualRange` claimed — desyncing find, scroll mapping and the status
    /// bar. The returned text must always contain exactly `actualRange.count`
    /// lines regardless of how many bytes that is.
    func test_extractLines_longLines_textMatchesReportedRange() {
        // 30 K lines × 400 B = 12 MB, i.e. past the old 10 MB clamp.
        let line = String(repeating: "y", count: 399) + "\n"
        let url = createTempFile(content: String(repeating: line, count: 30_000))
        defer { try? FileManager.default.removeItem(at: url) }

        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()

        let (text, range) = mmapFile.extractLines(0..<30_000)
        XCTAssertEqual(range.count, 30_000)
        // Newline count must equal the reported line count — proof that no
        // silent byte truncation happened.
        let newlines = text.utf8.reduce(into: 0) { acc, b in if b == 0x0A { acc += 1 } }
        XCTAssertEqual(newlines, 30_000,
                       "extractLines truncated content: reported \(range.count) lines but decoded \(newlines)")
        XCTAssertGreaterThan(text.utf8.count, 10 * 1024 * 1024,
                             "decoded text should exceed the retired 10 MB clamp")
    }

    // MARK: - Encoding Detection Tests

    func test_detectsUTF8() {
        let url = createTempFile(content: "Hello UTF-8 🎉")
        let mmapFile = MemoryMappedTextFile(url: url)!
        XCTAssertEqual(mmapFile.encoding, .utf8)
        try? FileManager.default.removeItem(at: url)
    }

    // MARK: - Performance / Size-Agnostic Tests

    func test_mmapOpen_isInstant_for5MBFile() {
        let url = createLargeFile(sizeInMB: 5)
        defer { try? FileManager.default.removeItem(at: url) }

        let start = CFAbsoluteTimeGetCurrent()
        let mmapFile = MemoryMappedTextFile(url: url)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertNotNil(mmapFile)
        // Memory-map open must be < 50ms regardless of file size.
        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsed, 0.050, "mmap open took \(elapsed * 1000)ms — must be < 50ms")
        }
    }

    func test_headExtraction_isInstant_for5MBFile() {
        let url = createLargeFile(sizeInMB: 5)
        defer { try? FileManager.default.removeItem(at: url) }

        let mmapFile = MemoryMappedTextFile(url: url)!
        mmapFile.startLineScan()

        let start = CFAbsoluteTimeGetCurrent()
        let (text, _) = mmapFile.extractHead(lines: 50_000)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertFalse(text.isEmpty)
        // Extracting a window from a 5MB file must be < 100ms.
        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsed, 0.100, "Head extraction took \(elapsed * 1000)ms — must be < 100ms")
        }
    }

    // MARK: - Document Integration

    func test_largeFileDocument_usesMemoryMappedMode() {
        // Create a file larger than largeFileThreshold (50 MB).
        let url = createLargeFile(sizeInMB: 51)
        defer { try? FileManager.default.removeItem(at: url) }

        let doc = MarkdownDocument()
        XCTAssertNoThrow(try doc.read(from: url, ofType: "Markdown Document"))
        XCTAssertTrue(doc.isMemoryMappedMode)
        XCTAssertNotNil(doc.memoryMappedFile)
        // 2026-05-21: memory-mapped markdown documents now expose their
        // content via `markdownContent` so the always-available preview
        // renderer (loading-indicator UX) can run an async parse off
        // the main thread. The editor side still uses the windowed mmap
        // path; this string is held just long enough for parse + render
        // to consume it. We therefore no longer assert that the content
        // string is empty — only that mmap is active.
        XCTAssertFalse(doc.markdownContent.isEmpty,
                       "Memory-mapped docs now load content for preview rendering (2026-05-21)")
    }

    func test_smallFileDocument_doesNotUseMemoryMappedMode() {
        let url = createTempFile(content: "Small file content")
        defer { try? FileManager.default.removeItem(at: url) }

        let doc = MarkdownDocument()
        XCTAssertNoThrow(try doc.read(from: url, ofType: "Markdown Document"))
        XCTAssertFalse(doc.isMemoryMappedMode)
        XCTAssertNil(doc.memoryMappedFile)
        XCTAssertEqual(doc.markdownContent, "Small file content")
    }

    // MARK: - UX-01: offset conversion for whole-file find

    /// **Why these tests exist (UX-01 / D-B, 2026-08-24).** Find on the
    /// >50 MB memory-mapped tier searched only the resident ~6 MB window, so
    /// on a 60,657,568-char fixture a term with 64 occurrences reported
    /// "1 of 6" and a sentinel on the last line was unfindable. The fix
    /// searches the document's full content and maps whole-file offsets back
    /// onto the window; these conversions are the arithmetic that makes the
    /// mapping correct, so they are pinned directly.
    ///
    /// ASCII is the easy case: byte offset == UTF-16 offset.
    func test_offsetConversion_isIdentityForASCII() {
        let url = createTempFile(content: "line one\nline two\nline three\n")
        defer { try? FileManager.default.removeItem(at: url) }
        guard let mmap = MemoryMappedTextFile(url: url) else {
            return XCTFail("mmap init failed")
        }
        for offset in [0, 1, 9, 18, 28] {
            XCTAssertEqual(mmap.utf16Offset(forByteOffset: offset), offset,
                           "ASCII byte offset \(offset) must equal its UTF-16 offset")
            XCTAssertEqual(mmap.byteOffset(forUTF16Offset: offset), offset)
        }
    }

    /// Multi-byte content is where a naive 1:1 assumption breaks. `é` is two
    /// UTF-8 bytes but one UTF-16 unit; an emoji is four bytes and TWO UTF-16
    /// units (a surrogate pair). Both directions must agree with Foundation's
    /// own counts, or find would select the wrong span of text.
    func test_offsetConversion_handlesMultiByteAndSurrogatePairs() {
        let content = "aé\u{1F389}b\n"     // a, é(2B), 🎉(4B, 2 units), b, \n
        let url = createTempFile(content: content)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let mmap = MemoryMappedTextFile(url: url) else {
            return XCTFail("mmap init failed")
        }

        let ns = content as NSString
        // Walk every character boundary and cross-check against Foundation.
        var byteCursor = 0
        var utf16Cursor = 0
        for ch in content {
            XCTAssertEqual(mmap.utf16Offset(forByteOffset: byteCursor), utf16Cursor,
                           "byte \(byteCursor) should map to UTF-16 \(utf16Cursor)")
            XCTAssertEqual(mmap.byteOffset(forUTF16Offset: utf16Cursor), byteCursor,
                           "UTF-16 \(utf16Cursor) should map back to byte \(byteCursor)")
            byteCursor += String(ch).utf8.count
            utf16Cursor += String(ch).utf16.count
        }
        XCTAssertEqual(utf16Cursor, ns.length, "test walked the whole string")
        XCTAssertEqual(mmap.utf16Offset(forByteOffset: byteCursor), ns.length,
                       "end-of-file byte offset maps to the string's length")
    }

    /// Round-tripping every match offset is what keeps find's selection honest.
    ///
    /// One legitimate asymmetry: a UTF-16 offset can point *inside* a surrogate
    /// pair, which has no byte boundary of its own. Those resolve to the start
    /// of the containing scalar, so the round-trip returns the scalar start
    /// rather than the mid-pair offset — never a split character. Every offset
    /// on a real character boundary must round-trip exactly.
    func test_offsetConversion_roundTrips() {
        let unit = "ascii ünïcödé 🎉 line\n"
        let content = String(repeating: unit, count: 40)
        let url = createTempFile(content: content)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let mmap = MemoryMappedTextFile(url: url) else {
            return XCTFail("mmap init failed")
        }

        // Every offset that starts a character, per Foundation.
        var boundaries = Set<Int>()
        var cursor = 0
        for ch in content {
            boundaries.insert(cursor)
            cursor += String(ch).utf16.count
        }
        boundaries.insert(cursor)

        let length = (content as NSString).length
        for utf16 in stride(from: 0, to: length, by: 7) {
            let byte = mmap.byteOffset(forUTF16Offset: utf16)
            let back = mmap.utf16Offset(forByteOffset: byte)
            if boundaries.contains(utf16) {
                XCTAssertEqual(back, utf16,
                               "UTF-16 \(utf16) is a character boundary and must round-trip exactly")
            } else {
                XCTAssertTrue(boundaries.contains(back),
                              "mid-surrogate offset \(utf16) must resolve to a character boundary, got \(back)")
                XCTAssertLessThan(back, utf16,
                                  "a mid-pair offset resolves to the START of its scalar")
            }
        }
    }

    /// `line(containingByteOffset:)` is how a whole-file match offset becomes
    /// the line the window must slide to. Boundaries matter: the first byte of
    /// a line belongs to that line, not the previous one.
    func test_lineContainingByteOffset_findsCorrectLine() {
        // 5 lines, 10 bytes each ("012345678\n") → starts at 0,10,20,30,40.
        let content = (0..<5).map { _ in "012345678\n" }.joined()
        let url = createTempFile(content: content)
        defer { try? FileManager.default.removeItem(at: url) }
        guard let mmap = MemoryMappedTextFile(url: url) else {
            return XCTFail("mmap init failed")
        }
        mmap.startLineScan()
        let deadline = Date().addingTimeInterval(5)
        while !mmap.isLineIndexReady && Date() < deadline {
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTAssertTrue(mmap.isLineIndexReady, "line scan should complete for a tiny file")

        XCTAssertEqual(mmap.line(containingByteOffset: 0), 0)
        XCTAssertEqual(mmap.line(containingByteOffset: 5), 0)
        XCTAssertEqual(mmap.line(containingByteOffset: 9), 0, "the newline still belongs to line 0")
        XCTAssertEqual(mmap.line(containingByteOffset: 10), 1, "first byte of line 1 is line 1")
        XCTAssertEqual(mmap.line(containingByteOffset: 25), 2)
        XCTAssertEqual(mmap.line(containingByteOffset: 39), 3)
        XCTAssertNil(mmap.line(containingByteOffset: -1), "negative offsets are not a line")
        XCTAssertEqual(mmap.byteOffset(forLine: 3), 30)
        XCTAssertNil(mmap.byteOffset(forLine: 999), "out-of-range line has no offset")
    }
}
