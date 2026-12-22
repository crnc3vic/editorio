//
//  TestFilesTests.swift
//  EditorioTests
//
//  Opens every file in test-files/ (see test-files/README.md): all of its text is there, a save writes the
//  same bytes, and the preview shows the words. Files over 200 KB are not in git: `python3 test-files/generate.py`
//  makes them, and a missing one is skipped by name.
//

@testable import Editorio
import XCTest

final class TestFilesTests: XCTestCase {
    private struct TestFile: Decodable {
        let path, charset, opens: String
        let git: Bool
        var group: String { path.contains("/") ? String(path.prefix { $0 != "/" }) : "" }
    }

    private struct Manifest: Decodable { let files: [TestFile] }

    /// Faults of the app that these files show, by check. A test fails when its fault is gone: take the line out then.
    private enum Fault {
        private static let mark = "the save drops the byte-order mark of UTF-8"
        private static let guess = "the detector takes one encoding for another"
        private static let utf32 = "UTF-32 is not known"

        static let open = ["encodings/utf-32-be-bom.md": utf32]
        static let text = [
            "encodings/koi8-r-russian.md": guess, "encodings/windows-1255-hebrew.md": guess,
            "encodings/mac-roman-french.md": guess, "encodings/iso-2022-jp-japanese.md": guess,
            "encodings/utf-32-le-bom.md": utf32,
            "encodings/utf-8-two-boms.md": "a second byte-order mark is dropped from the text",
            "limits/mapped-russian.md": "a character over the 8192nd byte makes a mapped UTF-8 file show as Latin-1",
            "limits/mapped-utf-16.md": "a mapped UTF-16 file shows its byte-order mark as text"
        ]
        static let save = [
            "14-bom.md": mark, "encodings/utf-8-bom-japanese.md": mark, "encodings/utf-8-bom-front-matter.md": mark,
            "encodings/utf-8-two-boms.md": mark,
            "encodings/utf-16-odd-length.md": "the save drops the odd last byte of UTF-16",
            "encodings/utf-8-damaged-with-private-use.md": "the save turns U+F780 to U+F7FF of a damaged file into single bytes"
        ]
        static let preview = [
            "encodings/koi8-r-russian.md": guess, "encodings/windows-1255-hebrew.md": guess,
            "encodings/mac-roman-french.md": guess, "encodings/iso-2022-jp-japanese.md": guess,
            "encodings/utf-32-le-bom.md": utf32
        ]
    }

    /// EDITORIO_TEST_FILES names a copy of the set, for a Mac on which the test app may not read the folder of the repository.
    private static let root = ProcessInfo.processInfo.environment["EDITORIO_TEST_FILES"].map { URL(fileURLWithPath: $0) }
        ?? URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("test-files")
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func test_messyFiles() throws { try checkGroup("") }
    func test_writingSystems() throws { try checkGroup("writing-systems") }
    func test_unicode() throws { try checkGroup("unicode") }
    func test_markdown() throws { try checkGroup("markdown") }
    func test_encodings() throws { try checkGroup("encodings") }
    func test_limits() throws { try checkGroup("limits") }
    func test_realLife() throws { try checkGroup("real-life") }
    func test_fileNames() throws { try checkGroup("file-names") }

