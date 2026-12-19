//
//  ListContinuationHandlerTests.swift
//  EditorioTests
//
//  Created on 2026-08-24 (UX-13).
//
//  Headless XCTest coverage for the pure-logic list continuation engine.
//  No AppKit, no UI, deterministic.
//

import XCTest
@testable import Editorio

final class ListContinuationHandlerTests: XCTestCase {

    // MARK: - Helpers

    /// Caret at the end of the first line of `text`, i.e. the position Enter
    /// is pressed from in the common case.
    private func caretAtEndOfFirstLine(_ text: String) -> Int {
        let ns = text as NSString
        let nl = ns.range(of: "\n")
        return nl.location == NSNotFound ? ns.length : nl.location
    }

    /// Convenience: run `continuation` with the caret at end of line 1.
    private func act(_ text: String) -> ListContinuation {
        return ListContinuationHandler.continuation(in: text, caret: caretAtEndOfFirstLine(text))
    }

    /// Apply the returned action to produce the post-Enter buffer, mirroring
    /// what the text view does. Lets tests assert on observable text.
    private func applyEnter(to text: String) -> String {
        let caret = caretAtEndOfFirstLine(text)
        let ns = NSMutableString(string: text)
        switch ListContinuationHandler.continuation(in: text, caret: caret) {
        case .none:
            ns.replaceCharacters(in: NSRange(location: caret, length: 0), with: "\n")
        case .continue(let marker):
            ns.replaceCharacters(in: NSRange(location: caret, length: 0), with: "\n" + marker)
        case .terminate(let removeRange):
            ns.replaceCharacters(in: removeRange, with: "\n")
        }
        return ns as String
    }

    // MARK: - Bullets

    func testBulletDashContinues() {
        XCTAssertEqual(act("- item"), .continue(marker: "- "))
        XCTAssertEqual(applyEnter(to: "- item"), "- item\n- ")
    }

    func testBulletStarPreservesItsCharacter() {
        // A `*` list must not silently become a `-` list.
        XCTAssertEqual(act("* item"), .continue(marker: "* "))
    }

    func testBulletPlusPreservesItsCharacter() {
        XCTAssertEqual(act("+ item"), .continue(marker: "+ "))
    }

    func testIndentIsPreserved() {
        XCTAssertEqual(act("    - nested"), .continue(marker: "    - "))
        XCTAssertEqual(act("\t- tabbed"), .continue(marker: "\t- "))
    }

    // MARK: - Ordered lists

    func testOrderedIncrements() {
        XCTAssertEqual(act("1. first"), .continue(marker: "2. "))
        XCTAssertEqual(applyEnter(to: "1. a"), "1. a\n2. ")
    }

    func testOrderedIncrementsAcrossDigitBoundary() {
        XCTAssertEqual(act("9. nine"), .continue(marker: "10. "))
        XCTAssertEqual(act("99. many"), .continue(marker: "100. "))
    }

    func testOrderedIndentPreserved() {
        XCTAssertEqual(act("  3. three"), .continue(marker: "  4. "))
    }

    func testOrderedRequiresDotSpace() {
        // `1.foo` and `1)` are not ordered-list markers we continue.
        XCTAssertEqual(act("1.foo"), .none)
        XCTAssertEqual(act("1) foo"), .none)
    }

    // MARK: - Task items

    func testTaskItemContinuesUnchecked() {
        XCTAssertEqual(act("- [ ] todo"), .continue(marker: "- [ ] "))
    }

    func testCheckedTaskItemContinuesUnchecked() {
        // Carrying `[x]` forward would assert the new task is already done.
        XCTAssertEqual(act("- [x] done"), .continue(marker: "- [ ] "))
        XCTAssertEqual(act("- [X] done"), .continue(marker: "- [ ] "))
    }

    func testTaskItemKeepsBulletCharacter() {
        XCTAssertEqual(act("* [ ] todo"), .continue(marker: "* [ ] "))
    }

    func testNonCheckboxBracketIsPlainBullet() {
        // `- [link](url)` is a bullet whose content happens to start with `[`.
        XCTAssertEqual(act("- [link](url)"), .continue(marker: "- "))
    }

    // MARK: - Termination (empty item)

