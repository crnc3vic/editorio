//
//  StableHeightModel.swift
//  Editorio
//
//  Wrap-aware visual-row model of a document shown in the TextKit 2
//  large-file editor (`LargeFileEditorView`).
//
//  Why: TextKit 2 lays out only the viewport and *estimates* the rest. Its
//  estimate of the document height swings by ±50 % while scrolling — measured
//  335 K ↔ 900 K pt for one 756 K-char document whose real height is 356 K pt
//  (`LargeFileMinimapScrollTests`). The scroller, the minimap and AppKit's
//  scroll clamping all read that height, so the reader hit a "top" or an
//  "end" in the middle of the document. This model gives one stable height
//  and one stable offset ↔ y mapping, computed off the main thread.
//
//  The editor font is monospaced, so a greedy word-wrap simulation over
//  column counts reproduces TextKit's row breaks for ordinary text. Wide
//  (CJK) characters count two columns; a surrogate pair is two UTF-16 units
//  and so counts two columns naturally. Residual error (fallback-font lines,
//  rare scripts) is absorbed by `StableScrollGeometry`'s viewport anchoring.
//

import Foundation

struct StableHeightModel: Sendable {
    /// UTF-16 offset where each logical line starts; `lineStarts[0] == 0`.
    let lineStarts: [Int]
    /// `rowPrefix[i]` = visual rows before line `i`; one extra trailing entry
    /// holds the total.
    let rowPrefix: [Int]
    /// Columns per visual row the model was built for.
    let columns: Int
    /// UTF-16 length of the modelled text.
    let length: Int

    var totalRows: Int { rowPrefix.last ?? 1 }

    /// Visual rows before the logical line containing `offset`.
    func rowsBefore(offset: Int) -> Int {
        rowPrefix[lineIndex(containing: offset)]
    }

    /// UTF-16 offset of the start of the logical line holding visual `row`.
    func offset(atRow row: Int) -> Int {
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if rowPrefix[mid] <= row { low = mid } else { high = mid - 1 }
        }
        return lineStarts[low]
    }

    private func lineIndex(containing offset: Int) -> Int {
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= offset { low = mid } else { high = mid - 1 }
        }
        return low
    }

    // MARK: - Build (background)

    /// One O(n) pass over the UTF-16 units of `text`. Never call on the main
    /// thread for large documents (`StableScrollGeometry` builds it on a
    /// background queue). The loop is written flat — no per-unit calls or
    /// range objects — because it runs once per character.
    static func build(_ text: NSString, columns: Int, tabWidth: Int = 4) -> StableHeightModel {
        let cols = max(1, columns), tab = max(1, tabWidth)
        let length = text.length
        var lineStarts: [Int] = [0], rowPrefix: [Int] = [0]
        lineStarts.reserveCapacity(length / 40 + 2)
        rowPrefix.reserveCapacity(length / 40 + 2)
        // Greedy word wrap state for the current logical line.
        var column = 0, lineRows = 1, lastBreak = 0, rows = 0
        var pendingCR = false
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var base = 0
        while base < length {
            let count = min(chunk, length - base)
            text.getCharacters(buffer, range: NSRange(location: base, length: count))
            for i in 0..<count {
                let unit = buffer[i]
                if pendingCR {
                    pendingCR = false
                    if unit == 0x0A { lineStarts[lineStarts.count - 1] = base + i + 1; continue }
                }
                if unit == 0x0A || unit == 0x0D {
                    rows += lineRows
                    rowPrefix.append(rows)
                    lineStarts.append(base + i + 1)
                    column = 0; lineRows = 1; lastBreak = 0
                    pendingCR = unit == 0x0D
                    continue
                }
                if unit == 0x20 { column += 1; lastBreak = column; continue }  // spaces hang past the edge, as in TextKit
                if unit == 0x09 { column += tab - column % tab; lastBreak = column; continue }
                if unit < 0x0300 { /* common case: one column */ } else if
                    (unit >= 0x0300 && unit <= 0x036F) || (unit >= 0xFE00 && unit <= 0xFE0F) || unit == 0x200D {
                    continue  // combining marks, variation selectors, ZWJ: no advance
                }
                let width = unit >= 0x1100 && isWide(unit) ? 2 : 1
                if column + width > cols {
                    lineRows += 1
                    let carried = lastBreak > 0 ? column - lastBreak : 0  // the word moves to the next row
                    column = carried + width <= cols ? carried + width : width
                    lastBreak = 0
                } else {
                    column += width
                }
            }
            base += count
        }
        rows += lineRows  // last line (an empty one after a trailing newline is TextKit's extra line fragment)
        rowPrefix.append(rows)
        return StableHeightModel(lineStarts: lineStarts, rowPrefix: rowPrefix, columns: cols, length: length)
    }

    /// East Asian wide ranges (two columns in a monospaced font).
    @inline(__always)
    private static func isWide(_ unit: unichar) -> Bool {
        (unit >= 0x1100 && unit <= 0x115F) || (unit >= 0x2E80 && unit <= 0xA4CF)
            || (unit >= 0xAC00 && unit <= 0xD7A3) || (unit >= 0xF900 && unit <= 0xFAFF)
            || (unit >= 0xFF00 && unit <= 0xFF60) || (unit >= 0xFFE0 && unit <= 0xFFE6)
    }
}
