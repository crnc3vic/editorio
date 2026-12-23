//
//  TextKit2TableLayout.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  WHY THIS FILE EXISTS
//  --------------------
//  Customer report: tables render as a grid in small files but as a stacked
//  list of cells once the file passes ~100 KB ("at 100,001 bytes it still
//  renders, at 101,200 bytes it does not").
//
//  Cause: `TableRenderer` (5.7) emits real `NSTextTable` blocks. Above
//  `PreviewTextBackend.textKit2Threshold` rendered characters the preview is
//  an EditorTextView, which is TextKit 2, and TextKit 2 ignores
//  `NSParagraphStyle.textBlocks`: every cell paragraph lays out full-width,
//  one under the other.
//
//  Fix: for content headed to the TextKit 2 backend, each table is rewritten
//  in a form TextKit 2 lays out natively: one paragraph per row, cells at
//  tab stops whose positions come from the measured column widths, and cell
//  text wrapped by CoreText to its column width (continuation lines are
//  joined with U+2028 so they stay inside the row's paragraph and keep its
//  tab stops). Header and alternate rows get a subtle background so the rows
//  read as a grid. Runs inside `MarkdownRenderer.render`, i.e. on the
//  document's background render queue, never on the main thread.
//

import Cocoa

/// Which text system the preview uses for a rendered document.
enum PreviewTextBackend {
    /// Rendered characters (trailing newlines excluded) above which the
    /// preview switches from NSTextView (TextKit 1) to EditorTextView (TextKit 2).
    static let textKit2Threshold = 100_000

    static func usesTextKit2(trimmedLength: Int) -> Bool { trimmedLength > textKit2Threshold }

    /// Whether TextKit 1 must lay out all of `text` and not only the part in sight: macOS 15 never comes
    /// back from a partial layout of a text with many emoji in a tall window. All of it is slower at each new width.
    static func needsWholeLayout(_ text: String) -> Bool { text.unicodeScalars.contains { $0.value > 0xFFFF || $0.value == 0xFE0F } }

    /// Same trimming `PreviewViewController.displayContent` applies, so both
    /// sides agree on which backend a render is for.
    static func usesTextKit2(for content: NSAttributedString) -> Bool {
        usesTextKit2(trimmedLength: trimmedLength(of: content))
    }

    /// Length of `content` without its trailing newlines (LF / CR): the
    /// renderer's last block can leave one, which would show as an empty row.
    /// A painted one belongs to a code block: without it the block's last line loses its background.
    static func trimmedLength(of content: NSAttributedString) -> Int {
        let str = content.string as NSString
        var end = str.length
        while end > 0, str.character(at: end - 1) == 0x0A || str.character(at: end - 1) == 0x0D,
              content.attribute(.backgroundColor, at: end - 1, effectiveRange: nil) == nil { end -= 1 }
        return end
    }
}

/// Rewrites `NSTextTable` cell paragraphs into TextKit-2-compatible rows.
enum TextKit2TableLayout {

    /// Width every large-file table is fitted into (see `Metrics`).
    static var targetWidth: CGFloat { Metrics.targetWidth }

    private enum Metrics {
        /// Width the table is fitted into. A typical preview column; a wider
        /// window leaves the table at this width. Rows never soft-wrap (a
        /// wrapped row restarts at x = 0 and misaligns every column, ticket
        /// #358): a narrower preview clips the right edge of the table instead.
        static let targetWidth: CGFloat = 640
        static let columnGap: CGFloat = 18
        static let minColumnWidth: CGFloat = 48
        static let headerShade: CGFloat = 0.14
        static let stripeShade: CGFloat = 0.05
    }

    private struct Cell {
        let row: Int
        let column: Int
        let block: NSTextTableBlock
        var range: NSRange
    }

    private struct Table {
        let table: NSTextTable
        var range: NSRange
        var cells: [Cell]
    }

