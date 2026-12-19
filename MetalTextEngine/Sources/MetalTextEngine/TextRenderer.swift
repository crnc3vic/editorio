import Metal
import MetalKit
import CoreText
import CoreGraphics
import Foundation

// MARK: - TextRenderer
/// The core rendering engine. Orchestrates glyph rasterization, atlas management,
/// text shaping, and Metal draw calls to render text at GPU speed.
///
/// Rendering pipeline (per frame):
/// 1. Determine visible lines from LineLayout (O(visible))
/// 2. For each visible line, get shaped glyphs from TextShaper (cached)
/// 3. For each glyph, ensure it's in the GlyphAtlas (rasterize if new)
/// 4. Build instance buffer of GlyphInstance structs (position + atlas UV + color)
/// 5. Single instanced draw call renders all visible glyphs
///
/// Performance characteristics:
/// - Frame time is O(visible glyphs), not O(document size)
/// - Glyph rasterization is amortized (only on first appearance)
/// - Shaping is cached (only on text change)
/// - Single draw call for all text (instanced rendering)

public final class TextRenderer {

    // MARK: - Types (must match Metal shader structs)

    /// Per-glyph instance data sent to the GPU.
    public struct GlyphInstance {
        var targetOrigin: SIMD2<Float>
        var targetSize: SIMD2<Float>
        var atlasOrigin: SIMD2<Float>
        var atlasSize: SIMD2<Float>
        var color: SIMD4<Float>
    }

    /// Per-rectangle instance data.
    public struct RectInstance {
        var origin: SIMD2<Float>
        var size: SIMD2<Float>
        var color: SIMD4<Float>
        var cornerRadius: Float
        var _padding: Float = 0  // Align to 16 bytes
    }

    /// Uniforms sent once per draw call.
    public struct Uniforms {
        var viewportSize: SIMD2<Float>
        var atlasSize: SIMD2<Float>
    }

    /// A colored text span for syntax highlighting.
    public struct ColoredSpan {
        public let range: Range<Int>  // Character range within the line
        public let color: SIMD4<Float>

        public init(range: Range<Int>, color: SIMD4<Float>) {
            self.range = range
            self.color = color
        }
    }

    // MARK: - Properties

    private let device: MTLDevice
    private let commandQueue: MTLCommandQueue
    private var glyphPipelineState: MTLRenderPipelineState?
    private var rectPipelineState: MTLRenderPipelineState?

    /// The glyph atlas (shared texture for all rasterized glyphs).
    public let atlas: GlyphAtlas

    /// The glyph rasterizer (CPU-side CoreText rendering).
    public let rasterizer: GlyphRasterizer

    /// Unit quad vertices for instanced rendering (two triangles).
    private let unitVertexBuffer: MTLBuffer

    /// Maximum number of glyph instances per frame.
    private let maxGlyphInstances: Int = 65536

    /// Maximum number of rect instances per frame.
    private let maxRectInstances: Int = 4096

    // MARK: - Initialization

    public init?(device: MTLDevice? = nil) {
        guard let metalDevice = device ?? MTLCreateSystemDefaultDevice() else {
            return nil
        }
        self.device = metalDevice

        guard let queue = metalDevice.makeCommandQueue() else {
            return nil
        }
        self.commandQueue = queue

        self.atlas = GlyphAtlas(device: metalDevice)
        self.rasterizer = GlyphRasterizer()

        // Create unit quad vertices (two triangles forming a quad)
        // Vertex order for triangle strip: bottom-left, bottom-right, top-left, top-right
        let unitVertices: [SIMD2<Float>] = [
            SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(0, 1),  // Triangle 1
            SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1),  // Triangle 2
        ]
        guard let buffer = metalDevice.makeBuffer(
            bytes: unitVertices,
            length: MemoryLayout<SIMD2<Float>>.stride * unitVertices.count,
            options: .storageModeShared
        ) else { return nil }
        self.unitVertexBuffer = buffer