    func testEmptyBulletTerminates() {
        XCTAssertEqual(act("- "), .terminate(removeRange: NSRange(location: 0, length: 2)))
        XCTAssertEqual(applyEnter(to: "- "), "\n")
    }

    func testEmptyOrderedTerminates() {
        XCTAssertEqual(act("1. "), .terminate(removeRange: NSRange(location: 0, length: 3)))
        XCTAssertEqual(applyEnter(to: "1. "), "\n")
    }

    func testEmptyTaskItemTerminates() {
        XCTAssertEqual(act("- [ ] "), .terminate(removeRange: NSRange(location: 0, length: 6)))
    }

    func testEmptyIndentedBulletTerminatesRemovingIndentToo() {
        // Range covers indent + marker so the caret lands at column 0.
        XCTAssertEqual(act("    - "), .terminate(removeRange: NSRange(location: 0, length: 6)))
        XCTAssertEqual(applyEnter(to: "    - "), "\n")
    }

    func testTerminateRangeIsLineRelativeNotBufferRelative() {
        let text = "intro\n- "
        let caret = (text as NSString).length
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: caret),
                       .terminate(removeRange: NSRange(location: 6, length: 2)))
    }

    // MARK: - Non-list lines

    func testPlainTextIsUntouched() {
        XCTAssertEqual(act("just a paragraph"), .none)
        XCTAssertEqual(act(""), .none)
    }

    func testBulletCharacterWithoutSpaceIsNotAList() {
        XCTAssertEqual(act("-foo"), .none)
        XCTAssertEqual(act("*emphasis*"), .none)
    }

    func testHeadingIsNotAList() {
        XCTAssertEqual(act("# Heading"), .none)
    }

    func testLoneMarkerCharacterIsNotAList() {
        // `-` with nothing after it: no marker space, so not a list item.
        XCTAssertEqual(act("-"), .none)
    }

    // MARK: - Caret position

    func testMidLineEnterDoesNotContinue() {
        // Caret inside the content is a plain split in every editor.
        XCTAssertEqual(ListContinuationHandler.continuation(in: "- item", caret: 3), .none)
    }

    func testCaretInsideMarkerDoesNotContinue() {
        XCTAssertEqual(ListContinuationHandler.continuation(in: "- item", caret: 1), .none)
    }

    func testTrailingWhitespaceStillCountsAsEndOfLine() {
        // "- item  " with the caret at the very end.
        let text = "- item  "
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: 8),
                       .continue(marker: "- "))
    }

    func testTrailingWhitespaceOnlyItemStillTerminates() {
        // "-    " is an empty item padded with spaces.
        XCTAssertEqual(ListContinuationHandler.continuation(in: "-    ", caret: 5),
                       .terminate(removeRange: NSRange(location: 0, length: 2)))
    }

    // MARK: - Multi-line buffers

    func testContinuationOnMiddleLineOfBuffer() {
        let text = "# Title\n\n- one\n- two\n"
        // Caret at end of "- one".
        let caret = (text as NSString).range(of: "- one").location + 5
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: caret),
                       .continue(marker: "- "))
    }

    func testContinuationOnLastLineWithoutTrailingNewline() {
        let text = "intro\n1. only"
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: (text as NSString).length),
                       .continue(marker: "2. "))
    }

    // MARK: - Robustness

    func testOutOfBoundsCaretIsClamped() {
        XCTAssertEqual(ListContinuationHandler.continuation(in: "- item", caret: 9_999),
                       .continue(marker: "- "))
        XCTAssertEqual(ListContinuationHandler.continuation(in: "- item", caret: -5), .none)
    }

    func testPathologicalDigitRunDoesNotTrap() {
        // 40 digits overflows Int — must return .none, not crash.
        let huge = String(repeating: "9", count: 40) + ". x"
        XCTAssertEqual(ListContinuationHandler.continuation(in: huge, caret: (huge as NSString).length),
                       .none)
    }

    func testEmojiContentDoesNotTrap() {
        // Surrogate pairs in the content must not confuse the UTF-16 scan.
        let text = "- 🎉 party"
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: (text as NSString).length),
                       .continue(marker: "- "))
    }

    func testCRLFLineIsHandled() {
        let text = "- item\r\nnext"
        XCTAssertEqual(ListContinuationHandler.continuation(in: text, caret: 6),
                       .continue(marker: "- "))
    }
}
