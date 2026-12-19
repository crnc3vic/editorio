//
//  StripImageTests.swift
//  EditorioTests
//
//  Board #68: strip storage and the streaming PNG decoder.
//

import Compression
@testable import Editorio
import ImageIO
import XCTest

final class StripImageTests: XCTestCase {
    // MARK: - Test PNG writer (every filter type, exact pixels)

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private func crc(_ bytes: [UInt8]) -> UInt32 {
        ~bytes.reduce(UInt32.max) { Self.crcTable[Int(($0 ^ UInt32($1)) & 0xFF)] ^ ($0 >> 8) }
    }

    private func be32(_ v: Int) -> [UInt8] { [24, 16, 8, 0].map { UInt8((v >> $0) & 0xFF) } }

    private func chunk(_ type: String, _ body: [UInt8]) -> [UInt8] {
        let typed = Array(type.utf8) + body
        return be32(body.count) + typed + be32(Int(crc(typed)))
    }

    /// Encodes raw samples (rows of `width * channels * bytesPerSample`)
    /// with filter type `row % 5`, so every PNG filter is exercised.
    private func png(width: Int, height: Int, colorType: UInt8, bitDepth: UInt8, samples: [UInt8],
                     palette: [UInt8] = [], trns: [UInt8] = [], interlace: UInt8 = 0) throws -> Data {
        let rowBytes = samples.count / height
        let unit = max(1, rowBytes / width)
        var raw: [UInt8] = []
        var prev = [UInt8](repeating: 0, count: rowBytes)
        for y in 0..<height {
            let row = Array(samples[y * rowBytes..<(y + 1) * rowBytes])
            let filter = UInt8(y % 5)
            raw.append(filter)
            for i in 0..<rowBytes {
                let a = i >= unit ? Int(row[i - unit]) : 0, b = Int(prev[i]), c = i >= unit ? Int(prev[i - unit]) : 0
                let p: Int
                switch filter {
                case 0: p = 0
                case 1: p = a
                case 2: p = b
                case 3: p = (a + b) >> 1
                default:
                    let e = a + b - c, pa = abs(e - a), pb = abs(e - b), pc = abs(e - c)
                    p = pa <= pb && pa <= pc ? a : (pb <= pc ? b : c)
                }
                raw.append(row[i] &- UInt8(truncatingIfNeeded: p))
            }
            prev = row
        }
        let deflated = Array(try (Data(raw) as NSData).compressed(using: .zlib) as Data)
        var adlerA: UInt32 = 1, adlerB: UInt32 = 0
        for byte in raw { adlerA = (adlerA + UInt32(byte)) % 65521; adlerB = (adlerB + adlerA) % 65521 }
        let zlib = [0x78, 0x9C] + deflated + be32(Int(adlerB << 16 | adlerA))
        var out: [UInt8] = [137, 80, 78, 71, 13, 10, 26, 10]
        out += chunk("IHDR", be32(width) + be32(height) + [bitDepth, colorType, 0, 0, interlace])
        if !palette.isEmpty { out += chunk("PLTE", palette) }
        if !trns.isEmpty { out += chunk("tRNS", trns) }
        out += chunk("IDAT", zlib) + chunk("IEND", [])
        return Data(out)
    }

    private func write(_ data: Data) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("strip-\(UUID().uuidString).png")
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    /// Straight RGBA of `image` drawn 1:1 into an sRGB premultiplied context.
    private func pixels(of strips: StripImage) -> [UInt8] {
        let w = strips.width, h = strips.height
        var buffer = [UInt8](repeating: 0, count: w * h * 4)
        buffer.withUnsafeMutableBytes { raw in
            let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.interpolationQuality = .none
            strips.draw(in: CGRect(x: 0, y: 0, width: w, height: h), context: ctx)
        }
        return buffer
    }

    private func rgb(_ x: Int, _ y: Int) -> (UInt8, UInt8, UInt8) {
        (UInt8((x * 7 + y * 3) & 0xFF), UInt8((x * y) & 0xFF), UInt8((255 - x + y * 11) & 0xFF))
    }

    // MARK: - Decoder

