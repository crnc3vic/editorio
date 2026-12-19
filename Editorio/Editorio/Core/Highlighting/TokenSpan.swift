//
//  TokenSpan.swift
//  Editorio
//
//  Created on 2026-05-15 (performance overhaul).
//
//  Token model — classifications without colors. The key architectural
//  invariant: a `TokenSpan` carries only a range and a scope. Theme
//  colors are resolved at render time by `ThemedContentStorageDelegate`,
//  not baked into the span. This means a theme switch never touches
//  the token index.
//
//  Reference: WWDC22 Session 10090, "What's new in TextKit and text
//  views"; EditorTextView's per-fragment attribute computation.
//

import Foundation
import AppKit

// MARK: - Syntax scope

/// Strongly-typed scope path for a tokenized span. Modelled after
/// TextMate / VS Code grammar scopes (`keyword.control`, `string.quoted`,
/// etc.) so that themes can map a single scope to a single color.
///
/// New scopes are additive — themes that don't have a mapping fall
/// through to `editor.foreground` (the body color).
public enum SyntaxScope: String, Sendable, Hashable, CaseIterable {
    case keyword          = "keyword"
    case keywordControl   = "keyword.control"
    case string           = "string"
    case stringQuoted     = "string.quoted"
    case comment          = "comment"
    case commentLine      = "comment.line"
    case commentBlock     = "comment.block"
    case number           = "number"
    case constant         = "constant"
    case constantNumeric  = "constant.numeric"
    case function         = "function"
    case functionName     = "function.name"
    case type             = "type"
    case typeName         = "type.name"
    case variable         = "variable"
    case operatorScope    = "operator"
    case punctuation      = "punctuation"
    /// Markdown-specific scopes for the per-language tokenizer used by
    /// the editor (the renderer pipeline owns its own pass).
    case markupHeading    = "markup.heading"
    case markupBold       = "markup.bold"
    case markupItalic     = "markup.italic"
    case markupCodeInline = "markup.code.inline"
    case markupCodeBlock  = "markup.code.block"
    case markupLink       = "markup.link"
    case markupQuote      = "markup.quote"
    case markupList       = "markup.list"
}

// MARK: - TokenSpan

/// An immutable, value-typed classification of a region of source text.
/// The single source of truth for "what is this byte for syntax purposes."
///
/// Spans are stored in `TokenIndex` sorted by `range.location`.
public struct TokenSpan: Sendable, Hashable {
    public let range: NSRange
    public let scope: SyntaxScope

    public init(range: NSRange, scope: SyntaxScope) {
        self.range = range
        self.scope = scope
    }
}

// MARK: - TokenDelta

/// Result of an incremental re-tokenization: the spans the index
/// removed (because their region was replaced) and the spans inserted
/// in their place. Adjusted ranges (everything after the edit) are
/// shifted in the index so the published delta refers to post-edit
/// positions.
public struct TokenDelta: Sendable, Hashable {
    public let invalidatedRange: NSRange
    public let removed: [TokenSpan]
    public let inserted: [TokenSpan]

    public init(invalidatedRange: NSRange,
                removed: [TokenSpan],
                inserted: [TokenSpan]) {
        self.invalidatedRange = invalidatedRange
        self.removed = removed
        self.inserted = inserted
    }
}

// MARK: - TokenIndex

/// Sorted, range-keyed index of `TokenSpan`s.
///
/// Reads are O(log n) via binary search; writes (delta application) are
/// O(k) where k is the number of spans in the affected window plus the
/// number of spans whose `location` shifts after the edit.
///
/// `TokenIndex` is a class (reference type) so it can be efficiently
/// passed across the actor boundary by reference, then copied as a
/// snapshot for read-only use on the main thread (the `snapshot()`
/// returns an immutable struct).
public final class TokenIndex {

    public private(set) var spans: [TokenSpan]

    public init(spans: [TokenSpan] = []) {
        self.spans = spans
    }

    /// Snapshot for safe cross-thread reads. Returns a value type
    /// containing a copied span array.
    public func snapshot() -> TokenIndexSnapshot {
        return TokenIndexSnapshot(spans: spans)
    }

    /// Replace all spans (used at full-document tokenization).
    public func replaceAll(with newSpans: [TokenSpan]) {
        self.spans = newSpans.sorted { $0.range.location < $1.range.location }
    }

    /// Apply an incremental delta. Removes any span whose range
    /// intersects `invalidatedRange`, then inserts the new spans
    /// (which must already be in document-final coordinates).
    /// Spans entirely after `invalidatedRange` whose locations need
    /// shifting because of `lengthChange` are updated in place.
    public func apply(_ delta: TokenDelta, lengthChange: Int) {
        // Remove invalidated spans (any with non-empty intersection).
        var kept: [TokenSpan] = []
        kept.reserveCapacity(spans.count)
        let invStart = delta.invalidatedRange.location
        let invEnd = NSMaxRange(delta.invalidatedRange)
        for span in spans {
            let s = span.range.location
            let e = NSMaxRange(span.range)
            if e <= invStart {
                kept.append(span)
            } else if s >= invEnd {
                // Shift to post-edit coordinates.
                let shifted = NSRange(
                    location: s + lengthChange,
                    length: span.range.length
                )
                kept.append(TokenSpan(range: shifted, scope: span.scope))
            } // else: dropped (invalidated)
        }
        // Merge inserted spans (already in post-edit coordinates).
        kept.append(contentsOf: delta.inserted)
        kept.sort { $0.range.location < $1.range.location }
        self.spans = kept
    }

    /// Spans whose ranges intersect `range`. O(log n) via binary search
    /// on the lower bound; O(k) walk forward.
    public func spans(intersecting range: NSRange) -> [TokenSpan] {
        guard !spans.isEmpty else { return [] }
        let queryEnd = NSMaxRange(range)
        // Binary-search the first span with end > range.location.
        var low = 0
        var high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(spans[mid].range) <= range.location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [TokenSpan] = []
        var i = low
        while i < spans.count, spans[i].range.location < queryEnd {
            if NSIntersectionRange(spans[i].range, range).length > 0 {
                result.append(spans[i])
            }
            i += 1
        }
        return result
    }
}

// MARK: - TokenIndexSnapshot

/// Immutable snapshot of a `TokenIndex` for safe cross-thread reads.
public struct TokenIndexSnapshot: Sendable {
    public let spans: [TokenSpan]

    public func spans(intersecting range: NSRange) -> [TokenSpan] {
        guard !spans.isEmpty else { return [] }
        let queryEnd = NSMaxRange(range)
        var low = 0
        var high = spans.count
        while low < high {
            let mid = (low + high) / 2
            if NSMaxRange(spans[mid].range) <= range.location {
                low = mid + 1
            } else {
                high = mid
            }
        }
        var result: [TokenSpan] = []
        var i = low
        while i < spans.count, spans[i].range.location < queryEnd {
            if NSIntersectionRange(spans[i].range, range).length > 0 {
                result.append(spans[i])
            }
            i += 1
        }
        return result
    }
}
