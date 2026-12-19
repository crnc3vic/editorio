//
//  PieceTree.swift
//  Editorio
//
//  Part of the piece-tree storage layer.
//
//  A piece-tree text storage modelled on VS Code's algorithm
//  (`microsoft/vscode-textbuffer/src/pieceTreeBase.ts`). Replaces
//  `NSMutableAttributedString` as the editor's content backing.
//
//  Core invariants:
//  - The change buffer (`buffers[0]`) is append-only. Once data is
//    written it is never overwritten or moved; all pieces referring
//    to its existing offsets remain valid for the document's lifetime.
//  - Original buffers (`buffers[1..]`) are immutable; built once at
//    file-load time and never mutated.
//  - `pieces` is the document order; concatenating each piece's slice
//    of its buffer reproduces the document's UTF-16 sequence exactly.
//  - `totalLength` and `totalLineFeeds` mirror the cumulative sum
//    over `pieces`. Both are O(1) reads.
//  - The current version uses a sorted Array for the piece collection. Insertion
//    is O(P) on piece count; for the typical Editorio workload (a
//    few large pastes producing very few pieces, often 1) this is
//    sub-microsecond. A future red-black tree upgrade can replace it;
//    the Piece value type
//    and the public API are tree-shape-agnostic so the swap is local.
//
//  Bridging-cost discipline (per The Cope, 2019):
//  - This type accepts and returns `NSString` and raw `unichar`
//    buffers. Swift `String` *never* materialises inside an insert,
//    delete, or character read. Callers in Swift may bridge at use
//    site; the storage does not bridge proactively.
//

import Foundation

/// The piece tree itself.
///
/// Thread-safety: not thread-safe. Mutations must be serialised by
/// the caller (the editor's mutation funnel runs on `MainActor` /
/// the main thread, which is sufficient).
final class PieceTree {

    // MARK: - State

    /// Append-only buffers. `buffers[0]` is the change buffer.
    private(set) var buffers: [PieceTreeBuffer]

    /// Document-ordered pieces.
    private(set) var pieces: [Piece]

    /// Cached cumulative pre-piece length: `cumulativeLength[i]` is
    /// the document offset where `pieces[i]` begins. The trailing
    /// entry equals `totalLength`.
    /// Rebuilt lazily when stale.
    private var cumulativeLength: [Int]

    /// Cached cumulative pre-piece line-feed count.
    private var cumulativeLineFeeds: [Int]

    /// Set when `pieces` is mutated; the cumulative arrays must be
    /// rebuilt before the next lookup.
    private var prefixCacheStale: Bool

    /// Total UTF-16 length. O(1) read.
    private(set) var totalLength: Int

    /// Total line-feed count over all pieces. O(1) read.
    private(set) var totalLineFeeds: Int

    // MARK: - Init

    /// Empty tree.
    init() {
        self.buffers = [PieceTreeBuffer()]      // [0] = change buffer
        self.pieces = []
        self.cumulativeLength = [0]
        self.cumulativeLineFeeds = [0]
        self.prefixCacheStale = false
        self.totalLength = 0
        self.totalLineFeeds = 0
    }

    /// Build from an initial UTF-16 buffer (file-load path).
    /// The buffer becomes `buffers[1]` (read-only original); the
    /// change buffer remains empty.
    convenience init(initialUTF16: [UInt16]) {
        self.init()
        if !initialUTF16.isEmpty {
            let original = PieceTreeBuffer(data: initialUTF16)
            buffers.append(original)
            let p = Piece(
                bufferIndex: 1,
                start: 0,
                length: original.length,
                lineFeedCount: original.lineFeedCount
            )
            pieces.append(p)
            totalLength = p.length
            totalLineFeeds = p.lineFeedCount
            invalidatePrefixCache()
        }
    }

    /// Build from a Swift `String` (test convenience). For production
    /// hot paths use `init(initialUTF16:)` with the UTF-16 buffer
    /// converted off-main.
    convenience init(initialString: String) {
        if initialString.isEmpty {
            self.init()
        } else {
            let utf16 = Array(initialString.utf16)
            self.init(initialUTF16: utf16)
        }
    }

