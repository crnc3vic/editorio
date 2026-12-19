//
//  StripImage.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  A decoded preview image kept as LZ4-compressed horizontal strips
//  (board #68). Only the strips a draw actually touches are decompressed,
//  into one small app-wide cache, so a 750×9978 screenshot costs its
//  compressed size plus the strips on screen instead of a 30 MB bitmap.
//  Drawing goes through `StripAttachmentCell`, which the TextKit 1 preview,
//  the EditorTextView (TextKit 2) preview and PDF export/print all use.
//

import Cocoa

final class StripImage {
    /// Rows per strip, in stored pixels.
    static let stripRows = 256
    /// Decompressed strips kept app-wide, strictly bounded: NSCache trims
    /// lazily, and a fast scroll decompressing hundreds of strips overshot it
    /// (VM probe: 622 decompressions in one scroll burst, peak +15 MB).
    private static let decodedStrips = StripLRU(limit: 4 * 1024 * 1024)

    let width: Int
    let height: Int
    let compressedBytes: Int
    private let strips: [Data]
    private let colorSpace: CGColorSpace
    private let bitmapInfo: CGBitmapInfo
    private let key = UUID().uuidString

    /// `strips[i]` holds rows `i * stripRows ..< min(height, (i + 1) * stripRows)`
    /// as LZ4-compressed RGBA (4 bytes per pixel, rows packed, top first).
    init(width: Int, height: Int, strips: [Data], colorSpace: CGColorSpace, bitmapInfo: CGBitmapInfo) {
        self.width = width
        self.height = height
        self.strips = strips
        self.colorSpace = colorSpace
        self.bitmapInfo = bitmapInfo
        self.compressedBytes = strips.reduce(0) { $0 + $1.count }
    }

    /// Compresses one strip of packed RGBA rows.
    static func compress(_ rgba: Data) -> Data? {
        try? (rgba as NSData).compressed(using: .lz4) as Data
    }

    /// Slices a decoded image into strips. Peak extra memory: one strip.
    static func make(from image: CGImage) -> StripImage? {
        let width = image.width, height = image.height
        let space = image.colorSpace?.model == .rgb ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
        var strips: [Data] = []
        var top = 0
        while top < height {
            let rows = min(stripRows, height - top)
            let packed: Data? = autoreleasepool {
                guard let ctx = CGContext(data: nil, width: width, height: rows, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: space, bitmapInfo: info.rawValue), let base = ctx.data else { return nil }
                // CG's origin is bottom-left: shift the image so rows top..<top+rows land in this context.
                ctx.draw(image, in: CGRect(x: 0, y: rows + top - height, width: width, height: height))
                return compress(Data(bytesNoCopy: base, count: width * 4 * rows, deallocator: .none))
            }
            guard let packed else { return nil }
            strips.append(packed)
            top += rows
        }
        return StripImage(width: width, height: height, strips: strips, colorSpace: space, bitmapInfo: info)
    }

    private func strip(_ index: Int) -> CGImage? {
        let cacheKey = "\(key)#\(index)"
        if let hit = Self.decodedStrips.get(cacheKey) { return hit }
        let rows = min(Self.stripRows, height - index * Self.stripRows)
        // Own pool: a draw pass can decompress many strips, and autoreleased
        // buffers would otherwise live until the run loop turns.
        let image: CGImage? = autoreleasepool {
            guard let raw = try? (strips[index] as NSData).decompressed(using: .lz4) as Data,
                  raw.count == width * 4 * rows, let provider = CGDataProvider(data: raw as CFData) else { return nil }
            return CGImage(width: width, height: rows, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                           space: colorSpace, bitmapInfo: bitmapInfo, provider: provider, decode: nil,
                           shouldInterpolate: true, intent: .defaultIntent)
        }
        guard let image else { return nil }
        Self.decodedStrips.put(cacheKey, image, cost: width * 4 * rows)
        return image
    }

    /// Draws the strips intersecting the context's clip into `rect`
    /// (unflipped, the whole image's destination).
    func draw(in rect: CGRect, context ctx: CGContext) {
        guard height > 0, rect.height > 0 else { return }
        let clip = ctx.boundingBoxOfClipPath.intersection(rect)
        guard !clip.isNull, !clip.isEmpty else { return }
        let pointsPerRow = rect.height / CGFloat(height)
        // Rows counted from the top; clip is in bottom-up coordinates.
        let firstRow = max(0, Int(((rect.maxY - clip.maxY) / pointsPerRow).rounded(.down)))
        let lastRow = min(height - 1, Int(((rect.maxY - clip.minY) / pointsPerRow).rounded(.up)))
        guard firstRow <= lastRow else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setShouldAntialias(false)  // strips meet on whole device pixels: no seams
        ctx.interpolationQuality = .high
        func snapped(_ y: CGFloat) -> CGFloat {  // a user-space y on a device-pixel boundary
            let device = ctx.convertToDeviceSpace(CGPoint(x: rect.minX, y: y))
            return ctx.convertToUserSpace(CGPoint(x: device.x, y: device.y.rounded())).y
        }
        for index in (firstRow / Self.stripRows)...(lastRow / Self.stripRows) {
            guard let image = strip(index) else { continue }
            let top = snapped(rect.maxY - CGFloat(index * Self.stripRows) * pointsPerRow)
            let bottom = snapped(rect.maxY - CGFloat(index * Self.stripRows + image.height) * pointsPerRow)
            ctx.draw(image, in: CGRect(x: rect.minX, y: min(top, bottom), width: rect.width, height: abs(top - bottom)))
        }
    }
}

/// Byte-capped LRU that evicts synchronously on insert (thread-safe).
final class StripLRU {
    private var entries: [String: (image: CGImage, cost: Int)] = [:]
    private var order: [String] = []  // least recent first
    private var total = 0
    private let limit: Int
    private let lock = NSLock()

    init(limit: Int) { self.limit = limit }

    func get(_ key: String) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        guard let hit = entries[key] else { return nil }
        if let at = order.firstIndex(of: key) { order.remove(at: at); order.append(key) }
        return hit.image
    }

    func put(_ key: String, _ image: CGImage, cost: Int) {
        lock.lock(); defer { lock.unlock() }
        if let old = entries.updateValue((image, cost), forKey: key) {
            total -= old.cost
            order.removeAll { $0 == key }
        }
        order.append(key)
        total += cost
        while total > limit, order.count > 1 {
            let evicted = order.removeFirst()
            total -= entries.removeValue(forKey: evicted)?.cost ?? 0
        }
    }

    var byteCount: Int { lock.lock(); defer { lock.unlock() }; return total }
}
