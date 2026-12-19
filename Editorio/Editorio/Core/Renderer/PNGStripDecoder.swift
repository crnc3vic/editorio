//
//  PNGStripDecoder.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Streams a PNG straight into `StripImage` strips (board #68) so a very
//  tall screenshot never exists as one bitmap: ImageIO's thumbnail API
//  always allocates the whole output (30 MB for 750×9978). Chunks are read
//  with plain, size-capped reads, IDAT is inflated with the Compression
//  framework a slice at a time, and rows are unfiltered with one previous
//  row of state. Peak extra memory: the compressed IDAT, a small window of
//  source rows and one output strip.
//
//  Scope: exactly what it reproduces like ImageIO (see `supported`):
//  non-interlaced RGB (8/16 bit), RGBA (8 bit) and 8-bit palette (+ tRNS),
//  in ImageIO's own colour space for the file, every chunk CRC-checked and
//  the zlib Adler-32 verified. Anything else returns nil and the caller
//  uses ImageIO.
//

import Compression
import CoreGraphics
import Foundation
import ImageIO

enum PNGStripDecoder {
    /// Decodes `url` scaled to at most `targetWidth` pixels wide, or nil.
    static func decode(url: URL, targetWidth: Int) -> StripImage? {
        guard let chunks = PNGChunks.read(url), supported(chunks) else { return nil }
        let header = chunks.header
        let scale = min(1, Double(max(1, targetWidth)) / Double(header.width))
        // The downscale window holds ~(batch + 5) / scale source rows; keep it ≤ 8 MB or let ImageIO subsample.
        let windowRowBytes = Double(header.width * 4), budget = Double(PNGStripWriter.windowBudget)
        guard scale >= 1 || (1 / scale + 5) * windowRowBytes <= budget else { return nil }
        guard let space = colorSpace(url) else { return nil }
        let writer = PNGStripWriter(sourceWidth: header.width, sourceHeight: header.height, scale: scale, colorSpace: space)
        let unpack = rowUnpacker(chunks)
        var rgba = [UInt8](repeating: 0, count: header.width * 4)
        let ok = inflateRows(chunks.idat, header: header) { row in
            unpack(row, &rgba) && writer.append(rgba)
        }
        return ok ? writer.finish() : nil
    }

    // MARK: - Chunks

    /// Only what this decoder reproduces exactly like ImageIO: non-interlaced
    /// RGB (8/16 bit), RGBA (8 bit) and 8-bit palette images. Gray images
    /// (ImageIO keeps a gray colour space) go to ImageIO.
    private static func supported(_ c: PNGChunks) -> Bool {
        let h = c.header
        guard h.width > 0, h.height > 0, h.width <= 1 << 15, h.height <= 1 << 18, h.width * h.height <= 200_000_000,
              h.interlace == 0, !c.idat.isEmpty else { return false }
        switch h.colorType {
        case 2: return (h.bitDepth == 8 || h.bitDepth == 16) && (c.transparency.isEmpty || c.transparency.count == 6)
        case 6: return h.bitDepth == 8 && c.transparency.isEmpty  // 16-bit alpha: ImageIO premultiplies at 16 bit
        case 3: return h.bitDepth == 8 && !c.palette.isEmpty && c.palette.count % 3 == 0 && c.transparency.count <= c.palette.count / 3
        default: return false
        }
    }

    /// The colour space ImageIO gives this file (iCCP, sRGB, gAMA/cHRM or its
    /// default), read from the header without decoding pixels, so colours
    /// match ImageIO by construction, including for damaged profiles.
    private static func colorSpace(_ url: URL) -> CGColorSpace? {
        let noCache = [kCGImageSourceShouldCache: false, kCGImageSourceShouldCacheImmediately: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, noCache),
              let image = CGImageSourceCreateImageAtIndex(source, 0, noCache),
              var space = image.colorSpace else { return nil }
        if space.model == .indexed, let base = space.baseColorSpace { space = base }  // palette without tRNS
        return space.model == .rgb ? space : nil
    }

    // MARK: - Inflate + unfilter

