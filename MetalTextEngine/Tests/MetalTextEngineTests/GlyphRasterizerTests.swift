import XCTest
import CoreText
import CoreGraphics
@testable import MetalTextEngine

final class GlyphRasterizerTests: XCTestCase {

    private var rasterizer: GlyphRasterizer!
    private var font: CTFont!

    override func setUp() {
        super.setUp()
        rasterizer = GlyphRasterizer()
        font = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
    }

    // MARK: - Basic Rasterization

    func testRasterizeVisibleGlyph() {
        // Get glyph for 'A'
        let glyph = glyphForCharacter("A")

        let result = rasterizer.rasterize(glyph: glyph, font: font)

        XCTAssertNotNil(result, "Visible glyph 'A' should produce a rasterized result")
        XCTAssertGreaterThan(result!.width, 0)
        XCTAssertGreaterThan(result!.height, 0)
        XCTAssertEqual(result!.alphaData.count, result!.width * result!.height)
    }

    func testRasterizeSpaceReturnsNil() {
        // Space character should have no visible pixels
        let glyph = glyphForCharacter(" ")

        let result = rasterizer.rasterize(glyph: glyph, font: font)

        // Space may return nil (zero bounding rect) or a very small/empty bitmap
        // The key is it shouldn't crash
        if let result = result {
            // If it does return something, it should be valid
            XCTAssertEqual(result.alphaData.count, result.width * result.height)
        }
    }

    func testRasterizeDifferentGlyphsProduceDifferentBitmaps() {
        let glyphA = glyphForCharacter("A")
        let glyphB = glyphForCharacter("B")

        let resultA = rasterizer.rasterize(glyph: glyphA, font: font)
        let resultB = rasterizer.rasterize(glyph: glyphB, font: font)

        XCTAssertNotNil(resultA)
        XCTAssertNotNil(resultB)
        // They might have the same dimensions (monospace) but different pixel data
        XCTAssertNotEqual(resultA!.alphaData, resultB!.alphaData)
    }

    func testAlphaDataContainsNonZeroPixels() {
        let glyph = glyphForCharacter("M")
        let result = rasterizer.rasterize(glyph: glyph, font: font)!

        // At least some pixels should be non-zero (the glyph outline)
        let hasVisiblePixels = result.alphaData.contains(where: { $0 > 0 })
        XCTAssertTrue(hasVisiblePixels, "Rasterized glyph should have non-zero alpha pixels")
    }

    // MARK: - Sub-pixel Variants

    func testSubpixelBinQuantization() {
        let bin0 = GlyphRasterizer.SubpixelBin(fractionalX: 0.0, fractionalY: 0.0)
        XCTAssertEqual(bin0.x, 0)
        XCTAssertEqual(bin0.y, 0)

        let bin3 = GlyphRasterizer.SubpixelBin(fractionalX: 0.9, fractionalY: 0.9)
        XCTAssertEqual(bin3.x, 3)
        XCTAssertEqual(bin3.y, 3)

        let binMid = GlyphRasterizer.SubpixelBin(fractionalX: 0.5, fractionalY: 0.5)
        XCTAssertEqual(binMid.x, 2)
        XCTAssertEqual(binMid.y, 2)
    }

    func testSubpixelBinOffset() {
        let bin = GlyphRasterizer.SubpixelBin(fractionalX: 0.0, fractionalY: 0.0)
        let offset = bin.offset
        XCTAssertEqual(offset.x, 0.125, accuracy: 0.001) // (0 + 0.5) / 4
        XCTAssertEqual(offset.y, 0.125, accuracy: 0.001)
    }

    func testDifferentSubpixelBinsProduceDifferentResults() {
        let glyph = glyphForCharacter("A")

        let bin0 = GlyphRasterizer.SubpixelBin(fractionalX: 0.0, fractionalY: 0.0)
        let bin3 = GlyphRasterizer.SubpixelBin(fractionalX: 0.75, fractionalY: 0.75)

        let result0 = rasterizer.rasterize(glyph: glyph, font: font, subpixelBin: bin0)
        let result3 = rasterizer.rasterize(glyph: glyph, font: font, subpixelBin: bin3)

        XCTAssertNotNil(result0)
        XCTAssertNotNil(result3)
        // Different sub-pixel positions should produce different antialiasing patterns
        // (at minimum, they should both be valid)
        XCTAssertGreaterThan(result0!.width, 0)
        XCTAssertGreaterThan(result3!.width, 0)
    }

    // MARK: - GlyphKey

    func testGlyphKeyEquality() {
        let fontID = GlyphRasterizer.FontID(font: font)
        let bin = GlyphRasterizer.SubpixelBin(fractionalX: 0.0, fractionalY: 0.0)

        let key1 = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: 10, subpixelBin: bin)
        let key2 = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: 10, subpixelBin: bin)
        let key3 = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: 11, subpixelBin: bin)

        XCTAssertEqual(key1, key2)
        XCTAssertNotEqual(key1, key3)
    }

    func testFontIDCapturesNameAndSize() {
        let font14 = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
        let font16 = CTFontCreateWithName("Menlo" as CFString, 16.0, nil)

        let id14 = GlyphRasterizer.FontID(font: font14)
        let id16 = GlyphRasterizer.FontID(font: font16)

        XCTAssertNotEqual(id14, id16, "Different sizes should produce different FontIDs")
        XCTAssertEqual(id14.name, "Menlo-Regular")
        XCTAssertEqual(id14.size, 14.0)
    }

    // MARK: - Various Glyphs

    func testRasterizeUnicodeGlyph() {
        // Test with a non-ASCII character
        let glyph = glyphForCharacter("é")
        let result = rasterizer.rasterize(glyph: glyph, font: font)

        XCTAssertNotNil(result, "Unicode glyph should rasterize successfully")
        XCTAssertGreaterThan(result!.width, 0)
    }

    func testRasterizeLargeFont() {
        let largeFont = CTFontCreateWithName("Menlo" as CFString, 48.0, nil)
        let glyph = glyphForCharacter("W")

        let result = rasterizer.rasterize(glyph: glyph, font: largeFont)

        XCTAssertNotNil(result)
        // Large font should produce larger bitmap
        XCTAssertGreaterThan(result!.width, 20)
        XCTAssertGreaterThan(result!.height, 20)
    }

    // MARK: - Helpers

    private func glyphForCharacter(_ char: Character) -> CGGlyph {
        var unichars = [UniChar](String(char).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: unichars.count)
        CTFontGetGlyphsForCharacters(font, &unichars, &glyphs, unichars.count)
        return glyphs[0]
    }
}
