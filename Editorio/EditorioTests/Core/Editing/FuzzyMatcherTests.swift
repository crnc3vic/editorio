//
//  FuzzyMatcherTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class FuzzyMatcherTests: XCTestCase {

    func test_emptyQuery_returnsZeroScore() {
        let m = FuzzyMatcher.score(query: "", candidate: "anything")
        XCTAssertEqual(m?.score, 0)
        XCTAssertEqual(m?.matchedIndices, [])
    }

    func test_subsequenceMatch_findsIndices() {
        let m = FuzzyMatcher.score(query: "abc", candidate: "axbxc")
        XCTAssertNotNil(m)
        XCTAssertEqual(m?.matchedIndices, [0, 2, 4])
    }

    func test_continuousMatchScoresHigherThanScattered() {
        let continuous = FuzzyMatcher.score(query: "abc", candidate: "abcxxx")!
        let scattered = FuzzyMatcher.score(query: "abc", candidate: "axbxxc")!
        XCTAssertGreaterThan(continuous.score, scattered.score)
    }

    func test_wordBoundaryBonus() {
        let bonus = FuzzyMatcher.score(query: "tf", candidate: "test_file")!
        let noBonus = FuzzyMatcher.score(query: "tf", candidate: "testfile")!
        XCTAssertGreaterThan(bonus.score, noBonus.score)
    }

    func test_camelCaseBonus() {
        let bonus = FuzzyMatcher.score(query: "tf", candidate: "TestFile")!
        let noBonus = FuzzyMatcher.score(query: "tf", candidate: "testfile")!
        XCTAssertGreaterThan(bonus.score, noBonus.score)
    }

    func test_caseInsensitive() {
        XCTAssertNotNil(FuzzyMatcher.score(query: "ABC", candidate: "alphabetic"))
    }

    func test_nonSubsequenceReturnsNil() {
        XCTAssertNil(FuzzyMatcher.score(query: "xyz", candidate: "abcdef"))
    }

    func test_search_filtersAndSortsByScore() {
        // "abandon" has "ban" at offset 1 (interior), so it should rank below
        // any candidate where "ban" is at the start (word boundary bonus).
        let candidates = ["abandon", "barn"]
        let hits = FuzzyMatcher.search("ban", in: candidates) { $0 }
        XCTAssertEqual(hits.count, 2)
        // "barn" should win — "b" is at index 0 (word boundary bonus).
        XCTAssertEqual(hits.first?.item, "barn")
    }

    func test_search_dropsNonMatches() {
        let candidates = ["banana", "ban_app", "qwerty", "ham"]
        let hits = FuzzyMatcher.search("ban", in: candidates) { $0 }
        XCTAssertEqual(hits.count, 2)
        XCTAssertTrue(hits.contains { $0.item == "banana" })
        XCTAssertTrue(hits.contains { $0.item == "ban_app" })
    }

    func test_search_emptyQueryReturnsAll() {
        let candidates = ["a", "b", "c"]
        let hits = FuzzyMatcher.search("", in: candidates) { $0 }
        XCTAssertEqual(hits.count, 3)
    }
}
