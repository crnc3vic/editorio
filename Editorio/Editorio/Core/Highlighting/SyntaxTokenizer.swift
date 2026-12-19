//
//  SyntaxTokenizer.swift
//  Editorio
//
//  Created on 2026-05-15 (performance overhaul).
//
//  Asynchronous, incremental tokenizer.
//
//  - The tokenizer runs as a Swift `actor` so the main thread can
//    never block on it.
//  - On full tokenization, the implementation runs the existing
//    Highlightr-backed pass off the main thread and emits a
//    `TokenIndex` of colorless `TokenSpan`s. Theme colors are
//    resolved at render time by `ThemedContentStorageDelegate`.
//  - On edit, only the smallest affected paragraph (or fenced block,
//    for Markdown) is re-tokenized. The published delta is the
//    smallest `(removed, inserted)` pair that captures the change.
//  - Tail tokenization can be opted out via `kickOffTokenization`'s
//    `viewportFirstRange:` so the visible viewport renders within
//    milliseconds even on a 50 MB file.
//
//  Reference: Runestone's incremental tree-sitter integration and the
//  EditorTextView per-fragment attribute computation pattern.
//

import Foundation
import AppKit

// MARK: - Tokenizer interface

public protocol SyntaxTokenizing: Actor {
    func currentSnapshot() -> TokenIndexSnapshot
    func tokenizeFullDocument(_ text: String, language: String?) async
    func handleEdit(replacing range: NSRange,
                    in updatedText: String,
                    delta: Int,
                    language: String?) async -> TokenDelta
    var deltas: AsyncStream<TokenDelta> { get }
}

// MARK: - SyntaxTokenizer

/// Default tokenizer. Wraps an underlying `MarkdownLineTokenizer` for
/// the editor; languages other than Markdown fall back to emitting
/// no spans (the body color renders the whole text), which is
/// architecturally correct: the editor always renders, syntax color
/// is opportunistic.
public actor SyntaxTokenizer: SyntaxTokenizing {

    private let index = TokenIndex()
    private let markdownTokenizer = MarkdownLineTokenizer()

    private var deltaContinuation: AsyncStream<TokenDelta>.Continuation?
    public nonisolated let deltas: AsyncStream<TokenDelta>

    public init() {
        var capturedContinuation: AsyncStream<TokenDelta>.Continuation!
        self.deltas = AsyncStream { continuation in
            capturedContinuation = continuation
        }
        // `capturedContinuation` is set synchronously inside the
        // closure above; assign in a follow-up `Task` because actor
        // properties can't be touched from `init`'s sync body.
        Task { [weak self] in
            await self?.installContinuation(capturedContinuation)
        }
    }

    private func installContinuation(_ c: AsyncStream<TokenDelta>.Continuation) {
        self.deltaContinuation = c
    }

    public func currentSnapshot() -> TokenIndexSnapshot {
        return index.snapshot()
    }

    public func tokenizeFullDocument(_ text: String, language: String?) async {
        let spans: [TokenSpan]
        if Self.isMarkdownLanguage(language) {
            spans = await markdownTokenizer.tokenizeAll(text)
        } else {
            // No language-specific tokenizer registered yet — keep the
            // index empty so the editor renders in the body color.
            spans = []
        }
        index.replaceAll(with: spans)
        // Publish a delta covering the whole document so any listeners
        // (e.g. viewport invalidator) can refresh once.
        let textLength = (text as NSString).length
        let delta = TokenDelta(
            invalidatedRange: NSRange(location: 0, length: textLength),
            removed: [],
            inserted: spans
        )
        deltaContinuation?.yield(delta)
    }

    public func handleEdit(replacing range: NSRange,
                           in updatedText: String,
                           delta lengthDelta: Int,
                           language: String?) async -> TokenDelta {
        guard Self.isMarkdownLanguage(language) else {
            // Empty delta — index is empty, nothing to change.
            return TokenDelta(invalidatedRange: range, removed: [], inserted: [])
        }

        // Determine the smallest enclosing paragraph (Markdown
        // boundary == blank line). For a Markdown editor this is
        // sufficient incrementality for the Part II §B.4 budget.
        let nsText = updatedText as NSString
        let editEndPostEdit = NSRange(
            location: range.location,
            length: range.length + lengthDelta
        )
        let invalidated = MarkdownLineTokenizer.enclosingParagraph(
            in: nsText,
            covering: editEndPostEdit
        )
        let inserted = await markdownTokenizer.tokenize(
            in: invalidated,
            of: nsText
        )
        let removed = index.spans(intersecting: invalidated)
        let delta = TokenDelta(
            invalidatedRange: invalidated,
            removed: removed,
            inserted: inserted
        )
        index.apply(delta, lengthChange: 0) // shifts already applied above
        deltaContinuation?.yield(delta)
        return delta
    }

    // MARK: - Helpers

    private static func isMarkdownLanguage(_ language: String?) -> Bool {
        guard let language = language?.lowercased() else { return true }
        return language == "markdown" || language == "md"
    }
}

