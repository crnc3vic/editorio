//
//  IndentationDetectorTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class IndentationDetectorTests: XCTestCase {

    func test_emptyText_returnsUnknown() {
        XCTAssertEqual(IndentationDetector.detect(in: ""), .unknown)
    }

    func test_noIndentedLines_returnsUnknown() {
        XCTAssertEqual(IndentationDetector.detect(in: "abc\nxyz\n"), .unknown)
    }

    func test_tabIndented_returnsTabs() {
        let s = "func foo() {\n\treturn 1\n}\n"
        XCTAssertEqual(IndentationDetector.detect(in: s), .tabs)
    }

    func test_fourSpaceIndented_returnsSpacesWidth4() {
        let s = "if x:\n    return 1\n    return 2\n"
        XCTAssertEqual(IndentationDetector.detect(in: s), .spaces(width: 4))
    }

    func test_twoSpaceIndented_returnsSpacesWidth2() {
        let s = "if x:\n  a\n  b\n"
        XCTAssertEqual(IndentationDetector.detect(in: s), .spaces(width: 2))
    }

    func test_eightSpaceIndented_returnsSpacesWidth8() {
        let s = "if x:\n        a\n        b\n"
        XCTAssertEqual(IndentationDetector.detect(in: s), .spaces(width: 8))
    }

    func test_mixedIndentation_returnsMixed() {
        let s = "if x:\n\ta\n  b\n"
        let detected = IndentationDetector.detect(in: s)
        XCTAssertEqual(detected.kind, .mixed)
    }
}
