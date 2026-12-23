//
//  MinimapDrawingTests.swift
//  EditorioTests
//
//  The ink of a character in the minimap, and the code blocks that give its text a colour.
//  The numbers are the rules of docs/design/minimap.md, measured on Menlo at 12 and 13 points.
//

import XCTest
@testable import Editorio

@MainActor
final class MinimapDrawingTests: XCTestCase {
    private var font = CTFontCreateWithName("Menlo-Regular" as CFString, 13.2878, nil)  // 8 pt a letter, a box of 17 pt

    private func glyph(_ character: Character, _ glyphs: MinimapGlyphs, rows: Int) -> MinimapGlyph? {
        var units = Array(String(character).utf16), found: [CGGlyph] = [0]
        XCTAssertTrue(CTFontGetGlyphsForCharacters(font, &units, &found, 1))
        return glyphs.glyph(found[0], font: font, baseline: CTFontGetAscent(font).rounded(.up), rows: rows)
    }

    /// The pixels of a character, 0 to 1, row by row, on an ordinary screen.
    func test_ink_ofEachCharacter() throws {
        try check([
            "M": [[0.61], [0.40]], "H": [[0.49], [0.38]],
            "o": [[0.37], [0.44]], "e": [[0.40], [0.43]],
            "g": [[0.42], [0.61]], "l": [[0.37], [0.32]],
            "i": [[0.31], [0.40]], "W": [[0.48, 0.35], [0.48, 0.07]],
            "_": [[0, 0], [0.31, 0.18]], ".": [[0], [0.43]],
            "'": [[0.50], [0]], "^": [[0.41], [0]],
            "-": [[0.19], [0.22]], "8": [[0.52], [0.45]],
            "a": [[0.35], [0.49]], "T": [[0.45], [0.28]],
            "L": [[0.34], [0.43]], "|": [[0.51], [0.59]]
        ], rows: 2, accuracy: 0.05)
    }

    /// The same on a Retina screen: a row has four pixels there, and a letter up to three columns.
    func test_ink_ofEachCharacter_onRetina() throws {
        try check([
            "M": [[0.35, 0.37], [0.82, 0.75], [0.59, 0.56], [0.10, 0.10]],
            "H": [[0.26, 0.29], [0.65, 0.67], [0.53, 0.56], [0.10, 0.11]],
            "o": [[0, 0], [0.55, 0.55], [0.62, 0.63], [0.14, 0.13]],
            "e": [[0, 0], [0.59, 0.58], [0.66, 0.53], [0.14, 0.16]],
            "g": [[0, 0], [0.55, 0.73], [0.60, 0.85], [0.42, 0.58]],
            "l": [[0.44, 0], [0.53, 0], [0.50, 0.38], [0.07, 0.16]],
            "i": [[0.25, 0.07], [0.52, 0.13], [0.60, 0.42], [0.19, 0.18]],
            "W": [[0.27, 0.21, 0.28], [0.59, 0.71, 0.41], [0.66, 0.73, 0.10], [0.11, 0.13, 0]],
            "_": [[0, 0, 0], [0, 0, 0], [0, 0, 0], [0.43, 0.49, 0.27]],
            ".": [[0], [0], [0.60], [0.16]],
            "'": [[0.42], [0.57], [0], [0]],
            "^": [[0.28, 0.24], [0.52, 0.53], [0, 0], [0, 0]],
            "-": [[0, 0], [0.28, 0.29], [0.33, 0.34], [0, 0]],
            "8": [[0.35, 0.33], [0.66, 0.66], [0.64, 0.65], [0.14, 0.13]],
            "a": [[0, 0], [0.47, 0.58], [0.65, 0.74], [0.16, 0.16]],
            "T": [[0.46, 0.46], [0.47, 0.39], [0.44, 0.36], [0.09, 0.07]],
            "L": [[0.28, 0], [0.57, 0], [0.69, 0.40], [0.19, 0.17]],
            "|": [[0.36], [0.63], [0.63], [0.54]]
        ], rows: 4, accuracy: 0.08)
    }

    /// A box of 15 points has 3.75 points for each of its four pixels: the lowest one still has the underscore.
    func test_ink_whereABlockIsNoWholePoint() throws {
        font = CTFontCreateWithName("Menlo-Regular" as CFString, 12, nil)
        try check([
            "_": [[0, 0, 0], [0, 0, 0], [0, 0, 0], [0.40, 0.44, 0.26]],
            "H": [[0.20, 0.20], [0.58, 0.56], [0.53, 0.53], [0.20, 0.20]],
            "T": [[0.37, 0.31], [0.46, 0.35], [0.38, 0.25], [0.15, 0.09]],
            "p": [[0, 0], [0.52, 0.43], [0.58, 0.52], [0.49, 0.23]],
            "g": [[0, 0], [0.47, 0.47], [0.54, 0.55], [0.45, 0.49]],
            "o": [[0, 0], [0.46, 0.42], [0.53, 0.52], [0.25, 0.23]],
            "|": [[0.29], [0.62], [0.62], [0.59]],
            ".": [[0], [0], [0.48], [0.30]]
        ], rows: 4, box: 15, accuracy: 0.13)
    }

    private func check(_ measured: [Character: [[Double]]], rows: Int, box: CGFloat = 17, accuracy: Double) throws {
        let glyphs = MinimapGlyphs(scale: CGFloat(rows) / box)
        for (character, wanted) in measured {
            let glyph = try XCTUnwrap(glyph(character, glyphs, rows: rows), "\(character)")
            XCTAssertEqual(glyph.columns, wanted[0].count, "\(character)")
            for (index, ink) in wanted.flatMap({ $0 }).enumerated() where index < glyph.alpha.count {
                XCTAssertEqual(Double(glyph.alpha[index]) / 256, ink, accuracy: accuracy, "\(character), pixel \(index)")
            }
        }
        XCTAssertNil(glyph(" ", glyphs, rows: rows), "a space has no ink")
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

    /// One line of 100,000 characters: the colours of the strip came after many seconds, and their jobs took
    /// every thread, so that a click waited too.
    func test_colorsOfOneVeryLongLine_comeSoon() {
        let line = NSMutableString()
        while line.length < 100_000 { line.append("word **bold** `code` \u{7DE8} ") }
        let colors = MinimapSyntaxColors(), length = line.length
        colors.use(ThemeManager.shared.currentTheme)
        var isDone = false
        colors.onChange = { isDone = true }
        let start = Date()
        for part in 0..<8 {  // the strip asks again at each step of a scroll
            colors.forget()
            _ = colors.runs(for: part * 1_000..<(part * 1_000 + 40_000)) { _ in
                .init(start: 0, text: line.copy() as! String, opener: nil, language: "markdown")
            }
        }
        while !isDone, Date().timeIntervalSince(start) < 20 { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
        XCTAssertLessThan(Date().timeIntervalSince(start), 3)
        XCTAssertGreaterThan(colors.runs(for: 0..<length) { _ in nil }.count, 1_000)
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