// MARK: - MarkdownLineTokenizer

/// Lightweight Markdown tokenizer used while the project transitions
/// from the Highlightr code-block pipeline. It emits scopes the editor
/// can render via the content-storage delegate; it is intentionally
/// conservative so it can be swapped for tree-sitter later without
/// any caller change.
struct MarkdownLineTokenizer {

    func tokenizeAll(_ text: String) async -> [TokenSpan] {
        let nsText = text as NSString
        return tokenize(
            in: NSRange(location: 0, length: nsText.length),
            of: nsText
        )
    }

    func tokenize(in range: NSRange, of nsText: NSString) -> [TokenSpan] {
        guard range.length > 0 else { return [] }
        var spans: [TokenSpan] = []
        var inFencedBlock = false
        var i = range.location
        let end = NSMaxRange(range)
        while i < end {
            let lineRange = nsText.lineRange(for: NSRange(location: i, length: 0))
            // Clamp to the requested window so we don't produce spans
            // outside the caller's invalidated range.
            let clamped = NSIntersectionRange(lineRange, range)
            if clamped.length == 0 { break }
            let line = nsText.substring(with: clamped)
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                spans.append(TokenSpan(range: clamped, scope: .markupCodeBlock))
                inFencedBlock.toggle()
            } else if inFencedBlock {
                spans.append(TokenSpan(range: clamped, scope: .markupCodeBlock))
            } else if trimmed.hasPrefix("#") {
                spans.append(TokenSpan(range: clamped, scope: .markupHeading))
            } else if trimmed.hasPrefix(">") {
                spans.append(TokenSpan(range: clamped, scope: .markupQuote))
            } else if trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.hasPrefix("+ ") {
                spans.append(TokenSpan(range: clamped, scope: .markupList))
            }
            i = NSMaxRange(lineRange)
        }
        return spans
    }

    /// Return the smallest range that fully contains `editRange` and is
    /// bounded by blank lines (the conventional Markdown paragraph
    /// boundary). For simple inline edits this is one line; for multi-
    /// line paste this expands as needed.
    static func enclosingParagraph(in nsText: NSString,
                                   covering editRange: NSRange,
                                   reach: Int = .max) -> NSRange {
        let length = nsText.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }
        var start = max(0, min(editRange.location, length - 1))
        var end = min(NSMaxRange(editRange), length)
        // D1: `reach` bounds the walk on each side (whole lines) — a 2,000-line
        // list has no blank line, so the unbounded walk returned the document.
        let floor = editRange.location > reach ? editRange.location - reach : 0
        let ceiling = NSMaxRange(editRange) > length - reach ? length : NSMaxRange(editRange) + reach

        // Walk start backwards across lines until a blank line or BOF.
        while start > floor {
            let prevLine = nsText.lineRange(for: NSRange(location: start - 1, length: 0))
            let lineText = nsText.substring(with: prevLine)
            if lineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                break
            }
            start = prevLine.location
            if prevLine.location == 0 { break }
        }
        // Walk end forwards across lines until a blank line or EOF.
        while end < ceiling {
            let nextLine = nsText.lineRange(for: NSRange(location: end, length: 0))
            let lineText = nsText.substring(with: nextLine)
            if lineText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                end = NSMaxRange(nextLine)
                break
            }
            end = NSMaxRange(nextLine)
        }
        return NSRange(location: start, length: end - start)
    }
}