    /// One pass to find the tables, one pass to rebuild: in-place
    /// replacement per table is O(document) each, quadratic over many tables.
    /// Returns `result` itself when it has no tables, else the rebuilt copy:
    /// copying that back into `result` would hold a third full copy of the
    /// document at peak (+80 MB measured on 8mb-mixed, RC perf gate 6fd687c).
    static func applying(to result: NSMutableAttributedString) -> NSMutableAttributedString {
        let tables = findTables(in: result)
        guard !tables.isEmpty else { return result }
        let chars = result.mutableString  // no copy; `result.string` would copy per call
        let rebuilt = NSMutableAttributedString()
        var cursor = 0
        // A pool per table: the render queue drains only when the whole render
        // ends, so per-cell substrings and CoreText typesetters would otherwise
        // pile up (+140 MB peak on 8mb-mixed, RC 01643b3 perf re-check).
        for table in tables { autoreleasepool {
            rebuilt.append(result.attributedSubstring(from: NSRange(location: cursor, length: table.range.location - cursor)))
            let base = result.attributes(at: table.range.location, effectiveRange: nil)
            let cells = table.cells.map { cell -> (Cell, NSAttributedString) in
                var text = cell.range
                if text.length > 0, chars.character(at: NSMaxRange(text) - 1) == 0x0A { text.length -= 1 }
                return (cell, result.attributedSubstring(from: text))
            }
            rebuilt.append(layout(cells, base: base))
            cursor = NSMaxRange(table.range)
        } }
        rebuilt.append(result.attributedSubstring(from: NSRange(location: cursor, length: result.length - cursor)))
        return rebuilt
    }

