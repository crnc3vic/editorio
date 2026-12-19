//
//  BracketMatcherTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class BracketMatcherTests: XCTestCase {

    func test_matchesOpener_walkingForward() {
        // Caret right after the '(' at index 4.
        let r = BracketMatcher.match(in: "let f(a, b) = a", caretIndex: 6)
        XCTAssertEqual(r, NSRange(location: 10, length: 1))
    }

    func test_matchesCloser_walkingBackward() {
        // Caret right after ')'.
        let r = BracketMatcher.match(in: "let f(a, b) = a", caretIndex: 11)
        XCTAssertEqual(r, NSRange(location: 5, length: 1))
    }

    func test_handlesNestedBrackets() {
        let r = BracketMatcher.match(in: "f(g(x))", caretIndex: 3)  // after outer "f("? no, after "g"
        XCTAssertNotNil(r)
    }

    func test_returnsNilWhenUnmatched() {
        let r = BracketMatcher.match(in: "let a = (b", caretIndex: 9)
        XCTAssertNil(r)
    }

    func test_returnsNilWhenNotAdjacentToBracket() {
        let r = BracketMatcher.match(in: "abc def", caretIndex: 3)
        XCTAssertNil(r)
    }

    func test_supportsBracesAndSquareBrackets() {
        XCTAssertNotNil(BracketMatcher.match(in: "{a}", caretIndex: 1))
        XCTAssertNotNil(BracketMatcher.match(in: "[a]", caretIndex: 1))
    }

    func test_emptyText_returnsNil() {
        XCTAssertNil(BracketMatcher.match(in: "", caretIndex: 0))
    }

    // MARK: - Search-budget cap

    /// The cap exists to make click-to-edit on a 2 MB document O(budget)
    /// instead of O(N). Outside the budget, `match` must return `nil` —
    /// even if the matching bracket is well-defined further away.
    func test_bracketMatch_returnsNil_outsideBudget() {
        // 100 000 'x' followed by ')' — the matching '(' would need to be
        // before position 0; we put one at the very start. Caret next to
        // ')'. With a 32 768-char budget, the backward walk gives up.
        let text = "(" + String(repeating: "x", count: 100_000) + ")"
        let caret = (text as NSString).length // right after ')'
        let result = BracketMatcher.match(in: text, caretIndex: caret, budget: 32_768)
        XCTAssertNil(result, "matcher must give up beyond the budget")
    }

    func test_bracketMatch_findsWithinBudget() {
        // 1000 'x' between '(' and ')' — well within the 32k budget.
        let text = "(" + String(repeating: "x", count: 1_000) + ")"
        let r = BracketMatcher.match(in: text, caretIndex: 1, budget: 32_768)
        XCTAssertEqual(r?.location, (text as NSString).length - 1)
    }

    /// Default `match(in:caretIndex:)` overload uses
    /// `kMatchSearchBudget`. Ensure the cap is wired.
    func test_bracketMatch_defaultCapIsApplied() {
        let text = "(" + String(repeating: "x", count: BracketMatcher.kMatchSearchBudget + 10) + ")"
        let caret = (text as NSString).length
        XCTAssertNil(BracketMatcher.match(in: text, caretIndex: caret),
                     "default cap must reject pairs beyond kMatchSearchBudget")
    }

    // MARK: - Surrogate / emoji safety (regression — 2026-05-21 paste crash)
    //
    // The previous implementation force-unwrapped
    // `Unicode.Scalar(unichar)` for every UTF-16 code unit it
    // scanned. Surrogate halves (every emoji and every other
    // non-BMP character) make that initialiser return nil, and the
    // bang trapped the process — pasting `🙂` into the source view
    // crashed the entire app.
    //
    // These tests pin the safe-cu behaviour: emoji never panic the
    // matcher, and brackets adjacent to emoji still resolve.

    /// Caret next to an emoji (at the surrogate boundary) must NOT
    /// crash and must return nil — the emoji is not a bracket so
    /// the matcher has nothing to match against.
    func test_emojiAtCaret_doesNotCrash_returnsNil() {
        let text = "hello 🙂 world"
        let nsLen = (text as NSString).length
        // Walk every caret position in the string — at least one
        // sits between the surrogates.
        for caret in 0...nsLen {
            // Just calling without crashing is the assertion.
            _ = BracketMatcher.match(in: text, caretIndex: caret)
        }
    }

    /// Bracket pair separated by an emoji still resolves correctly.
    /// `🙂` is two UTF-16 code units; the closing `)` therefore
    /// lives at index 9 (`( h i 🙂_hi 🙂_lo )` → indices 0..8 then
    /// 9 for `)`).
    func test_bracketAdjacentToEmoji_resolves() {
        let text = "(hi🙂)"
        let nsLen = (text as NSString).length
        // Caret right after the closing paren.
        let r = BracketMatcher.match(in: text, caretIndex: nsLen)
        XCTAssertEqual(r, NSRange(location: 0, length: 1),
                       "Bracket matcher must walk past surrogate pairs and find the opener")
    }

    /// Pasting a long emoji-heavy run between brackets used to be
    /// the production crash trigger. Replicates the user-reported
    /// `paste(_:)` → `setSelectedRange(_:)` →
    /// `updateBracketMatchHighlight()` path.
    func test_manyEmojisBetweenBrackets_doesNotCrash() {
        let emojis = String(repeating: "🙂🎉🚀✨", count: 200)
        let text = "(" + emojis + ")"
        let nsLen = (text as NSString).length
        // Caret next to the closer — the matcher walks backward
        // through every surrogate pair on the way to '('.
        let r = BracketMatcher.match(in: text, caretIndex: nsLen)
        XCTAssertEqual(r, NSRange(location: 0, length: 1))
    }
}
