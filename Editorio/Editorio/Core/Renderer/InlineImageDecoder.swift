//
//  InlineImageDecoder.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Decodes local preview images (board #68) off the main thread at the
//  preview's on-screen pixel width (never above the source's), into
//  compressed `StripImage` strips: ImageIO downscales during decode, and
//  large PNGs (tall screenshots) are streamed by `PNGStripDecoder`, so no
//  full-size bitmap exists. Images still on screen are found again through
//  a weak table validated by file size + modification date + target width
//  (a re-render per keystroke costs one `stat` per image, not a decode).
//

import Cocoa
import ImageIO

/// One decoded, display-ready image, stored as compressed strips at the
/// preview's on-screen pixel width. Kept alive only by the attachments that
/// show it (see `InlineImageDecoder.live`).
final class DecodedImage {
    let strips: StripImage
    /// Natural display size in points (the source's pixel size, as browsers show it).
    let pointSize: CGSize
    /// Source pixel width after EXIF rotation; the stored width never exceeds it.
    let naturalPixelWidth: Int
    var byteCost: Int { strips.compressedBytes }
    var pixelWidth: Int { strips.width }
    /// Source file identity at decode time; a changed file is decoded again.
    fileprivate(set) var fileSize = 0
    fileprivate(set) var modified = Date.distantPast

    init(strips: StripImage, pointSize: CGSize, naturalPixelWidth: Int) {
        self.strips = strips
        self.pointSize = pointSize
        self.naturalPixelWidth = naturalPixelWidth
    }

    /// Whether this decode is sharp enough for `target` px (never below it,
    /// which would show soft) and not wastefully above it (≤ 30 % over).
    func fits(target: Int) -> Bool {
        let wanted = min(naturalPixelWidth, target)
        return pixelWidth >= wanted - 2 && pixelWidth <= wanted + max(8, wanted * 3 / 10)
    }
}

enum InlineImageDecoder {
    /// Pixel width images are decoded at: the widest preview's text column
    /// × its backing scale, set by `PreviewImageWidthTracker`. Never upscaled.
    /// nil until a preview has reported its width: nothing decodes before then.
    static var targetPixelWidth: Int? {
        get { liveLock.lock(); defer { liveLock.unlock() }; return target }
        set { liveLock.lock(); target = newValue.map { max(64, min($0, 8192)) }; liveLock.unlock() }
    }
    private static var target: Int?
    /// Non-PNG images larger than this on screen are decoded softer (no streaming decoder).
    static let maxWholeBytes = 16 * 1024 * 1024

    /// Images still shown somewhere, by path, held WEAKLY: the visible
    /// document's re-renders (⌘U, typing) reuse them without a decode. Their
    /// compressed strips also stay in `recent` (bounded) for tab switches.
    private static let live = NSMapTable<NSString, DecodedImage>.strongToWeakObjects()
    private static let liveLock = NSLock()
    private static let decodeLock = NSLock()
    /// Recently shown images, held strongly but only as their compressed strips
    /// (1–3 MB per document): switching back to a tab reuses them instead of
    /// decoding again. Re-decodes on every tab switch were the VM's 117 MB peak
    /// (each decode needs up to ~15 MB of scratch on top of the new tab's drawing).
    private static let recent: NSCache<NSString, DecodedImage> = {
        let cache = NSCache<NSString, DecodedImage>()
        cache.totalCostLimit = 24 * 1024 * 1024
        return cache
    }()

    static func removeAll() { liveLock.lock(); live.removeAllObjects(); liveLock.unlock(); recent.removeAllObjects() }

    /// Decoded images for `urls`, index-aligned; nil where a file is missing,
    /// unreadable (sandbox) or not an image. Decodes run one at a time,
    /// app-wide (`decodeLock`), so transients never stack.
    /// `decode: false` returns live hits only and is safe on the main thread;
    /// `decode: true` must not run there.
    static func images(for urls: [URL], decode: Bool) -> [DecodedImage?] {
        var decoded = [String: DecodedImage]()
        // Freed pages (the render that just ran, each previous decode) go back to the
        // system before every decode, so transients never stack (VM: 99 MB of freed but
        // resident decode buffers made a 120 MB peak).
        if decode { malloc_zone_pressure_relief(nil, 0) }
        for path in Set(urls.map(\.path)) {
            decoded[path] = autoreleasepool { image(atPath: path, decode: decode) }
            if decode { malloc_zone_pressure_relief(nil, 0) }
        }
        return urls.map { decoded[$0.path] }
    }

    /// A regular file is there, or the sandbox hides it (a folder grant may
    /// still reveal it). One `stat`; safe on the main thread.
    static func mayDecode(_ path: String) -> Bool {
        var info = stat()
        if stat(path, &info) == 0 { return info.st_mode & S_IFMT == S_IFREG }
        return errno == EPERM
    }

