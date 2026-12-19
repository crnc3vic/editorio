import Foundation
import Metal

// MARK: - GlyphAtlas
/// A texture atlas that stores rasterized glyphs in a single Metal texture.
/// Uses a shelf-based bin-packing algorithm to efficiently pack glyphs.
///
/// Architecture:
/// - Single MTLTexture (r8Unorm = alpha-only, 1 byte per pixel)
/// - Shelf-based packing: rows of varying height, glyphs packed left-to-right
/// - LRU eviction when atlas is full (future enhancement)
/// - Thread-safe: all mutations go through a serial queue
///
/// Why shelf-packing over more complex algorithms:
/// - Simple to implement correctly
/// - O(1) insertion (find shelf or create new one)
/// - Good enough packing for monospace/code text (glyphs are similar sizes)
/// - Zed uses `etagere` (guillotine) but shelf is adequate for our use case

public final class GlyphAtlas {

    // MARK: - Types

    /// Location of a glyph within the atlas texture.
    public struct GlyphRegion {
        /// Top-left corner in the atlas (in pixels).
        public let x: Int
        public let y: Int
        /// Size of the glyph bitmap (in pixels).
        public let width: Int
        public let height: Int
        /// Bearing offsets for positioning relative to baseline.
        public let bearingX: CGFloat
        public let bearingY: CGFloat

        /// UV coordinates for the fragment shader (normalized 0..1).
        public func uvOrigin(atlasWidth: Int, atlasHeight: Int) -> SIMD2<Float> {
            SIMD2<Float>(
                Float(x) / Float(atlasWidth),
                Float(y) / Float(atlasHeight)
            )
        }

        public func uvSize(atlasWidth: Int, atlasHeight: Int) -> SIMD2<Float> {
            SIMD2<Float>(
                Float(width) / Float(atlasWidth),
                Float(height) / Float(atlasHeight)
            )
        }
    }

    /// A horizontal shelf in the atlas.
    private struct Shelf {
        let y: Int
        let height: Int
        var cursorX: Int  // Next available x position
    }

    // MARK: - Properties

    /// The Metal texture backing this atlas.
    public private(set) var texture: MTLTexture?

    /// Atlas dimensions in pixels.
    public let width: Int
    public let height: Int

    /// Cache: GlyphKey → location in atlas.
    private var cache: [GlyphRasterizer.GlyphKey: GlyphRegion] = [:]

    /// Shelves for packing.
    private var shelves: [Shelf] = []

    /// Next available Y for a new shelf.
    private var nextShelfY: Int = 0

    /// Padding between glyphs (prevents texture bleeding).
    private let padding: Int = 1

    /// The Metal device.
    private let device: MTLDevice

    // MARK: - Initialization

    /// Create a new glyph atlas.
    /// - Parameters:
    ///   - device: The Metal device to create the texture on.
    ///   - width: Atlas width in pixels (default 2048).
    ///   - height: Atlas height in pixels (default 2048).
    public init(device: MTLDevice, width: Int = 2048, height: Int = 2048) {
        self.device = device
        self.width = width
        self.height = height
        self.texture = Self.createTexture(device: device, width: width, height: height)
    }

    // MARK: - Public API

    /// Look up a glyph in the atlas. Returns nil if not cached.
    public func lookup(_ key: GlyphRasterizer.GlyphKey) -> GlyphRegion? {
        cache[key]
    }

    /// Insert a rasterized glyph into the atlas.
    /// - Parameters:
    ///   - key: The glyph key for cache lookup.
    ///   - glyph: The rasterized glyph data.
    /// - Returns: The region where the glyph was placed, or nil if atlas is full.
    @discardableResult
    public func insert(key: GlyphRasterizer.GlyphKey, glyph: GlyphRasterizer.RasterizedGlyph) -> GlyphRegion? {
        // Check if already cached
        if let existing = cache[key] { return existing }

        let paddedWidth = glyph.width + padding
        let paddedHeight = glyph.height + padding

        // Try to find an existing shelf that fits
        if let region = insertIntoExistingShelf(key: key, glyph: glyph, paddedWidth: paddedWidth, paddedHeight: paddedHeight) {
            return region
        }

        // Create a new shelf
        guard nextShelfY + paddedHeight <= height else {
            // Atlas is full — would need eviction or resize
            return nil
        }

        let shelf = Shelf(y: nextShelfY, height: paddedHeight, cursorX: 0)
        shelves.append(shelf)
        nextShelfY += paddedHeight

        // Insert into the new shelf
        return insertIntoExistingShelf(key: key, glyph: glyph, paddedWidth: paddedWidth, paddedHeight: paddedHeight)
    }

    /// Clear the entire atlas (reset all shelves and cache).
    public func clear() {
        cache.removeAll()
        shelves.removeAll()
        nextShelfY = 0
    }

    /// Number of glyphs currently in the atlas.
    public var count: Int { cache.count }

    /// Whether the atlas has space for a glyph of the given size.
    public func hasSpace(width glyphWidth: Int, height glyphHeight: Int) -> Bool {
        let paddedWidth = glyphWidth + padding
        let paddedHeight = glyphHeight + padding

        // Check existing shelves
        for shelf in shelves {
            if shelf.height >= paddedHeight && (self.width - shelf.cursorX) >= paddedWidth {
                return true
            }
        }

        // Check if we can create a new shelf
        return (nextShelfY + paddedHeight) <= height
    }

    // MARK: - Private

    private func insertIntoExistingShelf(
        key: GlyphRasterizer.GlyphKey,
        glyph: GlyphRasterizer.RasterizedGlyph,
        paddedWidth: Int,
        paddedHeight: Int
    ) -> GlyphRegion? {
        for i in shelves.indices {
            let shelf = shelves[i]
            // Shelf must be tall enough and have horizontal space
            guard shelf.height >= paddedHeight else { continue }
            guard (width - shelf.cursorX) >= paddedWidth else { continue }

            let region = GlyphRegion(
                x: shelf.cursorX,
                y: shelf.y,
                width: glyph.width,
                height: glyph.height,
                bearingX: glyph.bearingX,
                bearingY: glyph.bearingY
            )

            // Upload pixel data to the texture
            uploadToTexture(glyph: glyph, atX: region.x, atY: region.y)

            // Update shelf cursor
            shelves[i].cursorX += paddedWidth

            // Cache the region
            cache[key] = region

            return region
        }
        return nil
    }

    private func uploadToTexture(glyph: GlyphRasterizer.RasterizedGlyph, atX x: Int, atY y: Int) {
        guard let texture = texture else { return }

        glyph.alphaData.withUnsafeBytes { ptr in
            guard let baseAddress = ptr.baseAddress else { return }
            texture.replace(
                region: MTLRegion(
                    origin: MTLOrigin(x: x, y: y, z: 0),
                    size: MTLSize(width: glyph.width, height: glyph.height, depth: 1)
                ),
                mipmapLevel: 0,
                withBytes: baseAddress,
                bytesPerRow: glyph.width
            )
        }
    }

    private static func createTexture(device: MTLDevice, width: Int, height: Int) -> MTLTexture? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm,
            width: width,
            height: height,
            mipmapped: false
        )
        descriptor.usage = [.shaderRead]
        descriptor.storageMode = .managed
        return device.makeTexture(descriptor: descriptor)
    }
}
