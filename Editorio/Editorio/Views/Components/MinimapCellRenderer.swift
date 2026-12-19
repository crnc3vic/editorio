//
//  MinimapCellRenderer.swift
//  Editorio
//
//  Sublime Text-style character-cell bitmap for one band of lines, moved out of
//  the over-budget `EditorMinimapView` (size ratchet, CONTRIBUTING.md, "File size limits"). Each
//  non-whitespace run of a line becomes one `cellWidth × cellHeight` rect in
//  the line's class colour; whitespace stays empty, so indentation shows.
//  Reads the document's UTF-8 bytes directly: one column per Unicode scalar.
//

import CoreGraphics

enum MinimapCellRenderer {
    struct Layout {
        let width: CGFloat
        let slot: CGFloat
        let cellHeight: CGFloat
        let cellWidth: CGFloat
        let leftMargin: CGFloat
        let maxColumns: Int
        let scale: CGFloat
    }

    /// Renders lines `band` of `bytes`. `lineStarts[i]` is the byte offset of
    /// line i; `color(i)` gives its fill colour.
    static func render(bytes: UnsafeBufferPointer<UInt8>, lineStarts: [Int], band: Range<Int>,
                       layout: Layout, color: (Int) -> CGColor) -> CGImage? {
        let height = max(1, CGFloat(band.count) * layout.slot)
        guard let ctx = CGContext(
            data: nil,
            width: max(1, Int(layout.width * layout.scale)),
            height: max(1, Int(height * layout.scale)),
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        // Top-down: the layer shows the bitmap's first row at the band's top.
        ctx.translateBy(x: 0, y: CGFloat(ctx.height))
        ctx.scaleBy(x: layout.scale, y: -layout.scale)
        ctx.interpolationQuality = .none
        ctx.setShouldAntialias(false)
        for line in band where line < lineStarts.count {
            let start = lineStarts[line]
            let end = line + 1 < lineStarts.count ? lineStarts[line + 1] - 1 : bytes.count
            guard start < end, end <= bytes.count else { continue }
            ctx.setFillColor(color(line))
            let y = CGFloat(line - band.lowerBound) * layout.slot
            fillRuns(bytes, start..<end, y: y, layout: layout, ctx: ctx)
        }
        return ctx.makeImage()
    }

    private static func fillRuns(_ bytes: UnsafeBufferPointer<UInt8>, _ range: Range<Int>,
                                 y: CGFloat, layout: Layout, ctx: CGContext) {
        func flush(_ from: Int, _ to: Int) {
            ctx.fill(CGRect(x: layout.leftMargin + CGFloat(from) * layout.cellWidth, y: y,
                            width: CGFloat(to - from) * layout.cellWidth, height: layout.cellHeight))
        }
        var column = 0
        var runStart = -1
        var i = range.lowerBound
        while i < range.upperBound && column < layout.maxColumns {
            let byte = bytes[i]
            i += 1
            if byte & 0xC0 == 0x80 { continue }  // UTF-8 continuation byte: same scalar, same column
            let nbsp = byte == 0xC2 && i < range.upperBound && bytes[i] == 0xA0
            if byte == 0x20 || byte == 0x09 || byte == 0x0D || nbsp {
                if runStart >= 0 { flush(runStart, column); runStart = -1 }
            } else if runStart < 0 {
                runStart = column
            }
            column += 1
        }
        if runStart >= 0 { flush(runStart, column) }
    }
}
