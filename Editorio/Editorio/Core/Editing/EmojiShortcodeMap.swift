import Foundation

/// Shortcode ↔ emoji conversion. The lookup tables themselves live in
/// `EmojiShortcodeTables.swift` (CONTRIBUTING.md, "File size limits" extraction, 2026-08-24).
struct EmojiShortcodeMap {

    // MARK: - Conversion Functions

    /// Lowest UTF-8 lead byte that can begin a convertible scalar.
    ///
    /// Every key in `emojiToShortcode` (all 234, verified 2026-08-24) and every
    /// range accepted by `Character.isEmoji` starts at U+2000 or above — the
    /// lowest is U+2139 ℹ️, and `scalar.properties.isEmoji` has no true value
    /// below U+203C (empirically enumerated over U+0240…U+1FFF: empty set).
    /// Scalars ≥ U+0800 encode as 3+ UTF-8 bytes with a lead byte ≥ 0xE0, and
    /// U+2000 specifically requires lead ≥ 0xE2. Continuation bytes are always
    /// 0x80…0xBF and 2-byte leads are 0xC2…0xDF, so no byte of a
    /// non-convertible scalar can reach 0xE2. A single byte ≥ 0xE2 anywhere is
    /// therefore a necessary condition for any conversion to occur.
    private static let emojiLeadByteFloor: UInt8 = 0xE2

    /// True when `text` cannot possibly contain a convertible emoji.
    ///
    /// **UX-02 fix (2026-08-24):** `convertEmojisToShortcodes` walked every
    /// `Character` (grapheme-cluster breaking + a dictionary lookup per
    /// cluster, ~0.39 s/MB) even for pure-ASCII input, costing 13.5 s of main
    /// thread on a 58 MB open with zero emoji present. This byte scan is a
    /// linear memcmp-class loop over the UTF-8 buffer (~GB/s), turning the
    /// zero-emoji case — overwhelmingly the common one — into a near-free
    /// pass. Conservative by construction: it can only ever say "definitely
    /// nothing to convert", never "nothing to convert" when there is.
    private static func cannotContainEmoji(_ text: String) -> Bool {
        let utf8 = text.utf8
        // Fast path: contiguous UTF-8 storage lets this be a raw buffer scan.
        if let clean = utf8.withContiguousStorageIfAvailable({ buffer -> Bool in
            for byte in buffer where byte >= emojiLeadByteFloor { return false }
            return true
        }) {
            return clean
        }
        for byte in utf8 where byte >= emojiLeadByteFloor { return false }
        return true
    }

    /// Replaces emoji characters in the given text with their `:shortcode:` equivalents.
    /// Unknown emoji are encoded as `:emoji_HEX[_HEX...]:` preserving every Unicode
    /// scalar in the grapheme cluster (uppercase hex, underscore-separated).  This
    /// matters for compound emoji — flags (regional indicator pairs), ZWJ
    /// sequences, skin-tone modifiers, keycap sequences, variation selectors —
    /// where dropping all but the first scalar would lose the emoji entirely.
    ///
    /// DEPRECATED (2026-08-24 → no replacement). UX-12 removed every call site:
    /// silently rewriting the user's emoji to shortcodes and persisting that on
    /// save was a content-mutation defect, and the justification for it
    /// (PieceTreeTextStorage cannot render raw emoji) did not survive testing.
    /// The INVERSE direction, `convertShortcodesToEmojis`, is NOT deprecated —
    /// preview rendering still uses it so files already containing shortcodes
    /// keep displaying emoji. Kept for one release for out-of-tree callers and
    /// because the shortcode tables it shares are still live; remove in a
    /// dedicated cleanup after a zero-reference check.
    static func convertEmojisToShortcodes(_ text: String) -> String {
        // Cheap rejection before the expensive grapheme walk (see UX-02 above).
        if cannotContainEmoji(text) { return text }

        var result = ""
        result.reserveCapacity(text.count)

        for character in text {
            let str = String(character)
            if let shortcode = emojiToShortcode[str] {
                result.append(shortcode)
            } else if character.isEmoji {
                let hexParts = character.unicodeScalars.map {
                    String($0.value, radix: 16, uppercase: true)
                }
                let hex = hexParts.isEmpty ? "0000" : hexParts.joined(separator: "_")
                result.append(":emoji_\(hex):")
            } else {
                result.append(character)
            }
        }

        return result
    }

