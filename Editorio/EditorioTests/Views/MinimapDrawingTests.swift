//
//  MinimapDrawingTests.swift
//  EditorioTests
//
//  The ink of a character in the minimap, and the code blocks that give its text a colour.
//  The numbers are the rules of docs/design/minimap.md, measured on Menlo at 13 points.
//

import XCTest
@testable import Editorio

@MainActor
final class MinimapDrawingTests: XCTestCase {
    private let font = CTFontCreateWithName("Menlo-Regular" as CFString, 13, nil)
    private let glyphs = MinimapGlyphs(scale: 2.0 / 17)

    private func glyph(_ character: Character) -> MinimapGlyph? {
        var units = Array(String(character).utf16), found: [CGGlyph] = [0]
        XCTAssertTrue(CTFontGetGlyphsForCharacters(font, &units, &found, 1))
        return glyphs.glyph(found[0], font: font, baseline: 13, rows: 2)
    }

    /// How dark the upper and the lower half of a character are, from 0 to 1.
    func test_ink_ofEachCharacter() throws {
        let measured: [Character: (upper: Double, lower: Double)] = [
            "M": (0.50, 0.39), "H": (0.40, 0.37), "o": (0.28, 0.39), "e": (0.30, 0.40), "g": (0.34, 0.53), "l": (0.32, 0.30),
            "i": (0.27, 0.36), "_": (0, 0.29), ".": (0, 0.42), "'": (0.53, 0), "^": (0.36, 0), "-": (0.10, 0.23), "8": (0.42, 0.42),
            "a": (0.30, 0.47), "T": (0.39, 0.26), "L": (0.28, 0.38)
        ]
        for (character, wanted) in measured {
            let glyph = try XCTUnwrap(glyph(character), "\(character)")
            let rows = (0..<2).map { row in Double(glyph.alpha[(row * glyph.columns)..<((row + 1) * glyph.columns)].reduce(0) { $0 + Int($1) }) / 256 }
            XCTAssertEqual(rows[0], wanted.upper, accuracy: 0.07, "\(character), upper half")
            XCTAssertEqual(rows[1], wanted.lower, accuracy: 0.07, "\(character), lower half")
            XCTAssertEqual(glyph.columns, 1, "\(character)")
        }
        XCTAssertNil(glyph(" "), "a space has no ink")
    }

    /// A character stands where the text has it, also between two pixels: both share its ink.
    func test_glyphBetweenTwoPixels_isSplit() {
        let black = MinimapColor(red: 0, green: 0, blue: 0), white = MinimapColor(red: 255, green: 255, blue: 255)
        let glyph = MinimapGlyph(columns: 1, rows: 1, alpha: [256])
        for (x, wanted): (Float, [UInt32]) in [(1, [0, 255, 0, 0]), (1.25, [0, 191, 64, 0]), (1.75, [0, 64, 191, 0]), (3.5, [0, 0, 0, 128])] {
            let canvas = MinimapCanvas(width: 4, height: 1, background: black)
            canvas.draw(glyph, x: x, row: 0, white)
            for column in 0..<4 {
                XCTAssertEqual(Double(canvas.color(x: column, y: 0).green), Double(wanted[column]), accuracy: 1, "at \(x), pixel \(column)")
            }
        }
    }

    func test_fill_coversPartOfAPixel_andStaysOnTheStrip() {
        let canvas = MinimapCanvas(width: 4, height: 2, background: MinimapColor(red: 0, green: 0, blue: 0))
        canvas.fill(x: 1.5...9, rows: -3..<1, MinimapColor(red: 200, green: 200, blue: 200))
        XCTAssertEqual((0..<4).map { canvas.color(x: $0, y: 0).red }, [0, 100, 200, 200])
        XCTAssertEqual((0..<4).map { canvas.color(x: $0, y: 1).red }, [0, 0, 0, 0])
    }

    /// The colour of a line in a big file depends on the code block around it, however far above it opens.
    func test_fileFences_knowTheOpenBlock() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("fences-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("text\n```swift\nlet a = 1\n~~~\n```\ntext\n  ~~~~ python\n~~~\nx\n~~~~\nend\n````\nopen\n".utf8).write(to: url)
        let file = try XCTUnwrap(MemoryMappedTextFile(url: url))
        file.startLineScan()
        let deadline = Date().addingTimeInterval(5)
        while !file.isLineIndexReady, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        let fences = FileFences(file)
        let wanted: [String?] = [nil, nil, "```swift", "```swift", "```swift", nil, nil, "  ~~~~ python", "  ~~~~ python", "  ~~~~ python", nil, nil, "````"]
        for (line, opener) in wanted.enumerated() { XCTAssertEqual(fences.opener(at: line), opener, "line \(line)") }
    }
}
