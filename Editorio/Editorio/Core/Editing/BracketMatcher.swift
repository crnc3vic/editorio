//
//  BracketMatcher.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic bracket-pair matcher. Spec §5 (bracket matching).
//

import Foundation

enum BracketMatcher {

    /// Open → close mapping.
    private static let pairs: [(Character, Character)] = [("(", ")"), ("[", "]"), ("{", "}")]

    /// Closer → opener mapping (reverse of `pairs`).
    private static let closers: [Character: Character] = {
        var m: [Character: Character] = [:]
        for p in pairs { m[p.1] = p.0 }
        return m
    }()

    private static let openers: Set<Character> = Set(pairs.map(\.0))

    /// UTF-16 code unit values for the six bracket characters. All
    /// six live in the BMP and fit in a single `unichar`, so per-
    /// position scans can compare raw `unichar` values directly
    /// without ever building a `Character` / `Unicode.Scalar`. This
    /// is critical for correctness: pasting an emoji or any other
    /// surrogate-pair character means the source text contains
    /// orphan high/low surrogates as individual `unichar` values,
    /// and `Unicode.Scalar(_:)` returns nil on those — the previous
    /// `Character(UnicodeScalar(...)!)` pattern crashed the app
    /// with `Unexpectedly found nil` on the very first paste of
    /// an emoji into the source view (see the stack trace
    /// user-reported on 2026-05-21).
    ///
    /// Indexed by codepoint:
    ///   `0x28 = '('  0x29 = ')'`
    ///   `0x5B = '['  0x5D = ']'`
    ///   `0x7B = '{'  0x7D = '}'`
    private static let openParen:  unichar = 0x28
    private static let closeParen: unichar = 0x29
    private static let openBrack:  unichar = 0x5B
    private static let closeBrack: unichar = 0x5D
    private static let openBrace:  unichar = 0x7B
    private static let closeBrace: unichar = 0x7D

    /// Maximum scan distance in either direction. ~32k UTF-16 chars is
    /// well over a screen of any sane code/markdown — real bracket pairs
    /// are always within the user's recent visual context. Capping makes
    /// click-to-edit on a 2 MB document O(budget) instead of O(N).
    static let kMatchSearchBudget: Int = 32_768

    /// Returns the index (UTF-16) of the matching bracket for the bracket
    /// character at `caretIndex`. The caret is considered "next to" a bracket
    /// when either the previous or current character is one. Returns `nil` if
    /// no bracket is adjacent or no match exists.
    static func match(in text: String, caretIndex: Int) -> NSRange? {
        return match(in: text, caretIndex: caretIndex, budget: kMatchSearchBudget)
    }

    /// Internal entry that takes a custom search budget — exposed so tests
    /// can pin the cap explicitly. Production callers use the public
    /// `match(in:caretIndex:)` overload which substitutes
    /// `kMatchSearchBudget`.
    static func match(in text: String, caretIndex: Int, budget: Int) -> NSRange? {
        let nsText = text as NSString
        let length = nsText.length
        guard length > 0, budget > 0 else { return nil }
        let safeCaret = max(0, min(caretIndex, length))

        // Decide which character to match: prefer the char immediately to the
        // left of the caret (matches Sublime/Xcode behaviour). If that fails,
        // try the char to the right.
        if safeCaret > 0 {
            let cu = nsText.character(at: safeCaret - 1)
            if Self.isBracketCodeUnit(cu),
               let mate = findMate(in: nsText, at: safeCaret - 1, codeUnit: cu, length: length, budget: budget) {
                return mate
            }
        }
        if safeCaret < length {
            let cu = nsText.character(at: safeCaret)
            if Self.isBracketCodeUnit(cu),
               let mate = findMate(in: nsText, at: safeCaret, codeUnit: cu, length: length, budget: budget) {
                return mate
            }
        }
        return nil
    }

    /// Fast `unichar`-level check for the six bracket code units.
    /// Surrogate code units (any emoji's high/low half) and every
    /// other non-bracket character return false here, which is why
    /// the matcher no longer trips on pasted multi-codepoint glyphs.
    @inline(__always)
    private static func isBracketCodeUnit(_ cu: unichar) -> Bool {
        switch cu {
        case openParen, closeParen, openBrack, closeBrack, openBrace, closeBrace: return true
        default: return false
        }
    }

    /// Returns the matching closer / opener for `codeUnit`, or nil
    /// if `codeUnit` isn't a bracket. Compile-time constant lookup
    /// — no dictionary, no Character construction.
    @inline(__always)
    private static func mate(of codeUnit: unichar) -> unichar? {
        switch codeUnit {
        case openParen:  return closeParen
        case closeParen: return openParen
        case openBrack:  return closeBrack
        case closeBrack: return openBrack
        case openBrace:  return closeBrace
        case closeBrace: return openBrace
        default:         return nil
        }
    }

    @inline(__always)
    private static func isOpener(_ codeUnit: unichar) -> Bool {
        return codeUnit == openParen || codeUnit == openBrack || codeUnit == openBrace
    }

    private static func findMate(in nsText: NSString, at index: Int, codeUnit: unichar, length: Int, budget: Int) -> NSRange? {
        guard let mateUnit = Self.mate(of: codeUnit) else { return nil }

        if Self.isOpener(codeUnit) {
            // Walk forward looking for the matching closer.
            var depth = 1
            var i = index + 1
            let stop = min(length, index + 1 + budget)
            while i < stop {
                let c = nsText.character(at: i)
                if c == codeUnit { depth += 1 }
                else if c == mateUnit {
                    depth -= 1
                    if depth == 0 {
                        return NSRange(location: i, length: 1)
                    }
                }
                i += 1
            }
            return nil
        }
        // Closer — walk backward.
        var depth = 1
        var i = index - 1
        let stop = max(-1, index - 1 - budget)
        while i > stop {
            let c = nsText.character(at: i)
            if c == codeUnit { depth += 1 }
            else if c == mateUnit {
                depth -= 1
                if depth == 0 {
                    return NSRange(location: i, length: 1)
                }
            }
            i -= 1
        }
        return nil
    }
}
