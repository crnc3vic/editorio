import XCTest
import CoreText
@testable import MetalTextEngine

final class LineLayoutTests: XCTestCase {

    private var shaper: TextShaper!
    private var font: CTFont!
    private var layout: LineLayout!

    override func setUp() {
        super.setUp()
        shaper = TextShaper()
        font = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
        let config = LineLayout.Configuration(font: font)
        layout = LineLayout(configuration: config, shaper: shaper)
    }

    // MARK: - Basic Layout

    func testLayoutSingleLine() {
        layout.layoutAll(text: "Hello, World!")

        XCTAssertEqual(layout.lineCount, 1)
        XCTAssertGreaterThan(layout.totalHeight, 0)

        let line = layout.line(at: 0)
        XCTAssertNotNil(line)
        XCTAssertEqual(line!.lineIndex, 0)
        XCTAssertEqual(line!.text, "Hello, World!")
        XCTAssertEqual(line!.y, 0, accuracy: 0.01)
    }

    func testLayoutMultipleLines() {
        let text = "Line 1\nLine 2\nLine 3"
        layout.layoutAll(text: text)

        XCTAssertEqual(layout.lineCount, 3)

        let line0 = layout.line(at: 0)!
        let line1 = layout.line(at: 1)!
        let line2 = layout.line(at: 2)!

        XCTAssertEqual(line0.text, "Line 1")
        XCTAssertEqual(line1.text, "Line 2")
        XCTAssertEqual(line2.text, "Line 3")

        // Lines should be ordered vertically
        XCTAssertLessThan(line0.y, line1.y)
        XCTAssertLessThan(line1.y, line2.y)
    }

    func testLayoutEmptyText() {
        layout.layoutAll(text: "")

        XCTAssertEqual(layout.lineCount, 1, "Empty text still has one (empty) line")
    }

    func testLayoutEmptyLines() {
        let text = "A\n\nB"
        layout.layoutAll(text: text)

        XCTAssertEqual(layout.lineCount, 3)
        XCTAssertEqual(layout.line(at: 1)!.text, "")
    }

    // MARK: - Line Heights

    func testLineHeightsAreConsistent() {
        let text = "Line A\nLine B\nLine C\nLine D"
        layout.layoutAll(text: text)

        let heights = (0..<layout.lineCount).map { layout.line(at: $0)!.height }

        // All lines with same font should have same height
        for height in heights {
            XCTAssertEqual(height, heights[0], accuracy: 0.01)
        }
    }

    func testTotalHeightEqualsSum() {
        let text = "1\n2\n3\n4\n5"
        layout.layoutAll(text: text)

        let sumOfHeights = (0..<layout.lineCount).reduce(CGFloat(0)) { sum, i in
            sum + layout.line(at: i)!.height
        }

        XCTAssertEqual(layout.totalHeight, sumOfHeights, accuracy: 0.01)
    }

    // MARK: - Viewport Culling

    func testVisibleLinesInFullViewport() {
        let text = "A\nB\nC\nD\nE"
        layout.layoutAll(text: text)

        let viewport = LineLayout.Viewport(y: 0, height: layout.totalHeight + 100)
        let visible = layout.visibleLines(in: viewport)

        XCTAssertEqual(visible.count, 5, "All lines should be visible in a large viewport")
    }

    func testVisibleLinesInPartialViewport() {
        // Create many lines
        let lines = (0..<100).map { "Line \($0)" }.joined(separator: "\n")
        layout.layoutAll(text: lines)

        let lineHeight = layout.line(at: 0)!.height

        // Viewport showing only lines 10-15 (approximately)
        let viewport = LineLayout.Viewport(y: lineHeight * 10, height: lineHeight * 5)
        let visible = layout.visibleLines(in: viewport)

        // Should return roughly 5-7 lines (depends on exact heights and overlap)
        XCTAssertGreaterThanOrEqual(visible.count, 5)
        XCTAssertLessThanOrEqual(visible.count, 8)

        // First visible line should be around index 10
        XCTAssertGreaterThanOrEqual(visible.first!.lineIndex, 9)
        XCTAssertLessThanOrEqual(visible.first!.lineIndex, 11)
    }

    func testVisibleLinesAtDocumentEnd() {
        let lines = (0..<50).map { "Line \($0)" }.joined(separator: "\n")
        layout.layoutAll(text: lines)

        let lineHeight = layout.line(at: 0)!.height
        let viewport = LineLayout.Viewport(y: lineHeight * 48, height: lineHeight * 5)
        let visible = layout.visibleLines(in: viewport)

        XCTAssertTrue(visible.last!.lineIndex == 49, "Last visible should be the last line")
    }

    func testVisibleLinesEmptyViewport() {
        let text = "A\nB\nC"
        layout.layoutAll(text: text)

        // Viewport below all content
        let viewport = LineLayout.Viewport(y: layout.totalHeight + 1000, height: 100)
        let visible = layout.visibleLines(in: viewport)

        XCTAssertEqual(visible.count, 0, "No lines should be visible below document")
    }

    // MARK: - Line Index from Y

    func testLineIndexAtY() {
        let text = "A\nB\nC\nD\nE"
        layout.layoutAll(text: text)

        let idx = layout.lineIndex(atY: 0)
        XCTAssertEqual(idx, 0)

        let lineHeight = layout.line(at: 0)!.height
        let idx2 = layout.lineIndex(atY: lineHeight * 2.5)
        XCTAssertNotNil(idx2)
        XCTAssertTrue(idx2! >= 2 && idx2! <= 3)
    }

    // MARK: - Invalidation

    func testInvalidateAll() {
        let text = "A\nB\nC"
        layout.layoutAll(text: text)
        XCTAssertEqual(layout.lineCount, 3)

        layout.invalidateAll()
        XCTAssertEqual(layout.lineCount, 0)
        XCTAssertEqual(layout.totalHeight, 0)
    }

    // MARK: - Configuration

    func testLineSpacingAffectsHeight() {
        let config2 = LineLayout.Configuration(lineSpacing: 2.0, font: font)
        let layout2 = LineLayout(configuration: config2, shaper: shaper)
        layout2.layoutAll(text: "A\nB")
        let height2 = layout2.totalHeight

        let config10 = LineLayout.Configuration(lineSpacing: 10.0, font: font)
        let layout10 = LineLayout(configuration: config10, shaper: shaper)
        layout10.layoutAll(text: "A\nB")
        let height10 = layout10.totalHeight

        XCTAssertGreaterThan(height10, height2, "Larger line spacing should produce taller layout")
    }

    // MARK: - Baseline

    func testBaselineIsPositive() {
        layout.layoutAll(text: "Hello")
        let line = layout.line(at: 0)!

        XCTAssertGreaterThan(line.baseline, 0, "Baseline should be positive (distance from top)")
        XCTAssertLessThan(line.baseline, line.height, "Baseline should be less than line height")
    }

    // MARK: - Performance

    func testLayoutPerformance10000Lines() {
        let lines = (0..<10_000).map { "Line number \($0) with some text content" }.joined(separator: "\n")

        measure {
            layout.layoutAll(text: lines)
        }
    }

    func testVisibleLinesPerformanceIn10000Lines() {
        let lines = (0..<10_000).map { "Line number \($0) with some text" }.joined(separator: "\n")
        layout.layoutAll(text: lines)

        let lineHeight = layout.line(at: 0)!.height
        let viewport = LineLayout.Viewport(y: lineHeight * 5000, height: lineHeight * 50)

        measure {
            _ = layout.visibleLines(in: viewport)
        }
    }
}
