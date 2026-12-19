//
//  FindHighlightBudget.swift
//  Editorio
//
//  Created 2026-08-24 for D-043 (find-bar typing latency).
//
//  --------------------------------------------------------------------
//  Why painting every match is a defect, not a feature
//  --------------------------------------------------------------------
//  Profiling showed where
//  find-as-you-type actually spends the main thread: 78 % of it at 15 MB
//  is `NSMutableRLEArray.replaceObjectsInRange` → `memmove`, collapsing a
//  run array that the PREVIOUS keystroke fragmented into hundreds of
//  thousands of runs. Typing `c` into a 15 MB document created 300,637
//  rendering-attribute runs; the next keystroke then paid 29.5 seconds to
//  tear them down.
//
//  Every one of those 300,637 runs was painted for a viewport showing
//  ~50 lines. The work was not merely expensive, it was invisible.
//  Sublime-class editors paint the matches near the viewport and keep the
//  *count* exact — which is what the user actually reads.
//
//  --------------------------------------------------------------------
//  Contract
//  --------------------------------------------------------------------
//  This type decides WHICH matches get painted. It never touches the
//  match array itself, so `findMatches.count` — the number in "48 of
//  48,384" — stays exact regardless of how little gets painted. That
//  separation is the whole point: correctness (`25bb9c6`) is not
//  negotiable, painting is.
//
//  Kept free of AppKit and of any view type so it is unit-testable
//  without a window, in the same spirit as `FindMatcher`.
//

import Foundation

/// Chooses the subset of find matches worth painting for a given viewport.
enum FindHighlightBudget {

    /// How far beyond the visible range we still paint, in UTF-16 units.
    ///
    /// Sized so ordinary scrolling stays highlighted without a scroll hook:
    /// a 100 K-char band around a ~2 K-char viewport covers roughly fifty
    /// screens in either direction. Navigation (⌘G / Enter) re-anchors the
    /// band, so the user can never scroll into a permanently unpainted
    /// region without the editor catching up on the next move.
    static let overscanCharacters = 100_000

    /// Hard ceiling on painted ranges regardless of band width.
    ///
    /// The band alone is not enough of a bound: a one-character query on a
    /// dense document matches every ~50 chars, so a 200 K-wide band still
    /// yields ~4 K ranges. 5,000 is comfortably below the point where the
    /// RLE run array becomes the dominant cost (measured pathology started
    /// in the hundreds of thousands) while being far more than a viewport
    /// can display.
    static let maxPaintedRanges = 5_000

    /// Matches to paint, given the whole (sorted, ascending) match array.
    ///
    /// - Parameters:
    ///   - matches: every match, in ascending `location` order — exactly what
    ///     `FindMatcher` returns. Never mutated.
    ///   - anchor: the visible character range. A zero-length anchor is
    ///     legitimate (no layout yet, headless tests) and is treated as a
    ///     point to centre the band on.
    ///   - currentMatch: the selected match. Always painted, even when it
    ///     falls outside the band or the count ceiling, so the user never
    ///     loses sight of where they are.
    /// - Returns: a subset of `matches`, ascending, plus `currentMatch` if it
    ///   was excluded. Duplicates are impossible because the current match is
    ///   only appended when it is not already inside the returned window.
    static func paintableRanges(from matches: [NSRange],
                                anchor: NSRange,
                                currentMatch: NSRange?) -> [NSRange] {
        guard !matches.isEmpty else { return [] }

        let bandStart = max(0, anchor.location - overscanCharacters)
        let bandEnd = NSMaxRange(anchor) + overscanCharacters

        // Binary search rather than `filter`: at 1.2 M matches (measured on
        // the 58 MB fixture with query `c`) a linear predicate pass is pure
        // main-thread waste when the array is already sorted.
        let lower = firstIndex(in: matches, atOrAfter: bandStart)
        let upper = firstIndex(in: matches, atOrAfter: bandEnd)

        var window = Array(matches[lower..<max(lower, upper)])
        if window.count > maxPaintedRanges {
            window = Array(window.prefix(maxPaintedRanges))
        }

        if let current = currentMatch,
           !window.contains(where: { NSEqualRanges($0, current) }) {
            window.append(current)
        }
        return window
    }

    /// Index of the first match whose `location` is >= `offset`, or
    /// `matches.count` when every match starts before it.
    private static func firstIndex(in matches: [NSRange], atOrAfter offset: Int) -> Int {
        var low = 0
        var high = matches.count
        while low < high {
            let mid = low + (high - low) / 2
            if matches[mid].location < offset {
                low = mid + 1
            } else {
                high = mid
            }
        }
        return low
    }
}