    // MARK: - Public API — content

    /// Document length in UTF-16 code units. O(1).
    var length: Int { totalLength }

    /// Logical line count (line breaks + 1). Empty document = 1 line.
    /// O(1).
    var lineCount: Int { totalLineFeeds + 1 }

    // MARK: - Public API — mutation

    /// Insert a UTF-16 buffer at document offset.
    /// - Parameters:
    ///   - utf16: pointer to the new UTF-16 code units. Must remain
    ///     valid for the duration of the call; the bytes are copied
    ///     into the change buffer.
    ///   - length: number of UTF-16 code units at `utf16`.
    ///   - offset: document offset where the new text begins. Clamped
    ///     to `[0, totalLength]` defensively.
    func insert(utf16: UnsafePointer<UInt16>, length: Int, at offset: Int) {
        let clampedOffset = max(0, min(offset, totalLength))
        if length == 0 { return }

        // Append the new UTF-16 to the change buffer.
        let chunk = UnsafeBufferPointer(start: utf16, count: length)
        let bufferStart = buffers[0].length
        buffers[0].append(chunk)
        let lfInChunk = buffers[0].lineFeedCount(
            start: bufferStart,
            end: bufferStart + length
        )

        let newPiece = Piece(
            bufferIndex: 0,
            start: bufferStart,
            length: length,
            lineFeedCount: lfInChunk
        )

        // Locate the splice point and possibly split an existing piece.
        if pieces.isEmpty {
            pieces.append(newPiece)
        } else {
            let (pieceIndex, offsetInPiece) = locate(documentOffset: clampedOffset)
            if pieceIndex == pieces.count {
                pieces.append(newPiece)
            } else {
                let target = pieces[pieceIndex]
                if offsetInPiece == 0 {
                    pieces.insert(newPiece, at: pieceIndex)
                } else if offsetInPiece >= target.length {
                    pieces.insert(newPiece, at: pieceIndex + 1)
                } else {
                    // Split target into [left, newPiece, right].
                    let left = pieceWithRange(
                        target,
                        rangeInPieceStart: 0,
                        rangeInPieceLength: offsetInPiece
                    )
                    let right = pieceWithRange(
                        target,
                        rangeInPieceStart: offsetInPiece,
                        rangeInPieceLength: target.length - offsetInPiece
                    )
                    pieces.replaceSubrange(
                        pieceIndex...pieceIndex,
                        with: [left, newPiece, right]
                    )
                }
            }
        }

        totalLength += length
        totalLineFeeds += lfInChunk
        invalidatePrefixCache()
    }

    /// Insert an `NSString`. Convenience that materialises the
    /// UTF-16 once via `getCharacters(_:range:)` (no Swift `String`).
    func insert(nsString: NSString, at offset: Int) {
        let len = nsString.length
        if len == 0 { return }
        var buffer = [UInt16](repeating: 0, count: len)
        nsString.getCharacters(&buffer, range: NSRange(location: 0, length: len))
        buffer.withUnsafeBufferPointer { ptr in
            guard let base = ptr.baseAddress else { return }
            insert(utf16: base, length: len, at: offset)
        }
    }

