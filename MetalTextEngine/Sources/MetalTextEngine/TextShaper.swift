import CoreText
import CoreGraphics
import Foundation

// MARK: - TextShaper
/// Performs text shaping using CoreText, converting character strings into
/// positioned glyph runs. Maintains a cache of shaped results to avoid
/// redundant shaping across frames.
///
/// Text shaping answers: "Given this string in this font, which glyphs
/// go where?" It handles ligatures, kerning, complex scripts, etc.
///
/// CoreText is used (not HarfBuzz) because:
/// 1. Native macOS look-and-feel (identical glyph selection to other apps)
/// 2. No additional dependency
/// 3. Handles all Apple-specific font features (SF Pro variable axes, etc.)

public final class TextShaper {

    // MARK: - Types

    /// A shaped run of glyphs — output of the shaping process.
    public struct ShapedRun {
        public let font: CTFont
        public let glyphs: [CGGlyph]
        public let positions: [CGPoint]
        public let advances: [CGSize]
        /// Total advance width of this run.
        public var totalAdvance: CGFloat {
            advances.reduce(0) { $0 + $1.width }
        }
    }

    /// A fully shaped line — may contain multiple runs (e.g., different fonts for fallback).
    public struct ShapedLine {
        public let runs: [ShapedRun]
        /// Total advance width of all runs.
        public var totalAdvance: CGFloat {
            runs.reduce(0) { $0 + $1.totalAdvance }
        }
        /// Typographic ascent of the line.
        public let ascent: CGFloat
        /// Typographic descent of the line (positive value below baseline).
        public let descent: CGFloat
        /// Typographic leading.
        public let leading: CGFloat
        /// Total line height (ascent + descent + leading).
        public var lineHeight: CGFloat {
            ascent + descent + leading
        }
    }

    /// Cache key for shaped text.
    private struct CacheKey: Hashable {
        let text: String
        let fontName: String
        let fontSize: CGFloat
    }

    // MARK: - Properties

    /// LRU cache of shaped lines (text+font → shaped output).
    private var cache: [CacheKey: ShapedLine] = [:]

    /// Maximum cache entries before eviction.
    private let maxCacheSize: Int

    // MARK: - Initialization

    public init(maxCacheSize: Int = 4096) {
        self.maxCacheSize = maxCacheSize
    }

    // MARK: - Public API

    /// Shape a single line of text with the given font.
    ///
    /// - Parameters:
    ///   - text: The string to shape. Should be a single line (no newlines).
    ///   - font: The CTFont to shape with.
    /// - Returns: A `ShapedLine` containing positioned glyph runs.
    public func shape(text: String, font: CTFont) -> ShapedLine {
        let key = CacheKey(
            text: text,
            fontName: CTFontCopyPostScriptName(font) as String,
            fontSize: CTFontGetSize(font)
        )

        // Cache hit
        if let cached = cache[key] {
            return cached
        }

        // Perform shaping via CoreText
        let shaped = performShaping(text: text, font: font)

        // Cache the result (simple eviction: clear when full)
        if cache.count >= maxCacheSize {
            cache.removeAll(keepingCapacity: true)
        }
        cache[key] = shaped

        return shaped
    }

    /// Clear the shaping cache. Call when fonts change or on memory pressure.
    public func clearCache() {
        cache.removeAll()
    }

    /// Current cache occupancy.
    public var cacheCount: Int { cache.count }

    // MARK: - Private

    private func performShaping(text: String, font: CTFont) -> ShapedLine {
        // Create attributed string with the font
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font
        ]
        let attrString = NSAttributedString(string: text, attributes: attributes)

        // Create CTLine — this is where CoreText does the actual shaping
        let ctLine = CTLineCreateWithAttributedString(attrString)

        // Extract metrics
        var ascent: CGFloat = 0
        var descent: CGFloat = 0
        var leading: CGFloat = 0
        CTLineGetTypographicBounds(ctLine, &ascent, &descent, &leading)

        // Extract glyph runs
        let ctRuns = CTLineGetGlyphRuns(ctLine) as! [CTRun]
        var shapedRuns: [ShapedRun] = []

        for ctRun in ctRuns {
            let glyphCount = CTRunGetGlyphCount(ctRun)
            guard glyphCount > 0 else { continue }

            // Get the font for this run (may differ from input due to font fallback)
            let runAttributes = CTRunGetAttributes(ctRun) as! [NSAttributedString.Key: Any]
            let runFont = runAttributes[.font] as! CTFont

            // Extract glyphs
            var glyphs = [CGGlyph](repeating: 0, count: glyphCount)
            CTRunGetGlyphs(ctRun, CFRangeMake(0, glyphCount), &glyphs)

            // Extract positions
            var positions = [CGPoint](repeating: .zero, count: glyphCount)
            CTRunGetPositions(ctRun, CFRangeMake(0, glyphCount), &positions)

            // Extract advances
            var advances = [CGSize](repeating: .zero, count: glyphCount)
            CTRunGetAdvances(ctRun, CFRangeMake(0, glyphCount), &advances)

            shapedRuns.append(ShapedRun(
                font: runFont,
                glyphs: glyphs,
                positions: positions,
                advances: advances
            ))
        }

        return ShapedLine(
            runs: shapedRuns,
            ascent: ascent,
            descent: descent,
            leading: leading
        )
    }
}
