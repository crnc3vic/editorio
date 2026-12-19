//
//  CommentToggle.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic engine for line/block comment toggling. No AppKit imports —
//  consumed by `SourceViewController` to compute the patch + selection update,
//  and exercised in isolation by `CommentToggleTests` (XCTest, headless).
//
//  Bound to `Cmd+/` (line comment) and `Cmd+Shift+/` (block comment).
//

import Foundation

/// The result of a comment-toggle operation, expressed as a single-range patch
/// over the original buffer plus the new selection.
struct CommentToggleResult: Equatable {
    /// Range in the *original* buffer to replace (UTF-16 indices, NSRange).
    let replaceRange: NSRange
    /// Replacement text.
    let replacement: String
    /// New selection (UTF-16 indices) in the *resulting* buffer.
    let newSelection: NSRange
}

/// Implements line- and block-comment toggling with semantics that match
/// Sublime Text and VS Code.
///
/// ## Invariants
/// - All inputs/outputs use UTF-16 indices via `NSRange` for direct compatibility
///   with `NSTextView.textStorage`.
/// - Returns `nil` only when the language cannot perform the requested operation
///   (e.g. block toggle on a language without block comments).
/// - Never throws and never mutates the input string.
enum CommentToggle {

    // MARK: - Line Comment

    /// Toggle the line-comment marker on every affected line.
    ///
    /// Behaviour:
    /// 1. Affected lines are determined by `NSString.lineRange(for:)` which
    ///    covers all whole lines containing `selection`.
    /// 2. If every non-blank affected line already starts with `marker`
    ///    (after leading whitespace), the marker is removed from each
    ///    (along with one trailing space if present). Otherwise the marker
    ///    is inserted at the *minimum indent column* of the non-blank lines
    ///    so that the comments line up.
    /// 3. Blank lines are preserved unchanged.
    /// 4. The new selection covers the modified line range when the input
    ///    selection had non-zero length; otherwise the caret is shifted by
    ///    the net character delta on its line.
    ///
    /// Returns `nil` when the language has no line-comment syntax.
    static func toggleLine(in text: String, selection: NSRange, syntax: CommentSyntax) -> CommentToggleResult? {
        guard let marker = syntax.line, !marker.isEmpty else { return nil }

        let nsText = text as NSString
        // Clamp selection into bounds defensively (NSTextView occasionally
        // reports a selection at length+1 when the caret sits past EOF).
        let safeLocation = max(0, min(selection.location, nsText.length))
        let safeLength = max(0, min(selection.length, nsText.length - safeLocation))
        let safeSelection = NSRange(location: safeLocation, length: safeLength)

        let lineRange = nsText.lineRange(for: safeSelection)
        let affected = nsText.substring(with: lineRange)

        // Split the affected substring into pure line contents (no \n).
        // We track whether the affected substring ended with a newline so we
        // can restore it when joining, even if the user's selection ended
        // exactly at EOF without a trailing newline.
        let endsWithNewline = affected.hasSuffix("\n")
        var parts = affected
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
        if endsWithNewline {
            // split with omittingEmptySubsequences=false leaves an empty
            // trailing element when the string ends with the separator.
            parts.removeLast()
        }

        // Empty affected range (extremely rare — empty document or selection
        // at the start of an empty buffer). Nothing to do.
        if parts.isEmpty {
            return CommentToggleResult(
                replaceRange: lineRange,
                replacement: affected,
                newSelection: selection
            )
        }

        let nonBlankParts = parts.filter { !isBlank($0) }
        let allCommented = !nonBlankParts.isEmpty && nonBlankParts.allSatisfy { line in
            startsWithMarker(line: line, marker: marker)
        }

        let newParts: [String]
        if allCommented {
            newParts = parts.map { line -> String in
                guard !isBlank(line) else { return line }
                return removeMarker(from: line, marker: marker)
            }
        } else {
            let minIndent = nonBlankParts
                .map { leadingWhitespaceCount($0) }
                .min() ?? 0
            newParts = parts.map { line -> String in
                guard !isBlank(line) else { return line }
                return insertMarker(into: line, at: minIndent, marker: marker)
            }
        }

        let newAffected = newParts.joined(separator: "\n") + (endsWithNewline ? "\n" : "")

        // Selection update.
        let oldLen = (affected as NSString).length
        let newLen = (newAffected as NSString).length
        let delta = newLen - oldLen

        let newSelection: NSRange
        if safeSelection.length == 0 {
            // Empty caret: stay on the same line, shift by the per-line
            // delta. With single-line edits this matches Sublime exactly.
            // For multi-line edits with a zero-length selection (rare),
            // we fall back to placing the caret at the start of the
            // modified region.
            if parts.count == 1 {
                // Caret column relative to its line's start.
                let lineStart = lineRange.location
                let columnInOldLine = safeSelection.location - lineStart
                let oldLine = parts[0]
                let newLine = newParts[0]
                let columnInNewLine: Int
                if allCommented {
                    // Removed `marker(+space)` somewhere; clamp to ≥ 0.
                    columnInNewLine = max(0, columnInOldLine + ((newLine as NSString).length - (oldLine as NSString).length))
                } else {
                    // Inserted `marker + " "` at minIndent. If caret was
                    // before the insert point, it stays; otherwise it shifts.
                    let insertCol = leadingWhitespaceCount(oldLine).clamped(to: 0...((oldLine as NSString).length))
                    if columnInOldLine < insertCol {
                        columnInNewLine = columnInOldLine
                    } else {
                        columnInNewLine = columnInOldLine + ((newLine as NSString).length - (oldLine as NSString).length)
                    }
                }
                newSelection = NSRange(location: lineStart + columnInNewLine, length: 0)
            } else {
                newSelection = NSRange(location: lineRange.location + max(0, newLen + delta), length: 0)
            }
        } else {
            newSelection = NSRange(location: lineRange.location, length: newLen)
        }

        return CommentToggleResult(
            replaceRange: lineRange,
            replacement: newAffected,
            newSelection: newSelection
        )
    }

