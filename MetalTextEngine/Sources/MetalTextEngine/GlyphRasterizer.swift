import CoreText
import CoreGraphics
import Foundation

// MARK: - GlyphRasterizer
/// Rasterizes individual glyphs using CoreText/CoreGraphics on the CPU.
/// Produces alpha-only bitmaps suitable for upload to a Metal texture atlas.
///
/// Design decisions:
/// - Alpha-only output: allows GPU-side coloring via multiplication (same glyph, any color)
/// - Sub-pixel variants: CoreText adjusts antialiasing based on fractional position.
///   We rasterize 4x4 = 16 sub-pixel variants per glyph for crisp rendering at any offset.
/// - Platform-native appearance: because we use CoreText, glyphs look identical to native macOS text.

public struct GlyphRasterizer {

    // MARK: - Types

    /// A unique key identifying a specific glyph variant in the cache/atlas.
    public struct GlyphKey: Hashable {
        public let fontID: FontID
        public let glyphID: CGGlyph
        public let subpixelBin: SubpixelBin

        public init(fontID: FontID, glyphID: CGGlyph, subpixelBin: SubpixelBin) {
            self.fontID = fontID
            self.glyphID = glyphID
            self.subpixelBin = subpixelBin
        }
    }

    /// Identifies a font by its PostScript name + size. Used as part of the glyph cache key.
    public struct FontID: Hashable {
        public let name: String
        public let size: CGFloat

        public init(font: CTFont) {
            self.name = CTFontCopyPostScriptName(font) as String
            self.size = CTFontGetSize(font)
        }
    }

    /// Sub-pixel positioning bin (4x4 grid = 16 variants).
    /// Quantizes fractional pixel offset into discrete bins for caching.
    public struct SubpixelBin: Hashable {
        public let x: UInt8  // 0..3
        public let y: UInt8  // 0..3

        public init(fractionalX: CGFloat, fractionalY: CGFloat) {
            // Quantize [0, 1) into 4 bins
            self.x = UInt8(min(3, max(0, Int(fractionalX * 4.0))))
            self.y = UInt8(min(3, max(0, Int(fractionalY * 4.0))))
        }

        /// The fractional offset this bin represents (center of the bin).
        public var offset: CGPoint {
            CGPoint(
                x: (CGFloat(x) + 0.5) / 4.0,
                y: (CGFloat(y) + 0.5) / 4.0
            )
        }
    }

    /// Result of rasterizing a single glyph.
    public struct RasterizedGlyph {
        /// Alpha-channel bitmap data (1 byte per pixel, row-major).
        public let alphaData: Data
        /// Width of the bitmap in pixels.
        public let width: Int
        /// Height of the bitmap in pixels.
        public let height: Int
        /// Offset from the glyph origin to the top-left of the bitmap.
        /// Used to position the glyph correctly relative to the baseline.
        public let bearingX: CGFloat
        public let bearingY: CGFloat
    }

    // MARK: - Public API

    public init() {}

    /// Rasterize a single glyph at the given sub-pixel offset.
    ///
    /// - Parameters:
    ///   - glyph: The CGGlyph index to rasterize.
    ///   - font: The CTFont to use for rasterization.
    ///   - subpixelBin: The sub-pixel positioning bin (determines fractional offset).
    /// - Returns: A `RasterizedGlyph` containing the alpha bitmap and metrics,
    ///            or `nil` if the glyph has no visible outline (e.g., space character).
    public func rasterize(
        glyph: CGGlyph,
        font: CTFont,
        subpixelBin: SubpixelBin = SubpixelBin(fractionalX: 0, fractionalY: 0)
    ) -> RasterizedGlyph? {
        // Get the glyph's bounding rect
        var glyphRef = glyph
        var boundingRect = CGRect.zero
        CTFontGetBoundingRectsForGlyphs(font, .default, &glyphRef, &boundingRect, 1)

        // Add padding for antialiasing (1px each side)
        let padding: CGFloat = 1.0
        let offset = subpixelBin.offset

        // Calculate bitmap dimensions
        let minX = floor(boundingRect.origin.x - padding + offset.x)
        let minY = floor(boundingRect.origin.y - padding + offset.y)
        let maxX = ceil(boundingRect.origin.x + boundingRect.width + padding + offset.x)
        let maxY = ceil(boundingRect.origin.y + boundingRect.height + padding + offset.y)

        let width = Int(maxX - minX)
        let height = Int(maxY - minY)

        // Skip zero-size glyphs (spaces, etc.)
        guard width > 0 && height > 0 else { return nil }

        // Create an alpha-only bitmap context
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width,
            space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.none.rawValue
        ) else { return nil }

        // Configure for high-quality antialiased rendering
        context.setAllowsAntialiasing(true)
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(true)
        context.setShouldSmoothFonts(true)

        // Position the glyph in the bitmap
        // The glyph origin is at (-minX + offset.x, -minY + offset.y)
        var position = CGPoint(x: -minX + offset.x, y: -minY + offset.y)

        // Draw the glyph
        context.setFillColor(CGColor.white)
        CTFontDrawGlyphs(font, &glyphRef, &position, 1, context)

        // Extract the bitmap data
        guard let data = context.data else { return nil }
        let alphaData = Data(bytes: data, count: width * height)

        return RasterizedGlyph(
            alphaData: alphaData,
            width: width,
            height: height,
            bearingX: minX - offset.x,
            bearingY: minY - offset.y
        )
    }
}