    /// Compiled once. `NSRegularExpression(pattern:)` re-parses and re-compiles
    /// the pattern on every call, which is pure overhead on a hot render path.
    private static let shortcodePattern: NSRegularExpression? =
        try? NSRegularExpression(pattern: #":([a-zA-Z0-9_+\-]+):"#)

    /// True when `byte` can appear inside a shortcode name (the character class
    /// of `shortcodePattern`'s capture group: `[a-zA-Z0-9_+-]`).
    @inline(__always)
    private static func isShortcodeNameByte(_ byte: UInt8) -> Bool {
        (byte >= 0x61 && byte <= 0x7A)   // a-z
            || (byte >= 0x41 && byte <= 0x5A)   // A-Z
            || (byte >= 0x30 && byte <= 0x39)   // 0-9
            || byte == 0x5F                     // _
            || byte == 0x2B                     // +
            || byte == 0x2D                     // -
    }

    /// True when `text` cannot possibly contain a `:shortcode:` pattern.
    ///
    /// **D-029 fix (2026-08-24):** mirrors `cannotContainEmoji`'s role for the
    /// decode direction. A byte-level scan for `:name:` — a linear pass over the
    /// UTF-8 buffer with no allocation, no grapheme breaking and no regex — that
    /// lets the overwhelmingly common no-shortcode document skip the regex
    /// entirely.
    ///
    /// Deliberately stricter than "contains a `:`": real markdown is full of
    /// colons that are *not* shortcodes (`https://`, `10:30`, `let x: Int`), so a
    /// bare colon test would almost never bail and would buy nothing. Requiring
    /// a closing colon after ≥1 name byte rejects all of those. Conservative by
    /// construction: it can only say "definitely no shortcode", because it
    /// accepts a superset of what the regex matches.
    private static func cannotContainShortcode(_ text: String) -> Bool {
        func scan(_ buffer: UnsafeBufferPointer<UInt8>) -> Bool {
            var i = 0
            let n = buffer.count
            while i < n {
                guard buffer[i] == 0x3A else { i += 1; continue }   // ':'
                var j = i + 1
                while j < n, isShortcodeNameByte(buffer[j]) { j += 1 }
                // `:name:` — at least one name byte then a closing colon.
                if j > i + 1, j < n, buffer[j] == 0x3A { return false }
                // Resume at the first byte we haven't classified. Skipping to
                // `j` is safe *and* keeps this linear: the bytes in i..<j are
                // name bytes, which cannot open a shortcode.
                i = (j > i + 1) ? j : i + 1
            }
            return true
        }
        let utf8 = text.utf8
        if let clean = utf8.withContiguousStorageIfAvailable(scan) { return clean }
        return Array(utf8).withUnsafeBufferPointer(scan)
    }

    /// Replaces `:shortcode:` patterns in the given text with their emoji equivalents.
    /// Patterns matching `:emoji_HEX[_HEX...]:` are decoded back to Unicode characters.
    /// Both single-scalar (`:emoji_2B07:`) and multi-scalar
    /// (`:emoji_1F1FA_1F1F8:` for 🇺🇸) forms are supported, plus the
    /// older single-scalar format that earlier app versions wrote.
    ///
    /// **D-029 fix (2026-08-24) — two problems, both on the preview render path:**
    ///
    /// 1. It ran the regex over every document, even the ~always case with no
    ///    shortcode at all. `cannotContainShortcode` now short-circuits that
    ///    (measured 0.5 MB, no shortcodes: 1.82 ms → 0.30 ms plain prose,
    ///    3.53 ms → 0.36 ms prose with URLs and times).
    /// 2. Far worse, the rewrite itself was **quadratic**. It walked matches in
    ///    reverse calling `result.replaceSubrange`, and each iteration also did
    ///    `Range(nsRange, in: result)` — a UTF-16-offset → `String.Index`
    ///    conversion that walks the string. Measured per-KB cost doubled with
    ///    every doubling of size (2.9 → 4.6 → 9.0 → 18.1 ms/KB over 32→256 KB),
    ///    i.e. 55 s for 1 MB and ~25 min extrapolated for the 5 MB fixture that
    ///    D-029 was filed against.
    ///
    ///    It is now a single forward pass that appends into one output buffer and
    ///    addresses the text through its `NSString` view, so the regex's UTF-16
    ///    ranges are used directly and no index conversion happens at all:
    ///    1 MB 55,414 ms → 24.8 ms (2,239x), 5 MB → 122 ms. Output is
    ///    byte-identical to the old implementation on every fixture tested.
    static func convertShortcodesToEmojis(_ text: String) -> String {
        // Cheap rejection before touching the regex (problem 1 above).
        if cannotContainShortcode(text) { return text }
        guard let regex = shortcodePattern else { return text }

        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }

        var result = String()
        result.reserveCapacity(text.utf8.count)
        // Index of the first UTF-16 unit not yet copied into `result`.
        var cursor = 0

        for match in matches {
            let codeRange = match.range(at: 1)
            guard codeRange.location != NSNotFound else { continue }
            let name = ns.substring(with: codeRange)

            let replacement: String?
            if let emoji = shortcodeToEmoji[":\(name):"] {
                replacement = emoji
            } else if name.hasPrefix("emoji_") {
                // Unknown/invalid hex leaves the shortcode untouched (nil).
                replacement = decodeEmojiHexSequence(String(name.dropFirst(6)))
            } else {
                replacement = nil
            }
            // Not a shortcode we know: leave it in place, don't advance cursor.
            guard let replacement else { continue }

            let full = match.range
            if full.location > cursor {
                result += ns.substring(with: NSRange(location: cursor,
                                                     length: full.location - cursor))
            }
            result += replacement
            cursor = full.location + full.length
        }

        // Matched only unknown shortcodes — nothing was replaced, so hand back
        // the original and skip building a needless copy.
        guard cursor > 0 else { return text }

        if cursor < ns.length {
            result += ns.substring(with: NSRange(location: cursor, length: ns.length - cursor))
        }
        return result
    }

