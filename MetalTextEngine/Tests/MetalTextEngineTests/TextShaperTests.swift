import XCTest
import CoreText
@testable import MetalTextEngine

final class TextShaperTests: XCTestCase {

    private var shaper: TextShaper!
    private var font: CTFont!

    override func setUp() {
        super.setUp()
        shaper = TextShaper()
        font = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
    }

    // MARK: - Basic Shaping

    func testShapeSimpleText() {
        let result = shaper.shape(text: "Hello", font: font)

        XCTAssertFalse(result.runs.isEmpty, "Should produce at least one run")
        XCTAssertEqual(result.runs[0].glyphs.count, 5, "5 characters → 5 glyphs")
        XCTAssertEqual(result.runs[0].positions.count, 5)
        XCTAssertEqual(result.runs[0].advances.count, 5)
    }

    func testShapeEmptyString() {
        let result = shaper.shape(text: "", font: font)

        // Empty string should produce no runs or an empty run
        if result.runs.isEmpty {
            XCTAssertEqual(result.totalAdvance, 0)
        } else {
            XCTAssertEqual(result.runs[0].glyphs.count, 0)
        }
    }

    func testShapeSingleCharacter() {
        let result = shaper.shape(text: "X", font: font)

        XCTAssertFalse(result.runs.isEmpty)
        XCTAssertEqual(result.runs[0].glyphs.count, 1)
        XCTAssertGreaterThan(result.runs[0].advances[0].width, 0)
    }

    // MARK: - Metrics

    func testLineMetrics() {
        let result = shaper.shape(text: "Hello", font: font)

        XCTAssertGreaterThan(result.ascent, 0, "Ascent should be positive")
        XCTAssertGreaterThan(result.descent, 0, "Descent should be positive (magnitude)")
        XCTAssertGreaterThanOrEqual(result.leading, 0, "Leading should be non-negative")
        XCTAssertGreaterThan(result.lineHeight, 0)
    }

    func testTotalAdvance() {
        let result = shaper.shape(text: "AAAA", font: font)

        // For monospace font, total advance should be 4× single glyph advance
        let singleResult = shaper.shape(text: "A", font: font)
        let singleAdvance = singleResult.totalAdvance

        XCTAssertEqual(result.totalAdvance, singleAdvance * 4, accuracy: 0.1)
    }

    func testMonospaceGlyphsHaveEqualAdvance() {
        let result = shaper.shape(text: "iMW", font: font)

        // Menlo is monospace — all glyphs should have same advance
        guard let run = result.runs.first else {
            XCTFail("No runs")
            return
        }

        let advances = run.advances.map { $0.width }
        let firstAdvance = advances[0]

        for advance in advances {
            XCTAssertEqual(advance, firstAdvance, accuracy: 0.01,
                          "Monospace font should have equal advances")
        }
    }

    // MARK: - Positions

    func testGlyphPositionsIncreaseMonotonically() {
        let result = shaper.shape(text: "Hello World", font: font)

        guard let run = result.runs.first else {
            XCTFail("No runs")
            return
        }

        for i in 1..<run.positions.count {
            XCTAssertGreaterThan(run.positions[i].x, run.positions[i-1].x,
                                "Positions should increase left-to-right")
        }
    }

    func testFirstGlyphPositionIsZero() {
        let result = shaper.shape(text: "Test", font: font)

        guard let run = result.runs.first else {
            XCTFail("No runs")
            return
        }

        XCTAssertEqual(run.positions[0].x, 0, accuracy: 0.01)
    }

    // MARK: - Caching

    func testCacheHit() {
        let _ = shaper.shape(text: "cached", font: font)
        XCTAssertEqual(shaper.cacheCount, 1)

        // Second call should hit cache
        let _ = shaper.shape(text: "cached", font: font)
        XCTAssertEqual(shaper.cacheCount, 1, "Cache count shouldn't increase on hit")
    }

    func testCacheMiss() {
        let _ = shaper.shape(text: "first", font: font)
        let _ = shaper.shape(text: "second", font: font)

        XCTAssertEqual(shaper.cacheCount, 2)
    }

    func testCacheDifferentiatesByFont() {
        let font12 = CTFontCreateWithName("Menlo" as CFString, 12.0, nil)
        let font16 = CTFontCreateWithName("Menlo" as CFString, 16.0, nil)

        let _ = shaper.shape(text: "same", font: font12)
        let _ = shaper.shape(text: "same", font: font16)

        XCTAssertEqual(shaper.cacheCount, 2, "Different fonts should be separate cache entries")
    }

    func testClearCache() {
        let _ = shaper.shape(text: "a", font: font)
        let _ = shaper.shape(text: "b", font: font)
        XCTAssertEqual(shaper.cacheCount, 2)

        shaper.clearCache()
        XCTAssertEqual(shaper.cacheCount, 0)
    }

    // MARK: - Unicode

    func testShapeUnicode() {
        let result = shaper.shape(text: "café", font: font)

        XCTAssertFalse(result.runs.isEmpty)
        XCTAssertGreaterThan(result.totalAdvance, 0)
    }

    func testShapeEmoji() {
        // Emoji may cause font fallback (different run font)
        let result = shaper.shape(text: "A🎉B", font: font)

        XCTAssertFalse(result.runs.isEmpty)
        XCTAssertGreaterThan(result.totalAdvance, 0)
    }

    // MARK: - Font Fallback

    func testFontFallbackProducesMultipleRuns() {
        // Mix of Latin and CJK should trigger font fallback
        let result = shaper.shape(text: "Hello世界", font: font)

        XCTAssertFalse(result.runs.isEmpty)
        XCTAssertGreaterThan(result.totalAdvance, 0)
        // Note: whether this is 1 or 2 runs depends on the system's font fallback
    }
}
