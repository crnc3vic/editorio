//
//  MinimapView.swift
//  Editorio
//
//  Created on 2026-02-01.
//  Refactored on 2026-02-09: CALayer separation, pill rendering, interaction state machine.
//

import Cocoa
import QuartzCore

// MARK: - Protocol (unchanged)

/// Protocol for minimap scroll delegate.
protocol MinimapViewDelegate: AnyObject {
    /// Called when user interacts with the minimap to scroll the document.
    /// - Parameters:
    ///   - position: Target scroll position (0.0 = top, 1.0 = bottom)
    ///   - isDragging: True if user is actively dragging (use instant scroll), false for single click (can animate)
    func minimapDidRequestScroll(to position: CGFloat, isDragging: Bool)
}

// MARK: - Interaction State

/// Tracks the current mouse interaction state for the minimap.
/// Determines cursor appearance and slider opacity.
private enum MinimapInteractionState {
    case idle            // Mouse outside minimap
    case hoveringTrack   // Mouse inside minimap, but NOT over the slider
    case hoveringSlider  // Mouse hovering directly over the slider
    case dragging        // Mouse button down, actively dragging slider
}

// MARK: - MinimapView

/// A VS Code / Sublime Text-style minimap that shows a scaled-down overview of document content.
///
/// Architecture:
/// - `contentLayer` (CALayer): Pre-rendered pill/block bitmap of the document. Updated only on content or theme change.
/// - `sliderLayer` (CALayer): Viewport overlay indicating the currently visible portion. Repositioned on every scroll
///   via a simple frame change — no redraw. This gives 60fps scroll performance.
///
/// The `draw(_:)` method is intentionally NOT overridden. All rendering is CALayer-based.
class MinimapView: NSView {
    
    // MARK: - Public Properties (unchanged)
    
    weak var delegate: MinimapViewDelegate?
    
    // MARK: - Layers
    
    private var contentLayer: CALayer!
    private var sliderLayer: CALayer!
    /// Persistent border sublayers on the slider — created once, updated in-place.
    /// Avoids removing/recreating CALayers on every scroll which would leak memory.
    private var sliderTopBorder: CALayer!
    private var sliderBottomBorder: CALayer!
    
    // MARK: - Interaction State
    
    private var interactionState: MinimapInteractionState = .idle
    private var trackingArea: NSTrackingArea?
    private var dragStartY: CGFloat = 0
    private var dragStartViewportStart: CGFloat = 0
    
    // MARK: - Rendering Constants
    
    private let charWidth: CGFloat = 1.8
    private let lineHeight: CGFloat = 3.0
    private let lineSpacing: CGFloat = 1.0
    private let pillCornerRadius: CGFloat = 1.0
    private let pillOpacity: Float = 0.85
    
    // MARK: - Slider Appearance (dynamic, recalculated on theme change)
    
    private var sliderBaseColor: NSColor = .white
    private var sliderBaseOpacity: Float = 0.08
    private var sliderHoverOpacity: Float = 0.12
    private var sliderActiveOpacity: Float = 0.15
    private var sliderBorderOpacity: Float = 0.20
    
    // MARK: - Cached Content Data
    
    private var lineRuns: [MinimapLineRun] = []
    private var scaledContentHeight: CGFloat = 0
    
    // MARK: - Preserved Properties
    
    private var attributedContent: NSAttributedString?
    private var contentHash: Int = 0
    private var lastImageSize: NSSize = .zero
    private var documentWidth: CGFloat = 0
    private var documentHeight: CGFloat = 0
    private var viewportStart: CGFloat = 0
    private var viewportHeight: CGFloat = 0.2
    private let imageQueue = DispatchQueue(label: "com.editorio.minimap", qos: .userInitiated)
    private var imageWorkItem: DispatchWorkItem?
    private var resizeDebounceTimer: Timer?
    private var viewportUpdateThrottle: Timer?
    private let viewportThrottleInterval: TimeInterval = 0.016 // ~60fps
    private var pendingViewportStart: CGFloat?
    private var pendingViewportHeight: CGFloat?
    
