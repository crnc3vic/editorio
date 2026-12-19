//
//  TableRendererTests.swift
//  Editorio Tests
//
//  Extracted from MarkdownRendererTests.swift on 2026-09-16: that file is over
//  its structural cap (CONTRIBUTING.md, "File size limits") and may not grow, and the table contract
//  is a cohesive unit worth its own suite.
//

import XCTest
import Cocoa
@testable import Editorio

final class TableRendererTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MarkdownRenderer.invalidateCache()
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        MarkdownRenderer.invalidateCache()
    }

    override func tearDown() {
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        MarkdownRenderer.invalidateCache()
        super.tearDown()
    }

    // MARK: - Helpers

    /// Creates a simple text AST node.
    private func textNode(_ text: String) -> MarkdownAST {
        var content = MarkdownContent()
        content.literal = text
        return MarkdownAST(type: .text, content: content)
    }

    // MARK: - Legacy smoke test (kept: cheapest possible "cells survive" check)

    func test_render_table_rendersTableContent() {
        // Given
        let headerCell1 = MarkdownAST(type: .tableCell, children: [textNode("H1")])
        let headerCell2 = MarkdownAST(type: .tableCell, children: [textNode("H2")])
        let headerRow = MarkdownAST(type: .tableHeader, children: [headerCell1, headerCell2])
        
        let dataCell1 = MarkdownAST(type: .tableCell, children: [textNode("D1")])
        let dataCell2 = MarkdownAST(type: .tableCell, children: [textNode("D2")])
        let dataRow = MarkdownAST(type: .tableRow, children: [dataCell1, dataCell2])
        
        let table = MarkdownAST(type: .table, children: [headerRow, dataRow])
        let document = MarkdownAST(type: .document, children: [table])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("H1"))
        XCTAssertTrue(result.string.contains("H2"))
        XCTAssertTrue(result.string.contains("D1"))
        XCTAssertTrue(result.string.contains("D2"))
    }

    // MARK: - Table Rendering Tests
    //
    // **2026-09-16 — table renderer rewrite #2 (real AppKit table layout).**
    //
    // History. The 2026-05-26 renderer drew an ASCII-art grid: it measured
    // each column's widest cell in CHARACTERS, padded every cell with
    // monospaced spaces, and emitted box-drawing characters (`│ ┌ ┐ └ ┘ ├ ┤`).
    // That made column alignment exact but made every row exactly ONE physical
    // line whose width was dictated by content. The preview container tracks
    // the text view's width and has no horizontal scroller
    // (`PreviewViewController.setupTextView`), so a table wider than the window
    // soft-wrapped at an arbitrary padding space and the grid fell apart.
    // An App Store user reported it as: *"if the window is narrower than the
    // lines of the cells. I need to make the window very big if I want to
    // display the tables. Other apps are able to display multi line cells."*
    //
    // The current renderer (`TableRenderer`) hands column geometry to TextKit:
    // one `NSTextTableBlock` per cell, carried on the cell paragraph's
    // `textBlocks`, with a percentage width. TextKit wraps cell text inside its
    // own column and grows the row height instead.
    //
    // These tests therefore assert the NEW contract — cell text present and in
    // order, one block per cell at the right row/column, correct column count,
    // bold header — plus the regression guard the old suite never had: that
    // long cell content WRAPS instead of producing one overlong line. The old
    // box-drawing / monospace / character-position assertions described the
    // previous implementation and were invalidated by design, not deleted.

    /// Collects every `NSTextTableBlock` in `rendered` with the substring it
    /// covers, so tests can assert cell identity without depending on padding.
    private func tableBlocks(in rendered: NSAttributedString)
        -> [(row: Int, column: Int, text: String)] {
        var blocks: [(row: Int, column: Int, text: String)] = []
        let ns = rendered.string as NSString
        rendered.enumerateAttribute(.paragraphStyle,
                                    in: NSRange(location: 0, length: rendered.length),
                                    options: []) { value, range, _ in
            guard let style = value as? NSParagraphStyle,
                  let block = style.textBlocks.first as? NSTextTableBlock else { return }
            let text = ns.substring(with: range).trimmingCharacters(in: .newlines)
            blocks.append((block.startingRow, block.startingColumn, text))
        }
        return blocks
    }

    /// The `NSTextTable` the first cell belongs to, or nil if none was emitted.
    private func firstTable(in rendered: NSAttributedString) -> NSTextTable? {
        var found: NSTextTable?
        rendered.enumerateAttribute(.paragraphStyle,
                                    in: NSRange(location: 0, length: rendered.length),
                                    options: []) { value, _, stop in
            if let style = value as? NSParagraphStyle,
               let block = style.textBlocks.first as? NSTextTableBlock {
                found = block.table
                stop.pointee = true
            }
        }
        return found
    }

    /// Lays `rendered` out in a container of `width` and reports the widest
    /// line fragment produced. This is the only honest way to ask "would this
    /// overflow the window?" — it measures real TextKit geometry rather than
    /// counting characters.
    private func widestLineFragment(in rendered: NSAttributedString,
                                    containerWidth: CGFloat) -> CGFloat {
        let storage = NSTextStorage(attributedString: rendered)
        let container = NSTextContainer(size: NSSize(width: containerWidth,
                                                    height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)

        var widest: CGFloat = 0
        var glyphIndex = 0
        while glyphIndex < layoutManager.numberOfGlyphs {
            var effective = NSRange()
            let rect = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex,
                                                          effectiveRange: &effective)
            widest = max(widest, rect.maxX)
            glyphIndex = NSMaxRange(effective)
            if effective.length == 0 { break }
        }
        return widest
    }

    /// Builds a table AST: first row is the header, the rest are body rows.
    private func tableNode(_ rows: [[String]]) -> MarkdownAST {
        var children: [MarkdownAST] = []
        for (index, row) in rows.enumerated() {
            let cells = row.map { MarkdownAST(type: .tableCell, children: [textNode($0)]) }
            children.append(MarkdownAST(type: index == 0 ? .tableHeader : .tableRow,
                                        children: cells))
        }
        return MarkdownAST(type: .table, children: children)
    }

    func test_render_table_emitsOneTextTableBlockPerCell() {
        // Given — 2 columns × (1 header + 1 body) = 4 cells.
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["H1", "H2"], ["D1", "D2"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — every cell is its own table block at the right coordinates.
        // This is what replaces the old "pipes are present" assertion: the
        // grid is now structural, not textual.
        let blocks = tableBlocks(in: result)
        XCTAssertEqual(blocks.count, 4,
                       "Each of the 4 cells must carry exactly one NSTextTableBlock")
        XCTAssertEqual(blocks.map { "r\($0.row)c\($0.column)=\($0.text)" },
                       ["r0c0=H1", "r0c1=H2", "r1c0=D1", "r1c1=D2"],
                       "Blocks must map cell text to the correct row/column, in document order")
    }

    func test_render_table_setsNumberOfColumnsOnSharedTable() {
        // Given — a 3-column table.
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["A", "B", "C"], ["1", "2", "3"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — one shared NSTextTable declaring 3 columns. If this is wrong
        // the automatic layout algorithm divides the width incorrectly and
        // columns overlap.
        guard let table = firstTable(in: result) else {
            XCTFail("Table must emit at least one NSTextTableBlock")
            return
        }
        XCTAssertEqual(table.numberOfColumns, 3, "numberOfColumns must match the widest row")
        XCTAssertTrue(table.collapsesBorders, "Adjacent cells must share one hairline border")
        XCTAssertFalse(table.hidesEmptyCells, "An empty cell must still draw its box")
    }

    func test_render_table_rendersAllCellTextInOrder() {
        // Given
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["Name", "Email"],
                                                         ["Alice", "alice@example.com"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — no cell content is lost by the layout change, and reading
        // order (which is what copy/paste and VoiceOver follow) is row-major.
        let plain = result.string
        for expected in ["Name", "Email", "Alice", "alice@example.com"] {
            XCTAssertTrue(plain.contains(expected), "Cell text '\(expected)' must be rendered")
        }
        let ns = plain as NSString
        XCTAssertLessThan(ns.range(of: "Name").location, ns.range(of: "Email").location,
                          "Header cells must appear in column order")
        XCTAssertLessThan(ns.range(of: "Email").location, ns.range(of: "Alice").location,
                          "Header row must precede the body row")
    }

    func test_render_table_headerCellsAreBold() {
        // Given
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["Header"], ["Body"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — the header's visual separation from the body is now carried by
        // weight + the collapsed border (there is no `├─┤` divider line), so
        // bold is load-bearing rather than decorative.
        let headerRange = (result.string as NSString).range(of: "Header")
        let bodyRange = (result.string as NSString).range(of: "Body")
        guard headerRange.location != NSNotFound, bodyRange.location != NSNotFound else {
            XCTFail("Header and body text must both be rendered")
            return
        }
        let headerFont = result.attributes(at: headerRange.location,
                                           effectiveRange: nil)[.font] as? NSFont
        let bodyFont = result.attributes(at: bodyRange.location,
                                         effectiveRange: nil)[.font] as? NSFont
        XCTAssertTrue(headerFont?.fontDescriptor.symbolicTraits.contains(.bold) ?? false,
                      "Header cell must be bold (font was \(headerFont?.fontName ?? "nil"))")
        XCTAssertFalse(bodyFont?.fontDescriptor.symbolicTraits.contains(.bold) ?? true,
                       "Body cell must not be bold")
    }

    func test_render_table_cellBordersUseThemedSubtleColor() {
        // Given
        let document = MarkdownAST(type: .document, children: [tableNode([["X"], ["Y"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — the border keeps the subdued-but-visible weight the old pipe
        // glyphs had (textColor at < 1.0 alpha), so the grid does not shout.
        let blocks = result.attribute(.paragraphStyle, at: 0, effectiveRange: nil)
        guard let style = blocks as? NSParagraphStyle,
              let block = style.textBlocks.first as? NSTextTableBlock,
              let border = block.borderColor(for: .minX) else {
            XCTFail("Cell block must set a border colour")
            return
        }
        var alpha: CGFloat = 1.0
        border.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertLessThanOrEqual(alpha, 0.85, "Border must be slightly subdued (alpha ≤ 0.85)")
        XCTAssertGreaterThan(alpha, 0.4, "Border must still be clearly visible (alpha > 0.4)")
        // Widths are queried per edge: the renderer sets them for all edges at
        // once, so any single edge proves the layer is configured.
        XCTAssertGreaterThan(block.width(for: .border, edge: .minX), 0,
                             "Cell must draw a border")
        XCTAssertGreaterThan(block.width(for: .padding, edge: .minX), 0,
                             "Cell text must be inset from its border")
    }

    // MARK: The actual user-reported regression guard

    func test_render_table_longCellContent_wrapsInsteadOfOverflowing() {
        // Given — a table whose cells are far wider than any sane window. The
        // OLD renderer emitted each of these rows as ONE physical line, so the
        // user had to enlarge the window to read the table at all.
        let longA = "This is a deliberately long cell value that must wrap onto " +
                    "several lines rather than forcing its row to be one enormous line."
        let longB = "Another long cell, in the second column, also needing multiple lines " +
                    "to render at a normal window width."
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["Column one", "Column two"],
                                                         [longA, longB]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — laid out in a NARROW container, no line fragment may exceed
        // the container width. That is the precise definition of "the table
        // fits the window", and it is what the old implementation violated.
        let narrowWidth: CGFloat = 320
        let widest = widestLineFragment(in: result, containerWidth: narrowWidth)
        XCTAssertLessThanOrEqual(widest, narrowWidth + 1.0,
                                 "No rendered line may exceed the container width " +
                                 "(widest fragment \(widest) > container \(narrowWidth)) — " +
                                 "cells must wrap, not overflow (user report 2026-09-16)")

        // And the content genuinely wrapped rather than being truncated: a
        // narrow container must produce MORE line fragments than a wide one.
        let fragmentsNarrow = lineFragmentCount(in: result, containerWidth: narrowWidth)
        let fragmentsWide = lineFragmentCount(in: result, containerWidth: 1400)
        XCTAssertGreaterThan(fragmentsNarrow, fragmentsWide,
                             "Narrowing the container must wrap cells into more lines " +
                             "(narrow \(fragmentsNarrow) vs wide \(fragmentsWide))")
    }

    func test_render_table_unbreakableLongToken_staysInsideContainer() {
        // Given — a single unbreakable token (a long hash / URL-like string)
        // wider than its column. Word wrapping cannot help here; only
        // character wrapping keeps it inside the cell.
        let hash = String(repeating: "a1b2c3d4", count: 20)
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["Hash", "Note"], [hash, "ok"]])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then
        let narrowWidth: CGFloat = 300
        let widest = widestLineFragment(in: result, containerWidth: narrowWidth)
        XCTAssertLessThanOrEqual(widest, narrowWidth + 1.0,
                                 "An unbreakable token must be character-wrapped inside its " +
                                 "cell (widest fragment \(widest) > container \(narrowWidth))")
    }

    func test_render_table_proseWrapsAtWordBoundaries_notMidWord() {
        // D-RC-1 (2026-09-16 RC sweep): `.byCharWrapping` split prose mid-word
        // ("Escalatio / n Contact"). Cells must use word wrapping; TextKit's
        // built-in fallback still hard-breaks single unbreakable tokens (see
        // test_render_table_unbreakableLongToken_staysInsideContainer).
        let prose = "Escalation Contact References must wrap between words " +
                    "when the column is narrow"
        let document = MarkdownAST(type: .document,
                                   children: [tableNode([["Header", "Notes"],
                                                         [prose, "ok"]])])

        let result = MarkdownRenderer.render(document)

        // The paragraph style applied to every table cell must be word wrap.
        var sawTableCellStyle = false
        result.enumerateAttribute(.paragraphStyle,
                                  in: NSRange(location: 0, length: result.length)) { value, _, _ in
            guard let style = value as? NSParagraphStyle,
                  !style.textBlocks.isEmpty else { return }
            sawTableCellStyle = true
            XCTAssertEqual(style.lineBreakMode, .byWordWrapping,
                           "Table cells must wrap at word boundaries, not mid-word (D-RC-1)")
        }
        XCTAssertTrue(sawTableCellStyle, "Expected at least one table-cell paragraph style")
    }

    func test_render_table_raggedRows_stillProduceRectangularGrid() {
        // Given — a body row with fewer cells than the header. The renderer
        // pads it so the grid stays rectangular; a missing block would leave
        // a hole in the table geometry.
        let header = MarkdownAST(type: .tableHeader, children: [
            MarkdownAST(type: .tableCell, children: [textNode("A")]),
            MarkdownAST(type: .tableCell, children: [textNode("B")]),
            MarkdownAST(type: .tableCell, children: [textNode("C")])
        ])
        let shortRow = MarkdownAST(type: .tableRow, children: [
            MarkdownAST(type: .tableCell, children: [textNode("only")])
        ])
        let document = MarkdownAST(type: .document,
                                   children: [MarkdownAST(type: .table,
                                                          children: [header, shortRow])])

        // When
        let result = MarkdownRenderer.render(document)

        // Then — 2 rows × 3 columns = 6 blocks, and the table still declares 3.
        let blocks = tableBlocks(in: result)
        XCTAssertEqual(blocks.count, 6,
                       "A ragged row must be padded to the full column count")
        XCTAssertEqual(firstTable(in: result)?.numberOfColumns, 3)
        XCTAssertEqual(Set(blocks.map { $0.column }), Set([0, 1, 2]),
                       "Every column index must be represented")
    }

    func test_render_table_emptyTable_rendersNothing() {
        // Given — a table node with no rows (malformed AST).
        let document = MarkdownAST(type: .document,
                                   children: [MarkdownAST(type: .table, children: [])])

        // When / Then — must not crash and must not emit stray blocks.
        let result = MarkdownRenderer.render(document)
        XCTAssertTrue(tableBlocks(in: result).isEmpty,
                      "An empty table must not emit table blocks")
    }

    /// Number of line fragments produced at `containerWidth` — a direct proxy
    /// for "how many visual lines did this table need".
    private func lineFragmentCount(in rendered: NSAttributedString,
                                   containerWidth: CGFloat) -> Int {
        let storage = NSTextStorage(attributedString: rendered)
        let container = NSTextContainer(size: NSSize(width: containerWidth,
                                                    height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = 0
        let layoutManager = NSLayoutManager()
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        layoutManager.ensureLayout(for: container)

        var count = 0
        var glyphIndex = 0
        while glyphIndex < layoutManager.numberOfGlyphs {
            var effective = NSRange()
            _ = layoutManager.lineFragmentUsedRect(forGlyphAt: glyphIndex,
                                                   effectiveRange: &effective)
            count += 1
            glyphIndex = NSMaxRange(effective)
            if effective.length == 0 { break }
        }
        return count
    }
}
