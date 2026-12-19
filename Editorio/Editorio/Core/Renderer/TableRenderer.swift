//
//  TableRenderer.swift
//  Editorio
//
//  Extracted from MarkdownRenderer.swift on 2026-09-16 (CONTRIBUTING.md, "File size limits": the
//  renderer is over its structural cap and may not grow).
//

import Cocoa

/// Renders a markdown table into an `NSAttributedString` using real AppKit
/// table layout (`NSTextTable` / `NSTextTableBlock`).
///
/// **Defect (2026-09-16, App Store user report):** *"if the window is narrower
/// than the lines of the cells. I need to make the window very big if I want to
/// display the tables. Other apps are able to display multi line cells."*
///
/// The previous implementation (`renderAlignedTable`) drew an ASCII-art grid:
/// it measured each column's widest cell in *characters*, padded every cell
/// with monospaced spaces, and emitted `┌─┬┐ / ├─┼┤ / └─┴┘` box-drawing
/// characters. Every row was therefore ONE physical line whose width was fixed
/// by the content, not by the window. The preview's text container has
/// `widthTracksTextView = true` and no horizontal scroller
/// (`PreviewViewController.setupTextView`), so an overwide row soft-wrapped at
/// whatever padding space happened to land at the container edge and the grid
/// visually disintegrated. The user's only escape was a very wide window.
///
/// **Fix:** hand column geometry to TextKit instead of pre-computing it.
/// Each cell becomes an `NSTextTableBlock` carried on its paragraph's
/// `textBlocks`, with a *percentage* width so the columns divide whatever
/// container width exists. TextKit then wraps each cell's text inside its own
/// column and grows the row's height, which is exactly the multi-line-cell
/// behaviour the user asked for and what Typora/Obsidian do. Borders and
/// padding come from the block, so no box-drawing characters are needed and
/// nothing in the output depends on a monospaced font any more.
///
/// Why percentage rather than absolute widths: absolute widths would have to be
/// recomputed on every window resize, which means re-rendering the whole
/// document from a resize handler — a main-thread cost on exactly the path
/// that froze the app on open in earlier versions. Percentages are resolved by the
/// layout manager at layout time, so one render survives every window width.
enum TableRenderer {

    /// A table row's cells, already rendered to attributed strings by the
    /// caller (so inline formatting — bold / italic / inline code / links —
    /// goes through the normal render pipeline).
    typealias Row = [NSAttributedString]

    /// Visual constants. Kept here rather than in the caller because they
    /// describe this renderer's grid, not the document's typography.
    private enum Metrics {
        /// Cell border thickness in points. 1 pt reads as a hairline at both
        /// 1x and 2x without the heaviness of a 2 pt rule.
        static let borderWidth: CGFloat = 1.0
        /// Inner padding between the border and the cell text.
        static let cellPadding: CGFloat = 6.0
    }

    /// Renders a table's already-extracted rows into `result`.
    ///
    /// - Parameters:
    ///   - headerRow: the header cells, or `nil` for a header-less table.
    ///   - bodyRows: the body rows, possibly ragged (short rows are padded
    ///     with empty cells so the grid stays rectangular).
    ///   - textColor: body cell foreground, applied only where the inline
    ///     pipeline left the colour unset.
    ///   - headerColor: header cell foreground.
    ///   - headerFont: font stamped over header cells to keep them bold.
    ///   - borderColor: themed hairline colour for cell borders.
    ///   - lineSpacing: the document's line spacing, applied inside cells.
    static func render(headerRow: Row?,
                       bodyRows: [Row],
                       to result: NSMutableAttributedString,
                       textColor: NSColor,
                       headerColor: NSColor,
                       headerFont: NSFont,
                       borderColor: NSColor,
                       lineSpacing: CGFloat) {
        let allRows: [Row] = (headerRow.map { [$0] } ?? []) + bodyRows
        guard !allRows.isEmpty else { return }

        // Widest row wins, so asymmetrically-formatted source still yields a
        // rectangular grid (matching the previous implementation's contract).
        let columnCount = allRows.map { $0.count }.max() ?? 0
        guard columnCount > 0 else { return }
        // A grid this large (a data dump: 500 columns × 2000 rows is a million
        // text blocks) never finishes laying out; it is shown as rows of text.
        guard columnCount <= Self.maxGridColumns, columnCount * allRows.count <= Self.maxGridCells else {
            appendPlainRows(allRows, hasHeader: headerRow != nil, to: result, textColor: textColor,
                            headerColor: headerColor, headerFont: headerFont)
            return
        }

        let table = NSTextTable()
        table.numberOfColumns = columnCount
        // .automaticLayoutAlgorithm lets TextKit distribute the container
        // width across columns and wrap inside each one. The fixed algorithm
        // would reintroduce the "row is as wide as its content" problem.
        table.layoutAlgorithm = .automaticLayoutAlgorithm
        // Collapsed borders share one hairline between adjacent cells, so the
        // grid reads as a single table rather than a strip of boxes.
        table.collapsesBorders = true
        // An empty cell must still draw its box, otherwise a table with a
        // blank cell shows a hole in the grid.
        table.hidesEmptyCells = false

        // Equal share per column. Cell text wraps inside its share, so a long
        // cell makes the row taller instead of making the table wider.
        let columnWidthPercentage = 100.0 / Double(columnCount)
        let hasHeader = headerRow != nil

        for (rowIndex, row) in allRows.enumerated() {
            let isHeader = hasHeader && rowIndex == 0
            for column in 0..<columnCount {
                let cell = column < row.count ? row[column] : NSAttributedString(string: "")
                appendCell(cell,
                           row: rowIndex,
                           column: column,
                           isHeader: isHeader,
                           table: table,
                           widthPercentage: columnWidthPercentage,
                           to: result,
                           textColor: textColor,
                           headerColor: headerColor,
                           headerFont: headerFont,
                           borderColor: borderColor,
                           lineSpacing: lineSpacing)
            }
        }
    }

