//
//  WordSelector.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic word selection + next-occurrence search for `Cmd+D`.
//

import Foundation

enum WordSelector {

    /// Returns the range of the word at `location` (or `NSRange(location, 0)`
    /// when not on a word character).
    static func wordRange(in text: String, at location: Int) -> NSRange {
        let nsText = text as NSString
        let length = nsText.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        let clamped = max(0, min(location, length))

        // If we're at EOF, walk back one character to find the trailing word.
        var probe = clamped
        if probe == length, probe > 0, isWordChar(nsText.character(at: probe - 1)) {
            probe -= 1
        }

        // Either side must be a word char to constitute "on a word".
        let leftIsWord  = probe > 0 && isWordChar(nsText.character(at: probe - 1))
        let rightIsWord = probe < length && isWordChar(nsText.character(at: probe))
        guard leftIsWord || rightIsWord else {
            return NSRange(location: clamped, length: 0)
        }

        var start = probe
        while start > 0, isWordChar(nsText.character(at: start - 1)) {
            start -= 1
        }
        var end = probe
        while end < length, isWordChar(nsText.character(at: end)) {
            end += 1
        }
        return NSRange(location: start, length: end - start)
    }

    /// Finds the next occurrence of `pattern` after the given position. Wraps
    /// to the start of the buffer when not found in the tail. Returns `nil`
    /// if `pattern` is empty or never occurs.
    static func nextOccurrence(of pattern: String, in text: String, after location: Int, wrap: Bool = true) -> NSRange? {
        guard !pattern.isEmpty else { return nil }
        let nsText = text as NSString
        let nsPattern = pattern as NSString
        let length = nsText.length
        guard length >= nsPattern.length else { return nil }
        let safeStart = max(0, min(location, length))

        let tail = NSRange(location: safeStart, length: length - safeStart)
        let foundTail = nsText.range(of: pattern, options: [], range: tail)
        if foundTail.location != NSNotFound {
            return foundTail
        }
        guard wrap else { return nil }
        let head = NSRange(location: 0, length: safeStart)
        let foundHead = nsText.range(of: pattern, options: [], range: head)
        return foundHead.location == NSNotFound ? nil : foundHead
    }

    /// "Word characters" — letters, digits, underscore. Matches
    /// Sublime/VS Code's default word selection while extending it
    /// to every Unicode script the editor renders.
    ///
    /// **2026-05-21 update:** the previous implementation hand-coded
    /// the BMP basic Latin (`A-Z`, `a-z`, `0-9`, `_`) plus
    /// Latin-Supplement (`À-ÿ`) ranges and rejected everything
    /// else. Double-clicking a word in Cyrillic, Greek, Devanagari,
    /// Arabic, Hebrew, Thai, CJK, or any of the other scripts the
    /// supported-languages audit calls out (RTL, Indic, CJK,
    /// diacritics-heavy Latin, math symbols, programming-adjacent
    /// Unicode operators) selected zero characters because their
    /// codepoints all fall outside the hard-coded ASCII / Latin-1
    /// strip. The new implementation defers to Unicode general
    /// categories — Letter (L*), Number (N*), Mark (M*) — so every
    /// Unicode "letter-like" codepoint is treated as a word
    /// character.
    ///
    /// Surrogate halves return false (an emoji is one grapheme but
    /// not a word character; the cluster-aware caret movement
    /// handles emoji as atomic units).
    static func isWordChar(_ scalar: unichar) -> Bool {
        // Fast path for ASCII — the overwhelming majority of code
        // and prose. Avoids constructing a `Unicode.Scalar`.
        if scalar == 0x5F { return true }                  // '_'
        if scalar >= 0x30 && scalar <= 0x39 { return true } // 0-9
        if scalar >= 0x41 && scalar <= 0x5A { return true } // A-Z
        if scalar >= 0x61 && scalar <= 0x7A { return true } // a-z
        if scalar < 0x80 { return false }
        // Surrogate halves are not word chars on their own — the
        // grapheme-cluster snap in `setSelectedRange` ensures the
        // caret never lands between them, but defensive false here
        // keeps `wordRange(_:at:)` from grabbing half an emoji.
        if scalar >= 0xD800 && scalar <= 0xDFFF { return false }
        guard let s = Unicode.Scalar(scalar) else { return false }
        let props = s.properties
        // Unicode general category prefix:
        //   L = Letter (Lu, Ll, Lt, Lm, Lo)
        //   N = Number (Nd, Nl, No)
        //   M = Mark   (Mn, Mc, Me) — combining marks attach to
        //               the letter they decorate, so they belong
        //               in the same word selection.
        switch props.generalCategory {
        case .uppercaseLetter, .lowercaseLetter, .titlecaseLetter,
             .modifierLetter, .otherLetter,
             .decimalNumber, .letterNumber, .otherNumber,
             .nonspacingMark, .spacingMark, .enclosingMark:
            return true
        default:
            return false
        }
    }
}
