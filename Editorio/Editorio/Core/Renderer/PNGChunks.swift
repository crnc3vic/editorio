//
//  PNGChunks.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Chunk layer of `PNGStripDecoder` (board #68): reads a PNG's chunks with
//  plain, size-capped reads, verifies every CRC and the chunk order, and
//  keeps what the strip decoder needs. Hostile input returns nil.
//

import Foundation

struct PNGChunks {
    struct Header {
        var width = 0, height = 0, bitDepth = 0, colorType = 0, interlace = 0
        var channels: Int { [0: 1, 2: 3, 3: 1, 4: 2, 6: 4][colorType] ?? 0 }
        var rowBytes: Int { width * channels * bitDepth / 8 }
        var filterUnit: Int { max(1, channels * bitDepth / 8) }
    }

    var header = Header()
    var palette: [UInt8] = []
    var transparency: [UInt8] = []
    var idat = Data()

    /// Reads the chunks it needs with plain, size-capped reads (a mapped file
    /// can SIGBUS if truncated mid-decode) and verifies each one's CRC.
    /// Anything ImageIO would treat differently returns nil so it decodes
    /// instead: unknown critical chunks, bad CRCs, malformed or oversized
    /// known chunks (IDAT ≤ 128 MB total, iCCP ≤ 4 MB).
    static func read(_ url: URL) -> PNGChunks? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        func read(_ count: Int) -> Data? {
            if count == 0 { return Data() }
            guard let data = try? handle.read(upToCount: count), data.count == count else { return nil }
            return data
        }
        guard let signature = read(8), Array(signature) == [137, 80, 78, 71, 13, 10, 26, 10] else { return nil }
        let fileSize = (try? handle.seekToEnd()).map(Int.init) ?? 0
        guard (try? handle.seek(toOffset: 8)) != nil else { return nil }
        let limits = ["IHDR": 13, "PLTE": 768, "IDAT": 128 << 20, "tRNS": 256, "iCCP": 4 << 20, "sRGB": 1, "gAMA": 4, "cHRM": 32]
        var chunks = PNGChunks(), sawHeader = false, seen = Set<String>(), lastType: String?
        chunks.idat.reserveCapacity(min(fileSize, 128 << 20))  // one allocation, no doubling copies
        while let head = read(8) {
            let bytes = Array(head)
            let length = bytes[0..<4].reduce(0) { $0 << 8 | Int($1) }
            guard length < 1 << 31, bytes[4..<8].allSatisfy({ (65...90).contains($0) || (97...122).contains($0) }) else { return nil }
            let type = String(bytes: bytes[4..<8], encoding: .ascii) ?? ""
            guard sawHeader || type == "IHDR" else { return nil }  // IHDR must come first
            if type == "IEND" { return chunks }
            guard let limit = limits[type] else {
                guard bytes[4] >= 97 else { return nil }  // unknown critical chunk: not ours to guess
                lastType = "skipped"
                guard let here = try? handle.offset(), (try? handle.seek(toOffset: here + UInt64(length) + 4)) != nil else { return nil }
                continue
            }
            guard length <= limit, type != "IDAT" || chunks.idat.count + length <= limit else { return nil }
            // IDAT is read straight into the reserved buffer: no per-chunk copy (was 2× the file size at peak).
            let body: Data
            if type == "IDAT" {
                let start = chunks.idat.count
                chunks.idat.count += length
                let filled = chunks.idat.withUnsafeMutableBytes { readFully(handle.fileDescriptor, $0.baseAddress! + start, length) }
                guard filled else { return nil }
                body = chunks.idat[start..<start + length]
            } else {
                guard let data = read(length) else { return nil }
                body = data
            }
            guard let stored = read(4), stored.reduce(0, { $0 << 8 | UInt32($1) }) == crc32(bytes[4..<8], body) else { return nil }
            if type != "IDAT" { guard seen.insert(type).inserted, !seen.contains("IDAT") else { return nil } }  // once, before image data
            if type == "IDAT", let last = lastType, last != "IDAT", seen.contains("IDAT") { return nil }  // IDATs consecutive
            guard type != "tRNS" && type != "IDAT" || !(chunks.header.colorType == 3 && chunks.palette.isEmpty) else { return nil }
            if ["iCCP", "sRGB", "gAMA", "cHRM"].contains(type), seen.contains("PLTE") { return nil }  // colour info precedes PLTE
            lastType = type
            if type == "IDAT" { seen.insert("IDAT") }
            switch type {
            case "IHDR":
                guard !sawHeader, length == 13, body[10] == 0, body[11] == 0 else { return nil }
                func u32(_ at: Int) -> Int { body[at..<at + 4].reduce(0) { $0 << 8 | Int($1) } }
                chunks.header = Header(width: u32(0), height: u32(4), bitDepth: Int(body[8]), colorType: Int(body[9]), interlace: Int(body[12]))
                sawHeader = true
            case "PLTE": chunks.palette = Array(body)
            case "tRNS": chunks.transparency = Array(body)
            case "sRGB", "gAMA", "cHRM", "iCCP": break  // colour: ImageIO's reading is used (`colorSpace`)
            default: break  // IDAT: already in place
            }
        }
        return nil
    }

    private static func readFully(_ fd: Int32, _ buffer: UnsafeMutableRawPointer, _ count: Int) -> Bool {
        var done = 0
        while done < count {
            let n = Darwin.read(fd, buffer + done, count - done)
            guard n > 0 else { return false }
            done += n
        }
        return true
    }

    private static let crcTable: [UInt32] = (0..<256).map { n -> UInt32 in
        var c = UInt32(n)
        for _ in 0..<8 { c = c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 }
        return c
    }

    private static func crc32(_ type: ArraySlice<UInt8>, _ body: Data) -> UInt32 {
        var crc = UInt32.max
        crcTable.withUnsafeBufferPointer { table in
            func feed(_ p: UnsafePointer<UInt8>, _ n: Int) {
                var i = 0
                while i < n { crc = table[Int((crc ^ UInt32(p[i])) & 0xFF)] ^ (crc >> 8); i += 1 }
            }
            type.withUnsafeBufferPointer { feed($0.baseAddress!, $0.count) }
            body.withUnsafeBytes { if let base = $0.bindMemory(to: UInt8.self).baseAddress { feed(base, $0.count) } }
        }
        return ~crc
    }
}
