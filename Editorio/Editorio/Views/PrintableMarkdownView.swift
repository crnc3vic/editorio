//
//  PrintableMarkdownView.swift
//  Editorio
//
//  Created on 2026-02-12.
//

import Cocoa

/// An offscreen `NSTextView` subclass that renders an `NSAttributedString` with
/// professional pagination for printing and PDF export.
///
/// ### Why NSTextView?
/// `NSTextView` has **built-in pagination** via `adjustPageHeightNew(_:top:bottom:limit:)`
/// that never cuts lines mid-glyph. By subclassing it instead of raw `NSView`, we get
/// line-level page breaks for free and can enhance them to avoid orphan headings.
///
/// Used by `MarkdownDocument.printOperation(withSettings:)`.
class PrintableMarkdownView: NSTextView {

    // MARK: - Page Geometry

    /// Height of the printable area on each page (paper height minus top/bottom margins).
    private let printableHeight: CGFloat

    /// Width of the printable area on each page (paper width minus left/right margins).
    private let printableWidth: CGFloat

    // MARK: - Initialization

    /// Creates a print-ready text view that lays out the given attributed string
    /// according to the page geometry from `printInfo`.
    ///
    /// - Parameters:
    ///   - attributedString: The rendered markdown content to print.
    ///   - printInfo: Provides page size and margin values.
    init(attributedString: NSAttributedString, printInfo: NSPrintInfo) {
        let printableWidth = printInfo.paperSize.width - printInfo.leftMargin - printInfo.rightMargin
        let printableHeight = printInfo.paperSize.height - printInfo.topMargin - printInfo.bottomMargin

        self.printableHeight = printableHeight
        self.printableWidth = printableWidth

        // Build TextKit 1 stack for offscreen layout
        let textContainer = NSTextContainer(
            size: NSSize(width: printableWidth, height: .greatestFiniteMagnitude)
        )
        textContainer.widthTracksTextView = false
        textContainer.heightTracksTextView = false

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)
        // IMPORTANT: allowsNonContiguousLayout must be false for print —
        // non-contiguous layout skips glyphs and causes missing text in PDF
        layoutManager.allowsNonContiguousLayout = false

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        // Initialize NSTextView with our text container
        super.init(
            frame: NSRect(x: 0, y: 0, width: printableWidth, height: printableHeight),
            textContainer: textContainer
        )

        // Configure for printing (not editing)
        self.isEditable = false
        self.isSelectable = false
        self.drawsBackground = true
        self.backgroundColor = .white
        self.textContainerInset = .zero  // Margins handled by NSPrintInfo

