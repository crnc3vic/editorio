import Foundation
import CoreText
import CoreGraphics

// MARK: - LineLayout
/// Performs line-level text layout: breaking text into lines that fit a given width,
/// computing vertical positions, and tracking which lines are visible in a viewport.
///
/// This replaces NSLayoutManager's line fragment generation with a simpler,
/// viewport-aware approach:
/// - Only computes layout for lines near the viewport (O(visible) not O(document))
/// - Caches line metrics to avoid re-shaping unchanged lines
/// - Supports both fixed-height (monospace) and variable-height (rich text) modes
///
/// Coordinate system:
/// - Origin at top-left (matches macOS screen coordinates after flip)
/// - Y increases downward
/// - Each line has a baseline offset from its top

public final class LineLayout {

    // MARK: - Types

    /// Metrics for a single laid-out line.
    public struct LayoutLine {
        /// Index of this line in the document.
        public let lineIndex: Int
        /// The text content of this line.
        public let text: String
        /// Y offset from document top to the top of this line.
        public let y: CGFloat
        /// Total height of this line (ascent + descent + leading).
        public let height: CGFloat
        /// Baseline Y offset from the top of this line.
        public let baseline: CGFloat
        /// The shaped glyph data for this line.
        public let shaped: TextShaper.ShapedLine
    }

    /// Configuration for the layout engine.
    public struct Configuration {
        /// Maximum width before line wrapping (nil = no wrap).
        public var maxWidth: CGFloat?
        /// Extra spacing between lines (added to natural leading).
        public var lineSpacing: CGFloat
        /// The font to use for layout.
        public var font: CTFont

        public init(
            maxWidth: CGFloat? = nil,
            lineSpacing: CGFloat = 2.0,
            font: CTFont
        ) {
            self.maxWidth = maxWidth
            self.lineSpacing = lineSpacing
            self.font = font
        }
    }

    /// Represents the visible viewport for viewport-culling.
    public struct Viewport {
        public let y: CGFloat
        public let height: CGFloat

        public init(y: CGFloat, height: CGFloat) {
            self.y = y
            self.height = height
        }

        public var maxY: CGFloat { y + height }
    }

    // MARK: - Properties

    public var configuration: Configuration {
        didSet { invalidateAll() }
    }

    /// The text shaper used for glyph shaping.
    private let shaper: TextShaper

    /// Cached line heights (one per logical line in the document).
    /// For monospace, these are all identical. For rich text, they vary.
    private var lineCache: [Int: LayoutLine] = [:]

    /// Total document height (sum of all line heights).
    public private(set) var totalHeight: CGFloat = 0

    /// Number of lines currently laid out.
    public private(set) var lineCount: Int = 0

    // MARK: - Initialization

    public init(configuration: Configuration, shaper: TextShaper) {
        self.configuration = configuration
        self.shaper = shaper
    }

    // MARK: - Public API

    /// Layout all lines from the given text content.
    /// For a code editor, lines are split by newline characters.
    ///
    /// - Parameter text: The full document text.
    /// - Returns: Total document height after layout.
    @discardableResult
    public func layoutAll(text: String) -> CGFloat {
        let lines = text.components(separatedBy: "\n")
        lineCount = lines.count
        lineCache.removeAll(keepingCapacity: true)

        var currentY: CGFloat = 0

        for (index, lineText) in lines.enumerated() {
            let shaped = shaper.shape(text: lineText, font: configuration.font)
            let lineHeight = shaped.lineHeight + configuration.lineSpacing

            let layoutLine = LayoutLine(
                lineIndex: index,
                text: lineText,
                y: currentY,
                height: lineHeight,
                baseline: shaped.ascent,
                shaped: shaped
            )

            lineCache[index] = layoutLine
            currentY += lineHeight
        }

        totalHeight = currentY
        return totalHeight
    }

    /// Get the laid-out lines visible within the given viewport.
    /// This is the key performance optimization: only returns lines that
    /// intersect the viewport, enabling O(visible) rendering.
    ///
    /// - Parameter viewport: The visible region.
    /// - Returns: Array of visible `LayoutLine`s.
    public func visibleLines(in viewport: Viewport) -> [LayoutLine] {
        var result: [LayoutLine] = []

        // Binary search for the first visible line (lines are sorted by Y)
        let startIndex = findFirstVisibleLine(viewportY: viewport.y)

        for i in startIndex..<lineCount {
            guard let line = lineCache[i] else { continue }
            if line.y > viewport.maxY { break }  // Past viewport
            if line.y + line.height >= viewport.y {
                result.append(line)
            }
        }

        return result
    }

    /// Get a specific line by index.
    public func line(at index: Int) -> LayoutLine? {
        lineCache[index]
    }

    /// Convert a Y coordinate to a line index.
    public func lineIndex(atY y: CGFloat) -> Int? {
        guard lineCount > 0 else { return nil }
        let index = findFirstVisibleLine(viewportY: y)
        return min(index, lineCount - 1)
    }

    /// Invalidate all cached layout data.
    public func invalidateAll() {
        lineCache.removeAll(keepingCapacity: true)
        totalHeight = 0
        lineCount = 0
    }

    /// Invalidate a range of lines (e.g., after an edit).
    public func invalidateLines(from startIndex: Int, count: Int) {
        for i in startIndex..<min(startIndex + count, lineCount) {
            lineCache.removeValue(forKey: i)
        }
    }

    // MARK: - Private

    /// Binary search for the first line whose bottom edge is at or below viewportY.
    private func findFirstVisibleLine(viewportY: CGFloat) -> Int {
        var low = 0
        var high = lineCount - 1

        while low < high {
            let mid = (low + high) / 2
            if let line = lineCache[mid], line.y + line.height < viewportY {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}
