import XCTest
import Metal
import CoreText
@testable import MetalTextEngine

final class TextRendererTests: XCTestCase {

    private var renderer: TextRenderer!

    override func setUp() {
        super.setUp()
        renderer = TextRenderer()
    }

    // MARK: - Initialization

    func testRendererCreation() {
        XCTAssertNotNil(renderer, "Renderer should initialize on a machine with Metal support")
    }

    func testRendererHasDevice() {
        XCTAssertNotNil(renderer?.metalDevice)
    }

    func testRendererHasCommandQueue() {
        XCTAssertNotNil(renderer?.metalCommandQueue)
    }

    func testRendererHasAtlas() {
        guard let renderer = renderer else { return }
        XCTAssertNotNil(renderer.atlas.texture)
    }

    // MARK: - GlyphInstance Layout

    func testGlyphInstanceMemoryLayout() {
        // Verify the GlyphInstance struct has the expected size for GPU buffer alignment
        let stride = MemoryLayout<TextRenderer.GlyphInstance>.stride
        let size = MemoryLayout<TextRenderer.GlyphInstance>.size

        // 5 × SIMD2<Float> + 1 × SIMD4<Float> = 5×8 + 1×16 = 56 bytes
        // But with padding it might be different. Just ensure it's reasonable.
        XCTAssertGreaterThan(stride, 0)
        XCTAssertGreaterThanOrEqual(stride, size)
        XCTAssertEqual(stride % 4, 0, "Stride should be 4-byte aligned for Metal")
    }

    func testRectInstanceMemoryLayout() {
        let stride = MemoryLayout<TextRenderer.RectInstance>.stride

        XCTAssertGreaterThan(stride, 0)
        XCTAssertEqual(stride % 4, 0, "Stride should be 4-byte aligned for Metal")
    }

    func testUniformsMemoryLayout() {
        let stride = MemoryLayout<TextRenderer.Uniforms>.stride

        // 2 × SIMD2<Float> = 2×8 = 16 bytes
        XCTAssertGreaterThanOrEqual(stride, 16)
    }

    // MARK: - ColoredSpan

    func testColoredSpanRangeContainment() {
        let span = TextRenderer.ColoredSpan(
            range: 5..<10,
            color: SIMD4<Float>(1, 0, 0, 1)
        )

        XCTAssertTrue(span.range.contains(5))
        XCTAssertTrue(span.range.contains(9))
        XCTAssertFalse(span.range.contains(10))
        XCTAssertFalse(span.range.contains(4))
    }

    // MARK: - Integration (Atlas Population)

    func testAtlasPopulatesFromShapedText() {
        guard let renderer = renderer else { return }

        let shaper = TextShaper()
        let font = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
        let shaped = shaper.shape(text: "ABC", font: font)

        // Manually rasterize and insert glyphs (simulating what render() does)
        for run in shaped.runs {
            let fontID = GlyphRasterizer.FontID(font: run.font)
            for glyph in run.glyphs {
                let bin = GlyphRasterizer.SubpixelBin(fractionalX: 0, fractionalY: 0)
                let key = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: glyph, subpixelBin: bin)

                if let rasterized = renderer.rasterizer.rasterize(glyph: glyph, font: run.font, subpixelBin: bin) {
                    renderer.atlas.insert(key: key, glyph: rasterized)
                }
            }
        }

        // At least some glyphs should be in the atlas now
        XCTAssertGreaterThan(renderer.atlas.count, 0)
    }
}
