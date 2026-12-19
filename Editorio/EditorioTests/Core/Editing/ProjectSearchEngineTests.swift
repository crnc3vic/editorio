//
//  ProjectSearchEngineTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class ProjectSearchEngineTests: XCTestCase {

    var tempRoot: URL!
    let fm = FileManager.default

    override func setUp() {
        super.setUp()
        tempRoot = fm.temporaryDirectory.appendingPathComponent("editorio-search-\(UUID().uuidString)")
        try? fm.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() {
        try? fm.removeItem(at: tempRoot)
        tempRoot = nil
        super.tearDown()
    }

    private func writeFile(_ name: String, contents: String) -> URL {
        let url = tempRoot.appendingPathComponent(name)
        try? fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? contents.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    func test_search_findsLiteralInSingleFile() {
        _ = writeFile("a.txt", contents: "hello\nworld\nhello again\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "hello", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 2)
        XCTAssertEqual(hits.first?.lineNumber, 1)
        XCTAssertEqual(hits.last?.lineNumber, 3)
    }

    func test_search_caseInsensitiveByDefault() {
        _ = writeFile("a.txt", contents: "Hello\nHELLO\nworld\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "hello", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 2)
    }

    func test_search_caseSensitiveOnRequest() {
        _ = writeFile("a.txt", contents: "Hello\nHELLO\nhello\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "hello", in: tempRoot, caseSensitive: true, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.lineNumber, 3)
    }

    func test_search_regexMode() {
        _ = writeFile("a.txt", contents: "foo\nbarbaz\nfoo123\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "foo[0-9]+", in: tempRoot, regex: true, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.lineNumber, 3)
    }

    func test_search_skipsHiddenAndIgnoredDirs() {
        _ = writeFile("a.txt", contents: "hello\n")
        _ = writeFile(".git/config", contents: "hello\n")
        _ = writeFile("node_modules/lib.js", contents: "hello\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "hello", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 1, "Should only find the top-level a.txt match")
    }

    func test_search_recursesIntoSubdirectories() {
        _ = writeFile("src/a.swift", contents: "let x = 1\n")
        _ = writeFile("src/b.swift", contents: "let y = 2\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "let", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 2)
    }

    func test_search_canBeCancelled() {
        for i in 0..<10 {
            _ = writeFile("file_\(i).txt", contents: "needle\n")
        }
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        token.cancel()  // cancel before starting
        ProjectSearchEngine.search(query: "needle", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 0)
    }

    func test_search_emptyQuery_returnsNothing() {
        _ = writeFile("a.txt", contents: "hello\n")
        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 0)
    }

    func test_search_skipsBinaryFiles() {
        let binURL = tempRoot.appendingPathComponent("data.bin")
        // Binary content with NUL bytes
        let bytes: [UInt8] = [0x48, 0x00, 0x65, 0x00, 0x6C, 0x00, 0x6C, 0x00, 0x6F]
        try? Data(bytes).write(to: binURL)

        var hits: [ProjectSearchHit] = []
        let token = ProjectSearchToken()
        ProjectSearchEngine.search(query: "Hello", in: tempRoot, token: token) { hits.append($0) }
        XCTAssertEqual(hits.count, 0)
    }
}
