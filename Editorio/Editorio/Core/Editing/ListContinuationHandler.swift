//
//  ListContinuationHandler.swift
//  Editorio
//
//  Created on 2026-08-24 (UX-13).
//
//  Pure-logic markdown list continuation on Enter. No AppKit imports —
//  consumed by `PlainTextPasteTextView.insertNewline(_:)` to compute the
//  text to insert, and exercised in isolation by
//  `ListContinuationHandlerTests` (XCTest, headless). Sibling of
//  `CommentToggle` / `BracketMatcher` / `IndentationDetector`.
//
//  Behaviour matches the convention every markdown editor shares (Obsidian,
//  Typora, VS Code, Bear): Enter on a list item continues the list; Enter on
//  an *empty* list item terminates it by removing the orphan marker. The
//  marker is deliberately regenerated rather than copied verbatim so ordered
//  lists renumber and checkboxes reset to unchecked.
//

import Foundation

/// What should happen when Enter is pressed on a line.
enum ListContinuation: Equatable {
    /// Not a list line — let AppKit insert a plain newline.
    case none

    /// Continue the list: replace nothing, insert `"\n" + marker`.
    /// `marker` already carries the original indent, so the new line lands
    /// at the same nesting depth.
    case `continue`(marker: String)

    /// The line is an empty list item. Delete `removeRange` (the marker and
    /// its indent) and insert a plain newline in its place — the standard
    /// "Enter twice ends the list" gesture.
    case terminate(removeRange: NSRange)
}

/// Computes markdown list continuation for a caret position.
///
/// ## Invariants
/// - All ranges are UTF-16 (`NSRange`) for direct `NSTextView` compatibility.
/// - Never throws, never mutates the input.
/// - Returns `.none` for anything that is not an unambiguous list item, so
///   the caller's fallback is always "plain newline".
enum ListContinuationHandler {

    /// Recognised list markers, in the order they must be tried.
    /// Task items are checked before plain bullets because `- [ ] x` also
    /// matches the bullet pattern — first match wins, so the more specific
    /// pattern has to come first.
    private enum Marker: Equatable {
        /// `- `, `* `, `+ ` — the bullet character is preserved so a `*`
        /// list doesn't silently become a `-` list.
        case bullet(Character)
        /// `1. `, `2. ` — the number is incremented on continuation.
        case ordered(number: Int)
        /// `- [ ] ` / `* [x] ` — continuation always emits an *unchecked*
        /// box; carrying `[x]` forward would assert the new task is done.
        case task(bullet: Character)

        /// The text to emit for the *next* line.
        var continuationText: String {
            switch self {
            case .bullet(let ch):      return "\(ch) "
            case .ordered(let n):      return "\(n + 1). "
            case .task(let bullet):    return "\(bullet) [ ] "
            }
        }
    }

    /// A parsed list line.
    private struct ParsedLine {
        let indent: String
        let marker: Marker
        /// Characters consumed by indent + marker, i.e. where the content starts.
        let markerEndColumn: Int
        /// Whether anything follows the marker (ignoring trailing whitespace).
        let hasContent: Bool
    }

    /// Decide what Enter should do, given the whole buffer and the caret.
    ///
    /// Continuation only fires when the caret sits at the **end of the line's
    /// content** (trailing whitespace tolerated). Pressing Enter mid-line is a
    /// plain split in every editor that implements this — inserting a marker
    /// there would shove the tail of the sentence behind a bullet.
    ///
    /// - Parameters:
    ///   - text: The full buffer.
    ///   - caret: Caret location (UTF-16). Selections are the caller's problem;
    ///     pass a zero-length caret.
    /// - Returns: The action to take.
    static func continuation(in text: String, caret: Int) -> ListContinuation {
        let nsText = text as NSString
        let safeCaret = max(0, min(caret, nsText.length))

        // The line containing the caret, excluding its terminator.
        let lineRange = nsText.lineRange(for: NSRange(location: safeCaret, length: 0))
        var contentEnd = NSMaxRange(lineRange)
        while contentEnd > lineRange.location {
            let ch = nsText.character(at: contentEnd - 1)
            guard ch == 0x0A || ch == 0x0D else { break }
            contentEnd -= 1
        }
        let lineContentRange = NSRange(location: lineRange.location,
                                       length: contentEnd - lineRange.location)
        let line = nsText.substring(with: lineContentRange)

        guard let parsed = parse(line: line) else { return .none }

        // Caret must be at/after the end of the visible content. Anything
        // earlier is a mid-line split.
        let caretColumn = safeCaret - lineContentRange.location
        let trimmedLength = (line as NSString).length - trailingWhitespaceCount(line)
        guard caretColumn >= trimmedLength else { return .none }

        if parsed.hasContent {
            return .continue(marker: parsed.indent + parsed.marker.continuationText)
        }
        // Empty item → strip indent + marker, leaving a bare newline.
        return .terminate(removeRange: NSRange(location: lineContentRange.location,
                                               length: parsed.markerEndColumn))
    }

