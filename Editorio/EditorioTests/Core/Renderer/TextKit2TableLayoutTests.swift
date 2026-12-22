//
//  TextKit2TableLayoutTests.swift
//  EditorioTests
//
//  Created on 2026-10-21. Tables in files above ~100 KB stacked as a list
//  of cells (TextKit 2 preview cannot lay out NSTextTable).
//

import XCTest
import Cocoa
@testable import Editorio

final class TextKit2TableLayoutTests: XCTestCase {

    override func setUp() {
        super.setUp()
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        MarkdownRenderer.invalidateCache()
    }

    override func tearDown() {
        MarkdownRenderer.invalidateCache()
        super.tearDown()
    }

    // MARK: - Tables in the TextKit 2 (large-file) preview

    private func tableBlockCount(_ s: NSAttributedString) -> Int {
        var count = 0
        s.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: s.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.textBlocks.first is NSTextTableBlock { count += 1 }
        }
        return count
    }

    func test_previewTextBackend_thresholdMatchesPreviewSwitch() {
        XCTAssertFalse(PreviewTextBackend.usesTextKit2(trimmedLength: 100_000))
        XCTAssertTrue(PreviewTextBackend.usesTextKit2(trimmedLength: 100_001))
        let atLimitPlusNewlines = NSAttributedString(string: String(repeating: "a", count: 100_000) + "\n\n")
        XCTAssertFalse(PreviewTextBackend.usesTextKit2(for: atLimitPlusNewlines), "trailing newlines are trimmed like the preview does")
    }

    /// Customer report: tables stack as a list of cells in files above ~100 KB.
    /// Small documents keep NSTextTable (TextKit 1 preview); large ones must not
    /// carry text blocks, which TextKit 2 cannot lay out.
    func test_render_table_usesTabbedRowsOnlyAboveTextKit2Threshold() {
        let table = "| Name | Value |\n|---|---|\n| alpha | 1 |\n| beta | 2 |\n"
        guard let small = MarkdownParser.parse(table),
              let large = MarkdownParser.parse(table + "\n" + String(repeating: "filler text line here.\n\n", count: 5_000)) else {
            return XCTFail("parse failed")
        }
        let smallOut = MarkdownRenderer.render(small)
        XCTAssertGreaterThan(tableBlockCount(smallOut), 0, "small documents keep the NSTextTable grid")

        let largeOut = MarkdownRenderer.render(large)
        XCTAssertTrue(PreviewTextBackend.usesTextKit2(for: largeOut))
        XCTAssertEqual(tableBlockCount(largeOut), 0, "no NSTextTable may reach the TextKit 2 preview")
        let text = largeOut.string
        XCTAssertTrue(text.contains("Name\tValue\t\n"), "header is one tab-aligned row. Got prefix: \(text.prefix(80).debugDescription)")
        XCTAssertTrue(text.contains("alpha\t1\t\n"))
        XCTAssertTrue(text.contains("beta\t2\t\n"))
        let rowStyle = largeOut.attribute(.paragraphStyle, at: (text as NSString).range(of: "alpha").location,
                                          effectiveRange: nil) as? NSParagraphStyle
        XCTAssertEqual(rowStyle?.tabStops.count, 2, "one tab stop per column")
    }

    func test_textKit2TableLayout_wrapsLongCellsInsideTheRowParagraph() {
        let doc = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 14)
        func cell(_ s: String) -> NSAttributedString { NSAttributedString(string: s, attributes: [.font: font]) }
        TableRenderer.render(headerRow: [cell("A"), cell("B")],
                             bodyRows: [[cell("x"), cell(String(repeating: "long words ", count: 80))], [cell("")]],
                             to: doc, textColor: .black, headerColor: .black, headerFont: font,
                             borderColor: .gray, lineSpacing: 0)
        doc.setAttributedString(TextKit2TableLayout.applying(to: doc))

        XCTAssertEqual(tableBlockCount(doc), 0)
        let rows = doc.string.split(separator: "\n", omittingEmptySubsequences: false).filter { !$0.isEmpty }
        XCTAssertEqual(rows.count, 3, "header + 2 body rows (ragged row padded), one paragraph each")
        XCTAssertTrue(rows[1].contains("\u{2028}"), "a long cell wraps with line separators, not new paragraphs")
        XCTAssertEqual(rows[2], "\t\t", "an empty / missing cell still occupies its column")
    }

    // MARK: - Wide tables (ticket #358: "the lines wrap around and the table headers and columns get all messed up")

    private func wideTable(columns: Int, cellText: (Int, Int) -> String) -> NSMutableAttributedString {
        let doc = NSMutableAttributedString()
        let font = NSFont.systemFont(ofSize: 14)
        func row(_ r: Int) -> [NSAttributedString] {
            (0..<columns).map { NSAttributedString(string: cellText(r, $0), attributes: [.font: font]) }
        }
        TableRenderer.render(headerRow: row(0), bodyRows: [row(1), row(2), row(3)], to: doc,
                             textColor: .black, headerColor: .black, headerFont: font,
                             borderColor: .gray, lineSpacing: 0)
        return TextKit2TableLayout.applying(to: doc)
    }

    /// Lays `content` out with TextKit 2 at `width`; per paragraph, the number of
    /// visual lines minus the hard (U+2028) line breaks it holds = soft wraps.
    private func softWrapsPerRow(_ content: NSAttributedString, width: CGFloat) -> [Int] {
        let storage = NSTextContentStorage()
        let manager = NSTextLayoutManager()
        storage.addTextLayoutManager(manager)
        manager.textContainer = NSTextContainer(size: CGSize(width: width, height: 0))
        storage.attributedString = content
        var wraps: [Int] = []
        manager.enumerateTextLayoutFragments(from: manager.documentRange.location, options: [.ensuresLayout]) { fragment in
            guard let paragraph = fragment.textElement as? NSTextParagraph else { return true }
            let hard = paragraph.attributedString.string.filter { $0 == "\u{2028}" }.count
            wraps.append(fragment.textLineFragments.filter { $0.characterRange.length > 0 }.count - 1 - hard)
            return true
        }
        return wraps
    }

    /// A row that soft-wraps restarts at x = 0, so its cells land under the
    /// wrong headers. Every row must stay on its own tab-aligned lines, however
    /// narrow the preview is.
    func test_wideTable_rowsNeverSoftWrap_inNarrowPreview() {
        let table = wideTable(columns: 6) { row, column in "row \(row) column \(column) value" }
        let wraps = softWrapsPerRow(table, width: 320)
        XCTAssertEqual(wraps.count, 4, "header + 3 body rows")
        XCTAssertEqual(wraps, Array(repeating: 0, count: 4), "no row may soft-wrap; got \(wraps)")
    }

    /// Many columns: the minimum column width used to push the row past the
    /// width the table is fitted into, so even a wide window wrapped the rows.
    func test_wideTable_manyColumns_fitTheTargetWidth() {
        let table = wideTable(columns: 16) { _, column in "c\(column)" }
        let style = table.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let lastStop = style?.tabStops.last?.location ?? .infinity
        XCTAssertLessThanOrEqual(lastStop, TextKit2TableLayout.targetWidth,
                                 "16 columns must fit the target width; last tab stop at \(lastStop)")
        XCTAssertEqual(softWrapsPerRow(table, width: TextKit2TableLayout.targetWidth + 40), [0, 0, 0, 0])
    }

    func test_trimmedLength_keepsTheLastLineOfACodeBlock() throws {
        let document = try MarkdownDocument(type: MarkdownDocument.markdownTypeName)
        try document.read(from: Data("text\n\n```\ncode\n```\n".utf8), ofType: MarkdownDocument.markdownTypeName)
        let rendered = try XCTUnwrap(document.renderedContent)
        let kept = (rendered.string as NSString).substring(to: PreviewTextBackend.trimmedLength(of: rendered))
        XCTAssertTrue(kept.contains("code\n"), kept.debugDescription)
    }

    func test_trimmedLength_dropsOnlyTrailingLineBreaks() {
        let cases: [(String, Int)] = [("", 0), ("\n", 0), ("\r\n\n", 0), ("a", 1), ("a\n\r", 1), ("a \n", 2), ("\na", 2), ("a\u{2028}\n", 2)]
        for (text, expected) in cases {
            XCTAssertEqual(PreviewTextBackend.trimmedLength(of: NSAttributedString(string: text)), expected, "\(text.debugDescription)")
        }
    }
}
