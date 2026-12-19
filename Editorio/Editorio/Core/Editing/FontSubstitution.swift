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
/// The complex-script pass deliberately skips surrogate / variation-
/// selector / ZWJ codepoints so it cannot clobber the Apple Color Emoji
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
    /// Emoji / surrogate / variation-selector / ZWJ codepoints are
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
            let ch = nsString.character(at: i)
            // ASCII fast-path: SF Mono always covers it.
            if ch < 0x80 {
                i += 1
                continue
            }
            // Skip codepoints already handled by `applyEmoji`
            // (Apple Color Emoji glyph runs). Re-applying a fallback
            // here would overwrite the emoji font and break color emoji
            // rendering.
            if isEmojiScaffoldCodepoint(ch) {
                i += 1
                continue
            }
            // Probe coverage in the base monospace font.
            if hasGlyph(ch, in: ctBase) {
                i += 1
                continue
            }
            // Greedily extend a run of uncovered characters so we
            // make one `addAttribute` call per script run instead of
            // one per char. Stop at ASCII / emoji / a covered char.
            let runStart = i
            i += 1
            while i < end {
                let c = nsString.character(at: i)
                if c < 0x80 { break }
                if isEmojiScaffoldCodepoint(c) { break }
                if hasGlyph(c, in: ctBase) { break }
                i += 1
            }
            let runRange = NSRange(location: runStart, length: i - runStart)
            // Resolve the fallback using the system cascade for the
            // first character of the run. CoreText returns a font that
            // covers as much of the probe string as possible — for
            // single-script runs (typical) this is the right font for
            // every char in the run.
            let probeString = nsString.substring(with: NSRange(location: runStart, length: 1)) as CFString
            let fallback = CTFontCreateForString(ctBase, probeString, CFRange(location: 0, length: 1))
            // Match the size of the base monospace font so line height
            // stays consistent between Latin and non-Latin runs.
            let sized = CTFontCreateCopyWithAttributes(fallback, pointSize, nil, nil)
            storage.addAttribute(.font, value: sized as NSFont, range: runRange)
        }
    }

    /// Scans `range` for emoji / non-BMP characters and sets the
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
            let ch = nsString.character(at: i)
            // Note the asymmetry with the run-extension loop below and
            // with `isEmojiScaffoldCodepoint`: substitution *starts*
            // only on a high surrogate (0xD800...0xDBFF), not on a lone
            // low surrogate, so a malformed trailing surrogate cannot
            // seed an emoji run. Preserved from the original.
            let needsSubstitution: Bool
            if ch >= 0xD800 && ch <= 0xDBFF {
                needsSubstitution = true
            } else if ch >= 0xFE00 && ch <= 0xFE0F {
                needsSubstitution = true
            } else if ch == 0x200D {
                needsSubstitution = true
            } else if ch == 0x20E3 {
                needsSubstitution = true
            } else {
                needsSubstitution = false
            }

            if needsSubstitution {
                let runStart = i
                while i < end {
                    let c = nsString.character(at: i)
                    if isEmojiScaffoldCodepoint(c) ||
                       c == 0x2640 || c == 0x2642 ||
                       c == 0x2695 || c == 0x2696 || c == 0x2708 {
                        i += 1
                    } else {
                        break
                    }
                }
                let subRange = NSRange(location: runStart, length: i - runStart)
                storage.addAttribute(.font, value: emojiFont, range: subRange)
            } else {
                i += 1
            }
        }
    }

    // MARK: - Probes

    /// Surrogates, variation selectors, ZWJ and the combining
    /// enclosing keycap — the codepoints that scaffold emoji sequences.
    /// Both passes must agree on this set: the emoji pass consumes them
    /// into its runs, and the complex-script pass skips them so it never
    /// overwrites the emoji font.
    private static func isEmojiScaffoldCodepoint(_ ch: unichar) -> Bool {
        return (ch >= 0xD800 && ch <= 0xDFFF) ||
               (ch >= 0xFE00 && ch <= 0xFE0F) ||
               ch == 0x200D ||
               ch == 0x20E3
    }

    /// Whether `font` can render `ch` itself (glyph 0 means "no glyph").
    private static func hasGlyph(_ ch: unichar, in font: CTFont) -> Bool {
        var probe: [UniChar] = [ch]
        var glyph: [CGGlyph] = [0]
        return CTFontGetGlyphsForCharacters(font, &probe, &glyph, 1) && glyph[0] != 0
    }
}
