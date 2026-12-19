//
//  LineSelectorTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class LineSelectorTests: XCTestCase {

    func test_emptyDocument_returnsZeroRange() {
        let r = LineSelector.selectLine(in: "", selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(r, NSRange(location: 0, length: 0))
    }

    func test_caretInMiddleLine_selectsThatLine() {
        let text = "alpha\nbeta\ngamma\n"
        let caret = NSRange(location: 8, length: 0)  // "be|ta"
        let r = LineSelector.selectLine(in: text, selection: caret)
        XCTAssertEqual(r, NSRange(location: 6, length: 5))  // "beta\n"
    }

    func test_caretOnFirstLine_includesNewline() {
        let text = "alpha\nbeta\n"
        let caret = NSRange(location: 0, length: 0)
        let r = LineSelector.selectLine(in: text, selection: caret)
        XCTAssertEqual(r, NSRange(location: 0, length: 6))  // "alpha\n"
    }

    func test_caretOnLastLineNoNewline() {
        let text = "alpha\nbeta"
        let caret = NSRange(location: 7, length: 0)
        let r = LineSelector.selectLine(in: text, selection: caret)
        XCTAssertEqual(r, NSRange(location: 6, length: 4))  // "beta"
    }

    func test_selectionSpansTwoLines_expandsToCoverBoth() {
        let text = "alpha\nbeta\ngamma\n"
        let sel = NSRange(location: 3, length: 5)  // "ha\nbe"
        let r = LineSelector.selectLine(in: text, selection: sel)
        XCTAssertEqual(r, NSRange(location: 0, length: 11))  // "alpha\nbeta\n"
    }

    func test_repeatedSelectLine_extendsByOneAdditionalLine() {
        let text = "alpha\nbeta\ngamma\n"
        // First call from caret on line 1
        let first = LineSelector.selectLine(in: text, selection: NSRange(location: 0, length: 0))
        XCTAssertEqual(first, NSRange(location: 0, length: 6))
        // Second call with the result selection should extend to next line.
        let second = LineSelector.selectLine(in: text, selection: first)
        XCTAssertEqual(second, NSRange(location: 0, length: 11))
        // Third call extends again.
        let third = LineSelector.selectLine(in: text, selection: second)
        XCTAssertEqual(third, NSRange(location: 0, length: 17))
    }

    func test_selectLine_atEndOfBuffer_doesNotExtend() {
        let text = "alpha"
        let sel = NSRange(location: 0, length: 5)  // already covers whole file
        let r = LineSelector.selectLine(in: text, selection: sel)
        XCTAssertEqual(r, NSRange(location: 0, length: 5))
    }

    func test_clampsOutOfBoundsSelection() {
        let text = "abc"
        let r = LineSelector.selectLine(in: text, selection: NSRange(location: 100, length: 200))
        XCTAssertEqual(r, NSRange(location: 0, length: 3))
    }
}
