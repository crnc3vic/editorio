//
//  PieceTreeBuffer.swift
//  Editorio
//
//  Part of the piece-tree storage layer.
//
//  An append-only UTF-16 buffer with a sidecar `lineStarts` array.
//  Multiple `Piece` records can reference disjoint ranges of one buffer.
//
//  Algorithm reference:
//  - vscode-textbuffer/src/pieceTreeBase.ts — `StringBuffer`
//  - bdewey/TextMarkupKit — Swift idiom of NSString-native primitives
//
//  Key invariants:
//  - `data.count == buffer length in UTF-16 code units`.
//  - `lineStarts` is monotonically non-decreasing; entry 0 is always 0.
//  - Once written, byte ranges are never mutated. Pieces reference them
//    by `[start, start+length)` and are freely shared between threads.
//

import Foundation

/// A single contiguous UTF-16 buffer plus its precomputed line-start
/// offsets. The change buffer (`buffers[0]` in the piece tree) is
/// mutable in the sense that we *append* to it; existing offsets are
/// never invalidated. Original buffers built at file-load time are
/// strictly read-only.
struct PieceTreeBuffer {

    /// UTF-16 code units. Stored as `[UInt16]` so the storage primitives
    /// can hand `UnsafePointer<unichar>` to AppKit without a copy
    /// (`unichar` is a typealias for `UInt16`).
    var data: [UInt16]

    /// Offsets where each line begins. `lineStarts[0] == 0` always.
    /// `lineStarts.count == 1 + count_of_line_feeds_in_data`.
    /// Counts `\n`, `\r`, and `\r\n` as one break each.
    var lineStarts: [Int]

    /// Empty buffer.
    init() {
        self.data = []
        self.lineStarts = [0]
    }

    init(data: [UInt16]) {
        self.data = data
        self.lineStarts = PieceTreeBuffer.scanLineStarts(in: data, from: 0)
    }

    /// UTF-16 length.
    var length: Int { data.count }

    /// Number of line feeds (lineStarts.count - 1).
    var lineFeedCount: Int { lineStarts.count - 1 }

    /// Append `chunk` (UTF-16 code units) to `data`, extending
    /// `lineStarts` with any new line offsets.
    /// O(chunk.count). Uses `withContiguousMutableStorage`-style
    /// growth + `memmove` so the bulk copy is one CPU memcpy
    /// instruction per cache line, not per UTF-16 unit.
    @inline(__always)
    mutating func append(_ chunk: UnsafeBufferPointer<UInt16>) {
        let oldLen = data.count
        let chunkLen = chunk.count
        if chunkLen == 0 { return }
        let newLen = oldLen + chunkLen
        // Grow the array. We append `chunkLen` zero bytes (one capacity
        // realloc + zero-fill) and then memcpy the real data into the
        // tail. Growing in one step avoids `Array.append`'s
        // per-element bounds check loop.
        data.reserveCapacity(newLen)
        // `append(repeating:count:)` uses memset; faster than the
        // Sequence-based `append(contentsOf:)` for UInt16.
        data.append(contentsOf: repeatElement(UInt16(0), count: chunkLen))
        // Memcpy into the tail.
        data.withUnsafeMutableBufferPointer { dst in
            guard let dstBase = dst.baseAddress, let srcBase = chunk.baseAddress else { return }
            dstBase.advanced(by: oldLen).update(from: srcBase, count: chunkLen)
        }
        appendLineStartsScanning(from: oldLen)
    }

    /// Append `chunk` (UTF-16 code units) to `data`. Convenience.
    @inline(__always)
    mutating func append(contentsOf chunk: [UInt16]) {
        chunk.withUnsafeBufferPointer { ptr in
            append(ptr)
        }
    }

    /// Scan `data[cursor..<data.count]` for line breaks, append the
    /// resulting offsets to `lineStarts`. Recognises `\n`, `\r`, and
    /// `\r\n` (the latter as a single break). The state machine
    /// peeks across the chunk boundary by reading from `data` (which
    /// already includes the new chunk).
    /// Uses `withUnsafeBufferPointer` so the inner loop compiles to
    /// pointer arithmetic instead of bounds-checked subscripts.
    @inline(__always)
    private mutating func appendLineStartsScanning(from cursor: Int) {
        let count = data.count
        if cursor >= count { return }
        // CRLF straddle: if the previous append ended on a bare `\r`
        // and the next chunk starts with `\n`, the existing
        // `lineStarts.last` already pointed past the `\r`. Combining
        // them into a CRLF means the recorded boundary needs to
        // shift by 1. Detect this and fix up.
        var startCursor = cursor
        if cursor > 0,
           data[cursor - 1] == 0x0D, // \r
           data[cursor] == 0x0A,     // \n
           let last = lineStarts.last,
           last == cursor {
            lineStarts[lineStarts.count - 1] = cursor + 1
            startCursor = cursor + 1
        }
        // Reserve roughly one entry per 80 chars (typical line length).
        let estLines = (count - startCursor) / 80
        if estLines > 0 { lineStarts.reserveCapacity(lineStarts.count + estLines) }
        data.withUnsafeBufferPointer { ptr -> Void in
            guard let base = ptr.baseAddress else { return }
            var i = startCursor
            while i < count {
                let c = base[i]
                if c == 0x0A {
                    lineStarts.append(i + 1)
                    i += 1
                } else if c == 0x0D {
                    if i + 1 < count, base[i + 1] == 0x0A {
                        lineStarts.append(i + 2)
                        i += 2
                    } else {
                        lineStarts.append(i + 1)
                        i += 1
                    }
                } else {
                    i += 1
                }
            }
        }
    }

    /// Scan an entire UTF-16 buffer for line starts, returning a fresh
    /// `lineStarts` array. Used by `init(data:)`.
    static func scanLineStarts(in data: [UInt16], from cursor: Int) -> [Int] {
        var starts: [Int] = [0]
        let count = data.count
        var i = cursor
        while i < count {
            let c = data[i]
            if c == 0x0A {
                starts.append(i + 1)
                i += 1
            } else if c == 0x0D {
                if i + 1 < count, data[i + 1] == 0x0A {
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

    /// Count line feeds in `[start, end)` of this buffer.
    /// Uses binary search over `lineStarts` so the count is
    /// O(log lineCount).
    func lineFeedCount(start: Int, end: Int) -> Int {
        guard end > start else { return 0 }
        // Count line-start entries strictly inside (start, end].
        // Each such entry corresponds to a line feed at the position
        // immediately preceding it.
        let firstAfterStart = upperBound(in: lineStarts, value: start)
        let firstAfterEnd = upperBound(in: lineStarts, value: end)
        return max(0, firstAfterEnd - firstAfterStart)
    }

    /// Smallest index `i` with `array[i] > value` (or `array.count`).
    @inline(__always)
    private func upperBound(in array: [Int], value: Int) -> Int {
        var lo = 0
        var hi = array.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if array[mid] <= value { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }
}
