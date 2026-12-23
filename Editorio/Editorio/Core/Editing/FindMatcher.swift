//
//  FindMatcher.swift
//  Editorio
//
//  Extracted from `ContentContainerViewController.swift` (2026-08-23,
//  Batch C) to fund the CONTRIBUTING.md, "File size limits" budget ratchet for the
//  distraction-free chrome setters. Pure move — the search algebra never
//  touched view state, so lifting it out has no semantic delta.
//
//  Kept deliberately free of any UI types (no `EditorioFindBarOptions`
//  dependency): the matcher takes primitives, which is what makes it
//  unit-testable without a window or a first-responder chain.
//

import Foundation

/// Stateless full-text search used by the find bar. Returns match ranges
/// in UTF-16 (`NSRange`) coordinates against the document string.
enum FindMatcher {

    /// Computes every match of `query` in `content`.
    ///
    /// Returns `nil` — distinct from `[]` — when `regex` is true and
    /// `query` is not a compilable pattern. The caller must treat `nil`
    /// as "invalid pattern, show zero matches" rather than as an empty
    /// result set; the distinction exists so a half-typed regex can be
    /// reported differently from a valid regex that simply found nothing.
    ///
    /// - Parameters:
    ///   - query: Needle. Assumed non-empty (callers short-circuit empty
    ///     input before reaching here, since an empty query means "clear
    ///     the find state", not "match everything").
    ///   - content: Haystack.
    ///   - caseSensitive: When false, matching folds case.
    ///   - wholeWord: Literal mode only — post-filters matches to those
    ///     bounded by non-word characters. Ignored for regex mode, where
    ///     the caller can express `\b` directly in the pattern.
    ///   - regex: Treat `query` as an `NSRegularExpression` pattern.
    static func matches(for query: String,
                        in content: String,
                        caseSensitive: Bool,
                        wholeWord: Bool,
                        regex: Bool) -> [NSRange]? {
        matches(for: query,
                in: content as NSString,
                caseSensitive: caseSensitive,
                wholeWord: wholeWord,
                regex: regex)
    }

    /// `NSString` entry point, used by the background scan (D-043).
    ///
    /// The async path snapshots the haystack as an `NSString` via `copy()`
    /// because the Swift `String` bridge of `NSTextStorage.string` is a live
    /// facade over the editor's mutable storage, not a value copy — see
    /// `FindScanCoordinator`'s file header. Taking `NSString` here means the
    /// background queue never has to bridge (which would either alias live
    /// storage or cost a 180 ms materialisation), and both callers share one
    /// implementation so the sync and async paths cannot return different
    /// counts.
    static func matches(for query: String,
                        in nsString: NSString,
                        caseSensitive: Bool,
                        wholeWord: Bool,
                        regex: Bool) -> [NSRange]? {
        if regex {
            var regexOptions: NSRegularExpression.Options = [.anchorsMatchLines]
            if !caseSensitive { regexOptions.insert(.caseInsensitive) }
            guard let re = try? NSRegularExpression(pattern: query, options: regexOptions) else {
                return nil
            }
            let range = NSRange(location: 0, length: nsString.length)
            // `matches(in: String)` would bridge the whole haystack back; the
            // `NSRegularExpression` API is declared on String, so this is the
            // one place a bridge is unavoidable. `nsString` is our private
            // snapshot, so bridging it is safe — it just is not free, which is
            // acceptable for regex mode (opt-in, and inherently costlier).
            return re.matches(in: nsString as String, options: [], range: range).map { $0.range }
        }

        var compareOptions: NSString.CompareOptions = []
        if !caseSensitive { compareOptions.insert(.caseInsensitive) }
        // Whole-word: post-filter via word-boundary check.
        var found: [NSRange] = []
        var searchRange = NSRange(location: 0, length: nsString.length)
        while searchRange.length > 0 {
            let result = nsString.range(of: query, options: compareOptions, range: searchRange)
            if result.location == NSNotFound { break }
            if !wholeWord || isWholeWordMatch(result, in: nsString) {
                found.append(result)
            }
            // `max(result.length, 1)` guards against a zero-length match
            // spinning this loop forever.
            let nextStart = result.location + max(result.length, 1)
            if nextStart >= nsString.length { break }
            searchRange = NSRange(location: nextStart, length: nsString.length - nextStart)
        }
        return found
    }

    /// Whole-word filter: ensures the character before/after the match
    /// isn't a letter/digit/underscore.
    static func isWholeWordMatch(_ range: NSRange, in nsString: NSString) -> Bool {
        let isWord: (Character) -> Bool = { ch in
            ch.isLetter || ch.isNumber || ch == "_"
        }
        if range.location > 0 {
            let prevIdx = range.location - 1
            let prev = nsString.substring(with: NSRange(location: prevIdx, length: 1))
            if let ch = prev.first, isWord(ch) { return false }
        }
        let after = range.location + range.length
        if after < nsString.length {
            let next = nsString.substring(with: NSRange(location: after, length: 1))
            if let ch = next.first, isWord(ch) { return false }
        }
        return true
    }
}
