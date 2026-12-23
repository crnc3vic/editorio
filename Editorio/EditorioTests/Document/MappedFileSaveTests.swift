//
//  MappedFileSaveTests.swift
//  EditorioTests
//
//  A file over 50 MB is read-only. No save may write anything but its own bytes.
//

@testable import Editorio
import XCTest

final class MappedFileSaveTests: XCTestCase {
    private var url: URL!

    override func setUp() { url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".md") }
    override func tearDown() { try? FileManager.default.removeItem(at: url) }

    private func open(_ line: Data, prefix: Data = Data()) throws -> (MarkdownDocument, Data) {
        var bytes = prefix
        let count = 51 * 1024 * 1024 / line.count
        for _ in 0..<count { bytes.append(line) }
        try bytes.write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(document.isMemoryMappedMode)
        return (document, bytes)
    }

    func test_fileThatIsNotUTF8_keepsItsBytes() throws {
        let (document, bytes) = try open(Data(repeating: 0x61, count: 1000) + Data([0xE9, 0x0A]))
        defer { document.close() }
        document.save(nil)
        XCTAssertTrue(try Data(contentsOf: url) == bytes)

        let done = expectation(description: "saved")
        document.save(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation) { _ in done.fulfill() }
        wait(for: [done], timeout: 60)
        XCTAssertTrue(try Data(contentsOf: url) == bytes)
        XCTAssertTrue(try document.data(ofType: MarkdownDocument.markdownTypeName) == bytes)
    }

    func test_characterAcrossTheEndOfTheProbe_isStillUTF8() throws {
        let (document, _) = try open(Data("жук жук жук\n".utf8), prefix: Data("a".utf8))
        defer { document.close() }
        XCTAssertEqual(document.memoryMappedFile?.encoding, .utf8)
    }
}