    // MARK: - Parsing (internal — exercised directly by tests)

    /// Parses a single line (no terminator) into indent + marker + content
    /// presence. Returns `nil` when the line is not a list item.
    ///
    /// Hand-rolled instead of `NSRegularExpression`: this runs on the Enter
    /// keystroke path, and compiling/aborting a regex per keypress is
    /// measurable churn for a scan that never needs to look past ~12
    /// characters. It also keeps the file free of the `try!` a literal
    /// pattern would invite.
    private static func parse(line: String) -> ParsedLine? {
        let ns = line as NSString
        let length = ns.length
        var i = 0

        // 1. Leading whitespace (indent). Tabs and spaces both count.
        while i < length {
            let ch = ns.character(at: i)
            guard ch == 0x20 || ch == 0x09 else { break }
            i += 1
        }
        let indent = ns.substring(to: i)
        guard i < length else { return nil }

        // 2. Marker.
        let first = ns.character(at: i)
        var marker: Marker
        var afterMarker: Int

        if first == 0x2D || first == 0x2A || first == 0x2B {          // - * +
            // A bullet marker requires a following space; `-foo` is not a list.
            guard i + 1 < length, ns.character(at: i + 1) == 0x20 else { return nil }
            let bulletChar = Character(UnicodeScalar(first)!)
            afterMarker = i + 2

            // Task-item probe: `[ ] ` / `[x] ` / `[X] ` immediately after.
            if afterMarker + 3 < length,
               ns.character(at: afterMarker) == 0x5B,                // [
               ns.character(at: afterMarker + 2) == 0x5D,            // ]
               ns.character(at: afterMarker + 3) == 0x20 {
                let box = ns.character(at: afterMarker + 1)
                if box == 0x20 || box == 0x78 || box == 0x58 {        // space, x, X
                    marker = .task(bullet: bulletChar)
                    afterMarker += 4
                } else {
                    marker = .bullet(bulletChar)
                }
            } else {
                marker = .bullet(bulletChar)
            }
        } else if isDigit(first) {
            // Ordered: one or more digits, then `. `, then content.
            var digitsEnd = i
            while digitsEnd < length, isDigit(ns.character(at: digitsEnd)) { digitsEnd += 1 }
            guard digitsEnd + 1 < length,
                  ns.character(at: digitsEnd) == 0x2E,               // .
                  ns.character(at: digitsEnd + 1) == 0x20 else { return nil }
            // Overflow-safe: a pathological run of digits parses to nil rather
            // than trapping on `Int` conversion.
            guard let number = Int(ns.substring(with: NSRange(location: i, length: digitsEnd - i))) else {
                return nil
            }
            marker = .ordered(number: number)
            afterMarker = digitsEnd + 2
        } else {
            return nil
        }

        // 3. Content presence — trailing whitespace does not count as content.
        var hasContent = false
        var j = afterMarker
        while j < length {
            let ch = ns.character(at: j)
            if ch != 0x20 && ch != 0x09 { hasContent = true; break }
            j += 1
        }

        return ParsedLine(indent: indent,
                          marker: marker,
                          markerEndColumn: afterMarker,
                          hasContent: hasContent)
    }

    @inline(__always)
    private static func isDigit(_ cu: unichar) -> Bool {
        return cu >= 0x30 && cu <= 0x39
    }

    private static func trailingWhitespaceCount(_ line: String) -> Int {
        let ns = line as NSString
        var n = 0
        var i = ns.length - 1
        while i >= 0 {
            let ch = ns.character(at: i)
            guard ch == 0x20 || ch == 0x09 else { break }
            n += 1
            i -= 1
        }
        return n
    }
}