    func test_png_rgb8_allFilters_exactPixels_acrossStrips() throws {
        let w = 37, h = 600  // three strips, the last one partial
        var samples: [UInt8] = []
        for y in 0..<h { for x in 0..<w { let c = rgb(x, y); samples += [c.0, c.1, c.2] } }
        let url = try write(png(width: w, height: h, colorType: 2, bitDepth: 8, samples: samples))
        let strips = try XCTUnwrap(PNGStripDecoder.decode(url: url, targetWidth: 4000))
        XCTAssertEqual(strips.width, w); XCTAssertEqual(strips.height, h)
        let px = pixels(of: strips)
        for y in [0, 1, 255, 256, 257, 511, 512, 599] { for x in [0, 1, 18, 36] {
            let c = rgb(x, y), i = (y * w + x) * 4
            XCTAssertEqual([px[i], px[i + 1], px[i + 2], px[i + 3]], [c.0, c.1, c.2, 255], "pixel \(x),\(y)")
        } }
    }

    func test_png_rgb16_rgba8_palette_matchImageIO_grayFallsBack() throws {
        let w = 23, h = 300
        var gray16: [UInt8] = [], rgb16: [UInt8] = [], rgba: [UInt8] = [], indexed: [UInt8] = []
        for y in 0..<h { for x in 0..<w {
            let v = UInt8((x * 11 + y) & 0xFF)
            gray16 += [v, 0x5A]
            rgb16 += [v, 0x5A, UInt8(y & 0xFF), 0xFF, 0x80, UInt8(x & 0xFF)]
            rgba += [v, UInt8(y & 0xFF), 200, 255]
            indexed.append(UInt8((x + y) % 4))
        } }
        let palette: [UInt8] = [255, 0, 0, 0, 255, 0, 0, 0, 255, 250, 250, 250]
        let gray = try write(png(width: w, height: h, colorType: 0, bitDepth: 16, samples: gray16))
        XCTAssertNil(PNGStripDecoder.decode(url: gray, targetWidth: 4000), "gray keeps ImageIO's gray colour space: ImageIO decodes it")
        let files = [
            try png(width: w, height: h, colorType: 2, bitDepth: 16, samples: rgb16),
            try png(width: w, height: h, colorType: 6, bitDepth: 8, samples: rgba),
            try png(width: w, height: h, colorType: 3, bitDepth: 8, samples: indexed, palette: palette)
        ]
        for data in files {
            let url = try write(data)
            let mine = pixels(of: try XCTUnwrap(PNGStripDecoder.decode(url: url, targetWidth: 4000)))
            let source = CGImageSourceCreateWithURL(url as CFURL, nil)!
            let reference = pixels(of: try XCTUnwrap(StripImage.make(from: CGImageSourceCreateImageAtIndex(source, 0, nil)!)))
            let worst = zip(mine, reference).map { abs(Int($0) - Int($1)) }.max() ?? 0
            XCTAssertLessThanOrEqual(worst, 1, "streamed decode matches ImageIO within 1 LSB")
        }
    }

    func test_png_paletteTransparency_andUnsupportedVariants() throws {
        let indexed: [UInt8] = [0, 1, 1, 0]
        let url = try write(png(width: 2, height: 2, colorType: 3, bitDepth: 8, samples: indexed,
                                palette: [10, 20, 30, 40, 50, 60], trns: [0]))
        let px = pixels(of: try XCTUnwrap(PNGStripDecoder.decode(url: url, targetWidth: 100)))
        XCTAssertEqual(px[3], 0, "palette index 0 is transparent via tRNS")
        XCTAssertEqual(Array(px[4..<8]), [40, 50, 60, 255])
        let interlaced = try write(png(width: 2, height: 2, colorType: 3, bitDepth: 8, samples: indexed,
                                       palette: [1, 2, 3, 4, 5, 6], interlace: 1))
        XCTAssertNil(PNGStripDecoder.decode(url: interlaced, targetWidth: 100), "Adam7 falls back to ImageIO")
        var truncated = try png(width: 2, height: 2, colorType: 3, bitDepth: 8, samples: indexed, palette: [1, 2, 3, 4, 5, 6])
        truncated.removeLast(30)
        XCTAssertNil(PNGStripDecoder.decode(url: try write(truncated), targetWidth: 100), "corrupt input is rejected, not crashed on")
    }

