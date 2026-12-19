//
//  ThemedContentStorageDelegate.swift
//  Editorio
//
//  Created on 2026-05-15.
//
//  Colors are
//  resolved at render time, not baked into `NSTextStorage`. The
//  delegate's `textContentStorage(_:textParagraphWith:)` runs only
//  for paragraphs the viewport is about to lay out, so cost is
//  bounded by viewport size (never by document size).
//
//  This file is the **scaffolding** for the migration. It is fully
//  functional in isolation and is unit-tested. Wiring into the
//  source editor's `NSTextContentStorage` is gated behind a feature
//  flag and lives in a follow-up phase of the TextKit 2 migration.
//

import Foundation
import AppKit

/// Bridges a `TokenIndex` and an active `Theme` into per-paragraph
/// `.foregroundColor` attributes computed lazily by the TextKit 2
/// viewport controller.
final class ThemedContentStorageDelegate: NSObject, NSTextContentStorageDelegate {

    /// Closure that returns the *current* token index. We use a
    /// closure (not a captured reference) because the index is owned
    /// by an actor and may be replaced wholesale on full re-tokenize.
    private let snapshotProvider: () -> TokenIndexSnapshot

    /// Closure that returns the active `Theme`. Updates on theme
    /// change are observed by the caller, who calls `invalidateLayout`
    /// on the layout manager — the delegate itself is stateless w.r.t.
    /// the theme.
    private let themeProvider: () -> Theme

    init(snapshotProvider: @escaping () -> TokenIndexSnapshot,
         themeProvider: @escaping () -> Theme) {
        self.snapshotProvider = snapshotProvider
        self.themeProvider = themeProvider
    }

    func textContentStorage(_ storage: NSTextContentStorage,
                            textParagraphWith range: NSRange) -> NSTextParagraph? {
        guard let textStorage = storage.textStorage else { return nil }
        guard range.length > 0,
              range.location >= 0,
              NSMaxRange(range) <= textStorage.length else {
            return nil
        }
        let original = textStorage.attributedSubstring(from: range)
        let themed = NSMutableAttributedString(attributedString: original)
        let theme = themeProvider()
        let snapshot = snapshotProvider()
        let intersecting = snapshot.spans(intersecting: range)
        for span in intersecting {
            // Translate to paragraph-local coordinates and clamp so we
            // never overshoot the paragraph bounds.
            let paraStart = range.location
            let localStart = max(0, span.range.location - paraStart)
            let absoluteEnd = NSMaxRange(span.range)
            let localEnd = min(themed.length, absoluteEnd - paraStart)
            let localLength = localEnd - localStart
            guard localLength > 0 else { continue }
            let local = NSRange(location: localStart, length: localLength)
            themed.addAttribute(.foregroundColor,
                                value: theme.color(for: span.scope),
                                range: local)
        }
        return NSTextParagraph(attributedString: themed)
    }
}

// MARK: - Theme color resolution

extension Theme {
    /// Resolve a syntax scope to a color from the theme palette. Scopes
    /// without an explicit mapping fall through to `editor.foreground`
    /// (the body color), matching the architectural rule that an
    /// uncategorized region must NEVER carry a syntax color.
    func color(for scope: SyntaxScope) -> NSColor {
        switch scope {
        case .keyword, .keywordControl:
            return syntaxColors.keyword
        case .string, .stringQuoted:
            return syntaxColors.string
        case .comment, .commentLine, .commentBlock:
            return syntaxColors.comment
        case .number, .constant, .constantNumeric:
            return syntaxColors.number
        case .function, .functionName:
            return syntaxColors.function
        case .type, .typeName:
            return syntaxColors.type
        case .markupHeading:
            return headingColor
        case .markupBold:
            return textColor
        case .markupItalic:
            return textColor
        case .markupCodeInline, .markupCodeBlock:
            return codeTextColor
        case .markupLink:
            return linkColor
        case .markupQuote:
            return blockquoteColor
        case .markupList:
            return textColor
        case .variable, .operatorScope, .punctuation:
            return textColor
        }
    }
}
