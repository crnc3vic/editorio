//
//  MinimapRowIndexTests.swift
//  EditorioTests
//
//  The rows of the minimap are the rows of the editor: they are compared with the layout of AppKit.
//

import XCTest
@testable import Editorio

final class MinimapRowIndexTests: XCTestCase {
    private let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)

    /// Where AppKit starts each row, as UTF-16 offsets.
    private func layOut(_ text: String, width: CGFloat) -> [Int] {
        let style = NSMutableParagraphStyle()
        style.lineBreakStrategy = []
        let storage = NSTextStorage(string: text, attributes: [.font: font, .paragraphStyle: style]), layout = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: 1e9))
        container.lineFragmentPadding = 0
        storage.addLayoutManager(layout)
        layout.addTextContainer(container)
        layout.ensureLayout(for: container)
        var starts: [Int] = []
        layout.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: layout.numberOfGlyphs)) { _, _, _, glyphs, _ in
            starts.append(layout.characterIndexForGlyph(at: glyphs.location))
        }
        if layout.extraLineFragmentRect.height > 0 { starts.append(storage.length) }
        return starts
    }

    private func starts(_ index: MinimapRowIndex, _ text: MinimapText) -> [Int] {
        index.starts(of: 0..<index.rowCount, in: text).dropLast().map(\.utf16)
    }

    private static let samples: [String: String] = [
        "words": String(repeating: "The quick brown fox jumps over the lazy dog. ", count: 60),
        "short lines": (0..<300).map { "line \($0)\n" }.joined(),
        "a line with no space": String(repeating: "x", count: 5_000),
        "Windows line ends": String(repeating: "some words here\r\n\r\n", count: 80),
        "old Mac line ends": String(repeating: "some words here\r", count: 80),
        "tabs": String(repeating: "\tfirst\tsecond column\twith text that goes on\n", count: 60),
        "Markdown": String(repeating: "- [x] **bold** `code` [link](https://example.com/a/very/long-path?q=1&b=2) (note) | cell |\n", count: 60),
        "Japanese": String(repeating: "吾輩は猫である。名前はまだ無い。「どこで生れたか」とんと見当がつかぬ。", count: 40),
        "emoji": String(repeating: "👩‍👩‍👧‍👦 family 🇩🇪 flag 👍🏽 thumb ", count: 60),
        "Arabic": String(repeating: "مرحبا بالعالم هذا نص طويل ", count: 60),
        "spaces": String(repeating: "word" + String(repeating: " ", count: 90) + "word ", count: 30),
        "empty": "",
        "one line end": "\n"
    ]

    func test_rows_areThoseOfTheEditor() {
        for (name, sample) in Self.samples {
            for width: CGFloat in [310, 701.5] {
                let text = MinimapText(sample as NSString)
                let index = MinimapRowIndex(text, wrap: MinimapWrap(font: font, width: width))
                XCTAssertEqual(starts(index, text), sample.isEmpty ? [0] : layOut(sample, width: width), "\(name) at \(width)")
            }
        }
    }

    /// Spaces and marks hang on to their row, however many there are.
    func test_aRowOfManyThousandCharacters_ends() {
        let wrap = MinimapWrap(font: font, width: 800)
        for (name, sample) in ["spaces": "\u{05D0}" + String(repeating: " ", count: 40_000) + "x\nnext", "marks": "a" + String(repeating: "\u{0301}", count: 9_000) + "\nnext",
                               "zero width": "\u{0627}" + String(repeating: "\u{200B}", count: 9_000) + "\nnext"] {
            let text = MinimapText(sample as NSString), index = MinimapRowIndex(text, wrap: wrap)
            XCTAssertLessThan(index.rowCount, 40_000, name)
            XCTAssertEqual(index.starts(of: (index.rowCount - 1)..<index.rowCount, in: text).first?.utf16, (sample as NSString).length - 4, name)
        }
    }

    func test_edits_giveTheRowsOfANewIndex() {
        let wrap = MinimapWrap(font: font, width: 310)
        let text = NSMutableString(string: Self.samples.keys.sorted().map { Self.samples[$0]! }.joined(separator: "\n"))
        var index = MinimapRowIndex(MinimapText(text), wrap: wrap)
        var random = SeededGenerator(seed: 7)
        let pieces = ["a", "\n", "\r\n", "two words ", "", "", "日本", "\t", String(repeating: "long ", count: 900), String(repeating: "row\n", count: 300)]
        for step in 0..<200 {
            let location = Int.random(in: 0...text.length, using: &random)
            let length = min(text.length - location, Int.random(in: 0...(step % 5 == 0 ? 3_000 : 3), using: &random))
            let piece = pieces.randomElement(using: &random)!
            text.replaceCharacters(in: NSRange(location: location, length: length), with: piece)
            index.replace(NSRange(location: location, length: length), newLength: (piece as NSString).length, in: MinimapText(text))
            let fresh = MinimapRowIndex(MinimapText(text), wrap: wrap)
            XCTAssertEqual(index.rowCount, fresh.rowCount, "step \(step)")
            guard starts(index, MinimapText(text)) == starts(fresh, MinimapText(text)) else { return XCTFail("rows after step \(step)") }
        }
    }

    func test_buildOnAllCores_isTheSame() {
        let sample = String(repeating: Self.samples["words"]! + "\n" + Self.samples["Markdown"]!, count: 200) as NSString
        let text = MinimapText(sample), wrap = MinimapWrap(font: font, width: 600)
        var lines = [0]
        for offset in 0..<sample.length where sample.character(at: offset) == 0x0A { lines.append(offset + 1) }
        let whole = MinimapRowIndex(text, wrap: wrap), parts = MinimapRowIndex.build(text, wrap: wrap, lineStarts: lines)
        XCTAssertEqual(parts.rowCount, whole.rowCount)
        XCTAssertEqual(parts.utf16Length, whole.utf16Length)
        XCTAssertEqual(starts(parts, text), starts(whole, text))
    }

    func test_rowOfACharacter() {
        let sample = Self.samples["words"]!
        let text = MinimapText(sample as NSString), index = MinimapRowIndex(text, wrap: MinimapWrap(font: font, width: 310))
        let rows = starts(index, text)
        for (row, start) in rows.enumerated() {
            XCTAssertEqual(index.row(containingUTF16: start, in: text).row, row)
            if start > 0 { XCTAssertEqual(index.row(containingUTF16: start - 1, in: text).row, row - 1) }
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state ^ (state >> 32)
    }
}
