//
//  LineBreakScanner.swift
//  Editorio
//
//  Single source of truth for logical-line counting and line-start indexing.
//  Recognizes all three line break sequences — `\r\n`, `\r`, `\n` — as one
//  break each, matching what `wc -l` reports. Used by the document model,
//  the gutter renderer, and any other code that needs a consistent answer
//  about how many lines a string contains.
//

import Foundation

/// Utility for counting logical lines and finding line starts in arbitrary
/// text. Recognizes `\r\n`, `\r`, and `\n` line breaks (one break each).
enum LineBreakScanner {

    /// Returns the logical line count for `text`.
    /// Definition: an empty string is one logical line. Otherwise, the
    /// count equals the number of line breaks plus one.
    /// A trailing line break therefore implies one extra (empty) logical
    /// line — `"a\nb\n"` has three logical lines (`"a"`, `"b"`, `""`),
    /// matching the spec §7 trailing-newline rule.
    static func logicalLineCount(in text: String) -> Int {
        return logicalLineCount(in: text as NSString)
    }

    /// NSString fast-path: avoids Swift String UTF-16 bridging overhead in
    /// hot loops (gutter rebuild on every keystroke).
    static func logicalLineCount(in text: NSString) -> Int {
        let length = text.length
        if length == 0 { return 1 }

        var count = 1
        var i = 0
        while i < length {
            let c = text.character(at: i)
            if c == 0x0A {                                  // \n
                count += 1
                i += 1
            } else if c == 0x0D {                           // \r or \r\n
                count += 1
                if i + 1 < length, text.character(at: i + 1) == 0x0A {
                    i += 2                                  // \r\n
                } else {
                    i += 1                                  // \r
                }
            } else {
                i += 1
            }
        }
        return count
    }

    /// Returns the UTF-16 offsets where each logical line starts. The first
    /// element is always `0`; the last element points just past the final
    /// line break (so the empty trailing line, when present, has its start
    /// recorded). The number of returned offsets equals
    /// `logicalLineCount(in:)`.
    static func lineStartOffsets(in text: NSString) -> [Int] {
        let length = text.length
        var starts: [Int] = [0]
        if length == 0 { return starts }

        var i = 0
        while i < length {
            let c = text.character(at: i)
            if c == 0x0A {
                starts.append(i + 1)
                i += 1
            } else if c == 0x0D {
                if i + 1 < length, text.character(at: i + 1) == 0x0A {
                    starts.append(i + 2)
                    i += 2
                } else {
                    starts.append(i + 1)
                    i += 1
                }
            } else {
                i += 1
            }
        }
        return starts
    }

    /// Returns the UTF-16 range of the `index`-th (0-based) logical line.
    /// Range excludes the trailing line break. Returns `nil` if `index` is
    /// out of bounds for `text`.
    ///
    /// ⚠️ Each call recomputes `lineStartOffsets`, which is O(N) over `text`.
    /// Iterating every line via this API is O(N²); use `logicalLineRanges(in:)`
    /// for batch traversal.
    static func logicalLineRange(at index: Int, in text: NSString) -> NSRange? {
        guard index >= 0 else { return nil }
        let starts = lineStartOffsets(in: text)
        return logicalLineRange(at: index, starts: starts, in: text)
    }

    /// Returns the UTF-16 ranges of every logical line in `text`. O(N) total.
    /// Prefer this over repeated `logicalLineRange(at:in:)` calls when more
    /// than one line is needed.
    static func logicalLineRanges(in text: NSString) -> [NSRange] {
        let starts = lineStartOffsets(in: text)
        return starts.indices.compactMap { idx in
            logicalLineRange(at: idx, starts: starts, in: text)
        }
    }

    /// Internal helper that reuses pre-computed `starts`.
    private static func logicalLineRange(at index: Int,
                                         starts: [Int],
                                         in text: NSString) -> NSRange? {
        guard index >= 0, index < starts.count else { return nil }
        let location = starts[index]
        let length: Int
        if index + 1 < starts.count {
            // Find the line break just before the next line start, so the
            // returned range excludes \n / \r / \r\n.
            let nextStart = starts[index + 1]
            // Step back over the break sequence (1 or 2 chars).
            var breakStart = nextStart - 1
            if breakStart >= location, text.character(at: breakStart) == 0x0A {
                if breakStart - 1 >= location, text.character(at: breakStart - 1) == 0x0D {
                    breakStart -= 1
                }
            } else if breakStart >= location, text.character(at: breakStart) == 0x0D {
                // Trailing \r — treated as one break; nothing to step.
            }
            length = max(0, breakStart - location)
        } else {
            // Last logical line — runs to end of string.
            length = text.length - location
        }
        return NSRange(location: location, length: length)
    }
}
