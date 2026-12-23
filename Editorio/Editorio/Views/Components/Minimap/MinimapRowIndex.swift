//
//  MinimapRowIndex.swift
//  Editorio
//
//  Where the visual rows of the source text start. The minimap draws the
//  editor's rows, wrapped ones included, so it needs the row count of the whole
//  text and the characters of any row, without a layout of the document: both
//  text engines estimate what they have not laid out, and an estimate that
//  changes while the reader scrolls would change the size of the minimap.
//
//  One pass over the text wraps it as TextKit does (`MinimapLineBreaks`) and
//  keeps a mark every 64 rows. A row is found from the mark before it. An edit
//  re-wraps its own lines and moves the later marks, so typing costs the same in
//  a small and in a large file.
//

import Foundation

struct MinimapRowIndex: Sendable {
    /// The start of a visual row.
    struct Mark: Equatable, Sendable {
        /// Offset in the text's own units: UTF-16, or bytes for a file that stays on disk.
        var unit: Int
        /// The same place as a UTF-16 offset.
        var utf16: Int
        var row: Int
    }

    static let interval = 64

    private(set) var marks: [Mark]
    private(set) var rowCount: Int
    /// Length of the text in its own units, and in UTF-16.
    private(set) var length: Int
    private(set) var utf16Length: Int
    let wrap: MinimapWrap

    // MARK: - Build

    init(_ text: MinimapText, wrap: MinimapWrap) {
        self.wrap = wrap
        marks = [Mark(unit: 0, utf16: 0, row: 0)]
        var found = marks
        let end = text.walk(from: marks[0], to: text.length, wrap: wrap) { mark in
            if mark.row % Self.interval == 0 { found.append(mark) }
            return true
        }
        marks = found
        (rowCount, length, utf16Length) = (end.row + 1, text.length, end.utf16)
    }

    /// The same index, built on all cores. `lineStarts` are unit offsets.
    static func build(_ text: MinimapText, wrap: MinimapWrap, lineStarts: [Int]) -> MinimapRowIndex {
        let parts = min(max(1, lineStarts.count), max(1, ProcessInfo.processInfo.activeProcessorCount) * 4)
        guard text.length > 1_000_000, lineStarts.count > parts else { return MinimapRowIndex(text, wrap: wrap) }
        var starts = (0..<parts).map { lineStarts[lineStarts.count * $0 / parts] }
        starts[0] = 0
        var found = [([Mark], Mark)?](repeating: nil, count: parts)
        found.withUnsafeMutableBufferPointer { slots in
            let base = UncheckedSlots(slots.baseAddress!)
            DispatchQueue.concurrentPerform(iterations: parts) { part in
                let first = Mark(unit: starts[part], utf16: 0, row: 0)
                let stop = part + 1 < parts ? starts[part + 1] : text.length
                var local = [first]
                let end = text.walk(from: first, to: stop, wrap: wrap) { mark in
                    // The row at `stop` belongs to the next part.
                    if mark.row % Self.interval == 0, mark.unit < stop { local.append(mark) }
                    return true
                }
                base.pointer[part] = (local, end)
            }
        }
        var marks: [Mark] = []
        var before = Mark(unit: 0, utf16: 0, row: 0)
        for part in found.compactMap({ $0 }) {
            marks.append(contentsOf: part.0.map {
                Mark(unit: $0.unit, utf16: $0.utf16 + before.utf16, row: $0.row + before.row)
            })
            before.utf16 += part.1.utf16
            before.row += part.1.row
        }
        return MinimapRowIndex(marks: marks, rowCount: before.row + 1, length: text.length,
                               utf16Length: before.utf16, wrap: wrap)
    }

    private init(marks: [Mark], rowCount: Int, length: Int, utf16Length: Int, wrap: MinimapWrap) {
        (self.marks, self.rowCount) = (marks, rowCount)
        (self.length, self.utf16Length, self.wrap) = (length, utf16Length, wrap)
    }

    private struct UncheckedSlots: @unchecked Sendable {
        let pointer: UnsafeMutablePointer<([Mark], Mark)?>
        init(_ pointer: UnsafeMutablePointer<([Mark], Mark)?>) { self.pointer = pointer }
    }

