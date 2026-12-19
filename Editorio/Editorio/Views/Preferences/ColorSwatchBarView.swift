//
//  ColorSwatchBarView.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

/// Draws a pill-shaped color bar with contiguous segments representing a theme's key colors.
/// Colors order: [background, text, heading, link, codeBg, blockquote].
class ColorSwatchBarView: NSView {
    
    // MARK: - Properties
    
    /// The colors to display as contiguous segments.
    /// Expects up to 6 colors; extras are ignored.
    var colors: [NSColor] = [] {
        didSet { needsDisplay = true }
    }
    
    // MARK: - Initialization
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
    
    // MARK: - Drawing
    
    override func draw(_ dirtyRect: NSRect) {
        let count = min(6, colors.count)
        guard count > 0 else { return }
        
        let barRect = bounds
        let cornerRadius = barRect.height / 2
        let pillPath = NSBezierPath(roundedRect: barRect, xRadius: cornerRadius, yRadius: cornerRadius)
        
        // Clip to pill shape
        NSGraphicsContext.current?.saveGraphicsState()
        pillPath.addClip()
        
        // Draw each color segment
        let segmentWidth = barRect.width / CGFloat(count)
        for (index, color) in colors.prefix(6).enumerated() {
            let segmentRect = NSRect(
                x: CGFloat(index) * segmentWidth,
                y: 0,
                width: segmentWidth,
                height: barRect.height
            )
            color.setFill()
            segmentRect.fill()
        }
        
        NSGraphicsContext.current?.restoreGraphicsState()
        
        // Stroke the pill outline
        NSColor.black.withAlphaComponent(0.15).setStroke()
        pillPath.lineWidth = 0.5
        pillPath.stroke()
    }
    
    // MARK: - Intrinsic Size
    
    override var intrinsicContentSize: NSSize {
        // Width will be determined by constraints; height is the bar height
        return NSSize(width: NSView.noIntrinsicMetric, height: 20)
    }
    
    // MARK: - Accessibility
    
    override func isAccessibilityElement() -> Bool {
        return true
    }
    
    override func accessibilityRole() -> NSAccessibility.Role? {
        return .image
    }
    
    override func accessibilityLabel() -> String? {
        return "Theme colors"
    }
}