    /// Decode `HEX` or `HEX_HEX_…` (uppercase or lowercase) into a Swift
    /// `String` made of the corresponding Unicode scalars.  Returns nil
    /// when any component is not a valid scalar — the caller leaves the
    /// shortcode untouched in that case so we never emit garbage.
    static func decodeEmojiHexSequence(_ hexPart: String) -> String? {
        let components = hexPart.split(separator: "_")
        guard !components.isEmpty else { return nil }

        var decoded = ""
        for component in components {
            guard let codepoint = UInt32(component, radix: 16),
                  let scalar = Unicode.Scalar(codepoint) else {
                return nil
            }
            decoded.append(String(scalar))
        }
        return decoded.isEmpty ? nil : decoded
    }
}

// MARK: - Preview rendering pass

extension EmojiShortcodeMap {
    /// Replaces `:shortcode:` / `:emoji_HEX:` runs in rendered preview text
    /// with emoji glyphs, keeping attributes on every other range. Moved
    /// verbatim from `MarkdownRenderer.render` (2026-10-21, CONTRIBUTING.md, "File size limits"
    /// ratchet). Editorio no longer WRITES shortcodes (UX-12, 2026-08-24 —
    /// source mode keeps emoji as emoji), but files saved by earlier versions
    /// and shortcodes typed deliberately must still display as emoji.
    static func replaceShortcodesPreservingAttributes(in result: NSMutableAttributedString) {
        let plainString = result.string
        guard convertShortcodesToEmojis(plainString) != plainString else { return }
        let mutable = result.mutableString
        // Work backwards to avoid invalidating ranges.
        // NOTE: pattern allows uppercase A–F so the `:emoji_HEX[_HEX...]:`
        // fallback (uppercase hex by encoder convention) actually matches —
        // a lowercase-only pattern silently leaves `:emoji_2B07:` etc. as
        // raw text in the preview.
        let regex = try? NSRegularExpression(pattern: ":[a-zA-Z0-9_+-]+:", options: [])
        let fullRange = NSRange(location: 0, length: (plainString as NSString).length)
        let matches = regex?.matches(in: plainString, options: [], range: fullRange) ?? []
        for match in matches.reversed() {
            let shortcode = (plainString as NSString).substring(with: match.range)
            if let emoji = shortcodeToEmoji[shortcode] {
                mutable.replaceCharacters(in: match.range, with: emoji)
            } else if shortcode.hasPrefix(":emoji_") && shortcode.hasSuffix(":") {
                let hex = String(shortcode.dropFirst(7).dropLast(1))
                if let decoded = decodeEmojiHexSequence(hex) {
                    mutable.replaceCharacters(in: match.range, with: decoded)
                }
            }
        }
    }
}

// MARK: - Character Emoji Detection

private extension Character {
    /// Returns `true` if this character is an emoji (including compound emoji like flags).
    var isEmoji: Bool {
        for scalar in unicodeScalars {
            switch scalar.value {
            // Dingbats, Miscellaneous Symbols
            case 0x2600...0x27BF:
                return true
            // Miscellaneous Symbols and Pictographs
            case 0x1F300...0x1F5FF:
                return true
            // Emoticons
            case 0x1F600...0x1F64F:
                return true
            // Transport and Map Symbols
            case 0x1F680...0x1F6FF:
                return true
            // Supplemental Symbols and Pictographs
            case 0x1F900...0x1F9FF:
                return true
            // Symbols and Pictographs Extended-A
            case 0x1FA00...0x1FA6F:
                return true
            // Symbols and Pictographs Extended-B
            case 0x1FA70...0x1FAFF:
                return true
            // Regional Indicator Symbols (flags)
            case 0x1F1E0...0x1F1FF:
                return true
            // Miscellaneous Symbols
            case 0x2300...0x23FF:
                return true
            // Variation Selectors (skip, not emoji by themselves)
            case 0xFE00...0xFE0F:
                continue
            // Zero-width joiner (skip, part of compound emoji)
            case 0x200D:
                continue
            default:
                // Check emoji presentation property
                if scalar.properties.isEmoji && scalar.value > 0x23F {
                    return true
                }
            }
        }
        return false
    }
}