    static let maxGridColumns = 64
    static let maxGridCells = 20_000

    /// One paragraph per row, cells separated by a pipe, header in bold.
    private static func appendPlainRows(_ rows: [Row], hasHeader: Bool, to result: NSMutableAttributedString,
                                        textColor: NSColor, headerColor: NSColor, headerFont: NSFont) {
        let separator = NSAttributedString(string: "  |  ", attributes: [.foregroundColor: textColor.withAlphaComponent(0.5)])
        for (index, row) in rows.enumerated() {
            let line = NSMutableAttributedString()
            for (column, cell) in row.enumerated() {
                if column > 0 { line.append(separator) }
                line.append(cell)
            }
            line.append(NSAttributedString(string: "\n"))
            let range = NSRange(location: 0, length: line.length)
            if hasHeader && index == 0 {
                line.addAttribute(.font, value: headerFont, range: range)
                line.addAttribute(.foregroundColor, value: headerColor, range: range)
            } else {
                applyDefaultForegroundColor(textColor, to: line, range: range)
            }
            result.append(line)
        }
    }

    // MARK: - Cell emission

    /// Appends one cell. Each cell is its own paragraph (terminated by `\n`)
    /// because `NSTextTableBlock` is applied through `NSParagraphStyle`, and a
    /// paragraph is the smallest unit a paragraph style can address.
    private static func appendCell(_ cell: NSAttributedString,
                                   row: Int,
                                   column: Int,
                                   isHeader: Bool,
                                   table: NSTextTable,
                                   widthPercentage: Double,
                                   to result: NSMutableAttributedString,
                                   textColor: NSColor,
                                   headerColor: NSColor,
                                   headerFont: NSFont,
                                   borderColor: NSColor,
                                   lineSpacing: CGFloat) {
        let block = NSTextTableBlock(table: table,
                                     startingRow: row,
                                     rowSpan: 1,
                                     startingColumn: column,
                                     columnSpan: 1)
        block.setValue(CGFloat(widthPercentage), type: .percentageValueType, for: .width)
        block.setWidth(Metrics.borderWidth, type: .absoluteValueType, for: .border)
        block.setWidth(Metrics.cellPadding, type: .absoluteValueType, for: .padding)
        block.setBorderColor(borderColor)

        let style = NSMutableParagraphStyle()
        style.textBlocks = [block]
        style.lineSpacing = lineSpacing
        // Cells must never inherit body indent — the block owns the geometry.
        style.headIndent = 0
        style.firstLineHeadIndent = 0
        // Word wrapping, not character wrapping: prose must break at word
        // boundaries (D-RC-1: `.byCharWrapping` split words mid-token, e.g.
        // "Escalatio / n Contact"). TextKit's word wrap already hard-breaks a
        // single unbreakable token wider than the column (a long URL, a hash)
        // as its built-in fallback, so the overflow guarantee is preserved.
        style.lineBreakMode = .byWordWrapping

        let cellOut = NSMutableAttributedString(attributedString: cell)
        // Terminating newline ends the cell's paragraph. It carries the same
        // paragraph style so an empty cell still resolves to its block.
        cellOut.append(NSAttributedString(string: "\n"))
        let fullRange = NSRange(location: 0, length: cellOut.length)

        cellOut.addAttribute(.paragraphStyle, value: style, range: fullRange)

        if isHeader {
            // Header keeps its bold weight and heading colour, which is the
            // header's visual separation from the body now that there is no
            // `├─┼─┤` divider line: bold + the collapsed border between row 0
            // and row 1 carry it.
            cellOut.addAttribute(.font, value: headerFont, range: fullRange)
            cellOut.addAttribute(.foregroundColor, value: headerColor, range: fullRange)
        } else {
            // Only fill in a colour where the inline pipeline did not set one
            // (links keep their own colour, inline code keeps its background).
            applyDefaultForegroundColor(textColor, to: cellOut, range: fullRange)
        }

        result.append(cellOut)
    }

    /// Stamps `color` only on the ranges that carry no foreground colour, so
    /// inline styling produced by the caller's render pipeline survives.
    private static func applyDefaultForegroundColor(_ color: NSColor,
                                                    to string: NSMutableAttributedString,
                                                    range: NSRange) {
        string.enumerateAttribute(.foregroundColor, in: range, options: []) { value, subrange, _ in
            if value == nil {
                string.addAttribute(.foregroundColor, value: color, range: subrange)
            }
        }
    }
}
