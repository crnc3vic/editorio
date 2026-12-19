//
//  InlineImageAttachment.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  The preview's image attachment (board #68), moved out of
//  InlineImageDecoder. TextKit 1 (the NSTextView preview, PDF export) draws
//  it through `StripAttachmentCell`, which draws only the strips inside the
//  dirty rect: AppKit's default cell rasterised the WHOLE image on every
//  draw and kept the copies (a 750×9978 screenshot: +616 MB after 40
//  partial redraws, kept). EditorTextView's TextKit 2 fragments draw the cell too.
//

import Cocoa

/// Image attachment that shrinks to the line width in both text systems:
/// TextKit 1 (`NSTextView` preview, PDF export) and TextKit 2 (EditorTextView
/// preview above 100 K chars). Never upscales.
final class InlineImageAttachment: NSTextAttachment {
    private var naturalSize: CGSize = .zero
    /// Keeps the decoded strips alive (and findable) while this attachment is shown.
    private(set) var decoded: DecodedImage?
    /// A horizontal slice of the image (natural points, top-down) when a tall
    /// image is split into stacked paragraphs; nil for the whole image.
    private(set) var band: Range<CGFloat>?
    /// Font of a band paragraph (TextKit 1 baseline offset).
    var bandFont: NSFont?

    init(decoded: DecodedImage, band: Range<CGFloat>? = nil) {
        super.init(data: nil, ofType: nil)
        self.decoded = decoded
        self.band = band
        naturalSize = decoded.pointSize
    }

    /// The cell draws in TextKit 1 (NSTextView preview, PDF / print) and TextKit 2
    /// (EditorTextView fragments). No `image`: with one set, AppKit draws that instead,
    /// rasterising the whole picture on every draw and keeping the copies.
    /// Attachments are built off-main while images decode, and an NSCell must be
    /// created on main, so the cell is made on the first main-thread read.
    private var stripCell: StripAttachmentCell?

    override var attachmentCell: (any NSTextAttachmentCellProtocol)? {
        get {
            if let stripCell { return stripCell }
            guard let decoded else { return super.attachmentCell }
            guard Thread.isMainThread else { return nil }
            let cell = StripAttachmentCell(strips: decoded.strips, attachment: self)
            stripCell = cell
            super.attachmentCell = cell
            return cell
        }
        set { super.attachmentCell = newValue }
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        naturalSize = image?.size ?? .zero
    }

    /// A one-character attachment run carrying the placeholder's paragraph
    /// and anchor attributes, minus its link styling.
    /// `split`: content headed to the EditorTextView preview (see `bands`).
    static func string(for decoded: DecodedImage, attributes: [NSAttributedString.Key: Any], split: Bool = false) -> NSAttributedString {
        var attrs = attributes
        if attrs[.editorioLinkURL] as? String == attrs[.editorioImageSource] as? String {
            attrs[.editorioLinkURL] = nil  // keep an outer link: [![](x.png)](url)
            attrs[.foregroundColor] = nil
        }
        attrs[.editorioImageSource] = nil
        guard split, decoded.pointSize.height > bandHeight * 1.5 else {
            attrs[.attachment] = InlineImageAttachment(decoded: decoded)
            return NSAttributedString(string: "\u{FFFC}", attributes: attrs)
        }
        return bands(for: decoded, attributes: attrs)
    }

    /// Natural height of one band. EditorTextView draws each paragraph into one
    /// layer-backed view, so a 9978 pt screenshot as one paragraph is a
    /// 30 MB (1×) / 120 MB (2×) view; as bands, only bands near the screen
    /// have views, and a band reaches at most 256 pt past it. VM, large.md
    /// scrolled: peak 220.8 MB at 1024 pt bands, 197.2 MB at 256 pt
    /// (pre-feature build 174.0 MB on the same scroll).
    static let bandHeight: CGFloat = 256

