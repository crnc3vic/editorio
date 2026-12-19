//
//  PieceTreeTextStorageTests.swift
//  EditorioTests
//
//  Tests for the piece-tree storage layer.
//
//  Verifies that `PieceTreeTextStorage` honours `NSTextStorage`'s
//  contract end-to-end: replaceCharacters updates the piece tree,
//  string snapshot reflects the edit, attributes survive correctly,
//  and editing transactions fire the right deltas.
//

import XCTest
@testable import Editorio

final class PieceTreeTextStorageTests: XCTestCase {

    // MARK: - Construction

    func test_emptyStorageHasZeroLength() {
        let s = PieceTreeTextStorage()
        XCTAssertEqual(s.length, 0)
        XCTAssertEqual(s.string, "")
    }

    func test_initWithStringRoundTrips() {
        let s = PieceTreeTextStorage(string: "Hello, World!")
        XCTAssertEqual(s.length, 13)
        XCTAssertEqual(s.string, "Hello, World!")
    }

    // MARK: - replaceCharacters

    func test_replaceCharactersInsertAtEnd() {
        let s = PieceTreeTextStorage(string: "abc")
        s.replaceCharacters(in: NSRange(location: 3, length: 0), with: "def")
        XCTAssertEqual(s.string, "abcdef")
        XCTAssertEqual(s.length, 6)
    }

    func test_replaceCharactersDelete() {
        let s = PieceTreeTextStorage(string: "abcdef")
        s.replaceCharacters(in: NSRange(location: 1, length: 4), with: "")
        XCTAssertEqual(s.string, "af")
    }

    func test_replaceCharactersReplace() {
        let s = PieceTreeTextStorage(string: "Hello, World!")
        s.replaceCharacters(in: NSRange(location: 7, length: 5), with: "Swift")
        XCTAssertEqual(s.string, "Hello, Swift!")
    }

    func test_replaceCharactersFiresEditedNotification() {
        let s = PieceTreeTextStorage(string: "abc")
        let exp = expectation(description: "edited")
        let observer = NotificationCenter.default.addObserver(
            forName: NSTextStorage.didProcessEditingNotification,
            object: s, queue: nil
        ) { _ in exp.fulfill() }
        defer { NotificationCenter.default.removeObserver(observer) }
        s.replaceCharacters(in: NSRange(location: 1, length: 1), with: "X")
        wait(for: [exp], timeout: 1.0)
        XCTAssertEqual(s.string, "aXc")
    }

    // MARK: - Attributes

    func test_setAttributesAndRead() {
        let s = PieceTreeTextStorage(string: "Hello, World!")
        s.setAttributes([.foregroundColor: NSColor.red as Any],
                        range: NSRange(location: 0, length: 5))
        var er = NSRange(location: 0, length: 0)
        let a = s.attributes(at: 2, effectiveRange: &er)
        XCTAssertEqual((a[.foregroundColor] as? NSColor), .red)
        XCTAssertEqual(er, NSRange(location: 0, length: 5))
    }

    func test_attributesSurviveContentEdit() {
        let s = PieceTreeTextStorage(string: "Hello, World!")
        s.setAttributes([.foregroundColor: NSColor.red as Any],
                        range: NSRange(location: 7, length: 5))   // "World"
        s.replaceCharacters(in: NSRange(location: 0, length: 0), with: ">> ")
        XCTAssertEqual(s.string, ">> Hello, World!")
        var er = NSRange(location: 0, length: 0)
        let a = s.attributes(at: 11, effectiveRange: &er)        // "W" of "World" shifted to 10
        XCTAssertEqual((a[.foregroundColor] as? NSColor), .red)
    }

    // MARK: - Bulk paste budget (correctness only — Release perf in PasteFlowTests)

    func test_replaceCharacters10kLines() {
        let line = String(repeating: "x", count: 79) + "\n"
        var blob = ""
        for _ in 0..<10_000 { blob += line }
        let s = PieceTreeTextStorage()
        s.replaceCharacters(in: NSRange(location: 0, length: 0), with: blob)
        XCTAssertEqual(s.length, blob.utf16.count)
        XCTAssertEqual(s.string, blob)
    }

    // MARK: - Used by NSLayoutManager / TextKit

    func test_layoutManagerCanAttach() {
        let s = PieceTreeTextStorage(string: "Hello")
        let lm = NSLayoutManager()
        s.addLayoutManager(lm)
        XCTAssertEqual(lm.textStorage, s)
        XCTAssertEqual(s.string, "Hello")
        // Mutate via textStorage; layoutManager must observe.
        s.replaceCharacters(in: NSRange(location: 5, length: 0), with: ", World")
        XCTAssertEqual(s.string, "Hello, World")
    }
}
