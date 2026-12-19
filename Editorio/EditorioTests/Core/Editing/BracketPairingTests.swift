//
//  BracketPairingTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class BracketPairingTests: XCTestCase {

    func test_evaluate_openParen_returnsPair() {
        let action = BracketPairing.evaluate(insertion: "(", in: "abc", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(action, .pair(open: "(", close: ")"))
    }

    func test_evaluate_openBracket_returnsPair() {
        let action = BracketPairing.evaluate(insertion: "[", in: "x", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .pair(open: "[", close: "]"))
    }

    func test_evaluate_openBrace_returnsPair() {
        let action = BracketPairing.evaluate(insertion: "{", in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .pair(open: "{", close: "}"))
    }

    func test_evaluate_doubleQuote_returnsPair() {
        let action = BracketPairing.evaluate(insertion: "\"", in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .pair(open: "\"", close: "\""))
    }

    func test_evaluate_quoteAfterWord_doesNotPair() {
        // Avoid pairing for contractions like "don't"
        let action = BracketPairing.evaluate(insertion: "'", in: "don", selection: NSRange(location: 3, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_evaluate_quoteAfterSpace_pairs() {
        let action = BracketPairing.evaluate(insertion: "'", in: "hi ", selection: NSRange(location: 3, length: 0))
        XCTAssertEqual(action, .pair(open: "'", close: "'"))
    }

    func test_evaluate_typingClosingBracketBeforeMatch_overwrites() {
        // Caret is just before a `)` that already exists.
        let action = BracketPairing.evaluate(insertion: ")", in: "()", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(action, .overwriteClose)
    }

    func test_evaluate_typingClosingBracketWithoutMatch_passes() {
        let action = BracketPairing.evaluate(insertion: ")", in: "abc", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_evaluate_normalChar_passes() {
        let action = BracketPairing.evaluate(insertion: "a", in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_evaluate_multiCharInsert_passes() {
        let action = BracketPairing.evaluate(insertion: "ab", in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_backspacePair_emptyPair_returnsClosingRange() {
        let r = BracketPairing.backspacePair(in: "()", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(r, NSRange(location: 1, length: 1))
    }

    func test_backspacePair_emptyBraces_returnsClosingRange() {
        let r = BracketPairing.backspacePair(in: "{}", selection: NSRange(location: 1, length: 0))
        XCTAssertEqual(r, NSRange(location: 1, length: 1))
    }

    func test_backspacePair_nonAdjacent_returnsNil() {
        let r = BracketPairing.backspacePair(in: "(abc)", selection: NSRange(location: 1, length: 0))
        XCTAssertNil(r)
    }

    func test_backspacePair_withSelection_returnsNil() {
        let r = BracketPairing.backspacePair(in: "()", selection: NSRange(location: 0, length: 1))
        XCTAssertNil(r)
    }

    // MARK: - Backtick (2026-05-26): no auto-pairing
    //
    // Markdown commonly uses triple-backtick code fences (```), and
    // auto-pairing the first backtick into `` makes the fence flow
    // counterintuitive. We dropped backtick from the pair table so a
    // single typed backtick inserts exactly one character, regardless
    // of caret context.

    func test_evaluate_backtick_doesNotPair_atStartOfDocument() {
        let action = BracketPairing.evaluate(insertion: "`", in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(action, .passthrough,
                       "Typing ` must NOT auto-pair (Markdown ``` triple-fence flow)")
    }

    func test_evaluate_backtick_doesNotPair_afterSpace() {
        let action = BracketPairing.evaluate(insertion: "`", in: "hello ", selection: NSRange(location: 6, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_evaluate_backtick_doesNotPair_afterWord() {
        let action = BracketPairing.evaluate(insertion: "`", in: "hello", selection: NSRange(location: 5, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_evaluate_consecutiveBackticks_passThrough() {
        // After typing ``, the next backtick should still pass through
        // and produce ``` (the opening of a code fence).
        let after = "``"
        let action = BracketPairing.evaluate(insertion: "`", in: after, selection: NSRange(location: 2, length: 0))
        XCTAssertEqual(action, .passthrough)
    }

    func test_pairsTable_doesNotIncludeBacktick() {
        let opens = BracketPairing.pairs.map { $0.open }
        XCTAssertFalse(opens.contains("`"),
                       "Backtick must not be in the auto-pair table (regression: 2026-05-26)")
    }

    func test_backspacePair_doesNotApplyToBackticks() {
        // Even if the document already contains adjacent backticks,
        // the backspace-paired-deletion must not trigger because
        // backticks are no longer in the pair table.
        let r = BracketPairing.backspacePair(in: "``", selection: NSRange(location: 1, length: 0))
        XCTAssertNil(r,
                     "Backspace must NOT auto-delete the matching backtick — backticks aren't paired anymore")
    }
}