    // MARK: - Initialization
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
    }
    
    private func setupView() {
        wantsLayer = true
        let theme = ThemeManager.shared.currentTheme
        layer?.backgroundColor = theme.backgroundColor.cgColor
        layer?.masksToBounds = true
        
        setupLayers()
        setupTrackingArea()
        updateThemeColors()
        
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }
    
    /// Creates the two sublayers: contentLayer (behind) and sliderLayer (on top).
    /// Also creates persistent border sublayers on the slider (created once, never removed).
    private func setupLayers() {
        // Content layer — sits behind the slider, holds the pre-rendered pill bitmap
        contentLayer = CALayer()
        contentLayer.zPosition = 0
        contentLayer.contentsGravity = .resize
        contentLayer.anchorPoint = CGPoint(x: 0, y: 0)
        layer?.addSublayer(contentLayer)
        
        // Slider layer — sits on top, shows the viewport overlay
        sliderLayer = CALayer()
        sliderLayer.zPosition = 1
        sliderLayer.cornerRadius = 2
        sliderLayer.anchorPoint = CGPoint(x: 0, y: 0)
        layer?.addSublayer(sliderLayer)
        
        // Create persistent border sublayers ONCE — updated in-place by updateSliderBorders()
        sliderTopBorder = CALayer()
        sliderTopBorder.autoresizingMask = [.layerWidthSizable, .layerMinYMargin]
        sliderLayer.addSublayer(sliderTopBorder)
        
        sliderBottomBorder = CALayer()
        sliderBottomBorder.autoresizingMask = [.layerWidthSizable, .layerMaxYMargin]
        sliderLayer.addSublayer(sliderBottomBorder)
    }
    
    /// Creates an NSTrackingArea for mouseEntered/Exited/Moved events.
    private func setupTrackingArea() {
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        trackingArea = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        if let area = trackingArea {
            addTrackingArea(area)
        }
    }
    
    // MARK: - Theme
    
    @objc private func themeDidChange() {
        let theme = ThemeManager.shared.currentTheme
        layer?.backgroundColor = theme.backgroundColor.cgColor
        
        updateThemeColors()
        
        // Force re-render of minimap content with new theme colors
        contentHash = 0
        if let content = attributedContent {
            updateContent(with: content, documentWidth: documentWidth, documentHeight: documentHeight)
        }
    }
    
    /// Calculates slider colors from the theme background luminance.
    /// Dark backgrounds get a white slider; light backgrounds get a black slider.
    private func updateThemeColors() {
        let theme = ThemeManager.shared.currentTheme
        let bgLuminance = theme.backgroundColor.luminance
        
        // Continuous: dark bg → white slider, light bg → black slider
        sliderBaseColor = bgLuminance < 0.5 ? .white : .black
        
        // Opacity values from spec
        sliderBaseOpacity = 0.08
        sliderHoverOpacity = 0.12
        sliderActiveOpacity = 0.15
        sliderBorderOpacity = 0.20
        
        updateSliderAppearance()
        updateSliderBorders()
    }
    
    /// Sets the slider background color based on the current interaction state.
    /// Hidden when idle (mouse outside minimap); visible on mouse enter.
    private func updateSliderAppearance() {
        guard let sliderLayer = sliderLayer else { return }
        
        let opacity: Float
        let hidden: Bool
        switch interactionState {
        case .idle:
            opacity = 0
            hidden = true
        case .hoveringTrack:
            opacity = sliderBaseOpacity
            hidden = false
        case .hoveringSlider:
            opacity = sliderHoverOpacity
            hidden = false
        case .dragging:
            opacity = sliderActiveOpacity
            hidden = false
        }
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sliderLayer.isHidden = hidden
        sliderLayer.backgroundColor = sliderBaseColor.withAlphaComponent(CGFloat(opacity)).cgColor
        CATransaction.commit()
    }
    
    /// Updates the persistent border sublayers on the slider in-place.
    /// These layers are created once in setupLayers() — NO removal/recreation.
    private func updateSliderBorders() {
        guard let sliderLayer = sliderLayer,
              let topBorder = sliderTopBorder,
              let bottomBorder = sliderBottomBorder else { return }
        
        let borderColor = sliderBaseColor.withAlphaComponent(CGFloat(sliderBorderOpacity)).cgColor
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        // Top border (1px) — update color and frame in-place
        topBorder.backgroundColor = borderColor
        topBorder.frame = CGRect(x: 0, y: sliderLayer.bounds.height - 1,
                                  width: sliderLayer.bounds.width, height: 1)
        
        // Bottom border (1px) — update color and frame in-place
        bottomBorder.backgroundColor = borderColor
        bottomBorder.frame = CGRect(x: 0, y: 0,
                                     width: sliderLayer.bounds.width, height: 1)
        
        CATransaction.commit()
    }
    
    // MARK: - View Lifecycle
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        
        // When view is added to window, schedule delayed retries for content update
        if window != nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
                self?.retryContentUpdate()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.retryContentUpdate()
            }
        }
    }
    
    override func layout() {
        super.layout()
        
        // Tracking area uses .inVisibleRect — auto-adjusts to bounds changes.
        // No need to call setupTrackingArea() on every layout pass.
        
        // When layout completes and we have valid bounds, check if we need to re-render
        if bounds.width > 0 && bounds.height > 0 && attributedContent != nil {
            let sizeChanged = abs(bounds.size.width - lastImageSize.width) > 1
                           || abs(bounds.size.height - lastImageSize.height) > 1
            if contentLayer?.contents == nil || sizeChanged {
                if window?.inLiveResize == true {
                    // During live resize: only reposition layers, defer content re-render
                    resizeDebounceTimer?.invalidate()
                    resizeDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                        self?.retryContentUpdate()
                    }
                } else {
                    DispatchQueue.main.async { [weak self] in
                        self?.retryContentUpdate()
                    }
                }
            }
        }
        
        // These are cheap layer frame changes — always do them
        updateSliderFrame()
        updateContentLayerPosition()
    }
    
    /// Retries content update if we have pending content and valid bounds.
    private func retryContentUpdate() {
        guard bounds.width > 0 && bounds.height > 0 else { return }
        guard let content = attributedContent else { return }
        
        contentHash = 0
        updateContent(with: content, documentWidth: documentWidth, documentHeight: documentHeight)
    }
    
    // MARK: - Content Update (Public API — unchanged signature)
    
    /// Updates the minimap content from the attributed string.
    /// Extracts word runs, then renders colored pills into a CGImage on a background thread.
    /// - Parameters:
    ///   - attributedString: The content to render
    ///   - documentWidth: The actual width of the document view (for matching line wrapping)
    ///   - documentHeight: The actual height of the document content (for proportional scaling)
    func updateContent(with attributedString: NSAttributedString,
                       documentWidth: CGFloat = 0,
                       documentHeight: CGFloat = 0) {
        let newHash = attributedString.string.hashValue
        let currentSize = bounds.size
        
        // Store actual document dimensions for proper scaling
        if documentWidth > 0 {
            self.documentWidth = documentWidth
        }
        if documentHeight > 0 {
            self.documentHeight = documentHeight
        }
        
        // ALWAYS store the content for retry later (before bounds check)
        attributedContent = attributedString
        
        // If bounds are zero, don't render yet — will retry when layout completes
        if currentSize.width <= 0 || currentSize.height <= 0 {
            return
        }
        
        // Skip if content and size haven't changed
        guard newHash != contentHash || currentSize != lastImageSize else { return }
        
        // Cancel any pending image generation
        imageWorkItem?.cancel()
        
        contentHash = newHash
        lastImageSize = currentSize
        
        // Capture all values needed on background thread BEFORE dispatching
        let capturedDocWidth = self.documentWidth
        let capturedBoundsWidth = currentSize.width
        let capturedLineHeight = self.lineHeight
        let capturedLineSpacing = self.lineSpacing
        let capturedPillCornerRadius = self.pillCornerRadius
        let capturedPillOpacity = self.pillOpacity
        let theme = ThemeManager.shared.currentTheme
        let bgColor = theme.backgroundColor
        let fallbackColor = theme.textColor
        
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            
            // Step 1: Extract line runs on BACKGROUND thread
            let runs = MinimapLineRuns.extract(from: attributedString, documentWidth: capturedDocWidth,
                                               charWidth: self.charWidth, fallbackColor: fallbackColor)
            
            // Step 2: Calculate scaled content height
            // (Local minimap-row count — does NOT shadow the canonical
            //  `LineIndex.lineCount`; minimap rows can include wrapped
            //  segments per the minimap layout policy.)
            let minimapRowCount = (runs.last?.lineIndex ?? -1) + 1
            let scaledHeight = CGFloat(minimapRowCount) * (capturedLineHeight + capturedLineSpacing)
            
            // Step 3: Render content image on BACKGROUND thread
            let renderHeight = max(1, scaledHeight)
            let renderSize = NSSize(width: capturedBoundsWidth, height: renderHeight)
            let cgImage = self.renderContentImage(
                runs: runs,
                size: renderSize,
                backgroundColor: bgColor,
                lineHeight: capturedLineHeight,
                lineSpacing: capturedLineSpacing,
                pillCornerRadius: capturedPillCornerRadius,
                pillOpacity: capturedPillOpacity
            )
            
            // Check if work was cancelled
            guard self.imageWorkItem?.isCancelled != true else { return }
            
            // Step 4: Apply results on main thread
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.lineRuns = runs
                self.scaledContentHeight = scaledHeight
                
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                self.contentLayer.contents = cgImage
                self.contentLayer.frame = CGRect(
                    x: 0, y: 0,
                    width: self.bounds.width,
                    height: scaledHeight
                )
                CATransaction.commit()
                
                self.updateSliderFrame()
                self.updateContentLayerPosition()
            }
        }
        
        imageWorkItem = workItem
        imageQueue.async(execute: workItem)
    }
    
    // MARK: - Content Rendering Pipeline
    
    /// Renders MinimapLineRuns as colored pills into a CGImage.
    /// Runs on imageQueue (background thread).
    /// - Parameters:
    ///   - runs: Extracted word blocks to render
    ///   - size: Target image size
    ///   - backgroundColor: Fill color for the background
    ///   - lineHeight: Height of each pill
    ///   - lineSpacing: Gap between lines
    ///   - pillCornerRadius: Corner radius for pill shapes
    ///   - pillOpacity: Opacity for pill colors
    /// - Returns: A CGImage suitable for contentLayer.contents, or nil on failure
    private func renderContentImage(runs: [MinimapLineRun],
                                     size: NSSize,
                                     backgroundColor: NSColor,
                                     lineHeight: CGFloat,
                                     lineSpacing: CGFloat,
                                     pillCornerRadius: CGFloat,
                                     pillOpacity: Float) -> CGImage? {
        guard !runs.isEmpty && size.width > 0 && size.height > 0 else { return nil }
        
        let width = Int(ceil(size.width))
        let height = Int(ceil(size.height))
        
        guard width > 0 && height > 0 else { return nil }
        
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: width,
                height: height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        
        // Fill background
        if let bgCGColor = backgroundColor.cgColor.converted(
            to: colorSpace, intent: .defaultIntent, options: nil
        ) {
            context.setFillColor(bgCGColor)
        } else {
            context.setFillColor(gray: 0.15, alpha: 1.0)
        }
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        
        let totalHeight = CGFloat(height)
        
        // Draw each run as a colored pill
        // CGContext origin is bottom-left; we flip Y so line 0 appears at image top
        for run in runs {
            let y = CGFloat(run.lineIndex) * (lineHeight + lineSpacing)
            // Flip: CGContext y=0 is bottom, we want line 0 at visual top
            let flippedY = totalHeight - y - lineHeight
            
            guard flippedY > -lineHeight && flippedY < totalHeight else { continue }
            
            let rect = CGRect(x: run.x, y: flippedY, width: run.width, height: lineHeight)
            
            // Convert run color to sRGB for the context
            if let runColor = run.color.withAlphaComponent(CGFloat(pillOpacity)).cgColor.converted(
                to: colorSpace, intent: .defaultIntent, options: nil
            ) {
                context.setFillColor(runColor)
            } else {
                context.setFillColor(gray: 0.5, alpha: CGFloat(pillOpacity))
            }
            
            if pillCornerRadius > 0 {
                let path = CGPath(
                    roundedRect: rect,
                    cornerWidth: pillCornerRadius,
                    cornerHeight: pillCornerRadius,
                    transform: nil
                )
                context.addPath(path)
                context.fillPath()
            } else {
                context.fill(rect)
            }
        }
        
        return context.makeImage()
    }
    
    // MARK: - Viewport Update (Public API — unchanged signature)
    
    /// Updates the visible viewport indicator position.
    /// - Parameters:
    ///   - start: Scroll position as percentage (0.0 = top, 1.0 = bottom)
    ///   - height: Viewport height as percentage of total content
    func updateViewport(start: CGFloat, height: CGFloat) {
        pendingViewportStart = max(0, min(1 - height, start))
        pendingViewportHeight = min(1, max(0.02, height)) // Minimum 2% for visibility
        
        // Throttle updates for smooth scrolling
        if viewportUpdateThrottle == nil {
            applyPendingViewport()
            
            viewportUpdateThrottle = Timer.scheduledTimer(
                withTimeInterval: viewportThrottleInterval, repeats: false
            ) { [weak self] _ in
                self?.viewportUpdateThrottle = nil
                self?.applyPendingViewport()
            }
        }
    }
    
    private func applyPendingViewport() {
        guard let start = pendingViewportStart, let height = pendingViewportHeight else { return }
        
        // Only update if values changed
        guard start != viewportStart || height != viewportHeight else {
            pendingViewportStart = nil
            pendingViewportHeight = nil
            return
        }
        
        viewportStart = start
        viewportHeight = height
        
        updateSliderFrame()
        updateContentLayerPosition()
        
        pendingViewportStart = nil
        pendingViewportHeight = nil
    }
    
    // MARK: - Slider Positioning
    
    /// Calculates and sets the slider frame based on viewport position and content height.
    /// Uses corrected formula: `max(20, viewportHeight × canvasHeight)`.
    /// Handles both content-fits and content-overflows cases.
    private func updateSliderFrame() {
        guard let sliderLayer = sliderLayer else { return }
        guard bounds.height > 0 else { return }
        
        let sliderHeight: CGFloat
        let sliderY: CGFloat
        
        if scaledContentHeight <= bounds.height {
            // Case 1: Content fits in minimap — slider is proportional to content
            let canvasHeight = max(1, scaledContentHeight)
            sliderHeight = max(20, viewportHeight * canvasHeight)
            
            // Content is drawn at the top of the minimap (high Y in non-flipped view).
            // viewportStart=0 means top of document → slider at visual top.
            // In non-flipped NSView: Y increases upward. Content top = bounds.height - canvasHeight.
            let contentTop = bounds.height - canvasHeight
            
            // topDownY: how far down from content top the slider starts
            let topDownY = viewportStart * canvasHeight
            
            // Convert to non-flipped view coordinates:
            // slider bottom edge Y = contentTop + (canvasHeight - topDownY - sliderHeight)
            sliderY = contentTop + (canvasHeight - topDownY - sliderHeight)
        } else {
            // Case 2: Content overflows — minimap scrolls, slider proportional to bounds
            let canvasHeight = bounds.height
            sliderHeight = max(20, viewportHeight * canvasHeight)
            let maxSliderTravel = canvasHeight - sliderHeight
            
            // Normalize viewportStart to [0, 1] range of travel
            let normalizedStart = viewportStart / max(0.001, 1 - viewportHeight)
            
            // In non-flipped view: normalizedStart=0 → slider at top (high Y)
            sliderY = maxSliderTravel - (normalizedStart * maxSliderTravel)
        }
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sliderLayer.frame = CGRect(
            x: 0,
            y: max(0, sliderY),
            width: bounds.width,
            height: sliderHeight
        )
        CATransaction.commit()
        
        updateSliderBorders()
    }
    
    /// Positions the contentLayer to scroll with the viewport when content overflows.
    private func updateContentLayerPosition() {
        guard let contentLayer = contentLayer else { return }
        guard bounds.height > 0 else { return }
        
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        
        if scaledContentHeight <= bounds.height {
            // Content fits: position at visual top (high Y in non-flipped view)
            contentLayer.frame = CGRect(
                x: 0,
                y: bounds.height - scaledContentHeight,
                width: bounds.width,
                height: scaledContentHeight
            )
        } else {
            // Content overflows: scroll content based on viewport position.
            // At viewportStart=0, show the top of content (contentLayer.origin.y = bounds.height - scaledContentHeight would show bottom).
            // We shift content down so the viewport-visible portion is in the view.
            let scrollOffset = viewportStart * (scaledContentHeight - bounds.height)
            contentLayer.frame = CGRect(
                x: 0,
                y: -(scaledContentHeight - bounds.height) + scrollOffset,
                width: bounds.width,
                height: scaledContentHeight
            )
        }
        
        CATransaction.commit()
    }
    
    // MARK: - Mouse Handling
    
    override func mouseEntered(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        if hitTestSlider(at: location) {
            interactionState = .hoveringSlider
        } else {
            interactionState = .hoveringTrack
        }
        updateSliderAppearance()
        updateCursor()
    }
    
    override func mouseExited(with event: NSEvent) {
        interactionState = .idle
        updateSliderAppearance()
        NSCursor.arrow.set()
    }
    
    override func mouseMoved(with event: NSEvent) {
        guard interactionState != .dragging else { return }
        
        let location = convert(event.locationInWindow, from: nil)
        let overSlider = hitTestSlider(at: location)
        
        if overSlider && interactionState != .hoveringSlider {
            interactionState = .hoveringSlider
            updateSliderAppearance()
        } else if !overSlider && interactionState != .hoveringTrack {
            interactionState = .hoveringTrack
            updateSliderAppearance()
        }
        updateCursor()
    }
    
    override func mouseDown(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        
        if hitTestSlider(at: location) {
            // Start relative drag from current slider position
            interactionState = .dragging
            dragStartY = location.y
            dragStartViewportStart = viewportStart
        } else {
            // Track click: absolute jump to click position, then start drag
            handleTrackClick(at: location)
            interactionState = .dragging
            dragStartY = location.y
            dragStartViewportStart = viewportStart
        }
        
        updateSliderAppearance()
        updateCursor()
    }
    
    override func mouseDragged(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        handleSliderDrag(at: location)
    }
    
    override func mouseUp(with event: NSEvent) {
        let location = convert(event.locationInWindow, from: nil)
        
        if hitTestSlider(at: location) {
            interactionState = .hoveringSlider
        } else {
            interactionState = .hoveringTrack
        }
        
        updateSliderAppearance()
        updateCursor()
    }
    
    /// Returns true if the point is within the current sliderLayer frame.
    private func hitTestSlider(at point: NSPoint) -> Bool {
        guard let sliderLayer = sliderLayer else { return false }
        return sliderLayer.frame.contains(point)
    }
    
    /// Absolute jump: centers viewport at click position.
    /// - Parameter point: Click location in view coordinates
    private func handleTrackClick(at point: NSPoint) {
        // Non-flipped NSView: Y increases upward. Higher Y = earlier in document (top).
        let clickFraction: CGFloat
        if scaledContentHeight <= bounds.height {
            let contentTop = bounds.height - scaledContentHeight
            let contentHeight = max(1, scaledContentHeight)
            // clickFraction: 0 = top of content, 1 = bottom
            clickFraction = 1 - ((point.y - contentTop) / contentHeight)
        } else {
            clickFraction = 1 - (point.y / bounds.height)
        }
        
        // Center viewport at click position
        let targetStart = clickFraction - (viewportHeight / 2)
        let clampedStart = max(0, min(1 - viewportHeight, targetStart))
        
        // Update internal state
        viewportStart = clampedStart
        updateSliderFrame()
        updateContentLayerPosition()
        
        // Notify delegate
        delegate?.minimapDidRequestScroll(to: clampedStart, isDragging: true)
    }
    
    /// Relative drag: computes delta from drag start and adjusts viewport proportionally.
    /// - Parameter point: Current drag location in view coordinates
    private func handleSliderDrag(at point: NSPoint) {
        // Non-flipped view: dragging down (decreasing Y) should scroll down (increasing viewportStart)
        let deltaY = dragStartY - point.y
        let deltaFraction: CGFloat
        if scaledContentHeight <= bounds.height {
            deltaFraction = deltaY / max(1, scaledContentHeight)
        } else {
            deltaFraction = deltaY / bounds.height
        }
        
        let newStart = dragStartViewportStart + deltaFraction
        let clampedStart = max(0, min(1 - viewportHeight, newStart))
        
        // Update internal state
        viewportStart = clampedStart
        updateSliderFrame()
        updateContentLayerPosition()
        
        // Notify delegate
        delegate?.minimapDidRequestScroll(to: clampedStart, isDragging: true)
    }
    
    // MARK: - Cursor Management
    
    /// Adds a cursor rect covering the entire minimap to prevent parent view's I-beam cursor from leaking through.
    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
    
    /// Sets the cursor based on the current interaction state.
    private func updateCursor() {
        switch interactionState {
        case .idle:
            NSCursor.arrow.set()
        case .hoveringTrack:
            NSCursor.arrow.set()
        case .hoveringSlider:
            NSCursor.arrow.set()
        case .dragging:
            NSCursor.closedHand.set()
        }
    }
    
    // MARK: - Cleanup
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        resizeDebounceTimer?.invalidate()
        viewportUpdateThrottle?.invalidate()
        imageWorkItem?.cancel()
    }
}
