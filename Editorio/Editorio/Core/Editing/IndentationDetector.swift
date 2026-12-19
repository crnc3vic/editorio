//
//  IndentationDetector.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic detection of indent style (tabs vs spaces) and width.
//

import Foundation

/// Detected indentation style for a source buffer.
struct IndentationStyle: Equatable {
    enum Kind: Equatable { case tabs, spaces, mixed, unknown }

    /// Whether the buffer uses tabs, spaces, mixed, or had no indentation.
    let kind: Kind
    /// Width in columns of one indent level (e.g. 4 for spaces with 4-step).
    /// `nil` for tab/unknown/mixed.
    let width: Int?

    static let unknown = IndentationStyle(kind: .unknown, width: nil)
    static let tabs    = IndentationStyle(kind: .tabs,    width: nil)
    static func spaces(width: Int) -> IndentationStyle { .init(kind: .spaces, width: width) }
}

enum IndentationDetector {

    /// Inspect up to `maxLines` lines of `text` and return the dominant indent
    /// style. Heuristic:
    /// - For each indented line, count leading tabs vs leading spaces.
    /// - Tab-dominant → `.tabs`.
    /// - Space-dominant → infer width from the most common spaces-per-line
    ///   (rounded down to 2/3/4/8).
    /// - Mixed (both styles present in different lines) → `.mixed`.
    /// - No indented lines → `.unknown`.
    static func detect(in text: String, maxLines: Int = 200) -> IndentationStyle {
        var tabLines = 0
        var spaceCounts: [Int: Int] = [:]   // width → frequency
        var seen = 0

        // Manual scan to avoid heap allocation for `components(separatedBy:)`.
        let nsText = text as NSString
        var i = 0
        let length = nsText.length
        while i < length, seen < maxLines {
            let lineStart = i
            // Count leading tabs/spaces
            var tabs = 0
            var spaces = 0
            var j = i
            while j < length {
                let ch = nsText.character(at: j)
                if ch == 0x09 { tabs += 1; j += 1 }
                else if ch == 0x20 { spaces += 1; j += 1 }
                else { break }
            }
            // Find end of line
            var k = j
            while k < length, nsText.character(at: k) != 0x0A { k += 1 }
            // Only count non-blank lines that actually had indentation.
            let lineLen = k - lineStart
            if lineLen > tabs + spaces {
                if tabs > 0 && spaces == 0 {
                    tabLines += 1
                } else if spaces > 0 && tabs == 0 {
                    spaceCounts[spaces, default: 0] += 1
                } else if tabs > 0 && spaces > 0 {
                    // mixed within one line — count toward "mixed"
                    tabLines += 1
                    spaceCounts[spaces, default: 0] += 1
                }
                seen += 1
            }
            i = (k < length) ? k + 1 : k
        }

        let totalSpaceLines = spaceCounts.values.reduce(0, +)
        if tabLines > 0 && totalSpaceLines == 0 {
            return .tabs
        }
        if totalSpaceLines > 0 && tabLines == 0 {
            return .spaces(width: inferWidth(from: spaceCounts))
        }
        if tabLines > 0 && totalSpaceLines > 0 {
            return IndentationStyle(kind: .mixed, width: nil)
        }
        return .unknown
    }

    /// Best guess at indent width from a histogram of leading-space counts.
    /// Picks the GCD of the observed counts, clamped to 2/4/8.
    private static func inferWidth(from counts: [Int: Int]) -> Int {
        guard !counts.isEmpty else { return 4 }
        let widths = Array(counts.keys)
        let g = widths.reduce(0) { gcd($0, $1) }
        if g >= 8 { return 8 }
        if g == 0 { return 4 }
        if g == 1 {
            // Many lines indent by 1 space (common in tables); fall back to 4.
            return 4
        }
        return g
    }

    private static func gcd(_ a: Int, _ b: Int) -> Int {
        var x = a, y = b
        while y != 0 {
            let t = y
            y = x % y
            x = t
        }
        return abs(x)
    }
}
