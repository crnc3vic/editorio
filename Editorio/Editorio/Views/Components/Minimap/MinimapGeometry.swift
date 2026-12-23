//
//  MinimapGeometry.swift
//  Editorio
//
//  The minimap is the text view itself, drawn small: a row of text is two points high,
//  and everything else follows from that one scale. A text that is taller than the strip
//  moves under it in step with the editor, from its first row at the top to its last row
//  at the bottom, and the box over the visible part moves the same way. Nothing here
//  depends on what the text engine has laid out, so nothing changes size on a scroll.
//

import CoreGraphics

struct MinimapGeometry: Equatable {
    /// Height of a row of text in the minimap.
    static let rowHeight: CGFloat = 2
    static let maxWidth: CGFloat = 150

    /// Height of the whole text, in points of the editor.
    var documentHeight: CGFloat
    /// Height of a plain row in the editor.
    var lineHeight: CGFloat
    /// The first point of the text in the editor's window, and the window's height.
    var viewportTop: CGFloat
    var viewportHeight: CGFloat
    var stripHeight: CGFloat
    /// One pixel of the screen, in points.
    var pixel: CGFloat = 1

    var scale: CGFloat { Self.rowHeight / max(1, lineHeight) }
    var contentHeight: CGFloat { documentHeight * scale }
    private var maxTop: CGFloat { max(0, documentHeight - viewportHeight) }
    private var fraction: CGFloat { maxTop > 0 ? min(1, max(0, viewportTop / maxTop)) : 0 }

    /// How far the text has moved up under the strip, in whole points on every screen.
    var offset: CGFloat { (max(0, contentHeight - stripHeight) * fraction + 0.001).rounded(.down) }

    /// The box over the part that the editor shows. It keeps its height at the end of a short text.
    var boxHeight: CGFloat { viewportHeight * scale }
    private var travel: CGFloat { max(0, min(stripHeight, contentHeight) - boxHeight) }
    /// It covers the rows that the editor shows, where the strip has them.
    var boxTop: CGFloat { snapped(viewportTop * scale - offset) }
    var boxBottom: CGFloat { snapped(viewportTop * scale - offset + boxHeight) }
    private func snapped(_ y: CGFloat) -> CGFloat { (y / pixel).rounded() * pixel }

    var isScrollable: Bool { maxTop > 0 }
    func boxContains(_ y: CGFloat) -> Bool { y >= boxTop && y < boxBottom }

    /// The place in the text, in points of the editor, at a height in the strip.
    func documentY(atStripY y: CGFloat) -> CGFloat { (offset + y) / scale }

    /// The top of the editor's window that puts a row in its middle.
    func top(centring rowMiddle: CGFloat) -> CGFloat { min(maxTop, max(0, (rowMiddle - viewportHeight / 2).rounded())) }

    /// The top of the editor's window when the box has been dragged from `start` by `distance`:
    /// the box stays under the pointer.
    func top(draggedFrom start: CGFloat, by distance: CGFloat) -> CGFloat {
        guard travel > 0 else { return start }
        return min(maxTop, max(0, start + distance * maxTop / travel))
    }

    /// Width of the strip beside a pane: its share of the pane is the scale of the text.
    /// `paneWidth` holds the text and the strip, without the line numbers.
    static func width(paneWidth: CGFloat, lineHeight: CGFloat) -> CGFloat {
        max(0, min(maxWidth, (paneWidth * rowHeight / (lineHeight + rowHeight)).rounded(.down)))
    }
}
