import AppKit
import Metal
import MetalKit
import QuartzCore
import CoreText

// MARK: - MetalTextView
/// An NSView that renders text using the Metal text engine.
/// Hosts a CAMetalLayer and drives the render loop via CVDisplayLink.
///
/// This is the integration point for the host application.
/// It replaces NSTextView for rendering purposes (NOT for text input — see notes).
///
/// Current capabilities:
/// - Renders styled text at display refresh rate (60/120fps)
/// - Viewport-aware: only renders visible lines
/// - Supports scroll offset
/// - Supports syntax coloring via ColoredSpan
///
/// NOT yet implemented (would be needed for full editor):
/// - Text selection / cursor rendering
/// - IME (Input Method Editor) support
/// - Accessibility (VoiceOver)
/// - Mouse click → character position mapping
///
/// Usage:
/// ```swift
/// let view = MetalTextView(frame: bounds)
/// view.font = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
/// view.setText("Hello, Metal!")
/// ```

public final class MetalTextView: NSView {

    // MARK: - Properties

    /// The Metal layer we render into.
    private var metalLayer: CAMetalLayer!

    /// The text rendering engine.
    private var renderer: TextRenderer?

    /// Text shaper.
    private let shaper = TextShaper()

    /// Line layout engine.
    private var lineLayout: LineLayout?

    /// Display link for vsync'd rendering.
    private var displayLink: CVDisplayLink?

    /// Whether a frame is needed (dirty flag).
    private var needsRender: Bool = true

    /// Current scroll offset (Y pixels from document top).
    public var scrollOffset: CGFloat = 0 {
        didSet { needsRender = true }
    }

    /// The font used for rendering.
    public var font: NSFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular) {
        didSet {
            rebuildLayout()
            needsRender = true
        }
    }

    /// Default text color.
    public var textColor: NSColor = .white {
        didSet { needsRender = true }
    }

    /// Background color.
    public var backgroundColor: NSColor = NSColor(red: 0.12, green: 0.12, blue: 0.14, alpha: 1.0) {
        didSet { needsRender = true }
    }

    /// The current document text.
    private var text: String = ""

    /// Per-line colored spans for syntax highlighting.
    public var coloredSpans: [Int: [TextRenderer.ColoredSpan]] = [:] {
        didSet { needsRender = true }
    }

    /// Total content height (for scroll management).
    public var contentHeight: CGFloat {
        lineLayout?.totalHeight ?? 0
    }

    // MARK: - Initialization

    public override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true

        // Create Metal layer
        metalLayer = CAMetalLayer()
        metalLayer.device = MTLCreateSystemDefaultDevice()
        metalLayer.pixelFormat = .bgra8Unorm
        metalLayer.framebufferOnly = true
        metalLayer.contentsScale = NSScreen.main?.backingScaleFactor ?? 2.0
        self.layer = metalLayer

        // Initialize renderer
        if let device = metalLayer.device {
            renderer = TextRenderer(device: device)
        }

        // Initialize line layout
        let config = LineLayout.Configuration(font: font as CTFont)
        lineLayout = LineLayout(configuration: config, shaper: shaper)

        // Start display link
        startDisplayLink()
    }

    deinit {
        stopDisplayLink()
    }

    // MARK: - Public API

    /// Set the text content to render.
    public func setText(_ newText: String) {
        self.text = newText
        rebuildLayout()
        needsRender = true
    }

    /// Force a re-render on the next frame.
    public func setNeedsRender() {
        needsRender = true
    }

    // MARK: - Layout

    public override func layout() {
        super.layout()
        metalLayer.frame = bounds
        metalLayer.drawableSize = CGSize(
            width: bounds.width * metalLayer.contentsScale,
            height: bounds.height * metalLayer.contentsScale
        )
        needsRender = true
    }

    private func rebuildLayout() {
        let config = LineLayout.Configuration(font: font as CTFont)
        lineLayout = LineLayout(configuration: config, shaper: shaper)
        lineLayout?.layoutAll(text: text)
    }

    // MARK: - Rendering

    private func renderFrame() {
        guard needsRender else { return }
        needsRender = false

        guard let renderer = renderer,
              let lineLayout = lineLayout,
              let drawable = metalLayer.nextDrawable() else { return }

        let viewportSize = metalLayer.drawableSize

        // Determine visible lines
        let viewport = LineLayout.Viewport(
            y: scrollOffset,
            height: bounds.height
        )
        let visibleLines = lineLayout.visibleLines(in: viewport)

        // Create render pass descriptor
        let passDescriptor = MTLRenderPassDescriptor()
        passDescriptor.colorAttachments[0].texture = drawable.texture
        passDescriptor.colorAttachments[0].loadAction = .clear
        passDescriptor.colorAttachments[0].storeAction = .store

        // Convert backgroundColor to Metal clear color
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        backgroundColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        passDescriptor.colorAttachments[0].clearColor = MTLClearColor(red: Double(r), green: Double(g), blue: Double(b), alpha: Double(a))

        // Convert text color to SIMD4
        var tr: CGFloat = 0, tg: CGFloat = 0, tb: CGFloat = 0, ta: CGFloat = 0
        textColor.getRed(&tr, green: &tg, blue: &tb, alpha: &ta)
        let defaultColor = SIMD4<Float>(Float(tr), Float(tg), Float(tb), Float(ta))

        // Render
        renderer.render(
            lines: visibleLines,
            defaultColor: defaultColor,
            coloredSpans: coloredSpans,
            scrollOffset: scrollOffset,
            viewportSize: viewportSize,
            renderPassDescriptor: passDescriptor
        )

        drawable.present()
    }

    // MARK: - Display Link

    private func startDisplayLink() {
        var link: CVDisplayLink?
        CVDisplayLinkCreateWithActiveCGDisplays(&link)
        guard let displayLink = link else { return }

        let callback: CVDisplayLinkOutputCallback = { _, _, _, _, _, userInfo -> CVReturn in
            let view = Unmanaged<MetalTextView>.fromOpaque(userInfo!).takeUnretainedValue()
            DispatchQueue.main.async {
                view.renderFrame()
            }
            return kCVReturnSuccess
        }

        CVDisplayLinkSetOutputCallback(displayLink, callback, Unmanaged.passUnretained(self).toOpaque())
        CVDisplayLinkStart(displayLink)
        self.displayLink = displayLink
    }

    private func stopDisplayLink() {
        if let displayLink = displayLink {
            CVDisplayLinkStop(displayLink)
        }
        displayLink = nil
    }
}
