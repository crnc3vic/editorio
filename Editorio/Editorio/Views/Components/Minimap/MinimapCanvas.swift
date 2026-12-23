//
//  MinimapCanvas.swift
//  Editorio
//
//  The pixels of the minimap: what is on screen now, and nothing more. The strip
//  is small (about 100 by 900 pixels), so it is drawn again for each change.
//

import AppKit

struct MinimapColor: Equatable {
    var red: UInt32, green: UInt32, blue: UInt32
    /// 0...256
    var alpha: UInt32

    init(_ color: NSColor) {
        let srgb = color.usingColorSpace(.sRGB) ?? .gray
        red = UInt32((srgb.redComponent * 255).rounded().clamped(to: 0...255))
        green = UInt32((srgb.greenComponent * 255).rounded().clamped(to: 0...255))
        blue = UInt32((srgb.blueComponent * 255).rounded().clamped(to: 0...255))
        alpha = UInt32((srgb.alphaComponent * 256).rounded().clamped(to: 0...256))
    }

    init(red: UInt32, green: UInt32, blue: UInt32, alpha: UInt32 = 256) {
        (self.red, self.green, self.blue, self.alpha) = (red, green, blue, alpha)
    }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

final class MinimapCanvas {
    let width: Int
    let height: Int
    private let pixels: UnsafeMutablePointer<UInt32>  // 0x00RRGGBB

    init(width: Int, height: Int, background: MinimapColor) {
        (self.width, self.height) = (max(1, width), max(1, height))
        pixels = .allocate(capacity: self.width * self.height)
        pixels.initialize(repeating: background.red << 16 | background.green << 8 | background.blue, count: self.width * self.height)
    }

    deinit { pixels.deallocate() }

    /// Fills whole pixel rows between two places; an edge inside a pixel covers it in part.
    func fill(x: ClosedRange<CGFloat>, rows: Range<Int>, _ color: MinimapColor) {
        let left = max(0, x.lowerBound), right = min(CGFloat(width), x.upperBound)
        guard right > left else { return }
        for column in Int(left)..<min(width, Int(right.rounded(.up))) {
            let covered = min(right, CGFloat(column + 1)) - max(left, CGFloat(column))
            let alpha = UInt32((covered * CGFloat(color.alpha)).rounded())
            for row in rows.clamped(to: 0..<height) { blend(row * width + column, color, alpha) }
        }
    }

    /// Draws a glyph with its origin at `x`, its row's top at `row`.
    @inline(__always)
    func draw(_ glyph: MinimapGlyph, x: Float, row: Int, _ color: MinimapColor) {
        let place = x + glyph.offset
        guard place > -8, place < Float(width) else { return }
        let first = Int(place.rounded(.down)), part = UInt32((place - Float(first)) * 256)
        let ink = glyph.color ?? color
        for line in 0..<glyph.rows {
            let y = row + line
            guard y >= 0, y < height else { continue }
            for column in 0..<glyph.columns {
                let alpha = (UInt32(glyph.alpha[line * glyph.columns + column]) * color.alpha) >> 8
                guard alpha > 0 else { continue }
                let left = first + column
                if left >= 0, left < width { blend(y * width + left, ink, (alpha * (256 - part)) >> 8) }
                if part > 0, left + 1 >= 0, left + 1 < width { blend(y * width + left + 1, ink, (alpha * part) >> 8) }
            }
        }
    }

    @inline(__always)
    private func blend(_ index: Int, _ color: MinimapColor, _ alpha: UInt32) {
        let under = pixels[index], rest = 256 - alpha
        let red = ((under >> 16 & 0xFF) * rest + color.red * alpha + 128) >> 8
        let green = ((under >> 8 & 0xFF) * rest + color.green * alpha + 128) >> 8
        let blue = ((under & 0xFF) * rest + color.blue * alpha + 128) >> 8
        pixels[index] = red << 16 | green << 8 | blue
    }

    /// Draws a small picture with its top left corner at a pixel.
    func draw(_ image: CGImage, x: Int, row: Int) {
        guard let context = context else { return }
        context.draw(image, in: CGRect(x: x, y: height - row - image.height, width: image.width, height: image.height))
    }

    private var context: CGContext? {
        CGContext(data: pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
    }

    func color(x: Int, y: Int) -> MinimapColor {
        let value = pixels[y * width + x]
        return MinimapColor(red: value >> 16 & 0xFF, green: value >> 8 & 0xFF, blue: value & 0xFF)
    }

    func image() -> CGImage? { context?.makeImage() }
}
