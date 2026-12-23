//
//  MinimapSource.swift
//  Editorio
//
//  What a minimap shows: the source editor (`SourceMinimap`) or the preview
//  (`PreviewMinimap`). The view owns the strip, the box and the mouse; the source
//  knows the text, where the reader is in it, and how to move there.
//

import AppKit

@MainActor
protocol MinimapSource: AnyObject {
    /// Something that the strip shows has changed: the text, its colours, the reader's place.
    var onChange: (() -> Void)? { get set }
    /// The pane that scrolls; the strip gives it its wheel events.
    var scrollView: NSScrollView? { get }
    /// Width of the pane, without line numbers.
    var paneWidth: CGFloat { get }
    /// Width of the box: that of the text on show, without line numbers.
    var boxWidth: CGFloat { get }
    /// Height of a plain row, in points. The strip draws it two points high.
    var lineHeight: CGFloat { get }
    /// Height of the whole text and the reader's place in it; nil until the text is known.
    func place() -> (documentHeight: CGFloat, top: CGFloat, height: CGFloat)?
    /// Draws what the strip shows from `y` down. `between` draws the box: over the backgrounds, under the text.
    func draw(on canvas: MinimapCanvas, from y: CGFloat, pixels: MinimapPixels, between: () -> Void)
    /// Middle of the row at a height of the text.
    func rowMiddle(at y: CGFloat) -> CGFloat
    /// Brings a height of the text to the top of the editor, at once.
    func scroll(toTop y: CGFloat)
}

extension MinimapSource {
    var boxWidth: CGFloat { paneWidth }
}

/// From points of the text to pixels of the strip.
struct MinimapPixels {
    /// Pixels per point of the text.
    let scale: CGFloat
    /// Pixels per point of the screen.
    let backing: CGFloat
}
