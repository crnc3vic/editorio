//
//  BinaryDetectorTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class BinaryDetectorTests: XCTestCase {

    func test_emptyData_isNotBinary() {
        XCTAssertFalse(BinaryDetector.isBinary(Data()))
    }

    func test_plainText_isNotBinary() {
        let text = "Hello, world!\nLine two."
        XCTAssertFalse(BinaryDetector.isBinary(Data(text.utf8)))
    }

    func test_textWithCommonControlChars_isNotBinary() {
        let text = "tab\there\nnewline\rcr\n"
        XCTAssertFalse(BinaryDetector.isBinary(Data(text.utf8)))
    }

    func test_dataWithNul_isBinary() {
        let bytes: [UInt8] = [0x48, 0x65, 0x00, 0x6C, 0x6F]  // "He\0lo"
        XCTAssertTrue(BinaryDetector.isBinary(Data(bytes)))
    }

    func test_dataWithManyControlChars_isBinary() {
        var bytes: [UInt8] = []
        // 50 ASCII letters + 10 odd control chars (0x01) → 16% control → binary.
        for _ in 0..<50 { bytes.append(0x41) }
        for _ in 0..<10 { bytes.append(0x01) }
        XCTAssertTrue(BinaryDetector.isBinary(Data(bytes)))
    }

    func test_utf8Multibyte_isNotBinary() {
        let text = "héllo wörld 🚀"
        XCTAssertFalse(BinaryDetector.isBinary(Data(text.utf8)))
    }
}
