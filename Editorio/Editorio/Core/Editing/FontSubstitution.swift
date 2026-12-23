//
//  FontSubstitution.swift
//  Editorio
//
//  Extracted from `SourceViewController.swift` (2026-08-23, Batch C) to
//  fund the CONTRIBUTING.md, "File size limits" budget ratchet for the Korean-IME marked-text
//  guard. Behaviour is byte-for-byte the original: the two methods were
//  already pure with respect to the view controller (they read no `self`
//  state — every input arrives as a parameter), so lifting them to a
//  namespaced utility is a pure move with no semantic delta.
//
//  WHY THIS CODE EXISTS AT ALL — do not "simplify" it away:
//  `PieceTreeTextStorage.fixAttributes(in:)` is deliberately a no-op
//  (see that file's header — the stock implementation costs ~200 ms on a
//  10 MB paste and blows the ≤ 16 ms `Document.apply()` budget). That
//  override removes AppKit's automatic font cascade, so nothing else in
//  the app assigns a glyph-bearing font to runs the monospace base font
//  cannot render. These two passes ARE the cascade. Delete them and
//  every emoji, plus every Arabic / Hebrew / CJK / Hangul / Devanagari /
//  Thai run, renders blank.
//

import AppKit
import CoreText

/// Manual font-cascade passes for text storage whose `fixAttributes` is
/// disabled for performance. Stateless by construction — callers pass the
/// storage, the range, a pre-materialised `NSString` snapshot of the
/// storage contents, and the base monospace font.
///
/// Call order matters: run `applyEmoji` **before** `applyComplexScript`.
/// The complex-script pass deliberately skips emoji, variation-
/// selector and ZWJ codepoints so it cannot clobber the Apple Color Emoji
/// font the emoji pass just assigned.
enum FontSubstitution {

    /// Scans `range` for characters whose script is NOT covered by the
    /// monospace base font (Arabic, Hebrew, CJK, Devanagari, Thai,
    /// Korean, Tamil, Khmer, Bengali, …) and substitutes a font that
    /// has glyphs for them.
    ///
    /// Without this manual pass, every glyph the SF Mono base font lacks
    /// coverage for renders as blank (the bug the user reported as
    /// "letters except latinic do not work in source mode") — both for
    /// already-loaded files and for newly-typed characters via input
    /// methods.
    ///
    /// Strategy: walk `range` and, for runs of characters where
    /// `CTFontGetGlyphsForCharacters` returns no glyph in `baseFont`,
    /// resolve a fallback via `CTFontCreateForString` (which respects
    /// the system font cascade list — same lookup AppKit's automatic
    /// `fixAttributes` would have used) and apply it via
    /// `addAttribute(.font, …)` so the layout manager renders proper
    /// glyphs.
    ///
    /// Emoji, variation-selector and ZWJ codepoints are
    /// skipped — `applyEmoji` (run before this method) already assigned
    /// Apple Color Emoji to those ranges.
    static func applyComplexScript(in range: NSRange,
                                   nsString: NSString,
                                   storage: NSTextStorage,
                                   baseFont: NSFont) {
        let end = min(NSMaxRange(range), nsString.length)
        guard range.location < end else { return }

        // Cheap skip: scan for any non-ASCII char in the range. If the
        // entire range is ASCII, the monospace font already covers
        // every codepoint so we can return immediately and avoid the
        // CTFont coverage-probe overhead per row.
        var hasNonASCII = false
        var probeIdx = range.location
        while probeIdx < end {
            if nsString.character(at: probeIdx) >= 0x80 {
                hasNonASCII = true
                break
            }
            probeIdx += 1
        }
        guard hasNonASCII else { return }

        let ctBase = baseFont as CTFont
        let pointSize = baseFont.pointSize
        var i = range.location
        while i < end {
            guard let scalar = uncovered(at: i, in: nsString, end: end, base: ctBase) else {
                i += 1
                continue
            }
            // One `addAttribute` call for the whole run that one fallback font covers.
            let runStart = i
            i += scalar.utf16.count
            let probe = String(scalar) as CFString
            let fallback = CTFontCreateForString(ctBase, probe, CFRange(location: 0, length: CFStringGetLength(probe)))
            // The last-resort font claims every character, so its run ends with the block.
            let isLastResort = CTFontCopyPostScriptName(fallback) as String == "LastResort"
            while i < end, let next = uncovered(at: i, in: nsString, end: end, base: ctBase),
                  isLastResort ? next.value >> 8 == scalar.value >> 8
                    : next.properties.isVariationSelector || hasGlyph(next, in: fallback) {
                i += next.utf16.count
            }
            // Match the size of the base monospace font so line height
            // stays consistent between Latin and non-Latin runs.
            let sized = CTFontCreateCopyWithAttributes(fallback, pointSize, nil, nil)
            storage.addAttribute(.font, value: sized as NSFont, range: NSRange(location: runStart, length: i - runStart))
        }
    }

