//
//  MarkdownFenceIndexTests.swift
//  EditorioTests
//
//  The viewport highlighter colours a band that starts mid-document; the
//  fence index says which code block is open there.
//

import XCTest
@testable import Editorio

final class MarkdownFenceIndexTests: XCTestCase {
    private let text = "intro\n```swift\nlet a = 1\n```\nprose\n~~~~\ncode ``` inside\n~~~~\n``` `x`\ntext\n```js\nopen"

    private func offset(ofLine line: Int, in string: NSString) -> Int {
        var offset = 0
        for _ in 0..<line { offset = NSMaxRange(string.lineRange(for: NSRange(location: offset, length: 0))) }
        return offset
    }

    func testOpenerAtLineStarts() {
        let ns = text as NSString
        let index = MarkdownFenceIndex(text, leadingOpener: nil)
        XCTAssertNil(index.opener(at: offset(ofLine: 1, in: ns), in: ns))
        XCTAssertEqual(index.opener(at: offset(ofLine: 2, in: ns), in: ns), "```swift")
        XCTAssertNil(index.opener(at: offset(ofLine: 4, in: ns), in: ns), "closed by ```")
        XCTAssertEqual(index.opener(at: offset(ofLine: 6, in: ns), in: ns), "~~~~", "``` does not close ~~~~")
        XCTAssertNil(index.opener(at: offset(ofLine: 9, in: ns), in: ns), "``` `x` is inline code, not a fence")
        XCTAssertEqual(index.opener(at: offset(ofLine: 11, in: ns), in: ns), "```js", "unclosed to the end")
    }

    func testLeadingOpenerForAWindowThatStartsInsideABlock() {
        let window = "code\n```\nprose\n" as NSString
        let index = MarkdownFenceIndex(window as String, leadingOpener: "```python")
        XCTAssertEqual(index.opener(at: 0, in: window), "```python")
        XCTAssertNil(index.opener(at: offset(ofLine: 2, in: window), in: window))
    }

    func testEditsMatchAFreshScan() {
        let mutable = NSMutableString(string: text)
        var index = MarkdownFenceIndex(text, leadingOpener: nil)
        let pieces = ["```", "\n", "x", "~~~", "  ```js\n", "\n```\n", "a\nb", ""]
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<3000 {
            let location = Int.random(in: 0...mutable.length, using: &generator)
            let length = Int.random(in: 0...min(6, mutable.length - location), using: &generator)
            let piece = pieces.randomElement(using: &generator)!
            mutable.replaceCharacters(in: NSRange(location: location, length: length), with: piece)
            index.replace(NSRange(location: location, length: length), replacementLength: (piece as NSString).length, in: mutable)
            let fresh = MarkdownFenceIndex(mutable as String, leadingOpener: nil)
            XCTAssertEqual(index.marks.map(\.offset), fresh.marks.map(\.offset))
            XCTAssertEqual(index.marks.map(\.fence), fresh.marks.map(\.fence))
            if mutable.length > 2000 { mutable.setString(mutable.substring(to: 400)); index = MarkdownFenceIndex(mutable as String, leadingOpener: nil) }
        }
    }
}