    /// A file over 50 MB that is not UTF-8 has no text in memory: each way to save it writes the bytes of the file.
    func test_saveOfALargeFileWithADamagedByte_keepsTheBytes() throws {
        let (document, file, bytes) = try openDamagedLargeFile()
        defer { document.close() }
        let other = folder.appendingPathComponent("other.md")

        XCTAssertNil(save(document, to: file))
        XCTAssertTrue(try Data(contentsOf: file) == bytes, "Save changed the file")
        try document.write(to: other, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(try Data(contentsOf: other) == bytes, "Save As lost text")
        XCTAssertTrue(try document.data(ofType: MarkdownDocument.markdownTypeName) == bytes)
        try FileManager.default.removeItem(at: file)
        try document.write(to: file, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(try Data(contentsOf: file) == bytes, "a save after the file was deleted lost text")
    }

    /// Another app writes into the same file, so the mapped bytes are of no version: no save may write them.
    func test_saveOfALargeFileThatChangedInPlace_writesNothing() throws {
        let (document, file, _) = try openDamagedLargeFile()
        defer { document.close() }
        let writer = try FileHandle(forWritingTo: file)
        try writer.truncate(atOffset: 1000)
        try writer.close()
        XCTAssertThrowsError(try document.write(to: file, ofType: MarkdownDocument.markdownTypeName)) {
            XCTAssertTrue($0 is DocumentSaveError)
        }
        XCTAssertEqual(try Data(contentsOf: file).count, 1000)
    }

    /// A new version that cannot be read leaves the old text in the document, and a save has all of it.
    func test_failedReloadOfALargeFile_keepsTheBytes() throws {
        let (document, file, bytes) = try openDamagedLargeFile()
        defer { document.close() }
        try Data("small".utf8).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
        XCTAssertThrowsError(try document.read(from: file, ofType: MarkdownDocument.markdownTypeName))
        XCTAssertTrue(try document.data(ofType: MarkdownDocument.markdownTypeName) == bytes)
    }

    private func openDamagedLargeFile() throws -> (MarkdownDocument, URL, Data) {
        let line = Data("A line of a large file, long enough to need fewer of them.\n".utf8)
        var bytes = Data(capacity: 52 << 20)
        while bytes.count <= 51 << 20 { bytes.append(line) }
        bytes[bytes.count / 2] = 0xFF
        let file = folder.appendingPathComponent("large.md")
        try bytes.write(to: file)
        let document = try MarkdownDocument(contentsOf: file, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(document.isMemoryMappedMode)
        return (document, file, bytes)
    }

    /// A save through a symbolic link changes the file behind the link, and the link stays a link.
    func test_saveThroughALink_keepsTheLink() throws {
        XCTExpectFailure("a document that is open through a symbolic link cannot be saved: \"The file doesn’t exist.\"")
        let target = folder.appendingPathComponent("target.md"), link = folder.appendingPathComponent("link.md")
        try Data("old\n".utf8).write(to: target)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        let document = try MarkdownDocument(contentsOf: link, ofType: MarkdownDocument.markdownTypeName)
        defer { document.close() }
        document.applyReplaceAll("new\n")
        XCTAssertNil(save(document, to: link))
        XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "new\n")
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "the link became a file")
    }

    /// The kind of line end does not change the preview.
    func test_previewOfLinesThatEndInCR_isThatOfLF() throws {
        XCTExpectFailure("the preview takes a file with CR line ends for one line: headings and lists show as raw text")
        XCTAssertEqual(try preview("limits/cr-only.md"), try preview("limits/lf-only.md"))
    }

    func test_previewOfLinesThatEndInCRLF_isThatOfLF() throws {
        XCTAssertEqual(try preview("limits/crlf-only.md"), try preview("limits/lf-only.md"))
    }

    func test_previewOfFootnotes_showsTheMarks() throws {
        XCTExpectFailure("the preview leaves out the mark of a footnote, so nothing points to the note")
        let text = try preview("markdown/footnotes.md")
        XCTAssertNil(text.range(of: "First, second, first again"), "no mark after the words")
    }

    // MARK: - Checks

    private func preview(_ path: String) throws -> String {
        let copy = folder.appendingPathComponent((path as NSString).lastPathComponent)
        try FileManager.default.copyItem(at: Self.root.appendingPathComponent(path), to: copy)
        let document = try MarkdownDocument(contentsOf: copy, ofType: MarkdownDocument.markdownTypeName)
        defer { document.close() }
        return try XCTUnwrap(document.renderedContent).string
    }

    private func checkGroup(_ group: String) throws {
        let manifest = try Data(contentsOf: Self.root.appendingPathComponent("manifest.json"))
        let files = try JSONDecoder().decode(Manifest.self, from: manifest).files.filter { $0.group == group }
        XCTAssertFalse(files.isEmpty)
        var missing: [String] = []
        for file in files {
            let url = Self.root.appendingPathComponent(file.path)
            guard FileManager.default.fileExists(atPath: url.path) else {
                XCTAssertFalse(file.git, "\(file.path) must be in git")
                missing.append(file.path)
                continue
            }
            try autoreleasepool { try check(file, at: url) }
        }
        if !missing.isEmpty {
            print("SKIP \(missing.count) files, run python3 test-files/generate.py to make them: \(missing.joined(separator: ", "))")
        }
    }

    private func check(_ file: TestFile, at original: URL) throws {
        // A copy with the same name: no test may write into the set.
        let copy = folder.appendingPathComponent(original.lastPathComponent)
        let bytes = try Data(contentsOf: original)
        try bytes.write(to: copy)
        defer { try? FileManager.default.removeItem(at: copy) }

        var document: MarkdownDocument?
        expecting(Fault.open[file.path]) {
            do {
                document = try MarkdownDocument(contentsOf: copy, ofType: MarkdownDocument.markdownTypeName)
                XCTAssertNotEqual(file.opens, "refused", "\(file.path) opens, but must be refused")
            } catch {
                XCTAssertTrue(file.opens == "refused" && error is DocumentLoadError, "\(file.path) does not open: \(error)")
            }
        }
        guard let document else { return }
        defer { document.close() }

        expecting(Fault.text[file.path]) {
            let text = document.memoryMappedFile.map(allLines) ?? document.markdownContent
            if file.opens == "text", let expected = decode(bytes, file.charset) {
                // NSString compares each unit: "==" of String takes é and e + ´ for the same.
                XCTAssertTrue((text as NSString).isEqual(to: expected), "\(file.path) \(firstDifference(text, expected))")
            } else {
                XCTAssertEqual(text.isEmpty, bytes.isEmpty, "\(file.path) has no text")
            }
        }

        expecting(Fault.save[file.path]) {
            if let error = save(document, to: copy) { return XCTFail("\(file.path) cannot be saved: \(error)") }
            guard let saved = try? Data(contentsOf: copy) else { return XCTFail("\(file.path) is gone after a save") }
            XCTAssertTrue(saved == bytes, "\(file.path) has \(bytes.count) bytes, a save without a change writes \(saved.count)")
        }

        guard document.documentKind.isMarkdown, !document.markdownPreviewDisabledForSize, !bytes.isEmpty else { return }
        expecting(Fault.preview[file.path]) {
            let end = Date().addingTimeInterval(60)
            while document.renderedContent == nil, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            guard let preview = document.renderedContent?.string else { return XCTFail("\(file.path) has no preview after 60 s") }
            guard ["writing-systems", "encodings", "real-life"].contains(file.group), file.opens == "text",
                  let source = decode(bytes, file.charset) else { return }
            let lost = lostWords(of: source, in: preview)
            XCTAssertTrue(lost.isEmpty, "\(file.path): the preview does not show \(lost.prefix(8))")
        }
    }

    private func expecting(_ fault: String?, _ check: () -> Void) {
        guard let fault else { return check() }
        XCTExpectFailure(fault, failingBlock: check)
    }

    /// What ⌘S does.
    private func save(_ document: MarkdownDocument, to url: URL) -> Error? {
        var result: Error?
        let done = expectation(description: "saved")
        document.save(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 60)
        return result
    }

    private func allLines(_ file: MemoryMappedTextFile) -> String {
        let end = Date().addingTimeInterval(60)
        while !file.isLineIndexReady, Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        return file.extractLines(0..<Int.max).text
    }

    /// The text of the bytes without the byte-order mark.
    private func decode(_ bytes: Data, _ charset: String) -> String? {
        let marks: [String: [UInt8]] = ["utf-8": [0xEF, 0xBB, 0xBF], "utf-16le": [0xFF, 0xFE], "utf-16be": [0xFE, 0xFF],
                                        "utf-32le": [0xFF, 0xFE, 0, 0], "utf-32be": [0, 0, 0xFE, 0xFF]]
        let mark = marks[charset] ?? []
        let text = !mark.isEmpty && bytes.starts(with: mark) ? bytes.dropFirst(mark.count) : bytes
        if charset == "utf-8" { return String(decoding: text, as: UTF8.self) }
        let encoding = CFStringConvertIANACharSetNameToEncoding(charset as CFString)
        guard encoding != kCFStringEncodingInvalidId else { XCTFail("unknown charset \(charset)"); return nil }
        let decoded = String(data: Data(text), encoding: String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding)))
        XCTAssertNotNil(decoded, "the bytes are not \(charset)")
        return decoded
    }

    private func firstDifference(_ text: String, _ expected: String) -> String {
        let a = text as NSString, b = expected as NSString
        let at = (a.commonPrefix(with: expected, options: .literal) as NSString).length
        func part(_ s: NSString) -> String { s.substring(with: NSRange(location: at, length: min(20, s.length - at))).debugDescription }
        return "has \(a.length) units, not \(b.length). At \(at): \(part(a)), not \(part(b))"
    }

    /// Words outside of tables, HTML, addresses and front matter that the preview does not have.
    private func lostWords(of source: String, in preview: String) -> [String] {
        var text = source.replacingOccurrences(of: "\r\n", with: "\n")
        for (pattern, with) in [("\\A---\\n[\\s\\S]*?\\n---\\n", ""), ("(?m)^ *(\\||<|\\[[^\\]]+\\]:|```|~~~).*$", ""), ("\\[[ x]\\]|\\[!\\w+\\]", " "), ("\\]\\([^)]*\\)", "]"),
                                ("\\]\\[[^\\]]*\\]", "]"), ("<[^>]*>", " "), ("&#?\\w+;", " "), ("https?://\\S+", " ")] {
            text = text.replacingOccurrences(of: pattern, with: with, options: .regularExpression)
        }
        func words(_ s: String) -> [String] { s.components(separatedBy: CharacterSet.letters.union(.nonBaseCharacters).inverted).filter { !$0.isEmpty } }
        let shown = Set(words(preview)), all = preview as NSString
        return words(text).filter { !shown.contains($0) && all.range(of: $0, options: .literal).location == NSNotFound }
    }
}