        // Compile shaders and create pipeline state
        setupPipelines()
    }

    // MARK: - Public API

    /// Render visible text lines into the given render pass.
    ///
    /// - Parameters:
    ///   - lines: The visible layout lines to render.
    ///   - defaultColor: Default text color (used when no ColoredSpan applies).
    ///   - coloredSpans: Per-line syntax highlighting spans (line index → spans).
    ///   - scrollOffset: Current scroll offset (subtracted from line Y positions).
    ///   - viewportSize: Size of the render target in pixels.
    ///   - renderPassDescriptor: The Metal render pass to draw into.
    public func render(
        lines: [LineLayout.LayoutLine],
        defaultColor: SIMD4<Float> = SIMD4<Float>(1, 1, 1, 1),
        coloredSpans: [Int: [ColoredSpan]] = [:],
        scrollOffset: CGFloat = 0,
        viewportSize: CGSize,
        renderPassDescriptor: MTLRenderPassDescriptor
    ) {
        guard let pipelineState = glyphPipelineState else { return }
        guard let commandBuffer = commandQueue.makeCommandBuffer() else { return }
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: renderPassDescriptor) else { return }

        // Build glyph instance buffer
        var instances: [GlyphInstance] = []
        instances.reserveCapacity(lines.count * 80) // Estimate ~80 glyphs per line

        for line in lines {
            let lineY = Float(line.y - scrollOffset)
            let baseline = lineY + Float(line.baseline)
            let spans = coloredSpans[line.lineIndex] ?? []

            var charIndex = 0
            for run in line.shaped.runs {
                let fontID = GlyphRasterizer.FontID(font: run.font)

                for i in 0..<run.glyphs.count {
                    let glyphID = run.glyphs[i]
                    let position = run.positions[i]

                    // Determine sub-pixel bin from fractional position
                    let fracX = position.x - floor(position.x)
                    let fracY = position.y - floor(position.y)
                    let subpixelBin = GlyphRasterizer.SubpixelBin(fractionalX: fracX, fractionalY: fracY)

                    let key = GlyphRasterizer.GlyphKey(fontID: fontID, glyphID: glyphID, subpixelBin: subpixelBin)

                    // Ensure glyph is in atlas
                    let region: GlyphAtlas.GlyphRegion?
                    if let cached = atlas.lookup(key) {
                        region = cached
                    } else if let rasterized = rasterizer.rasterize(glyph: glyphID, font: run.font, subpixelBin: subpixelBin) {
                        region = atlas.insert(key: key, glyph: rasterized)
                    } else {
                        // Invisible glyph (space, etc.) — skip
                        charIndex += 1
                        continue
                    }

                    guard let glyphRegion = region else {
                        charIndex += 1
                        continue
                    }

                    // Determine color from spans
                    let color = colorForCharacter(at: charIndex, spans: spans, defaultColor: defaultColor)

                    // Calculate screen position
                    let screenX = Float(position.x) + Float(glyphRegion.bearingX)
                    let screenY = baseline - Float(glyphRegion.bearingY) - Float(glyphRegion.height)

                    instances.append(GlyphInstance(
                        targetOrigin: SIMD2<Float>(screenX, screenY),
                        targetSize: SIMD2<Float>(Float(glyphRegion.width), Float(glyphRegion.height)),
                        atlasOrigin: SIMD2<Float>(Float(glyphRegion.x), Float(glyphRegion.y)),
                        atlasSize: SIMD2<Float>(Float(glyphRegion.width), Float(glyphRegion.height)),
                        color: color
                    ))

                    charIndex += 1
                }
            }
        }

        guard !instances.isEmpty else {
            encoder.endEncoding()
            commandBuffer.commit()
            return
        }

        // Upload instances to GPU
        let instanceBufferSize = MemoryLayout<GlyphInstance>.stride * instances.count
        guard let instanceBuffer = device.makeBuffer(
            bytes: &instances,
            length: instanceBufferSize,
            options: .storageModeShared
        ) else {
            encoder.endEncoding()
            commandBuffer.commit()
            return
        }

        // Set up uniforms
        var uniforms = Uniforms(
            viewportSize: SIMD2<Float>(Float(viewportSize.width), Float(viewportSize.height)),
            atlasSize: SIMD2<Float>(Float(atlas.width), Float(atlas.height))
        )

        // Configure render encoder
        encoder.setRenderPipelineState(pipelineState)
        encoder.setVertexBuffer(unitVertexBuffer, offset: 0, index: 0)
        encoder.setVertexBuffer(instanceBuffer, offset: 0, index: 1)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.size, index: 2)
        encoder.setFragmentTexture(atlas.texture, index: 0)

        // Single instanced draw call for ALL visible glyphs
        encoder.drawPrimitives(
            type: .triangle,
            vertexStart: 0,
            vertexCount: 6,                    // 6 vertices per quad (2 triangles)
            instanceCount: instances.count      // One instance per glyph
        )

        encoder.endEncoding()
        commandBuffer.commit()
    }

    /// Convenience: get the Metal device this renderer uses.
    public var metalDevice: MTLDevice { device }

    /// Convenience: get the command queue.
    public var metalCommandQueue: MTLCommandQueue { commandQueue }

    // MARK: - Private

    private func colorForCharacter(
        at index: Int,
        spans: [ColoredSpan],
        defaultColor: SIMD4<Float>
    ) -> SIMD4<Float> {
        for span in spans {
            if span.range.contains(index) {
                return span.color
            }
        }
        return defaultColor
    }

    private func setupPipelines() {
        // Load the shader library from the bundle
        guard let library = try? device.makeDefaultLibrary(bundle: Bundle.module) else {
            // Fallback: try to load from source
            print("[MetalTextEngine] Warning: Could not load shader library from bundle")
            return
        }

        // Glyph pipeline
        if let vertexFn = library.makeFunction(name: "glyph_vertex"),
           let fragmentFn = library.makeFunction(name: "glyph_fragment") {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFn
            descriptor.fragmentFunction = fragmentFn
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

            // Enable alpha blending for glyph rendering
            descriptor.colorAttachments[0].isBlendingEnabled = true
            descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
            descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

            self.glyphPipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
        }

        // Rectangle pipeline
        if let vertexFn = library.makeFunction(name: "rect_vertex"),
           let fragmentFn = library.makeFunction(name: "rect_fragment") {
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = vertexFn
            descriptor.fragmentFunction = fragmentFn
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm

            descriptor.colorAttachments[0].isBlendingEnabled = true
            descriptor.colorAttachments[0].sourceRGBBlendFactor = .sourceAlpha
            descriptor.colorAttachments[0].destinationRGBBlendFactor = .oneMinusSourceAlpha
            descriptor.colorAttachments[0].sourceAlphaBlendFactor = .one
            descriptor.colorAttachments[0].destinationAlphaBlendFactor = .oneMinusSourceAlpha

            self.rectPipelineState = try? device.makeRenderPipelineState(descriptor: descriptor)
        }
    }
}
