//
//  MinimapGeometry.swift
//  Editorio
//
//  Sublime Text-style minimap geometry for `EditorMinimapView`. Every line
//  owns a fixed slot. A document taller than the strip scrolls under the
//  slider in proportion to the editor, so the strip always shows real lines
//  at a readable scale. Only a band of lines around the visible window is
//  rendered, which keeps the bitmap under the GPU texture limit and memory
//  O(strip height), not O(document). Pure value type; runs on any thread.
//

import CoreGraphics

struct MinimapGeometry: Equatable {
    let lineCount: Int
    /// Points per document line (cell height + interline).
    let slot: CGFloat
    let viewHeight: CGFloat
    /// Editor scroll offset / max scroll offset, 0 = top, 1 = bottom.
    let scrollFraction: CGFloat
    /// Editor visible height / editor document height.
    let viewportFraction: CGFloat

    static let minSliderHeight: CGFloat = 20
    /// Tallest band bitmap in device pixels (Metal / Core Animation texture limit).
    static let maxBandPixels: CGFloat = 16_384

    private var fraction: CGFloat { min(1, max(0, scrollFraction)) }

    /// Lines that fit in the strip.
    var visibleLines: CGFloat { viewHeight / slot }

    /// Document line at the strip's top edge. Fractional, so the strip scrolls smoothly.
    var topLine: CGFloat { max(0, CGFloat(lineCount) - visibleLines) * fraction }

    /// The slider covers the editor's visible lines at the strip's scale.
    var sliderHeight: CGFloat {
        min(viewHeight, max(Self.minSliderHeight, viewportFraction * CGFloat(lineCount) * slot))
    }

    /// Height the slider travels in: the drawn content, or the whole strip for a long document.
    var trackHeight: CGFloat { max(sliderHeight, min(viewHeight, CGFloat(lineCount) * slot)) }

    var sliderY: CGFloat { fraction * (trackHeight - sliderHeight) }

    /// Inverse of `sliderY`: the scroll fraction for a slider top edge, or nil when nothing scrolls.
    func scrollFraction(forSliderTop top: CGFloat) -> CGFloat? {
        let travel = trackHeight - sliderHeight
        guard travel > 0 else { return nil }
        return max(0, min(travel, top)) / travel
    }

    /// The y-offset of the first line of `band` in strip coordinates.
    func bandOffset(_ band: Range<Int>) -> CGFloat { (CGFloat(band.lowerBound) - topLine) * slot }

    /// True when `band` holds every line the strip shows now.
    func covers(_ band: Range<Int>) -> Bool {
        let first = Int(topLine.rounded(.down))
        let last = min(lineCount, Int((topLine + visibleLines).rounded(.up)))
        return band.lowerBound <= first && last <= band.upperBound && band.upperBound <= lineCount
    }

    /// Lines to render: the visible window plus one strip of margin on each side,
    /// capped by the texture limit at `scale` pixels per point.
    func band(scale: CGFloat = 2) -> Range<Int> {
        let capLines = Int(Self.maxBandPixels / (slot * scale))
        let wanted = Int((visibleLines * 3).rounded(.up))
        let count = min(lineCount, max(1, min(wanted, capLines)))
        let start = min(max(0, Int(topLine) - Int(visibleLines)), lineCount - count)
        return start..<(start + count)
    }
}
