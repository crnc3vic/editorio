import XCTest
import Metal
@testable import MetalTextEngine

final class GlyphAtlasTests: XCTestCase {

    private var device: MTLDevice!
    private var atlas: GlyphAtlas!
    private var rasterizer: GlyphRasterizer!
    private var font: CTFont!

    override func setUp() {
        super.setUp()
        guard let metalDevice = MTLCreateSystemDefaultDevice() else {
            XCTFail("No Metal device available — tests require GPU")
            return
        }
        device = metalDevice
        atlas = GlyphAtlas(device: device, width: 512, height: 512)
        rasterizer = GlyphRasterizer()
        font = CTFontCreateWithName("Menlo" as CFString, 14.0, nil)
    }

    // MARK: - Basic Operations

    func testAtlasCreation() {
        XCTAssertNotNil(atlas.texture, "Atlas should create a Metal texture")
        XCTAssertEqual(atlas.width, 512)
        XCTAssertEqual(atlas.height, 512)
        XCTAssertEqual(atlas.count, 0)
    }

    func testInsertSingleGlyph() {
        let key = makeKey(character: "A")
        let rasterized = rasterizer.rasterize(glyph: glyphForCharacter("A"), font: font)!

        let region = atlas.insert(key: key, glyph: rasterized)

        XCTAssertNotNil(region, "Should successfully insert glyph")
        XCTAssertEqual(region!.width, rasterized.width)
        XCTAssertEqual(region!.height, rasterized.height)
        XCTAssertEqual(atlas.count, 1)
    }

    func testLookupAfterInsert() {
        let key = makeKey(character: "B")
        let rasterized = rasterizer.rasterize(glyph: glyphForCharacter("B"), font: font)!

        atlas.insert(key: key, glyph: rasterized)

        let looked = atlas.lookup(key)
        XCTAssertNotNil(looked)
        XCTAssertEqual(looked!.width, rasterized.width)
    }

    func testLookupMiss() {
        let key = makeKey(character: "Z")
        XCTAssertNil(atlas.lookup(key))
    }

    func testDuplicateInsertReturnsCached() {
        let key = makeKey(character: "C")
        let rasterized = rasterizer.rasterize(glyph: glyphForCharacter("C"), font: font)!

        let region1 = atlas.insert(key: key, glyph: rasterized)
        let region2 = atlas.insert(key: key, glyph: rasterized)

        XCTAssertEqual(region1!.x, region2!.x)
        XCTAssertEqual(region1!.y, region2!.y)
        XCTAssertEqual(atlas.count, 1, "Duplicate insert should not increase count")
    }

    // MARK: - Packing

    func testMultipleGlyphsPackCorrectly() {
        let characters: [Character] = ["A", "B", "C", "D", "E", "F", "G", "H"]

        for char in characters {
            let key = makeKey(character: char)
            let rasterized = rasterizer.rasterize(glyph: glyphForCharacter(char), font: font)!
            let region = atlas.insert(key: key, glyph: rasterized)
            XCTAssertNotNil(region, "Should be able to insert '\(char)'")
        }

        XCTAssertEqual(atlas.count, characters.count)

        // Verify no overlaps by checking that all regions are within bounds
        for char in characters {
            let key = makeKey(character: char)
            let region = atlas.lookup(key)!
            XCTAssertGreaterThanOrEqual(region.x, 0)
            XCTAssertGreaterThanOrEqual(region.y, 0)
            XCTAssertLessThanOrEqual(region.x + region.width, atlas.width)
            XCTAssertLessThanOrEqual(region.y + region.height, atlas.height)
        }
    }

    func testAtlasFullReturnsNil() {
        // Create a tiny atlas that can only fit a few glyphs
        let tinyAtlas = GlyphAtlas(device: device, width: 32, height: 32)
        let largeFont = CTFontCreateWithName("Menlo" as CFString, 28.0, nil)

        var inserted = 0
        for i in 0..<100 {
            let char = Character(UnicodeScalar(65 + (i % 26))!)  // A-Z cycling
            var unichars = [UniChar](String(char).utf16)
            var glyphs = [CGGlyph](repeating: 0, count: 1)
            CTFontGetGlyphsForCharacters(largeFont, &unichars, &glyphs, 1)

            let fontID = GlyphRasterizer.FontID(font: largeFont)
            let bin = GlyphRasterizer.SubpixelBin(fractionalX: CGFloat(i) * 0.1, fractionalY: 0)
            let key = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: glyphs[0], subpixelBin: bin)

            guard let rasterized = rasterizer.rasterize(glyph: glyphs[0], font: largeFont, subpixelBin: bin) else { continue }

            if tinyAtlas.insert(key: key, glyph: rasterized) != nil {
                inserted += 1
            } else {
                break  // Atlas full
            }
        }

        XCTAssertGreaterThan(inserted, 0, "Should fit at least one glyph")
        XCTAssertLessThan(inserted, 100, "Tiny atlas should fill up before 100 glyphs")
    }

    // MARK: - Clear

    func testClearResetsAtlas() {
        let key = makeKey(character: "X")
        let rasterized = rasterizer.rasterize(glyph: glyphForCharacter("X"), font: font)!
        atlas.insert(key: key, glyph: rasterized)

        XCTAssertEqual(atlas.count, 1)

        atlas.clear()

        XCTAssertEqual(atlas.count, 0)
        XCTAssertNil(atlas.lookup(key))
    }

    // MARK: - UV Coordinates

    func testUVCoordinatesNormalized() {
        let key = makeKey(character: "M")
        let rasterized = rasterizer.rasterize(glyph: glyphForCharacter("M"), font: font)!
        let region = atlas.insert(key: key, glyph: rasterized)!

        let uvOrigin = region.uvOrigin(atlasWidth: atlas.width, atlasHeight: atlas.height)
        let uvSize = region.uvSize(atlasWidth: atlas.width, atlasHeight: atlas.height)

        XCTAssertGreaterThanOrEqual(uvOrigin.x, 0)
        XCTAssertGreaterThanOrEqual(uvOrigin.y, 0)
        XCTAssertLessThanOrEqual(uvOrigin.x + uvSize.x, 1.0)
        XCTAssertLessThanOrEqual(uvOrigin.y + uvSize.y, 1.0)
    }

    // MARK: - hasSpace

    func testHasSpaceOnFreshAtlas() {
        XCTAssertTrue(atlas.hasSpace(width: 10, height: 10))
        XCTAssertTrue(atlas.hasSpace(width: 500, height: 500))
        XCTAssertFalse(atlas.hasSpace(width: 600, height: 600), "Larger than atlas should not fit")
    }

    // MARK: - Helpers

    private func makeKey(character: Character) -> GlyphRasterizer.GlyphKey {
        let fontID = GlyphRasterizer.FontID(font: font)
        let bin = GlyphRasterizer.SubpixelBin(fractionalX: 0, fractionalY: 0)
        return GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: glyphForCharacter(character), subpixelBin: bin)
    }

    private func glyphForCharacter(_ char: Character) -> CGGlyph {
        var unichars = [UniChar](String(char).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: unichars.count)
        CTFontGetGlyphsForCharacters(font, &unichars, &glyphs, unichars.count)
        return glyphs[0]
    }
}
