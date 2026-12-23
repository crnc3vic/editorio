//
//  MinimapGlyphs.swift
//  Editorio
//
//  A character in the minimap: a few pixels with the ink of the real glyph. A row of
//  text is two pixels high there, so a glyph is about one pixel wide and two high, and
//  each of them says how much of the glyph lies in it. That is enough for the eye to
//  tell capitals, punctuation and the shape of words.
//

import AppKit

struct MinimapGlyph {
    /// From the glyph's origin to its first pixel.
    var offset: Float = 0
    var columns: Int
    var rows: Int
    /// 0...256, row by row.
    var alpha: [UInt16]
}

/// The glyphs of the text at one scale.
final class MinimapGlyphs {
    /// Pixels per point of the text.
    let scale: CGFloat
    private var known: [Key: MinimapGlyph?] = [:]

    private struct Key: Hashable {
        let font: ObjectIdentifier
        let glyph: CGGlyph
        let baseline: Int
        let rows: Int
    }
    private var fonts: [ObjectIdentifier: CTFont] = [:]  // keeps the identifiers valid

    init(scale: CGFloat) { self.scale = scale }

    /// A thin stroke must stay visible: the ink counts more than its share of the block.
    private static let ink: CGFloat = 1.02
    private static let gamma: CGFloat = 0.575

    /// `baseline`: from the row's top, in points. `rows`: height of the row in pixels. Nil for a blank.
    func glyph(_ glyph: CGGlyph, font: CTFont, baseline: CGFloat, rows: Int) -> MinimapGlyph? {
        let identifier = ObjectIdentifier(font)
        let key = Key(font: identifier, glyph: glyph, baseline: Int(baseline * 64), rows: rows)
        if let found = known[key] { return found }
        fonts[identifier] = font
        let made = make(glyph, font, baseline, rows)
        known[key] = made
        return made
    }

    /// Each pixel is the mean of a square block of the glyph at its real size. The blocks fill the
    /// row: one can begin or end inside a point.
    private func make(_ glyph: CGGlyph, _ font: CTFont, _ baseline: CGFloat, _ rows: Int) -> MinimapGlyph? {
        var glyphs = [glyph], box = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyphs, &box, 1)
        guard box.width > 0, box.height > 0, box.width < 400, box.height < 400 else { return nil }
        let block = max(1, 1 / scale)
        let top = max(0, Int((box.maxY - baseline).rounded(.up))) + 2  // of the row in the picture
        let below = max(Int((CGFloat(rows) * block).rounded(.up)), Int((baseline - box.minY).rounded(.up)) + 2)
        let left = 3 - Int(box.minX.rounded(.down))
        let picture = Picture(glyph: glyph, font: font, origin: CGPoint(x: CGFloat(left), y: CGFloat(top) + baseline),
                              width: left + Int(box.maxX.rounded(.up)) + 3, height: top + below)
        guard let picture, let edges = picture.edges else { return nil }

        // The soft edge alone does not start a new pixel.
        let columns = max(1, Int((CGFloat(edges.count - 1) / block - 0.001).rounded(.up)))
        var alpha = [UInt16](repeating: 0, count: columns * rows)
        for column in 0..<columns {
            let from = CGFloat(edges.lowerBound) + CGFloat(column) * block, end = CGFloat(edges.upperBound)
            // One pixel takes the whole glyph; more than one share it by place.
            let to = columns == 1 ? end : min(end, from + block)
            for row in 0..<rows {
                let y = CGFloat(top) + CGFloat(row) * block
                let mean = picture.ink(x: from..<to, y: y..<y + block)
                alpha[row * columns + column] = UInt16((min(1, Self.ink * pow(mean, Self.gamma)) * 256).rounded())
            }
        }
        guard alpha.contains(where: { $0 > 0 }) else { return nil }
        let offset = (CGFloat(max(0, edges.lowerBound - left)) * scale).rounded(.down)
        return MinimapGlyph(offset: Float(offset), columns: columns, rows: rows, alpha: alpha)
    }
}

/// A glyph at one pixel per point.
private struct Picture {
    let width: Int
    /// Ink of each pixel, 0...255, rows from the top.
    private var values: [UInt8]
    /// The columns the glyph touches, soft edges included.
    private(set) var edges: Range<Int>?

    /// `origin`: from the top left corner. Nil when there is no memory for it.
    init?(glyph: CGGlyph, font: CTFont, origin: CGPoint, width: Int, height: Int) {
        self.width = width
        // An emoji gets the colour of the text: only its shape counts.
        let isColored = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
        let at = CGPoint(x: origin.x - (isColored ? 0 : 0.125), y: CGFloat(height) - origin.y + (isColored ? 0 : 0.125))
        func draw(ink: CGColor, paper: CGColor?) -> [UInt8]? {
            var pixels = [UInt8](repeating: 0, count: width * height * 4)
            let isDrawn = pixels.withUnsafeMutableBytes { bytes -> Bool in
                guard let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                              bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
                else { return false }
                if let paper {
                    context.setFillColor(paper)
                    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
                }
                context.setShouldSmoothFonts(true)
                context.setShouldSubpixelPositionFonts(true)
                context.setShouldSubpixelQuantizeFonts(false)
                context.setFillColor(ink)
                var glyphs = [glyph], place = paper == .black ? CGPoint(x: origin.x, y: at.y.rounded()) : at
                CTFontDrawGlyphs(font, &glyphs, &place, 1, context)
                return true
            }
            return isDrawn ? pixels : nil
        }
        // Light text has wider soft edges than dark text: the first says how wide the glyph is, the second how much ink it has.
        guard let wide = draw(ink: .white, paper: isColored ? nil : .black) else { return nil }
        guard let dark = isColored ? wide : draw(ink: .black, paper: .white) else { return nil }
        values = (0..<width * height).map { isColored ? dark[$0 * 4 + 3] : 255 - dark[$0 * 4 + 1] }
        let touched = (0..<width).filter { x in
            (0..<height).contains { y in (0..<3).contains { wide[(y * width + x) * 4 + $0] > 1 } }
        }
        if let first = touched.first, let last = touched.last { edges = first..<last + 1 }
    }

    /// Mean ink of a block, 0...1; a pixel that the block cuts counts by its share. What lies outside
    /// the picture is empty.
    func ink(x: Range<CGFloat>, y: Range<CGFloat>) -> CGFloat {
        var sum: CGFloat = 0
        for row in Self.pixels(y, of: values.count / width) {
            for column in Self.pixels(x, of: width) { sum += row.share * column.share * CGFloat(values[row.index * width + column.index]) }
        }
        return sum / (255 * (x.upperBound - x.lowerBound) * (y.upperBound - y.lowerBound))
    }

    private static func pixels(_ range: Range<CGFloat>, of count: Int) -> [(index: Int, share: CGFloat)] {
        let first = max(0, Int(range.lowerBound.rounded(.down))), end = min(count, Int(range.upperBound.rounded(.up)))
        guard first < end else { return [] }
        return (first..<end).map { ($0, min(range.upperBound, CGFloat($0 + 1)) - max(range.lowerBound, CGFloat($0))) }
    }
}