        // Set print-ready content (color/spacing adjustments for paper)
        let printContent = Self.prepareForPrint(attributedString)
        textStorage.setAttributedString(printContent)
    }

    /// Complete layout: the pages are counted and cut from it.
    func layOutAll() {
        while !layOutMore(100_000) {}
    }

    /// Lays out the next `count` glyphs. True once all of the text is laid out and the frame holds it.
    func layOutMore(_ count: Int) -> Bool {
        guard let layoutManager, let textContainer else { return true }
        let next = layoutManager.firstUnlaidGlyphIndex(), all = layoutManager.numberOfGlyphs
        if next < all {
            layoutManager.ensureLayout(forGlyphRange: NSRange(location: next, length: min(count, all - next)))
            if layoutManager.firstUnlaidGlyphIndex() < all, layoutManager.firstUnlaidGlyphIndex() > next { return false }
        }
        layoutManager.ensureLayout(for: textContainer)
        frame = NSRect(x: 0, y: 0, width: printableWidth, height: max(layoutManager.usedRect(for: textContainer).height, printableHeight))
        return true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    // MARK: - Pagination

    /// Allow up to 20% of the page to be pushed to the next page to avoid bad breaks.
    override var heightAdjustLimit: CGFloat { 0.2 }

    /// Prevents bad page breaks by enhancing NSTextView's built-in line-level adjustment
    /// with orphan heading detection.
    ///
    /// NSTextView's default implementation already avoids mid-line breaks.
    /// This override additionally checks whether a page break would fall right after
    /// a heading and pushes the heading to the next page instead.
    ///
    /// A PDF export asks from the print thread. `NSTextView` belongs to the main thread, which stays
    /// free during the export, so the answer comes from there.
    override func adjustPageHeightNew(
        _ newBottom: UnsafeMutablePointer<CGFloat>,
        top oldTop: CGFloat,
        bottom oldBottom: CGFloat,
        limit bottomLimit: CGFloat
    ) {
        guard Thread.isMainThread else {
            return DispatchQueue.main.sync {  // PRINT-THREAD-ASKS-MAIN: main never waits for the print thread
                adjustPageHeightNew(newBottom, top: oldTop, bottom: oldBottom, limit: bottomLimit)
            }
        }

        // Let NSTextView do its line-level adjustment first
        super.adjustPageHeightNew(newBottom, top: oldTop, bottom: oldBottom, limit: bottomLimit)

        // Then check if we'd break right after a heading (orphan heading)
        guard let layoutManager = self.layoutManager,
              let textContainer = self.textContainer,
              let textStorage = self.textStorage else { return }

        let glyphIndex = layoutManager.glyphIndex(
            for: NSPoint(x: 0, y: newBottom.pointee),
            in: textContainer
        )
        let charIndex = layoutManager.characterIndexForGlyph(at: glyphIndex)

        // Check if the line just above the break is a heading
        guard charIndex > 0, charIndex < textStorage.length else { return }

        // Get the paragraph containing the break point
        let string = textStorage.string as NSString
        let paragraphRange = string.paragraphRange(for: NSRange(location: charIndex, length: 0))

        // Check the previous paragraph to see if it's a heading
        guard paragraphRange.location > 0 else { return }
        let prevCharIndex = paragraphRange.location - 1
        let prevParagraphRange = string.paragraphRange(
            for: NSRange(location: prevCharIndex, length: 0)
        )

        guard let font = textStorage.attribute(
            .font,
            at: prevParagraphRange.location,
            effectiveRange: nil
        ) as? NSFont else { return }

        let isHeading = font.pointSize >= 14
            && font.fontDescriptor.symbolicTraits.contains(.bold)

        guard isHeading else { return }

        // Push the heading to the next page by moving the break above it
        let headingGlyphRange = layoutManager.glyphRange(
            forCharacterRange: prevParagraphRange,
            actualCharacterRange: nil
        )
        let headingRect = layoutManager.boundingRect(
            forGlyphRange: headingGlyphRange,
            in: textContainer
        )
        let adjustedBottom = headingRect.origin.y

        // Only adjust if we're not pushing too much content (respect the limit)
        if adjustedBottom >= bottomLimit {
            newBottom.pointee = adjustedBottom
        }
    }

    // MARK: - Print Color & Style Preparation

    /// Creates a copy of the attributed string optimized for print on white paper.
    ///
    /// Handles:
    /// 1. **Foreground color**: Converts light/theme colors to dark, print-friendly equivalents
    /// 2. **Background color**: Converts dark code-block backgrounds to light gray
    /// 3. **Paragraph styles**: Adds generous heading spacing and readable line spacing
    /// 4. **Link styling**: Makes links visually distinct with a print-friendly blue
    private static func prepareForPrint(_ attributedString: NSAttributedString) -> NSAttributedString {
        let mutable = NSMutableAttributedString(attributedString: attributedString)
        let fullRange = NSRange(location: 0, length: mutable.length)

        mutable.beginEditing()

        mutable.enumerateAttributes(in: fullRange, options: []) { attrs, range, _ in

            // === 0. FONT SCALING FOR PRINT ===
            // Screen fonts (base ~15.4pt) are too large for print. Scale to standard
            // print size (~11pt body). This proportionally scales headings too.
            if let font = attrs[.font] as? NSFont {
                let printScale: CGFloat = 0.75  // 15.4 * 0.75 ≈ 11.5pt body
                let printSize = max(font.pointSize * printScale, 8)  // Floor at 8pt
                let printFont = NSFont(descriptor: font.fontDescriptor, size: printSize) ?? font
                mutable.addAttribute(.font, value: printFont, range: range)
            }

            // === 1. FOREGROUND COLOR ===
            // Convert theme colors to print-friendly versions
            if let fgColor = attrs[.foregroundColor] as? NSColor {
                let rgb = fgColor.usingColorSpace(.sRGB) ?? fgColor
                let brightness = rgb.brightnessComponent

                if brightness > 0.75 {
                    // Light text (designed for dark background) → make dark
                    let hue = rgb.hueComponent
                    let saturation = rgb.saturationComponent

                    if saturation > 0.3 {
                        // Colored text (heading, link, etc.) — darken but keep hue
                        let darkened = NSColor(
                            hue: hue,
                            saturation: min(saturation * 1.3, 1.0),
                            brightness: 0.3,
                            alpha: 1.0
                        )
                        mutable.addAttribute(.foregroundColor, value: darkened, range: range)
                    } else {
                        // Light gray/white text — make black
                        mutable.addAttribute(.foregroundColor, value: NSColor.black, range: range)
                    }
                } else if brightness > 0.5 {
                    // Medium brightness — darken for better print contrast
                    let darkened = NSColor(
                        hue: rgb.hueComponent,
                        saturation: rgb.saturationComponent,
                        brightness: brightness * 0.5,
                        alpha: 1.0
                    )
                    mutable.addAttribute(.foregroundColor, value: darkened, range: range)
                }
                // Dark text (brightness <= 0.5) is already fine for print
            } else {
                // No foreground color set — default to black
                mutable.addAttribute(.foregroundColor, value: NSColor.black, range: range)
            }

            // === 2. BACKGROUND COLOR ===
            if let bgColor = attrs[.backgroundColor] as? NSColor {
                let rgb = bgColor.usingColorSpace(.sRGB) ?? bgColor
                let brightness = rgb.brightnessComponent

                if brightness < 0.4 {
                    // Dark background (dark theme code block) → very light gray
                    mutable.addAttribute(
                        .backgroundColor,
                        value: NSColor(white: 0.95, alpha: 1.0),
                        range: range
                    )
                } else if brightness > 0.9 {
                    // Very light background — normalize to consistent light gray
                    mutable.addAttribute(
                        .backgroundColor,
                        value: NSColor(white: 0.95, alpha: 1.0),
                        range: range
                    )
                }
                // Medium backgrounds are kept as-is
            }

            // === 3. PARAGRAPH STYLE IMPROVEMENTS ===
            // Improve spacing for print readability
            if let existingStyle = attrs[.paragraphStyle] as? NSParagraphStyle {
                let improved = existingStyle.mutableCopy() as! NSMutableParagraphStyle
                var changed = false

                // Heading-specific spacing
                if let font = attrs[.font] as? NSFont {
                    let isHeading = font.pointSize >= 14
                        && font.fontDescriptor.symbolicTraits.contains(.bold)

                    if isHeading {
                        // Headings get generous spacing above
                        if improved.paragraphSpacingBefore < 12 {
                            improved.paragraphSpacingBefore = 18
                            changed = true
                        }
                        // And spacing below to separate from body
                        if improved.paragraphSpacing < 6 {
                            improved.paragraphSpacing = 8
                            changed = true
                        }
                    }
                }

                // Ensure reasonable line spacing for print readability
                if improved.lineSpacing < 2 {
                    improved.lineSpacing = 3
                    changed = true
                }

                if changed {
                    mutable.addAttribute(.paragraphStyle, value: improved, range: range)
                }
            }

            // === 4. LINK STYLING ===
            // Make links visually distinct in print (they can't be clicked on paper)
            if attrs[.link] != nil {
                mutable.addAttribute(
                    .foregroundColor,
                    value: NSColor(red: 0.0, green: 0.2, blue: 0.7, alpha: 1.0),
                    range: range
                )
            }
        }

        mutable.endEditing()
        return mutable
    }
}