    /// The character at `index` when the base font cannot draw it and it is not
    /// for the emoji pass; nil otherwise, also for half of a surrogate pair.
    private static func uncovered(at index: Int, in text: NSString, end: Int, base: CTFont) -> Unicode.Scalar? {
        let unit = text.character(at: index)
        guard unit >= 0x80, emojiLength(at: index, in: text, end: end) == 0,
              let scalar = scalar(at: index, in: text, end: end), !hasGlyph(scalar, in: base) else { return nil }
        return scalar
    }

    /// Scans `range` for emoji and sets the
    /// `.font` attribute to Apple Color Emoji for those characters.
    /// This is the manual equivalent of the automatic substitution the
    /// disabled `fixAttributes` would otherwise perform — run it after
    /// syntax highlighting applies the monospace font, so emoji render
    /// as color glyphs rather than as the monospace fallback box.
    static func applyEmoji(in range: NSRange,
                           nsString: NSString,
                           storage: NSTextStorage,
                           baseFont: NSFont) {
        let end = min(NSMaxRange(range), nsString.length)
        guard range.location < end else { return }

        let fontSize = baseFont.pointSize
        guard let emojiFont = NSFont(name: "Apple Color Emoji", size: fontSize) else { return }
        var i = range.location

        while i < end {
            let runStart = i
            while i < end {
                let length = emojiLength(at: i, in: nsString, end: end)
                let c = nsString.character(at: i)
                if length > 0 {
                    i += length
                } else if i > runStart, c == 0x2640 || c == 0x2642 || c == 0x2695 || c == 0x2696 || c == 0x2708 {
                    i += 1
                } else {
                    break
                }
            }
            if i > runStart {
                storage.addAttribute(.font, value: emojiFont, range: NSRange(location: runStart, length: i - runStart))
            } else {
                i += 1
            }
        }
    }

    // MARK: - Probes

    /// Length in UTF-16 units of the emoji part at `index`, or 0: an emoji
    /// outside the BMP, a tag, a variation selector, ZWJ or the combining
    /// enclosing keycap. Both passes must agree on this set: the emoji pass
    /// consumes it into its runs, and the complex-script pass skips it so it
    /// never overwrites the emoji font. Most characters outside the BMP (rare
    /// Han, old scripts, mathematical letters) are not emoji, and the emoji
    /// font has no glyph for them.
    private static func emojiLength(at index: Int, in text: NSString, end: Int) -> Int {
        let unit = text.character(at: index)
        if (0xFE00...0xFE0F).contains(unit) || unit == 0x200D || unit == 0x20E3 { return 1 }
        guard UTF16.isLeadSurrogate(unit), let scalar = scalar(at: index, in: text, end: end),
              scalar.properties.isEmoji || (0xE0020...0xE007F).contains(scalar.value) else { return 0 }
        return 2
    }

    private static func scalar(at index: Int, in text: NSString, end: Int) -> Unicode.Scalar? {
        let unit = text.character(at: index)
        guard UTF16.isLeadSurrogate(unit) else { return Unicode.Scalar(unit) }
        guard index + 1 < end, UTF16.isTrailSurrogate(text.character(at: index + 1)) else { return nil }
        return UTF16.decode(UTF16.EncodedScalar([unit, text.character(at: index + 1)]))
    }

    /// Whether `font` can render `scalar` itself (glyph 0 means "no glyph").
    private static func hasGlyph(_ scalar: Unicode.Scalar, in font: CTFont) -> Bool {
        let units = Array(String(scalar).utf16)
        var glyphs = [CGGlyph](repeating: 0, count: units.count)
        return CTFontGetGlyphsForCharacters(font, units, &glyphs, units.count) && glyphs[0] != 0
    }
}