    /// Delete a UTF-16 range from the document.
    /// O(log P) lookup + O(P) splice in the worst case.
    func delete(_ range: NSRange) {
        guard range.length > 0 else { return }
        let clampedLoc = max(0, min(range.location, totalLength))
        let clampedLen = max(0, min(range.length, totalLength - clampedLoc))
        if clampedLen == 0 { return }

        let (startIdx, startOff) = locate(documentOffset: clampedLoc)
        let (endIdxRaw, endOffRaw) = locate(documentOffset: clampedLoc + clampedLen)

        // `endIdxRaw == pieces.count` is possible if the range ends at
        // EOF; treat that as "trim through the last piece".
        var endIdx = endIdxRaw
        var endOff = endOffRaw
        if endIdx == pieces.count && !pieces.isEmpty {
            endIdx = pieces.count - 1
            endOff = pieces[endIdx].length
        }

        if startIdx == endIdx {
            // Single-piece deletion.
            let piece = pieces[startIdx]
            if startOff == 0 && endOff == piece.length {
                pieces.remove(at: startIdx)
            } else {
                let leftLen = startOff
                let rightStart = endOff
                let rightLen = piece.length - rightStart
                var replacements: [Piece] = []
                if leftLen > 0 {
                    replacements.append(pieceWithRange(piece, rangeInPieceStart: 0, rangeInPieceLength: leftLen))
                }
                if rightLen > 0 {
                    replacements.append(pieceWithRange(piece, rangeInPieceStart: rightStart, rangeInPieceLength: rightLen))
                }
                pieces.replaceSubrange(startIdx...startIdx, with: replacements)
            }
        } else {
            // Multi-piece deletion: trim head, drop middle, trim tail.
            let head = pieces[startIdx]
            let tail = pieces[endIdx]
            var replacements: [Piece] = []
            if startOff > 0 {
                replacements.append(pieceWithRange(head, rangeInPieceStart: 0, rangeInPieceLength: startOff))
            }
            if endOff < tail.length {
                replacements.append(pieceWithRange(tail, rangeInPieceStart: endOff, rangeInPieceLength: tail.length - endOff))
            }
            pieces.replaceSubrange(startIdx...endIdx, with: replacements)
        }

        totalLength -= clampedLen
        recomputeTotalLineFeeds()
        invalidatePrefixCache()
    }

    /// Replace a range — equivalent to delete + insert in one
    /// transaction. Used by `PieceTreeTextStorage.replaceCharacters`.
    func replace(range: NSRange, withUTF16 utf16: UnsafePointer<UInt16>?, length: Int) {
        if range.length > 0 { delete(range) }
        if length > 0, let ptr = utf16 {
            insert(utf16: ptr, length: length, at: range.location)
        }
    }

    // MARK: - Public API — read

    /// Character at UTF-16 document offset. O(log P).
    func character(at offset: Int) -> unichar {
        precondition(offset >= 0 && offset < totalLength,
                     "PieceTree.character(at:): index \(offset) out of range [0, \(totalLength))")
        let (pieceIdx, offsetInPiece) = locate(documentOffset: offset)
        let p = pieces[pieceIdx]
        return buffers[p.bufferIndex].data[p.start + offsetInPiece]
    }

    /// Read `range.length` UTF-16 code units beginning at
    /// `range.location` into `dst`. Caller owns `dst`; the buffer
    /// must have capacity for at least `range.length` UInt16s.
    /// O(log P + range.length). No Swift `String` allocated.
    func getCharacters(into dst: UnsafeMutablePointer<UInt16>, range: NSRange) {
        let loc = range.location
        let len = range.length
        if len == 0 { return }
        precondition(loc >= 0 && loc + len <= totalLength,
                     "PieceTree.getCharacters: range \(range) outside [0, \(totalLength)]")

        var (idx, off) = locate(documentOffset: loc)
        var written = 0
        while written < len && idx < pieces.count {
            let piece = pieces[idx]
            let avail = piece.length - off
            let want = min(avail, len - written)
            buffers[piece.bufferIndex].data.withUnsafeBufferPointer { src in
                guard let srcBase = src.baseAddress else { return }
                let srcPtr = srcBase.advanced(by: piece.start + off)
                let dstPtr = dst.advanced(by: written)
                dstPtr.update(from: srcPtr, count: want)
            }
            written += want
            idx += 1
            off = 0
        }
    }

    /// Substring of `range` as `NSString`. Allocates one `NSString`
    /// of `range.length` UTF-16 code units. Used at API boundaries
    /// (e.g. `NSTextStorage.string`, `NSString.substring(with:)`).
    /// O(log P + range.length).
    func substring(range: NSRange) -> NSString {
        let len = range.length
        if len == 0 { return "" as NSString }
        var buf = [UInt16](repeating: 0, count: len)
        buf.withUnsafeMutableBufferPointer { dst in
            guard let base = dst.baseAddress else { return }
            getCharacters(into: base, range: range)
        }
        return NSString(characters: buf, length: len)
    }