    /// Inflates the zlib stream and hands each unfiltered scanline (filter
    /// byte stripped) to `row`. Returns false on corrupt data or when `row`
    /// returns false.
    private static func inflateRows(_ idat: Data, header: PNGChunks.Header, row: (UnsafeBufferPointer<UInt8>) -> Bool) -> Bool {
        // zlib header: deflate, no preset dictionary, valid check bits.
        guard idat.count > 6, idat[idat.startIndex] & 0x0F == 8, idat[idat.startIndex + 1] & 0x20 == 0,
              (Int(idat[idat.startIndex]) << 8 | Int(idat[idat.startIndex + 1])) % 31 == 0 else { return false }
        let stride = header.rowBytes + 1, unit = header.filterUnit
        var current = [UInt8](repeating: 0, count: stride), previous = [UInt8](repeating: 0, count: stride)
        var filled = 0, rowsDone = 0, trailing = 0
        var adler = Adler32()
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { compression_stream_destroy(stream); stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return false }
        let chunk = 64 * 1024
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { out.deallocate() }
        return idat.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> Bool in
            let base = raw.bindMemory(to: UInt8.self).baseAddress!
            stream.pointee.src_ptr = UnsafePointer(base + 2)  // past the zlib header
            stream.pointee.src_size = idat.count - 2
            while true {
                stream.pointee.dst_ptr = out
                stream.pointee.dst_size = chunk
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                guard status != COMPRESSION_STATUS_ERROR else { return false }
                let produced = chunk - stream.pointee.dst_size
                adler.update(out, produced)
                var consumed = 0
                while consumed < produced, rowsDone < header.height {
                    let take = min(stride - filled, produced - consumed)
                    current.withUnsafeMutableBufferPointer { _ = memcpy($0.baseAddress! + filled, out + consumed, take) }
                    filled += take; consumed += take
                    guard filled == stride else { continue }
                    guard unfilter(&current, previous: previous, unit: unit) else { return false }
                    let accepted = current.withUnsafeBufferPointer { row(UnsafeBufferPointer(rebasing: $0[1...])) }
                    guard accepted else { return false }
                    swap(&current, &previous)
                    filled = 0; rowsDone += 1
                }
                trailing += produced - consumed
                // Data past the last row is allowed (ImageIO ignores it) but bounded: a deflate bomb ends here.
                guard trailing <= 1 << 20 else { return false }
                if status == COMPRESSION_STATUS_END { break }
                guard produced > 0 else { return false }  // input exhausted before the stream ended
            }
            // The stream's Adler-32 (its last 4 bytes; the Compression framework
            // consumes them without checking) must match: a corrupt stream can
            // inflate "successfully". Junk after the stream fails this too → ImageIO.
            guard rowsDone == header.height else { return false }
            let stored = (idat.count - 4..<idat.count).reduce(UInt32(0)) { $0 << 8 | UInt32(base[$1]) }
            return stored == adler.value
        }
    }

    private struct Adler32 {
        private var a: UInt32 = 1, b: UInt32 = 0
        var value: UInt32 { b << 16 | a }
        mutating func update(_ p: UnsafePointer<UInt8>, _ n: Int) {
            var i = 0
            while i < n {
                let end = min(n, i + 5552)  // largest run before the sums can overflow
                while i < end { a &+= UInt32(p[i]); b &+= a; i += 1 }
                a %= 65521; b %= 65521
            }
        }
    }

    private static func unfilter(_ row: inout [UInt8], previous: [UInt8], unit: Int) -> Bool {
        let filter = row[0], n = row.count
        guard filter <= 4 else { return false }
        if filter == 0 { return true }
        row.withUnsafeMutableBufferPointer { xb in
            previous.withUnsafeBufferPointer { pb in
                let x = xb.baseAddress!, p = pb.baseAddress!
                // `while` over raw pointers: a `for … in` range costs an iterator
                // call per byte in Debug builds (this loop was 80 % of decode time).
                var i = 1
                switch filter {
                case 1:
                    i = 1 + unit
                    while i < n { x[i] &+= x[i - unit]; i += 1 }
                case 2:
                    while i < n { x[i] &+= p[i]; i += 1 }
                case 3:
                    while i <= unit && i < n { x[i] &+= p[i] >> 1; i += 1 }
                    while i < n { x[i] &+= UInt8((UInt16(x[i - unit]) + UInt16(p[i])) >> 1); i += 1 }
                default:
                    while i <= unit && i < n { x[i] &+= p[i]; i += 1 }  // a = c = 0: Paeth picks b
                    while i < n {
                        let a = Int(x[i - unit]), b = Int(p[i]), c = Int(p[i - unit])
                        let pa = abs(b - c), pb = abs(a - c), pc = abs(a + b - 2 * c)
                        x[i] &+= UInt8(truncatingIfNeeded: pa <= pb && pa <= pc ? a : (pb <= pc ? b : c))
                        i += 1
                    }
                }
            }
        }
        return true
    }

    // MARK: - Pixel conversion

    /// Converts one scanline to non-premultiplied RGBA8; false on a palette
    /// index past the palette (invalid PNG; ImageIO's output for it is its own).
    private static func rowUnpacker(_ c: PNGChunks) -> (UnsafeBufferPointer<UInt8>, inout [UInt8]) -> Bool {
        let h = c.header, step = h.bitDepth / 8, channels = h.channels, width = h.width
        var lut = [UInt8](repeating: 0, count: 256 * 4)  // palette index → RGBA
        let entries = c.palette.count / 3
        if h.colorType == 3 {
            for i in 0..<256 where i * 3 + 2 < c.palette.count {
                lut[i * 4] = c.palette[i * 3]; lut[i * 4 + 1] = c.palette[i * 3 + 1]; lut[i * 4 + 2] = c.palette[i * 3 + 2]
                lut[i * 4 + 3] = i < c.transparency.count ? c.transparency[i] : 255
            }
        }
        let keyed = h.colorType == 2 && c.transparency.count == 6
        // tRNS stores each key sample as 16 bits; 8-bit images use the low byte.
        let key = keyed ? (0..<channels).map { (c.transparency[$0 * 2], c.transparency[$0 * 2 + 1]) } : []
        func matches(_ s: UnsafePointer<UInt8>, _ k: Int) -> Bool {
            step == 2 ? s[k * 2] == key[k].0 && s[k * 2 + 1] == key[k].1 : s[k] == key[k].1
        }
        return { srcBuffer, dst in
            dst.withUnsafeMutableBufferPointer { db in
                let src = srcBuffer.baseAddress!, d = db.baseAddress!
                if h.colorType == 6 && step == 1 && !keyed { memcpy(d, src, width * 4); return true }
                var x = 0
                while x < width {
                    let s = src + x * channels * step, o = d + x * 4
                    x += 1
                    switch h.colorType {
                    case 2: o[0] = s[0]; o[1] = s[step]; o[2] = s[2 * step]; o[3] = 255
                    case 3:
                        guard Int(s[0]) < entries else { return false }
                        let i = Int(s[0]) * 4; o[0] = lut[i]; o[1] = lut[i + 1]; o[2] = lut[i + 2]; o[3] = lut[i + 3]
                    default: o[0] = s[0]; o[1] = s[step]; o[2] = s[2 * step]; o[3] = s[3 * step]
                    }
                    if keyed, matches(s, 0), matches(s, 1), matches(s, 2) { o[3] = 0 }
                }
                return true
            }
        }
    }
}
