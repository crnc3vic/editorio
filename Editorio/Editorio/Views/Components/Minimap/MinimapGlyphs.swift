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
    /// An emoji has its own colour.
    var color: MinimapColor?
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

    /// A thin stroke must stay visible: the ink counts more than its share of the pixel.
    private static let ink: CGFloat = 0.956
    private static let gamma: CGFloat = 0.6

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

    private func make(_ glyph: CGGlyph, _ font: CTFont, _ baseline: CGFloat, _ rows: Int) -> MinimapGlyph? {
        var glyphs = [glyph], box = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .horizontal, &glyphs, &box, 1)
        guard box.width > 0, box.height > 0, box.width < 400, box.height < 400 else { return nil }
        let left = 3 - Int(box.minX.rounded(.down)), bottom = 3 - Int(box.minY.rounded(.down))
        let width = left + Int(box.maxX.rounded(.up)) + 3, height = bottom + Int(box.maxY.rounded(.up)) + 3
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let isColored = CTFontGetSymbolicTraits(font).contains(.traitColorGlyphs)
        if !isColored {
            context.setFillColor(.black)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.setShouldSmoothFonts(true)
        context.setFillColor(.white)
        var origin = CGPoint(x: left, y: bottom)
        CTFontDrawGlyphs(font, &glyphs, &origin, 1, context)
        guard let data = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }

        // Ink per source pixel, rows from the top.
        let channel = isColored ? 3 : 1
        var first = width, last = -1
        var color = (red: 0, green: 0, blue: 0, alpha: 0)
        for y in 0..<height {
            for x in 0..<width {
                let at = (y * width + x) * 4
                guard data[at] > 0 || data[at + 1] > 0 || data[at + 2] > 0 else { continue }  // smoothed edges count
                (first, last) = (min(first, x), max(last, x))
                guard isColored else { continue }
                color.blue += Int(data[at]); color.green += Int(data[at + 1])
                color.red += Int(data[at + 2]); color.alpha += Int(data[at + 3])
            }
        }
        guard last >= first else { return nil }
        let inkWidth = CGFloat(last + 1 - first)
        let columns = max(1, Int((inkWidth * scale - 0.1).rounded(.up)))
        // One pixel takes the whole glyph; more than one share it by place.
        let texel = columns == 1 ? inkWidth : 1 / scale
        var covered = [CGFloat](repeating: 0, count: columns * rows)
        let top = baseline - CGFloat(height - bottom)  // of the bitmap, from the row's top
        for y in 0..<height {
            let from = (top + CGFloat(y)) * scale, to = from + scale
            for row in max(0, Int(from.rounded(.down)))..<max(0, min(rows, Int(to.rounded(.up)))) where row < rows {
                let share = min(to, CGFloat(row + 1)) - max(from, CGFloat(row))
                guard share > 0 else { continue }
                for x in first...last {
                    let ink = CGFloat(data[(y * width + x) * 4 + channel]) / 255
                    guard ink > 0 else { continue }
                    let start = CGFloat(x - first) / texel, end = CGFloat(x + 1 - first) / texel
                    for column in Int(start)..<min(columns, Int(end.rounded(.up))) {
                        covered[row * columns + column] += ink * share * (min(end, CGFloat(column + 1)) - max(start, CGFloat(column)))
                    }
                }
            }
        }
        let alpha = covered.map { UInt16((Self.ink * pow(min(1, $0), Self.gamma) * 256).rounded()) }
        guard alpha.contains(where: { $0 > 0 }) else { return nil }
        let offset = (max(0, CGFloat(first - left)) * scale).rounded(.down)
        guard isColored, color.alpha > 0 else { return MinimapGlyph(offset: Float(offset), columns: columns, rows: rows, alpha: alpha) }
        return MinimapGlyph(offset: Float(offset), columns: columns, rows: rows, alpha: alpha,
                            color: MinimapColor(red: UInt32(min(255, color.red * 255 / color.alpha)),
                                                green: UInt32(min(255, color.green * 255 / color.alpha)),
                                                blue: UInt32(min(255, color.blue * 255 / color.alpha))))
    }
}
