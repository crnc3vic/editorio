//
//  SourceMinimapRows.swift
//  Editorio
//
//  The characters of the rows that the strip shows, placed as the editor places
//  them. Rows are kept while they stay on the strip: a scroll adds a few at one end.
//

import AppKit

final class SourceMinimapRows {
    struct Item {
        /// Points from the start of the row.
        let x: Float
        /// UTF-16 offset from the start of the row.
        let offset: Int32
        let glyph: Int32
    }

    struct Row {
        let start: MinimapRowIndex.Mark
        let utf16End: Int
        let items: [Item]
        /// Where the text of the row ends, in points.
        let end: CGFloat
        /// The row ends with its line: a selection of it goes on to the edge.
        let endsLine: Bool

        /// The place of a character, in points.
        func x(of utf16: Int) -> CGFloat {
            let offset = Int32(utf16 - start.utf16)
            return items.first { $0.offset >= offset }.map { CGFloat($0.x) } ?? end
        }
    }

    private let glyphs: MinimapGlyphs
    private let wrap: MinimapWrap
    private let baseline: CGFloat
    private let rowPixels: Int
    private var palette: [MinimapGlyph] = []
    private var ascii: [Int32]
    private var simple: [UInt32: Int32] = [:]
    private var shaped: [ShapedKey: Int32] = [:]
    private var rows: [Int: Row] = [:]
    private static let blank: Int32 = -1

    private struct ShapedKey: Hashable { let font: ObjectIdentifier, glyph: CGGlyph }

    init(wrap: MinimapWrap, rowPixels: Int) {
        self.wrap = wrap
        self.rowPixels = rowPixels
        // The glyph fills its row: the box of the font is as high as the row, whatever the editor adds or takes.
        baseline = CTFontGetAscent(wrap.font)
        glyphs = MinimapGlyphs(scale: CGFloat(rowPixels) / max(1, baseline.rounded(.up) + CTFontGetDescent(wrap.font).rounded(.up)))
        ascii = []
        ascii = (0..<128).map { place(UInt32($0)) }
    }

    func glyph(_ index: Int32) -> MinimapGlyph { palette[Int(index)] }

    /// The text has changed.
    func forget() { rows = [:] }

    func load(_ range: Range<Int>, of index: MinimapRowIndex, in text: MinimapText) -> [Row] {
        if !range.allSatisfy({ rows[$0] != nil }) {
            let starts = index.starts(of: range, in: text)
            var next: [Int: Row] = [:]
            for (start, end) in zip(starts, starts.dropFirst()) {
                next[start.row] = rows[start.row] ?? row(from: start, to: end, in: text)
            }
            rows = next
        }
        return range.compactMap { rows[$0] }
    }

    // MARK: - One row

    private func row(from start: MinimapRowIndex.Mark, to end: MinimapRowIndex.Mark, in text: MinimapText) -> Row {
        let string = text.string(start.unit..<end.unit)
        var items: [Item] = []
        items.reserveCapacity(end.unit - start.unit)
        var x = 0.0, offset = 0, endsLine = false
        var advance = MinimapRowWalk.Advance()
        for scalar in string.unicodeScalars {
            let value = scalar.value
            let kind = value < 0x80 ? MinimapLineBreaks.ascii[Int(value)] : wrap.table.lineBreakClass(value)
            if kind == .complex || value == 0x200D { return shapedRow(string, start, end) }
            if value == 0x09 {
                x += wrap.tabWidth - x.truncatingRemainder(dividingBy: wrap.tabWidth)
            } else if value < 0x20 || value == 0x85 || value == 0x2028 || value == 0x2029 {
                endsLine = endsLine || value == 0x0A || value == 0x0D || value >= 0x85
            } else if let width = advance.width(of: value, kind, in: wrap.table) {
                let glyph = value < 0x80 ? ascii[Int(value)] : placeOnce(value)
                if glyph >= 0 { items.append(Item(x: Float(x), offset: Int32(offset), glyph: glyph)) }
                x += width
            }
            offset += value < 0x10000 ? 1 : 2
        }
        return Row(start: start, utf16End: end.utf16, items: items, end: x, endsLine: endsLine)
    }

    /// Letters that join or stack: the typesetter says which glyphs, and where.
    private func shapedRow(_ string: String, _ start: MinimapRowIndex.Mark, _ end: MinimapRowIndex.Mark) -> Row {
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [.font: wrap.font]))
        var items: [Item] = []
        for run in CTLineGetGlyphRuns(line) as? [CTRun] ?? [] {
            let count = CTRunGetGlyphCount(run)
            guard let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            var codes = [CGGlyph](repeating: 0, count: count), places = [CGPoint](repeating: .zero, count: count)
            var offsets = [CFIndex](repeating: 0, count: count)
            CTRunGetGlyphs(run, CFRange(), &codes)
            CTRunGetPositions(run, CFRange(), &places)
            CTRunGetStringIndices(run, CFRange(), &offsets)
            for index in 0..<count {
                let glyph = shapedGlyph(codes[index], font as! CTFont)
                if glyph >= 0 { items.append(Item(x: Float(places[index].x), offset: Int32(offsets[index]), glyph: glyph)) }
            }
        }
        let endsLine = string.unicodeScalars.last.map { MinimapText.isLineEnd(UInt16(truncatingIfNeeded: $0.value)) } ?? false
        return Row(start: start, utf16End: end.utf16, items: items.sorted { $0.offset < $1.offset },
                   end: CTLineGetTypographicBounds(line, nil, nil, nil), endsLine: endsLine)
    }

    // MARK: - Glyphs

    private func placeOnce(_ scalar: UInt32) -> Int32 {
        if let known = simple[scalar] { return known }
        let made = place(scalar)
        simple[scalar] = made
        return made
    }

    private func place(_ scalar: UInt32) -> Int32 {
        guard scalar > 0x20, scalar != 0x7F, let value = Unicode.Scalar(scalar) else { return Self.blank }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(value), attributes: [.font: wrap.font]))
        guard let run = (CTLineGetGlyphRuns(line) as? [CTRun])?.first, CTRunGetGlyphCount(run) > 0,
              let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { return Self.blank }
        var glyph: CGGlyph = 0
        CTRunGetGlyphs(run, CFRange(location: 0, length: 1), &glyph)
        return add(glyph, font as! CTFont)
    }

    private func shapedGlyph(_ glyph: CGGlyph, _ font: CTFont) -> Int32 {
        let key = ShapedKey(font: ObjectIdentifier(font), glyph: glyph)
        if let known = shaped[key] { return known }
        let made = add(glyph, font)
        shaped[key] = made
        return made
    }

    private func add(_ glyph: CGGlyph, _ font: CTFont) -> Int32 {
        guard let made = glyphs.glyph(glyph, font: font, baseline: baseline, rows: rowPixels) else { return Self.blank }
        palette.append(made)
        return Int32(palette.count - 1)
    }
}