    /// Whole-document `NSString`. Allocates `totalLength` UTF-16 code
    /// units. **Hot-path bug if called more than once per editing
    /// transaction.** Defenders: `PieceTreeTextStorage.string` caches
    /// it across transactions and invalidates on edit.
    func fullString() -> NSString {
        if totalLength == 0 { return "" as NSString }
        return substring(range: NSRange(location: 0, length: totalLength))
    }

    /// 0-based line index containing UTF-16 offset.
    /// Returns `lineCount - 1` for offsets at or past EOF.
    /// O(log P + line scan).
    func lineIndex(forOffset offset: Int) -> Int {
        if offset <= 0 { return 0 }
        if offset >= totalLength { return lineCount - 1 }

        // Walk pieces accumulating line-feed counts until we find the
        // piece containing `offset`, then count line feeds inside that
        // piece up to the local offset.
        rebuildPrefixCacheIfNeeded()
        // Binary search for the piece containing offset.
        var lo = 0
        var hi = pieces.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cumulativeLength[mid + 1] <= offset { lo = mid + 1 } else { hi = mid }
        }
        let pieceIdx = min(lo, pieces.count - 1)
        let pieceStartOffset = cumulativeLength[pieceIdx]
        let lfBefore = cumulativeLineFeeds[pieceIdx]
        let piece = pieces[pieceIdx]
        let offsetInPiece = offset - pieceStartOffset
        let lfInside = buffers[piece.bufferIndex].lineFeedCount(
            start: piece.start,
            end: piece.start + offsetInPiece
        )
        return lfBefore + lfInside
    }

    /// 0-based line index containing UTF-16 offset; returns also the
    /// (line, column) 1-indexed pair. Used by status bar.
    func lineColumn(forOffset offset: Int) -> (line: Int, column: Int) {
        let line0 = lineIndex(forOffset: offset)
        let lineStart = startOffset(forLine: line0) ?? 0
        return (line: line0 + 1, column: max(0, offset - lineStart) + 1)
    }

    /// UTF-16 document offset where the `index`-th (0-based) line
    /// begins. Returns `nil` for out-of-range indices.
    /// O(log P + line scan).
    func startOffset(forLine index: Int) -> Int? {
        if index < 0 || index >= lineCount { return nil }
        if index == 0 { return 0 }
        rebuildPrefixCacheIfNeeded()
        // Binary search for the piece containing the `index`-th line break.
        // `cumulativeLineFeeds[i]` is the line-feed count at the start of pieces[i].
        // We want the piece where cumulativeLineFeeds[i+1] >= index.
        var lo = 0
        var hi = pieces.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cumulativeLineFeeds[mid + 1] < index { lo = mid + 1 } else { hi = mid }
        }
        let pieceIdx = min(lo, pieces.count - 1)
        let lfBefore = cumulativeLineFeeds[pieceIdx]
        let piece = pieces[pieceIdx]
        let pieceStart = cumulativeLength[pieceIdx]
        let buf = buffers[piece.bufferIndex]
        // Find the (index - lfBefore)-th line break inside this piece.
        let target = index - lfBefore   // 1-based line break to find inside piece (1 = first lf inside piece -> next line begins after it)
        // Walk buf.lineStarts entries strictly inside (piece.start, piece.start+piece.length].
        // The k-th such entry gives the offset of the k-th post-break line start
        // within the buffer; the piece-local offset is that minus piece.start.
        // Use binary search.
        var bLo = 0
        var bHi = buf.lineStarts.count
        // Find first index where lineStarts[i] > piece.start.
        while bLo < bHi {
            let mid = (bLo + bHi) >> 1
            if buf.lineStarts[mid] <= piece.start { bLo = mid + 1 } else { bHi = mid }
        }
        let firstAfter = bLo
        let wantedLineStartIdx = firstAfter + (target - 1)
        if wantedLineStartIdx >= buf.lineStarts.count { return nil }
        let bufLineOffset = buf.lineStarts[wantedLineStartIdx]
        if bufLineOffset > piece.start + piece.length { return nil }
        return pieceStart + (bufLineOffset - piece.start)
    }

    /// `NSRange` for the `index`-th line, *including* its trailing
    /// terminator. Returns `nil` for out-of-range indices.
    func lineRange(at index: Int) -> NSRange? {
        guard let lineStart = startOffset(forLine: index) else { return nil }
        let nextLineStart: Int
        if index + 1 < lineCount, let next = startOffset(forLine: index + 1) {
            nextLineStart = next
        } else {
            nextLineStart = totalLength
        }
        return NSRange(location: lineStart, length: nextLineStart - lineStart)
    }

    /// `NSString` content of the `index`-th line (without the
    /// trailing terminator).
    func line(at index: Int) -> NSString? {
        guard let r = lineRange(at: index) else { return nil }
        var len = r.length
        // Strip terminator if present.
        if len > 0 {
            let last = character(at: r.location + len - 1)
            if last == 0x0A {
                len -= 1
                if len > 0 {
                    let prev = character(at: r.location + len - 1)
                    if prev == 0x0D { len -= 1 }
                }
            } else if last == 0x0D {
                len -= 1
            }
        }
        return substring(range: NSRange(location: r.location, length: len))
    }

    // MARK: - Internal helpers

    /// Locate the piece containing `documentOffset`. Returns the
    /// piece index and the offset *inside* that piece.
    /// If `documentOffset == totalLength`, returns
    /// `(pieces.count, 0)` to signal "after the last piece".
    @inline(__always)
    private func locate(documentOffset offset: Int) -> (pieceIndex: Int, offsetInPiece: Int) {
        if pieces.isEmpty { return (0, 0) }
        if offset >= totalLength { return (pieces.count, 0) }
        rebuildPrefixCacheIfNeeded()
        // Binary search for largest i with cumulativeLength[i] <= offset.
        var lo = 0
        var hi = pieces.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if cumulativeLength[mid + 1] <= offset { lo = mid + 1 } else { hi = mid }
        }
        let idx = min(lo, pieces.count - 1)
        return (idx, offset - cumulativeLength[idx])
    }

    /// Mark prefix cache stale; rebuilt on next lookup.
    @inline(__always)
    private func invalidatePrefixCache() {
        prefixCacheStale = true
    }

    /// Rebuild `cumulativeLength` and `cumulativeLineFeeds` from
    /// `pieces`. O(P). Amortised: a paste creates one piece, so the
    /// next lookup spends O(P) but `P` is typically tiny.
    private func rebuildPrefixCacheIfNeeded() {
        if !prefixCacheStale { return }
        let n = pieces.count
        var lens = [Int](repeating: 0, count: n + 1)
        var lfs = [Int](repeating: 0, count: n + 1)
        var cumLen = 0
        var cumLF = 0
        for i in 0..<n {
            lens[i] = cumLen
            lfs[i] = cumLF
            cumLen += pieces[i].length
            cumLF += pieces[i].lineFeedCount
        }
        lens[n] = cumLen
        lfs[n] = cumLF
        cumulativeLength = lens
        cumulativeLineFeeds = lfs
        prefixCacheStale = false
    }

    /// Recompute `totalLineFeeds` from scratch. O(P). Used after
    /// deletes (insertion can update incrementally; deletion is
    /// less common and the rebuild is bounded by piece count).
    private func recomputeTotalLineFeeds() {
        var lf = 0
        for p in pieces { lf += p.lineFeedCount }
        totalLineFeeds = lf
    }

    /// Build a `Piece` referencing `[start, start+length)` of
    /// `parent`'s underlying buffer. Recomputes `lineFeedCount`.
    private func pieceWithRange(
        _ parent: Piece,
        rangeInPieceStart: Int,
        rangeInPieceLength: Int
    ) -> Piece {
        let buf = buffers[parent.bufferIndex]
        let start = parent.start + rangeInPieceStart
        let lf = buf.lineFeedCount(start: start, end: start + rangeInPieceLength)
        return Piece(
            bufferIndex: parent.bufferIndex,
            start: start,
            length: rangeInPieceLength,
            lineFeedCount: lf
        )
    }
}