    private static func bands(for decoded: DecodedImage, attributes: [NSAttributedString.Key: Any]) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 1)
        let base = (attributes[.paragraphStyle] as? NSParagraphStyle) ?? .default
        let result = NSMutableAttributedString()
        var top: CGFloat = 0
        while top < decoded.pointSize.height {
            let bottom = min(decoded.pointSize.height, top + bandHeight), last = bottom >= decoded.pointSize.height
            let style = (base.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            // No line spacing on any band: TextKit 2 places it above an attachment-only line,
            // which opened a gap between bands. Spacing after the image stays on the last band.
            style.minimumLineHeight = 0; style.maximumLineHeight = 0; style.lineHeightMultiple = 0; style.lineSpacing = 0
            if top > 0 { style.paragraphSpacingBefore = 0 }
            if !last { style.paragraphSpacing = 0 }
            var attrs = attributes
            attrs[.font] = font
            attrs[.paragraphStyle] = style
            let band = InlineImageAttachment(decoded: decoded, band: top..<bottom)
            band.bandFont = font
            attrs[.attachment] = band
            result.append(NSAttributedString(string: "\u{FFFC}", attributes: attrs))
            attrs[.attachment] = nil
            if !last { result.append(NSAttributedString(string: "\n", attributes: attrs)) }
            top = bottom
        }
        return result
    }

    func fittedBounds(lineWidth: CGFloat) -> CGRect {
        guard naturalSize.width > 0, naturalSize.height > 0 else { return .zero }
        let scale = min(1, max(1, lineWidth) / naturalSize.width)
        let rows = band ?? 0..<naturalSize.height
        // Edges rounded from the running total: stacked bands meet on whole points, no gaps.
        let height = (rows.upperBound * scale).rounded() - (rows.lowerBound * scale).rounded()
        return CGRect(x: 0, y: 0, width: (naturalSize.width * scale).rounded(), height: height)
    }

    /// Band paragraphs use a 1 pt font; lowering the band by its descent makes
    /// each line exactly as tall as the band.
    static func bandDescent(_ font: NSFont?) -> CGFloat { -(font?.descender ?? 0) }

    // TextKit 1 sizes through `StripAttachmentCell.cellFrame` (a container override
    // here would route TextKit 1 back to image drawing).

    // TextKit 2
    override func attachmentBounds(for attributes: [NSAttributedString.Key: Any], location: NSTextLocation,
                                   textContainer: NSTextContainer?, proposedLineFragment: CGRect, position: CGPoint) -> CGRect {
        // TextKit 2's proposed line fragment already excludes lineFragmentPadding (TextKit 1's includes it).
        var bounds = fittedBounds(lineWidth: proposedLineFragment.width)
        if band != nil { bounds.origin.y = -Self.bandDescent(attributes[.font] as? NSFont) }
        return bounds
    }
}

/// Draws a `StripImage` straight into the text view's context, clipped to
/// what is being drawn; sized by its attachment's `fittedBounds`.
final class StripAttachmentCell: NSTextAttachmentCell {
    private let strips: StripImage
    private weak var owner: InlineImageAttachment?

    init(strips: StripImage, attachment: InlineImageAttachment) {
        self.strips = strips
        self.owner = attachment
        super.init(imageCell: nil)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect,
                            glyphPosition position: NSPoint, characterIndex charIndex: Int) -> NSRect {
        owner?.fittedBounds(lineWidth: lineFrag.width - 2 * textContainer.lineFragmentPadding) ?? .zero
    }

    override func cellBaselineOffset() -> NSPoint {
        guard owner?.band != nil, let font = owner?.bandFont else { return .zero }
        return NSPoint(x: 0, y: -InlineImageAttachment.bandDescent(font))
    }

    override func cellSize() -> NSSize { owner?.fittedBounds(lineWidth: .greatestFiniteMagnitude).size ?? .zero }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        if NSGraphicsContext.current?.isFlipped == true {  // text views are flipped; strips draw bottom-up
            ctx.translateBy(x: 0, y: cellFrame.minY + cellFrame.maxY)
            ctx.scaleBy(x: 1, y: -1)
        }
        if let band = owner?.band, band.upperBound > band.lowerBound, let natural = owner?.decoded?.pointSize {
            // Map the whole image so this band's rows fill the cell, then clip to the cell.
            let scaleY = cellFrame.height / (band.upperBound - band.lowerBound)
            let full = CGRect(x: cellFrame.minX, y: cellFrame.maxY + band.lowerBound * scaleY - natural.height * scaleY,
                              width: cellFrame.width, height: natural.height * scaleY)
            ctx.clip(to: cellFrame)
            strips.draw(in: full, context: ctx)
        } else {
            strips.draw(in: cellFrame, context: ctx)
        }
        ctx.restoreGState()
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int) {
        draw(withFrame: cellFrame, in: controlView)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int,
                       layoutManager: NSLayoutManager) {
        draw(withFrame: cellFrame, in: controlView)
    }

    // No selection highlight over the bitmap, as with the default image cell.
    override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView?) {}
}