    func test_png_downscalesTallImageToTargetWidth() throws {
        let w = 400, h = 3000
        let samples = [UInt8](repeating: 128, count: w * h * 3)
        let url = try write(png(width: w, height: h, colorType: 2, bitDepth: 8, samples: samples))
        let strips = try XCTUnwrap(PNGStripDecoder.decode(url: url, targetWidth: 100))
        XCTAssertEqual(strips.width, 100)
        XCTAssertEqual(strips.height, 750)
        XCTAssertLessThan(strips.compressedBytes, 100 * 750 * 4 / 10, "flat content compresses")
        let px = pixels(of: strips)
        XCTAssertEqual(Int(px[(700 * 100 + 50) * 4]), 128, accuracy: 2)
    }

    // MARK: - Strips

    func test_stripImage_roundTrip_andFits() throws {
        let w = 64, h = 520
        var samples: [UInt8] = []
        for y in 0..<h { for x in 0..<w { let c = rgb(x, y); samples += [c.0, c.1, c.2] } }
        let url = try write(png(width: w, height: h, colorType: 2, bitDepth: 8, samples: samples))
        let image = CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!
        let strips = try XCTUnwrap(StripImage.make(from: image))
        let px = pixels(of: strips)
        let c = rgb(5, 300), i = (300 * w + 5) * 4
        XCTAssertEqual([px[i], px[i + 1], px[i + 2]], [c.0, c.1, c.2])
        let decoded = DecodedImage(strips: strips, pointSize: CGSize(width: w, height: h), naturalPixelWidth: w)
        XCTAssertTrue(decoded.fits(target: 2000), "never needs more than the source width")
        XCTAssertTrue(decoded.fits(target: 66))
        XCTAssertFalse(decoded.fits(target: 32), "a much narrower preview gets a smaller decode")
        let soft = DecodedImage(strips: strips, pointSize: CGSize(width: 200, height: 1625), naturalPixelWidth: 200)
        XCTAssertFalse(soft.fits(target: 70), "a decode narrower than the column would show soft: re-decode")
        XCTAssertTrue(soft.fits(target: 64))
    }

    func test_png_hostileHeaderAndChunks_rejectOrSkip() throws {
        var huge = try png(width: 2, height: 2, colorType: 2, bitDepth: 8, samples: [UInt8](repeating: 9, count: 12))
        huge.replaceSubrange(16..<24, with: be32(30_000) + be32(30_000))  // IHDR claims 900 MP over a 4-pixel IDAT
        huge.replaceSubrange(29..<33, with: be32(Int(crc(Array(huge[12..<29])))))  // with a valid CRC, so the size rule decides
        XCTAssertNil(PNGStripDecoder.decode(url: try write(huge), targetWidth: 1000))
        let oversizedTRNS = [UInt8](repeating: 0, count: 300)  // invalid tRNS: ImageIO's call, not ours
        let bad = try png(width: 2, height: 2, colorType: 2, bitDepth: 8, samples: [UInt8](repeating: 9, count: 12), trns: oversizedTRNS)
        XCTAssertNil(PNGStripDecoder.decode(url: try write(bad), targetWidth: 100))
        var badCRC = try png(width: 2, height: 2, colorType: 2, bitDepth: 8, samples: [UInt8](repeating: 9, count: 12))
        badCRC[30] ^= 0xFF
        XCTAssertNil(PNGStripDecoder.decode(url: try write(badCRC), targetWidth: 100), "IHDR CRC mismatch")
    }

    func test_stripLRU_neverExceedsItsLimit_andKeepsRecentlyUsed() throws {
        let ctx = try XCTUnwrap(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 16,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(ctx.makeImage())
        let lru = StripLRU(limit: 1000)
        for i in 0..<50 {
            lru.put("k\(i)", image, cost: 300)
            XCTAssertLessThanOrEqual(lru.byteCount, 1000, "evicts on insert, never above the limit")
            if i >= 1 { XCTAssertNotNil(lru.get("k\(i - 1)"), "the previous strip is still there") }
        }
        XCTAssertNil(lru.get("k0"))
    }
}
