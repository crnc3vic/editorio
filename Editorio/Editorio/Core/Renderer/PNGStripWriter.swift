//
//  PNGStripWriter.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Output side of `PNGStripDecoder` (board #68): turns decoded RGBA rows
//  into `StripImage` strips, downscaling on the way when the preview is
//  narrower than the image.
//

import CoreGraphics
import Foundation

/// Collects RGBA rows, scales them to the target width, and emits
/// compressed `StripImage.stripRows`-row strips. Downscaling keeps a small
/// rolling window of source rows and renders each batch of output rows from
/// the window with a margin, at the exact global row mapping, so batch
/// boundaries leave no seams.
final class PNGStripWriter {
    private let sourceWidth: Int, sourceHeight: Int
    private let outWidth: Int, outHeight: Int, scaleY: Double
    private let downscale: Bool
    private let space: CGColorSpace
    private let info = CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue)
    private let premultiplied = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue)
    // Plain arrays reserved once and shifted in place: no buffer is reallocated per
    // strip, so the allocator never holds large freed blocks between decodes.
    private var window: [UInt8] = [], windowStart = 0, windowRows = 0
    private var nextOut = 0
    private var output: [UInt8] = [], outputRowsDone = 0
    private var strips: [Data] = [], stripBytes = 0
    private let margin = 2, outBatch: Int
    /// Upper bound for the rolling window of source rows.
    static let windowBudget = 8 * 1024 * 1024
    /// Gives up (placeholder) once compressed strips pass the per-render
    /// budget, so a huge incompressible image cannot grow without bound.
    private let maxBytes = InlineImages.perRenderByteBudget

    init(sourceWidth: Int, sourceHeight: Int, scale: Double, colorSpace: CGColorSpace) {
        self.sourceWidth = sourceWidth
        self.sourceHeight = sourceHeight
        self.downscale = scale < 1
        self.outWidth = downscale ? max(1, Int((Double(sourceWidth) * scale).rounded())) : sourceWidth
        self.outHeight = downscale ? max(1, Int((Double(sourceHeight) * scale).rounded())) : sourceHeight
        self.scaleY = Double(outHeight) / Double(sourceHeight)
        self.space = colorSpace
        // As many output rows per batch as the window budget allows (1…32).
        let windowRows = Double(Self.windowBudget) / Double(sourceWidth * 4)
        self.outBatch = max(1, min(32, Int(windowRows * scaleY) - 2 * margin - 1))
        output.reserveCapacity(outWidth * 4 * (StripImage.stripRows + outBatch))
        // Exactly one batch's rows plus margins: reserving the whole budget cost 8 MB per decode.
        if downscale { window.reserveCapacity(sourceWidth * 4 * min(sourceHeight, Int(Double(outBatch) / scaleY) + 2 * margin + 4)) }
    }

    func append(_ rgba: [UInt8]) -> Bool {
        guard downscale else {
            output.append(contentsOf: rgba)
            return flush(final: false)
        }
        window.append(contentsOf: rgba)
        windowRows += 1
        while nextOut < outHeight {
            let end = min(outHeight, nextOut + outBatch)
            let needed = min(sourceHeight, Int((Double(end) / scaleY).rounded(.up)) + margin)
            guard windowStart + windowRows >= needed else { break }
            guard autoreleasepool(invoking: { emit(nextOut, end) }) else { return false }
            nextOut = end
            let keepFrom = min(windowStart + windowRows, max(windowStart, Int((Double(nextOut) / scaleY).rounded(.down)) - margin))
            let drop = keepFrom - windowStart
            if drop > 0 {
                window.removeFirst(drop * sourceWidth * 4)  // memmove within the reserved buffer
                windowStart += drop
                windowRows -= drop
            }
        }
        return flush(final: false)
    }

    func finish() -> StripImage? {
        guard flush(final: true), outputRowsDone == outHeight else { return nil }
        return StripImage(width: outWidth, height: outHeight, strips: strips, colorSpace: space,
                          bitmapInfo: downscale ? premultiplied : info)
    }

    /// Renders output rows `first..<end` from the source window.
    private func emit(_ first: Int, _ end: Int) -> Bool {
        let rows = end - first
        guard let ctx = CGContext(data: nil, width: outWidth, height: rows, bitsPerComponent: 8, bytesPerRow: outWidth * 4,
                                  space: space, bitmapInfo: premultiplied.rawValue), let base = ctx.data else { return false }
        ctx.interpolationQuality = .high
        // Source row r's top edge sits at output row r * scaleY; place the window
        // so that holds globally, then this context (output rows first..<end) clips it.
        let topInContext = Double(windowStart) * scaleY - Double(first)
        let height = Double(windowRows) * scaleY
        let drawn: Bool = window.withUnsafeBytes { bytes in
            // The image borrows the window's bytes for this synchronous draw only.
            guard let source = bytes.baseAddress,
                  let provider = CGDataProvider(dataInfo: nil, data: source, size: bytes.count, releaseData: { _, _, _ in }),
                  let image = CGImage(width: sourceWidth, height: windowRows, bitsPerComponent: 8, bitsPerPixel: 32,
                                      bytesPerRow: sourceWidth * 4, space: space, bitmapInfo: info, provider: provider,
                                      decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return false }
            ctx.draw(image, in: CGRect(x: 0, y: Double(rows) - topInContext - height, width: Double(outWidth), height: height))
            return true
        }
        guard drawn else { return false }
        output.append(contentsOf: UnsafeBufferPointer(start: base.assumingMemoryBound(to: UInt8.self), count: outWidth * 4 * rows))
        return true
    }

    private func flush(final: Bool) -> Bool {
        let rowBytes = outWidth * 4
        while output.count >= rowBytes * StripImage.stripRows || (final && !output.isEmpty) {
            let take = min(output.count, rowBytes * StripImage.stripRows)
            guard let packed = autoreleasepool(invoking: { output.withUnsafeBytes { StripImage.compress(Data($0.prefix(take))) } })
            else { return false }
            strips.append(packed)
            stripBytes += packed.count
            guard stripBytes <= maxBytes else { return false }
            outputRowsDone += take / rowBytes
            output.removeFirst(take)
        }
        return true
    }
}