    /// True when the sandbox refuses to open the file (EPERM): the case a
    /// folder grant fixes. POSIX permissions (EACCES, e.g. chmod 000) are not:
    /// a grant cannot help, so those keep a plain placeholder and no bar.
    static func isBlocked(_ path: String) -> Bool {
        let fd = open(path, O_RDONLY)
        if fd >= 0 { close(fd); return false }
        return errno == EPERM
    }

    static func image(atPath path: String, decode allowDecode: Bool) -> DecodedImage? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path),
              (attrs[.type] as? FileAttributeType) == .typeRegular,
              let size = (attrs[.size] as? NSNumber)?.intValue,
              let modified = attrs[.modificationDate] as? Date else { return nil }
        let width = targetPixelWidth
        func cached() -> DecodedImage? {
            liveLock.lock(); defer { liveLock.unlock() }
            let key = path as NSString
            guard let hit = live.object(forKey: key) ?? recent.object(forKey: key), hit.fileSize == size,
                  hit.modified == modified, width.map(hit.fits(target:)) ?? true else { return nil }
            return hit
        }
        if let hit = cached() { return hit }
        guard allowDecode, let width else { return nil }
        decodeLock.lock(); defer { decodeLock.unlock() }
        if let hit = cached() { return hit }  // another render decoded it while we waited
        guard let image = autoreleasepool(invoking: { decode(URL(fileURLWithPath: path), targetWidth: width) }) else { return nil }
        image.fileSize = size
        image.modified = modified
        liveLock.lock()
        live.setObject(image, forKey: path as NSString)
        recent.setObject(image, forKey: path as NSString, cost: image.byteCost)
        if live.count > 64 {  // weak values leave keys behind: drop the dead ones now and then
            for case let key as NSString in live.keyEnumerator().allObjects where live.object(forKey: key) == nil { live.removeObject(forKey: key) }
        }
        liveLock.unlock()
        return image
    }

    private static func decode(_ url: URL, targetWidth: Int) -> DecodedImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        if url.pathExtension.lowercased() == "svg" { return decodeSVG(url, targetWidth: targetWidth) }  // ImageIO has no SVG
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions),
              CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              var width = (props[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue,
              var height = (props[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue,
              width >= 1, height >= 1 else { return nil }
        if let orientation = (props[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation >= 5 { swap(&width, &height) }
        let natural = CGSize(width: width, height: height)
        var scale = min(1, Double(targetWidth) / width)
        let outBytes = width * scale * height * scale * 4
        // PNGs stream row by row. Transient on the 4 #68 fixtures at 958 px:
        // 4–12 MB streamed vs 14–87 MB through ImageIO (whose output alone is
        // the whole bitmap: 30 MB for the 750×9978 screenshot).
        if (CGImageSourceGetType(source) as String?) == "public.png",
           let strips = PNGStripDecoder.decode(url: url, targetWidth: Int((width * scale).rounded())) {
            return DecodedImage(strips: strips, pointSize: natural, naturalPixelWidth: Int(width))
        }
        if outBytes > Double(maxWholeBytes) { scale *= (Double(maxWholeBytes) / outBytes).squareRoot() }
        let options = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, (max(width, height) * scale).rounded())
        ] as CFDictionary
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
              let strips = StripImage.make(from: cgImage) else { return nil }
        return DecodedImage(strips: strips, pointSize: natural, naturalPixelWidth: Int(width))
    }

    /// SVG through AppKit's own renderer (off the main thread, into a private
    /// bitmap), rasterised at the preview's pixel width: vector images are
    /// crisp at any size, so a small SVG renders at 2× its natural width.
    private static func decodeSVG(_ url: URL, targetWidth: Int) -> DecodedImage? {
        guard let svg = NSImage(contentsOf: url), svg.size.width >= 1, svg.size.height >= 1 else { return nil }
        let natural = svg.size
        var width = min(Double(targetWidth), natural.width * 2)
        width = min(width, (Double(maxWholeBytes) / 4 * natural.width / natural.height).squareRoot())
        let pixels = (w: max(1, Int(width.rounded())), h: max(1, Int((width * natural.height / natural.width).rounded())))
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixels.w, pixelsHigh: pixels.h, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        svg.draw(in: NSRect(x: 0, y: 0, width: pixels.w, height: pixels.h))
        NSGraphicsContext.restoreGraphicsState()
        guard let cgImage = rep.cgImage, let strips = StripImage.make(from: cgImage) else { return nil }
        return DecodedImage(strips: strips, pointSize: natural, naturalPixelWidth: Int(natural.width * 2))
    }
}
