//
//  WordSelectorTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class WordSelectorTests: XCTestCase {

    func test_wordRange_emptyText_returnsZero() {
        let r = WordSelector.wordRange(in: "", at: 0)
        XCTAssertEqual(r, NSRange(location: 0, length: 0))
    }

    func test_wordRange_caretInMiddleOfWord_selectsWholeWord() {
        let r = WordSelector.wordRange(in: "let foo = 1", at: 5)  // inside "foo"
        XCTAssertEqual(r, NSRange(location: 4, length: 3))
    }

    func test_wordRange_caretAtStartOfWord_selectsWord() {
        let r = WordSelector.wordRange(in: "let foo = 1", at: 4)
        XCTAssertEqual(r, NSRange(location: 4, length: 3))
    }

    func test_wordRange_caretAtEndOfWord_selectsWord() {
        let r = WordSelector.wordRange(in: "let foo = 1", at: 7)
        XCTAssertEqual(r, NSRange(location: 4, length: 3))
    }

    func test_wordRange_caretAtWordBoundary_selectsPrecedingWord() {
        // Caret is on the boundary right after "let". Sublime/VS Code semantics:
        // when one side is a word char, that word is selected.
        let r = WordSelector.wordRange(in: "let foo = 1", at: 3)
        XCTAssertEqual(r, NSRange(location: 0, length: 3))
    }

    func test_wordRange_caretBetweenSpaces_returnsEmpty() {
        // Caret strictly inside whitespace with no adjacent word char.
        let r = WordSelector.wordRange(in: "a   b", at: 2)
        XCTAssertEqual(r, NSRange(location: 2, length: 0))
    }

    func test_wordRange_handlesUnderscoreAsWordChar() {
        let r = WordSelector.wordRange(in: "x = my_var + 1", at: 6)
        XCTAssertEqual(r, NSRange(location: 4, length: 6))
    }

    func test_wordRange_handlesDigitsAsWordChars() {
        let r = WordSelector.wordRange(in: "abc123", at: 3)
        XCTAssertEqual(r, NSRange(location: 0, length: 6))
    }

    func test_wordRange_atEndOfBuffer_findsTrailingWord() {
        let r = WordSelector.wordRange(in: "hello", at: 5)
        XCTAssertEqual(r, NSRange(location: 0, length: 5))
    }

    func test_nextOccurrence_findsAhead() {
        let r = WordSelector.nextOccurrence(of: "foo", in: "foo bar foo baz", after: 1)
        XCTAssertEqual(r, NSRange(location: 8, length: 3))
    }

    func test_nextOccurrence_wrapsToStart() {
        let r = WordSelector.nextOccurrence(of: "foo", in: "foo bar baz", after: 4)
        XCTAssertEqual(r, NSRange(location: 0, length: 3))
    }

    func test_nextOccurrence_returnsNilWhenAbsent() {
        let r = WordSelector.nextOccurrence(of: "qux", in: "foo bar baz", after: 0)
        XCTAssertNil(r)
    }

    func test_nextOccurrence_returnsNilForEmptyPattern() {
        let r = WordSelector.nextOccurrence(of: "", in: "foo bar", after: 0)
        XCTAssertNil(r)
    }

    func test_nextOccurrence_noWrap_returnsNilWhenOnlyBefore() {
        let r = WordSelector.nextOccurrence(of: "foo", in: "foo bar", after: 4, wrap: false)
        XCTAssertNil(r)
    }

    // MARK: - International scripts (2026-05-21 Unicode-category audit)
    //
    // The previous `isWordChar` was hard-coded to ASCII + Latin-1.
    // Double-clicking a Cyrillic / Greek / Devanagari / Arabic /
    // Hebrew / Thai / CJK / Vietnamese word selected nothing
    // because those codepoints fell outside the strip. The new
    // implementation uses Unicode general categories (L*, N*, M*)
    // so every script's letters / numbers / combining marks
    // register as word characters.

    func test_isWordChar_acceptsCyrillicLetters() {
        // U+0420 'Р', U+0430 'а' — basic Cyrillic uppercase + lowercase.
        XCTAssertTrue(WordSelector.isWordChar(0x0420))
        XCTAssertTrue(WordSelector.isWordChar(0x0430))
    }

    func test_isWordChar_acceptsGreekLetters() {
        XCTAssertTrue(WordSelector.isWordChar(0x03B1)) // 'α'
        XCTAssertTrue(WordSelector.isWordChar(0x03A9)) // 'Ω'
    }

    func test_isWordChar_acceptsArabicAndHebrew() {
        XCTAssertTrue(WordSelector.isWordChar(0x0627)) // 'ا' Arabic alef
        XCTAssertTrue(WordSelector.isWordChar(0x05D0)) // 'א' Hebrew alef
    }

    func test_isWordChar_acceptsDevanagariAndCombiningMarks() {
        XCTAssertTrue(WordSelector.isWordChar(0x0928)) // 'न' Devanagari na
        // U+0941 ु — Devanagari vowel sign U (combining mark).
        XCTAssertTrue(WordSelector.isWordChar(0x0941))
    }

    func test_isWordChar_acceptsCJK() {
        XCTAssertTrue(WordSelector.isWordChar(0x4E2D)) // '中' CJK
        XCTAssertTrue(WordSelector.isWordChar(0x3042)) // 'あ' Hiragana
        XCTAssertTrue(WordSelector.isWordChar(0xAC00)) // '가' Hangul syllable
    }

    func test_isWordChar_acceptsVietnameseDiacritics() {
        XCTAssertTrue(WordSelector.isWordChar(0x1EBF)) // 'ế' Vietnamese
        XCTAssertTrue(WordSelector.isWordChar(0x1EE9)) // 'ứ'
    }

    func test_isWordChar_rejectsPunctuationAndSurrogates() {
        XCTAssertFalse(WordSelector.isWordChar(0x0020)) // space
        XCTAssertFalse(WordSelector.isWordChar(0x002C)) // comma
        XCTAssertFalse(WordSelector.isWordChar(0x002E)) // period
        XCTAssertFalse(WordSelector.isWordChar(0xD83D)) // surrogate half
        XCTAssertFalse(WordSelector.isWordChar(0xDC00)) // surrogate half
    }

    func test_wordRange_selectsCyrillicWord() {
        // Caret inside the Cyrillic word "Привет".
        let text = "Hello Привет world"
        // UTF-16 index of 'и' inside "Привет": "Hello " = 6 chars,
        // then П=1, р=1, и at offset 8.
        let r = WordSelector.wordRange(in: text, at: 8)
        let cyrillic = "Привет" as NSString
        XCTAssertEqual(r.length, cyrillic.length,
                       "Cyrillic word selection must cover the full word, not zero chars")
    }

    func test_wordRange_selectsCJKRun() {
        // CJK has no spaces; the heuristic word-character test
        // treats consecutive CJK letters as one word. Acceptable
        // since users select-as-you-go for CJK editing anyway.
        let text = "abc 你好世界 def"
        let prefix = "abc " as NSString
        let cjkLen = ("你好世界" as NSString).length
        // Caret somewhere inside the CJK run.
        let r = WordSelector.wordRange(in: text, at: prefix.length + 1)
        XCTAssertEqual(r.length, cjkLen,
                       "CJK characters must register as word chars; selection should cover the full run")
    }
}
