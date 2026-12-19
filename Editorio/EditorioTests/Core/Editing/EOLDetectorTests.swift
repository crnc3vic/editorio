//
//  EOLDetectorTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class EOLDetectorTests: XCTestCase {

    func test_emptyText_defaultsToLF() {
        XCTAssertEqual(EOLDetector.detect(in: ""), .lf)
    }

    func test_noNewlines_defaultsToLF() {
        XCTAssertEqual(EOLDetector.detect(in: "abc"), .lf)
    }

    func test_lfDominant() {
        XCTAssertEqual(EOLDetector.detect(in: "a\nb\nc\n"), .lf)
    }

    func test_crlfDominant() {
        XCTAssertEqual(EOLDetector.detect(in: "a\r\nb\r\nc\r\n"), .crlf)
    }

    func test_crDominant() {
        XCTAssertEqual(EOLDetector.detect(in: "a\rb\rc\r"), .cr)
    }

    func test_mixed_picksMostFrequent() {
        XCTAssertEqual(EOLDetector.detect(in: "a\nb\r\nc\nd\n"), .lf)
        XCTAssertEqual(EOLDetector.detect(in: "a\r\nb\r\nc\nd\r\n"), .crlf)
    }

    func test_displayName() {
        XCTAssertEqual(LineEnding.lf.displayName, "LF")
        XCTAssertEqual(LineEnding.crlf.displayName, "CRLF")
        XCTAssertEqual(LineEnding.cr.displayName, "CR")
    }
}
