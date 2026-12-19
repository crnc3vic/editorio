//
//  ThematicBreakRule.swift
//  Editorio
//
//  Created on 2026-08-23.
//

import Cocoa

/// Builds the horizontal rule emitted for a markdown thematic break (`---`).
///
/// Extracted from `MarkdownRenderer` so the rule's print-safety constraints
/// live in one documented place, and to keep `MarkdownRenderer.swift` inside
/// its CONTRIBUTING.md, "File size limits" ratchet (it is over the 300-line budget and may not grow).
///
/// ### The defect this encodes a fix for (2026-08-23)
/// `---` overflowed onto a second row in PDF export. Measured cause:
/// * `U+2500` (`─`) has no glyph in the macOS **system** font, so it
///   substituted to **HelveticaNeue**, whose wider advance made 40 glyphs
///   **616pt** on screen.
/// * `PrintableMarkdownView.prepareForPrint` scales fonts by `0.75` → **462pt**.
/// * A4's printable width is **451.28pt** → overflow by ~11pt → the rule
///   wrapped to a second line. US Letter (468pt) *just* fit, which is why the
///   bug looked intermittent and paper-size dependent.
///
/// Verified with TextKit layout in an A4-width container: the old attributes
/// laid out as **2 lines** (usedHeight 26.65pt), these attributes as **1 line**
/// (13.00pt).
enum ThematicBreakRule {

    /// Glyph count for the rule. At the monospaced advance this is 380.79pt on
    /// screen and 285.59pt at print scale — ~37 % clear of A4's printable
    /// width, so there is headroom for larger base font sizes and zoom.
    private static let glyphCount = 40

    /// Attributes for the rule run.
    ///
    /// Three properties matter, and each is load-bearing:
    /// 1. **Monospaced font** — a deterministic advance with no font
    ///    substitution (`.AppleSystemUIFontMonospaced` does have `U+2500`).
    /// 2. **`.byClipping`** — the hard guarantee. If a future font, zoom level,
    ///    or paper size still overflowed, the rule clips to one line instead of
    ///    wrapping. This is what makes the defect class non-recurring rather
    ///    than merely re-tuned.
    /// 3. **A non-nil `.paragraphStyle`** — previously this range had none, so
    ///    `PrintableMarkdownView.prepareForPrint`'s spacing normalisation
    ///    (guarded by `if let existingStyle = attrs[.paragraphStyle]`) skipped
    ///    the rule entirely while styling every neighbouring block.
    ///
    /// Spacing is zeroed: sibling blocks already emit `"\n\n"` *before*
    /// themselves, so adding spacing here would flank the rule with uneven
    /// blank rows — the "visible blank-row flanking" half of the report.
    static func attributes(color: NSColor, font: NSFont) -> [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 0
        style.paragraphSpacing = 0
        style.paragraphSpacingBefore = 0
        style.lineBreakMode = .byClipping

        return [
            .foregroundColor: color,
            .font: font,
            .paragraphStyle: style
        ]
    }

    /// The rule as an attributed string, ready to append.
    /// - Parameters:
    ///   - color: Theme separator colour.
    ///   - font: Must be monospaced — pass the renderer's cached monospaced font.
    static func attributedString(color: NSColor, font: NSFont) -> NSAttributedString {
        NSAttributedString(
            string: String(repeating: "─", count: glyphCount),
            attributes: attributes(color: color, font: font)
        )
    }
}