    // MARK: - Block Comment

    /// Toggle a block-comment wrapper around the selection.
    ///
    /// Behaviour:
    /// - If the language has no block-comment syntax → returns `nil` (caller
    ///   should fall back to `toggleLine`).
    /// - If the selection is exactly bracketed by `blockOpen` … `blockClose`
    ///   the wrapper is removed.
    /// - Otherwise the selection is wrapped in `blockOpen` … `blockClose`. An
    ///   empty selection inserts an empty pair and places the caret between.
    /// - Wrapping/unwrapping preserves the selection semantically: after
    ///   wrap, the new selection equals the *content* (excluding wrappers)
    ///   when input had non-zero length, or sits between the wrappers when
    ///   input was empty.
    static func toggleBlock(in text: String, selection: NSRange, syntax: CommentSyntax) -> CommentToggleResult? {
        guard let open = syntax.blockOpen, !open.isEmpty,
              let close = syntax.blockClose, !close.isEmpty else {
            return nil
        }

        let nsText = text as NSString
        let safeLocation = max(0, min(selection.location, nsText.length))
        let safeLength = max(0, min(selection.length, nsText.length - safeLocation))
        let selRange = NSRange(location: safeLocation, length: safeLength)
        let selected = nsText.substring(with: selRange)

        // Unwrap when the selection itself is `open … close`.
        if selRange.length >= (open as NSString).length + (close as NSString).length {
            let s = selected as NSString
            if s.hasPrefix(open) && s.hasSuffix(close) {
                let openLen = (open as NSString).length
                let closeLen = (close as NSString).length
                let inner = s.substring(with: NSRange(location: openLen, length: s.length - openLen - closeLen))
                return CommentToggleResult(
                    replaceRange: selRange,
                    replacement: inner,
                    newSelection: NSRange(location: selRange.location, length: (inner as NSString).length)
                )
            }
        }

        // Wrap.
        let wrapped = open + selected + close
        let newSelection: NSRange
        if selRange.length == 0 {
            // Place caret between the delimiters.
            newSelection = NSRange(location: selRange.location + (open as NSString).length, length: 0)
        } else {
            newSelection = NSRange(location: selRange.location + (open as NSString).length, length: selRange.length)
        }
        return CommentToggleResult(
            replaceRange: selRange,
            replacement: wrapped,
            newSelection: newSelection
        )
    }

    // MARK: - Helpers (internal — exposed for tests)

    /// `true` when every character is whitespace (space or tab) or empty.
    static func isBlank(_ line: String) -> Bool {
        for ch in line where ch != " " && ch != "\t" {
            return false
        }
        return true
    }

    /// Number of leading space/tab characters.
    static func leadingWhitespaceCount(_ line: String) -> Int {
        var n = 0
        for ch in line {
            if ch == " " || ch == "\t" { n += 1 } else { break }
        }
        return n
    }

    /// `true` when, after skipping leading whitespace, the line begins with `marker`.
    static func startsWithMarker(line: String, marker: String) -> Bool {
        let stripped = String(line.drop(while: { $0 == " " || $0 == "\t" }))
        return stripped.hasPrefix(marker)
    }

    /// Removes `marker` (and one trailing space if present) from a line that
    /// begins with optional whitespace + the marker. Returns the original line
    /// unchanged if the marker is not found at the expected position.
    static func removeMarker(from line: String, marker: String) -> String {
        let nsLine = line as NSString
        let indent = leadingWhitespaceCount(line)
        let suffix = nsLine.substring(from: indent)
        guard suffix.hasPrefix(marker) else { return line }
        let markerLen = (marker as NSString).length
        let afterMarker = (suffix as NSString).substring(from: markerLen)
        // Strip exactly one space after the marker if present.
        let trimmed: String
        if afterMarker.hasPrefix(" ") {
            trimmed = String(afterMarker.dropFirst())
        } else {
            trimmed = afterMarker
        }
        let prefix = nsLine.substring(to: indent)
        return prefix + trimmed
    }

    /// Inserts `marker + " "` at the given column. Lines shorter than `column`
    /// (only blank lines hit this since callers gate on `isBlank`) get the
    /// marker prepended verbatim.
    static func insertMarker(into line: String, at column: Int, marker: String) -> String {
        let nsLine = line as NSString
        let safeColumn = max(0, min(column, nsLine.length))
        let head = nsLine.substring(to: safeColumn)
        let tail = nsLine.substring(from: safeColumn)
        return head + marker + " " + tail
    }
}

// MARK: - Comparable.clamped

private extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        return min(max(self, range.lowerBound), range.upperBound)
    }
}