    // MARK: - Lookup

    /// The starts of the rows in `rows`, and of the row after them (the text's end after the last).
    func starts(of rows: Range<Int>, in text: MinimapText) -> [Mark] {
        let rows = rows.clamped(to: 0..<rowCount)
        guard !rows.isEmpty else { return [] }
        let first = marks[lastMark { $0.row <= rows.lowerBound }]
        var result: [Mark] = []
        result.reserveCapacity(rows.count + 1)
        if first.row == rows.lowerBound { result.append(first) }
        let end = text.walk(from: first, to: text.length, wrap: wrap) { mark in
            if mark.row >= rows.lowerBound { result.append(mark) }
            return mark.row < rows.upperBound
        }
        if result.count == rows.count {
            result.append(Mark(unit: length, utf16: end.utf16, row: rowCount))
        }
        return result
    }

    /// The start of the row that holds a UTF-16 offset.
    func row(containingUTF16 offset: Int, in text: MinimapText) -> Mark { row(in: text) { $0.utf16 <= offset } }

    /// The start of the row that holds a unit offset.
    func row(containingUnit offset: Int, in text: MinimapText) -> Mark { row(in: text) { $0.unit <= offset } }

    /// The last row whose start satisfies `isBefore`.
    private func row(in text: MinimapText, _ isBefore: @escaping (Mark) -> Bool) -> Mark {
        var found = marks[lastMark(isBefore)]
        _ = text.walk(from: found, to: text.length, wrap: wrap) { mark in
            guard isBefore(mark) else { return false }
            found = mark
            return true
        }
        return found
    }

    private func lastMark(_ isBefore: (Mark) -> Bool) -> Int {
        var low = 0, high = marks.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if isBefore(marks[mid]) { low = mid } else { high = mid - 1 }
        }
        return low
    }

    // MARK: - Edit

    /// Follows an edit of a UTF-16 text: `range` of the old text holds `newLength` units in `text` now.
    mutating func replace(_ range: NSRange, newLength: Int, in text: MinimapText) {
        let delta = newLength - range.length
        guard text.isUTF16, range.location >= 0, NSMaxRange(range) <= length, text.length == length + delta else {
            self = MinimapRowIndex(text, wrap: wrap)
            return
        }
        // One unit more on both sides: an edit can join or split a CR LF.
        let start = text.lineStart(before: max(0, range.location - 1))
        let newEnd = text.lineEnd(after: min(text.length, range.location + newLength + 1))
        let oldEnd = newEnd - delta
        let first = row(in: text) { $0.unit <= start }

        // What the old text had up to `oldEnd`, counted back from a place that both texts have.
        let kept = lastMark { $0.unit < oldEnd } + 1
        let anchor = kept < marks.count ? marks[kept]
            : Mark(unit: length, utf16: utf16Length, row: rowCount - 1)
        // A wrap shows only in the text after it, so the walk goes on until the row itself comes.
        let target = anchor.unit + delta, from = Mark(unit: newEnd, utf16: 0, row: 0)
        let tail = target == newEnd ? from : text.walk(from: from, to: text.length, wrap: wrap) { $0.unit < target }
        let oldRow = anchor.row - tail.row

        var added: [Mark] = []
        let end = text.walk(from: first, to: newEnd, wrap: wrap) { mark in
            if (mark.row - first.row) % Self.interval == 0, mark.unit < newEnd { added.append(mark) }
            return true
        }
        let rows = end.row - oldRow
        let firstReplaced = lastMark { $0.unit <= start } + 1
        for index in kept..<marks.count {
            marks[index].unit += delta
            marks[index].utf16 += delta
            marks[index].row += rows
        }
        marks.replaceSubrange(min(firstReplaced, kept)..<kept, with: added)
        rowCount += rows
        length += delta
        utf16Length += delta
        if marks.count > 4096, marks.count > 4 * rowCount / Self.interval { self = MinimapRowIndex(text, wrap: wrap) }
    }
}