    /// Each cell paragraph carries its own `NSTextTableBlock`; attribute runs
    /// may split a cell (bold, links, inline code) but never merge two cells,
    /// because blocks of different cells differ in row or column.
    private static func findTables(in result: NSAttributedString) -> [Table] {
        var tables: [Table] = []
        let full = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.paragraphStyle, in: full, options: []) { value, range, _ in
            guard let block = (value as? NSParagraphStyle)?.textBlocks.first as? NSTextTableBlock else { return }
            if var table = tables.last, table.table === block.table, NSMaxRange(table.range) == range.location {
                table.range.length += range.length
                if let last = table.cells.last, last.block === block {
                    table.cells[table.cells.count - 1].range.length += range.length
                } else {
                    table.cells.append(Cell(row: block.startingRow, column: block.startingColumn, block: block, range: range))
                }
                tables[tables.count - 1] = table
            } else {
                let cell = Cell(row: block.startingRow, column: block.startingColumn, block: block, range: range)
                tables.append(Table(table: block.table, range: range, cells: [cell]))
            }
        }
        return tables
    }

    private static func layout(_ cells: [(Cell, NSAttributedString)],
                               base: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let columns = (cells.map { $0.0.column }.max() ?? 0) + 1
        let natural = cells.map { CGFloat(CTLineGetTypographicBounds(CTLineCreateWithAttributedString($0.1), nil, nil, nil)) }
        let gap = columnGap(columns)
        let widths = columnWidths(cells.map { $0.0.column }, natural: natural, columns: columns, gap: gap)
        let rows = Dictionary(grouping: cells.indices, by: { cells[$0].0.row }).sorted { $0.key < $1.key }
        let shade = shadeColor(base)
        // One style and two colours per table, shared by every row: a fresh
        // object per row costs an attribute dictionary per row.
        let style = rowStyle(widths, gap: gap)
        let header = shade.withAlphaComponent(Metrics.headerShade), stripe = shade.withAlphaComponent(Metrics.stripeShade)
        let out = NSMutableAttributedString()
        for (index, entry) in rows.enumerated() {
            var lines = Array(repeating: [NSAttributedString](), count: columns)
            for i in entry.value {
                let column = cells[i].0.column
                lines[column] = wrap(cells[i].1, natural: natural[i], width: widths[column])
            }
            let height = max(lines.map(\.count).max() ?? 1, 1)
            let row = NSMutableAttributedString()
            for line in 0..<height {
                if line > 0 { row.append(NSAttributedString(string: "\u{2028}", attributes: base)) }
                for column in 0..<columns {
                    if line < lines[column].count { row.append(lines[column][line]) }
                    row.append(NSAttributedString(string: "\t", attributes: base))
                }
            }
            row.append(NSAttributedString(string: "\n", attributes: base))
            let all = NSRange(location: 0, length: row.length)
            row.addAttribute(.paragraphStyle, value: style, range: all)
            if let fill = index == 0 ? header : (index % 2 == 0 ? stripe : nil) { row.addAttribute(.backgroundColor, value: fill, range: all) }
            out.append(row)
        }
        return out
    }

    /// Many columns shrink the gap (at most a quarter of the target width
    /// goes to gaps) so the minimum widths alone cannot overflow the target.
    private static func columnGap(_ columns: Int) -> CGFloat {
        min(Metrics.columnGap, floor(Metrics.targetWidth / 4 / CGFloat(columns)))
    }

    /// Natural single-line width per column, fitted into `targetWidth`:
    /// columns narrower than a fair share keep their width, the rest split
    /// what is left in proportion to their natural width.
    /// The result always sums to at most `targetWidth` minus the gaps (each
    /// cell, the last one included, ends at a tab stop one gap past it).
    private static func columnWidths(_ cellColumns: [Int], natural cellWidths: [CGFloat], columns: Int, gap: CGFloat) -> [CGFloat] {
        let available = Metrics.targetWidth - gap * CGFloat(columns)
        let minWidth = min(Metrics.minColumnWidth, floor(available / CGFloat(columns)))
        var natural = Array(repeating: minWidth, count: columns)
        for (column, width) in zip(cellColumns, cellWidths) { natural[column] = max(natural[column], ceil(width)) }
        guard natural.reduce(0, +) > available else { return natural }
        let fair = available / CGFloat(columns)
        let narrowTotal = natural.filter { $0 <= fair }.reduce(0, +)
        let wideTotal = natural.filter { $0 > fair }.reduce(0, +)
        let remaining = max(available - narrowTotal, 0)
        let fitted = natural.map { $0 <= fair ? $0 : max(minWidth, floor(remaining * $0 / wideTotal)) }
        // `max(minWidth, …)` can lift a thin wide column over its share.
        let total = fitted.reduce(0, +)
        return total <= available ? fitted : fitted.map { max(1, floor($0 * available / total)) }
    }

    /// CoreText line breaking at `width`; a single token wider than the
    /// column falls back to a cluster break so it can never push the next
    /// cell past its tab stop.
    private static func wrap(_ text: NSAttributedString, natural: CGFloat, width: CGFloat) -> [NSAttributedString] {
        let clean = NSMutableAttributedString(attributedString: text)
        clean.removeAttribute(.paragraphStyle, range: NSRange(location: 0, length: clean.length))
        clean.mutableString.replaceOccurrences(of: "\u{2028}", with: " ", range: NSRange(location: 0, length: clean.length))
        guard clean.length > 0 else { return [] }
        if natural <= width { return [clean] }
        let typesetter = CTTypesetterCreateWithAttributedString(clean)
        var lines: [NSAttributedString] = []
        var start = 0
        while start < clean.length {
            var count = CTTypesetterSuggestLineBreak(typesetter, start, Double(width))
            let probe = CTTypesetterCreateLine(typesetter, CFRange(location: start, length: count))
            if CGFloat(CTLineGetTypographicBounds(probe, nil, nil, nil)) - CGFloat(CTLineGetTrailingWhitespaceWidth(probe)) > width {
                count = CTTypesetterSuggestClusterBreak(typesetter, start, Double(width))
            }
            count = max(count, 1)
            lines.append(clean.attributedSubstring(from: NSRange(location: start, length: count)))
            start += count
        }
        return lines
    }

    private static func rowStyle(_ widths: [CGFloat], gap: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        var x: CGFloat = 0
        style.tabStops = widths.map { width in
            x += width + gap
            return NSTextTab(textAlignment: .left, location: x)
        }
        style.defaultTabInterval = gap
        style.paragraphSpacingBefore = 2
        style.paragraphSpacing = 2
        // Cells are already wrapped to their columns (`wrap`); the row itself
        // must never soft-wrap, or its cells land under the wrong headers.
        style.lineBreakMode = .byClipping
        return style
    }

    /// The table's themed hairline colour (set by `TableRenderer`), used as
    /// the stripe base so stripes follow light and dark themes.
    private static func shadeColor(_ base: [NSAttributedString.Key: Any]) -> NSColor {
        let style = base[.paragraphStyle] as? NSParagraphStyle
        return (style?.textBlocks.first as? NSTextTableBlock)?.borderColor(for: .minX) ?? .gray
    }
}
