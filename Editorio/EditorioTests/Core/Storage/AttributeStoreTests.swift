//
//  AttributeStoreTests.swift
//  EditorioTests
//
//  Tests for the piece-tree storage layer.
//

import XCTest
@testable import Editorio

final class AttributeStoreTests: XCTestCase {

    // MARK: - Empty store

    func test_emptyStoreReturnsNoAttributes() {
        let s = AttributeStore(length: 5)
        var er = NSRange(location: 0, length: 0)
        let attrs = s.attributes(at: 0, effectiveRange: &er)
        XCTAssertTrue(attrs.isEmpty)
        XCTAssertEqual(er, NSRange(location: 0, length: 5))
    }

    // MARK: - Set / read

    func test_setReadAttributes() {
        let s = AttributeStore(length: 100)
        s.setAttributes([.foregroundColor: NSColor.red as Any], range: NSRange(location: 10, length: 20))
        var er = NSRange(location: 0, length: 0)
        let a = s.attributes(at: 15, effectiveRange: &er)
        XCTAssertEqual((a[.foregroundColor] as? NSColor), .red)
        XCTAssertEqual(er, NSRange(location: 10, length: 20))

        // Outside the range — empty.
        let b = s.attributes(at: 5, effectiveRange: &er)
        XCTAssertTrue(b.isEmpty)
        XCTAssertEqual(er, NSRange(location: 0, length: 10))
    }

    // MARK: - addAttributes merges

    func test_addAttributesMerges() {
        let s = AttributeStore(length: 100)
        s.setAttributes([.foregroundColor: NSColor.red as Any], range: NSRange(location: 0, length: 50))
        s.addAttributes([.font: NSFont.systemFont(ofSize: 13) as Any], range: NSRange(location: 20, length: 10))
        var er = NSRange(location: 0, length: 0)
        let mid = s.attributes(at: 25, effectiveRange: &er)
        XCTAssertNotNil(mid[.foregroundColor])
        XCTAssertNotNil(mid[.font])
    }

    // MARK: - Edit splicing

    func test_handleEditShiftsTrailingSpans() {
        let s = AttributeStore(length: 100)
        s.setAttributes([.foregroundColor: NSColor.red as Any], range: NSRange(location: 80, length: 10))
        // Insert 5 chars at offset 50 → docNewLength 105, trailing
        // span shifts to 85..95.
        s.handleEdit(editedRange: NSRange(location: 50, length: 0),
                     oldLength: 0, newLength: 5, documentNewLength: 105)
        var er = NSRange(location: 0, length: 0)
        let a = s.attributes(at: 87, effectiveRange: &er)
        XCTAssertEqual((a[.foregroundColor] as? NSColor), .red)
        XCTAssertEqual(er, NSRange(location: 85, length: 10))
    }

    func test_handleEditDropsSpansInsideEdit() {
        let s = AttributeStore(length: 100)
        s.setAttributes([.foregroundColor: NSColor.red as Any], range: NSRange(location: 30, length: 10))
        // Replace [25..50) with empty — kills the span.
        s.handleEdit(editedRange: NSRange(location: 25, length: 25),
                     oldLength: 25, newLength: 0, documentNewLength: 75)
        var er = NSRange(location: 0, length: 0)
        let a = s.attributes(at: 30, effectiveRange: &er)
        XCTAssertTrue(a.isEmpty)
    }

    // MARK: - removeAll

    func test_removeAll() {
        let s = AttributeStore(length: 100)
        s.setAttributes([.foregroundColor: NSColor.red as Any], range: NSRange(location: 0, length: 50))
        s.removeAll()
        XCTAssertEqual(s.spanCount, 0)
    }

    /// D1: the store was rewritten from whole-array rebuilds to local splices.
    /// Same observable result as a per-character reference model, over
    /// thousands of random set / add / remove / removeAttribute operations,
    /// and the span list stays sorted, non-overlapping and coalesced.
    func test_randomOperations_matchAPerCharacterReferenceModel() {
        var rng = SystemRandomNumberGenerator()
        let length = 400
        let store = AttributeStore(length: length)
        var model = [[NSAttributedString.Key: NSObject]](repeating: [:], count: length)
        let keys: [NSAttributedString.Key] = [.foregroundColor, .font, .underlineStyle]
        let values: [NSObject] = [NSColor.red, NSColor.blue, NSNumber(value: 1), NSNumber(value: 2)]
        for step in 0..<4_000 {
            let loc = Int.random(in: 0..<length, using: &rng)
            let len = Int.random(in: 0...min(60, length - loc), using: &rng)
            let r = NSRange(location: loc, length: len)
            let key = keys.randomElement(using: &rng)!, value = values.randomElement(using: &rng)!
            switch Int.random(in: 0..<4, using: &rng) {
            case 0:
                store.setAttributes([key: value], range: r)
                for i in loc..<(loc + len) { model[i] = [key: value] }
            case 1:
                store.addAttributes([key: value], range: r)
                for i in loc..<(loc + len) { model[i][key] = value }
            case 2:
                store.removeAttribute(key, range: r)
                for i in loc..<(loc + len) { model[i].removeValue(forKey: key) }
            default:
                store.removeAttributes(range: r)
                for i in loc..<(loc + len) { model[i] = [:] }
            }
            if step % 97 == 0 || step == 3_999 {
                var pos = 0, previousEnd = 0, previous: [NSAttributedString.Key: Any]? = nil
                while pos < length {
                    var er = NSRange()
                    let got = store.attributes(at: pos, effectiveRange: &er)
                    XCTAssertTrue(er.location <= pos && NSMaxRange(er) > pos, "effective range covers the query")
                    XCTAssertEqual(er.location, previousEnd, "contiguous, sorted, non-overlapping")
                    for i in er.location..<NSMaxRange(er) {
                        XCTAssertEqual(got as NSDictionary, model[i] as NSDictionary, "step \(step) offset \(i)")
                    }
                    if let previous = previous, !got.isEmpty {
                        XCTAssertNotEqual(previous as NSDictionary, got as NSDictionary, "adjacent equal spans are coalesced")
                    }
                    previous = got
                    previousEnd = NSMaxRange(er)
                    pos = NSMaxRange(er)
                }
            }
        }
    }
}
