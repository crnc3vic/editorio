//
//  EditorMinimapView.swift
//  Editorio
//
//  The minimap beside a pane. It draws the part of the text that fits on the strip, small,
//  and a box over the part that the editor shows. It behaves like the minimap of Sublime
//  Text (`docs/design/minimap.md` has the measured rules):
//
//  - The box shows only while the pointer is over the strip.
//  - A press outside the box puts that row in the middle of the editor, at once.
//  - A press in the box moves nothing; a drag of it moves the text under the pointer.
//  - The wheel scrolls the editor.
//

import Cocoa

final class EditorMinimapView: NSView {
    /// What the strip shows. Nil: an empty strip.
    var source: MinimapSource? {
        didSet {
            guard source !== oldValue else { return }
            oldValue?.onChange = nil
            source?.onChange = { [weak self] in self?.refresh() }
            drag = nil
            refresh()
        }
    }

    /// Off: the strip has no width.
    var isShown = true { didSet { isHidden = !isShown; updateWidth() } }
    private(set) lazy var widthConstraint = widthAnchor.constraint(equalToConstant: 0)

    private var background = MinimapColor(.textBackgroundColor)
    /// Of the box: grey at a quarter, on every theme.
    private static let boxAlpha: CGFloat = 0.25
    private static let fadeIn: CFTimeInterval = 0.05, fadeOut: CFTimeInterval = 0.25

    private(set) var geometry: MinimapGeometry?
    /// How much of the box shows, from 0 to 1.
    private(set) var boxShare: CGFloat = 0
    private var fade: (from: CGFloat, to: CGFloat, start: CFTimeInterval)?
    private var fadeLink: CADisplayLink?
    private var isPointerInside = false
    private var drag: (startY: CGFloat, top: CGFloat)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerContentsRedrawPolicy = .onSetNeedsDisplay
        clipsToBounds = true
        setAccessibilityElement(false)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var wantsUpdateLayer: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    func applyTheme(background color: NSColor) {
        background = MinimapColor(color)
        layer?.backgroundColor = color.cgColor
        needsDisplay = true
    }

    /// The text, its colours, its place or its size has changed.
    func refresh() {
        updateWidth()
        needsDisplay = true
    }

    // MARK: - Size

    override func layout() {
        super.layout()
        updateWidth()
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        needsDisplay = true
    }

    private func updateWidth() {
        guard let source, isShown else {
            if !isShown, widthConstraint.constant != 0 { widthConstraint.constant = 0 }
            return
        }
        let pane = source.paneWidth
        guard pane > 0 else { return }
        let width = MinimapGeometry.width(paneWidth: pane + bounds.width, lineHeight: source.lineHeight)
        if widthConstraint.constant != width { widthConstraint.constant = width }
    }

    // MARK: - Drawing

    private func currentGeometry() -> MinimapGeometry? {
        guard let source, let place = source.place() else { return nil }
        return MinimapGeometry(documentHeight: place.documentHeight, lineHeight: source.lineHeight, viewportTop: place.top,
                               viewportHeight: place.height, stripHeight: bounds.height, pixel: 1 / (window?.backingScaleFactor ?? 1))
    }

    override func updateLayer() {
        guard bounds.width >= 1, bounds.height >= 1 else { return }
        layer?.contentsScale = window?.backingScaleFactor ?? 1
        layer?.contentsGravity = .topLeft
        layer?.contents = picture()
    }

    /// The strip as it is now.
    func picture() -> CGImage? { canvas().image() }

    func canvas() -> MinimapCanvas {
        let backing = window?.backingScaleFactor ?? 1
        let canvas = MinimapCanvas(width: Int(bounds.width * backing), height: Int((bounds.height * backing).rounded(.up)), background: background)
        let shown = currentGeometry()
        geometry = shown
        guard let source, let shown else { return canvas }
        let pixels = MinimapPixels(scale: shown.scale * backing, backing: backing)
        source.draw(on: canvas, from: shown.offset / shown.scale, pixels: pixels) {
            guard boxShare > 0 else { return }
            let top = Int((shown.boxTop * backing).rounded()), bottom = Int((shown.boxBottom * backing).rounded())
            let grey = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: Self.boxAlpha * boxShare)
            canvas.fill(x: 0...(source.boxWidth * shown.scale * backing), rows: top..<max(top, bottom), MinimapColor(grey))
        }
        return canvas
    }

    // MARK: - The box comes and goes

    override func mouseEntered(with event: NSEvent) { setPointerInside(true) }
    override func mouseExited(with event: NSEvent) { setPointerInside(false) }

    func setPointerInside(_ inside: Bool) {
        isPointerInside = inside
        showBox(inside || drag != nil)
    }

    private func showBox(_ show: Bool) {
        let target: CGFloat = show ? 1 : 0
        guard (fade?.to ?? boxShare) != target else { return }
        fade = (boxShare, target, CACurrentMediaTime())
        guard window?.isVisible == true else { return stepFade(at: .infinity) }
        guard fadeLink == nil else { return }
        fadeLink = displayLink(target: self, selector: #selector(fadeTick))
        fadeLink?.add(to: .main, forMode: .common)
    }

    @objc private func fadeTick() { stepFade(at: CACurrentMediaTime()) }

    private func stepFade(at time: CFTimeInterval) {
        guard let fade else { return endFade() }
        let part = min(1, max(0, (time - fade.start) / (fade.to > fade.from ? Self.fadeIn : Self.fadeOut)))
        boxShare = fade.from + (fade.to - fade.from) * CGFloat(part * part * (3 - 2 * part))
        needsDisplay = true
        if part >= 1 { endFade() }
    }

    private func endFade() {
        fade = nil
        fadeLink?.invalidate()
        fadeLink = nil
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { (boxShare, isPointerInside) = (0, false); endFade() }
        needsDisplay = true
    }

    // MARK: - Mouse

    override func mouseDown(with event: NSEvent) { press(at: convert(event.locationInWindow, from: nil).y) }
    override func mouseDragged(with event: NSEvent) { drag(to: convert(event.locationInWindow, from: nil).y) }
    override func mouseUp(with event: NSEvent) { release() }

    func press(at y: CGFloat) {
        guard let source, let shown = currentGeometry() else { return }
        if shown.boxContains(y) { return drag = (y, shown.viewportTop) }
        source.scroll(toTop: shown.top(centring: source.rowMiddle(at: shown.documentY(atStripY: y))))
        refresh()
    }

    func drag(to y: CGFloat) {
        guard let source, let drag, let shown = currentGeometry() else { return }
        source.scroll(toTop: shown.top(draggedFrom: drag.top, by: y - drag.startY))
        refresh()
    }

    func release() {
        drag = nil
        showBox(isPointerInside)
    }

    override func scrollWheel(with event: NSEvent) { source?.scrollView?.scrollWheel(with: event) }
}
