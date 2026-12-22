//
//  LineIndex.swift
//  Editorio
//
//  Hard-reset line-numbering subsystem.
//  Canonical authority for "how many logical lines does this document have?".
//  Every other line counter in the app is forbidden by static enforcement
//  test (`SingleLineCounterEnforcementTests`).
//
//  Definition (matches Sublime / BBEdit / `wc -l + 1`):
//   - empty document    → 1 logical line
//   - "a"              → 1
//   - "a\n"            → 2 ("a", "")
//   - "a\nb"           → 2
//   - "a\r\nb"         → 2 (\r\n is one break)
//   - "a\rb"           → 2 (\r is one break)
//

import Foundation

/// Describes a single text mutation in document space. The funnel
/// `MarkdownDocument.apply(_:)` consumes these and updates the canonical
/// `LineIndex` atomically with the text. `TextEdit` is intentionally
/// minimal — it only carries what `LineIndex.apply(edit:)` needs.
struct TextEdit: Equatable {
    /// UTF-16 range in the *pre-edit* document that is being replaced.
    let range: NSRange

    /// Replacement string (may be empty for a pure deletion).
    let replacement: String

    /// Convenience constructor — pure insertion at `location`.
    static func insert(at location: Int, text: String) -> TextEdit {
        return TextEdit(range: NSRange(location: location, length: 0), replacement: text)
    }

    /// Convenience constructor — pure deletion of `range`.
    static func delete(_ range: NSRange) -> TextEdit {
        return TextEdit(range: range, replacement: "")
    }

    /// Convenience constructor — full document replacement.
    static func replaceAll(with text: String) -> TextEdit {
        // The canonical "replace everything" edit; the document funnel knows
        // to interpret a range with `.location == NSNotFound` as "current
        // document length" and rebuild from scratch.
        return TextEdit(range: NSRange(location: NSNotFound, length: 0), replacement: text)
    }
}

/// **The** line index for a document.
/// Every line count, every gutter row, every "Ln/Col" computation, every
/// scroll-content-height calculation derives from this one object.
final class LineIndex {

    // MARK: - State

    /// UTF-16 offsets where each logical line begins. Always non-empty:
    /// an empty document carries `[0]`. Holds `lineCount` entries.
    private(set) var starts: [Int]

    /// **The** line count. Every other "lineCount", "numberOfLines",
    /// "numLines", "rowCount" in the app is forbidden by static enforcement.
    var lineCount: Int { return starts.count }

    /// Monotonically incremented on every successful mutation; used by
    /// observers (gutter, status bar) to cheaply detect "anything changed".
    private(set) var revision: UInt64 = 0

    // MARK: - Init

    /// Empty-document index — one logical line at offset 0.
    init() {
        self.starts = [0]
    }

    /// Build from a complete string.
    /// The lines of a part of a memory-mapped file. `MemoryMappedTextFile` ends
    /// a line at a line feed only, so a lone CR ends none here: line n of the
    /// part must be line n of the file.
    convenience init(lineFeedsIn text: String) {
        self.init()
        var offset = 0
        for unit in text.utf16 {
            offset += 1
            if unit == 0x0A { starts.append(offset) }
        }
    }

    convenience init(text: String) {
        self.init()
        rebuild(from: text)
    }

    // MARK: - Public API

    /// Replace the index entirely from `text`. O(n).
    /// Used by the document funnel for `replaceAll` edits and by clients
    /// loading content from disk.
    func rebuild(from text: String) {
        starts = LineBreakScanner.lineStartOffsets(in: text as NSString)
        revision &+= 1
    }

    /// NSString fast-path — same semantics, no Swift bridging cost.
    func rebuild(from text: NSString) {
        starts = LineBreakScanner.lineStartOffsets(in: text)
        revision &+= 1
    }

    /// Copy the line-start offsets from another `LineIndex` instance.
    /// O(lineCount) array copy — meaningfully cheaper than rebuilding
    /// from a string for large documents (no scan, no `NSString`
    /// bridging) and bit-exact equivalent. Used on the tab-activation
    /// hot path so the editor's per-controller index becomes a snapshot
    /// of the document's canonical index without re-scanning the text
    /// (keeps tab switches cheap).
    func copyContents(from other: LineIndex) {
        starts = other.starts
        revision &+= 1
    }

    /// Apply an edit incrementally. The caller must apply `edit` to the
    /// underlying text *and* call this in the same transaction; the two
    /// reads must observe the same generation.
    ///
    /// Strategy: O(affected lines + 1). For correctness across CRLF
    /// boundaries we always back up by one line before splicing — a
    /// `\r\n` whose `\r` is the last byte of line N-1 and whose `\n`
    /// would, after the edit, be the first byte of line N must be
    /// re-examined as a single break, not two. Starting the rescan from
    /// line N-1's start guarantees the scanner sees both bytes in
    /// context.
    ///
    /// Returns the range of *line indices* whose numbers may have changed
    /// (used by the gutter to decide what to redraw).
    @discardableResult
    func apply(edit: TextEdit, inText newText: NSString) -> Range<Int> {
        // Special-case: full replacement.
        if edit.range.location == NSNotFound {
            let oldCount = lineCount
            rebuild(from: newText)
            return 0..<max(oldCount, lineCount)
        }

        // Compute the line index containing `edit.range.location` in the
        // pre-edit index (this is the first line whose number could have
        // changed).
        let editStart = edit.range.location
        let editEndOld = editStart + edit.range.length
        let firstAffectedLineIdx = lineIndex(forOffset: editStart)
        let lastAffectedLineIdx = lineIndex(forOffset: editEndOld)

        // Fast path — single-line internal edit.
        //
        // The vast majority of typing/backspacing/short pastes are edits
        // that contain no line breaks AND whose deleted range did not
        // cross a line boundary. In that case the document's line-break
        // structure is unchanged: only the byte offsets after the edit
        // point shift by `delta = replacement.length - edit.range.length`.
        // Eligibility checks:
        //
        //   (a) `replacement` contains no '\n' AND no '\r' — otherwise
        //       the edit introduces new line breaks and the structure
        //       changes.
        //   (b) `firstAffectedLineIdx == lastAffectedLineIdx` — the
        //       deleted range did not span a line boundary, so no
        //       existing breaks were removed.
        //   (c) CRLF fusion guard: if the character immediately before
        //       the edit point in the post-edit text is '\r', a deletion
        //       that brought a '\n' to land at `editStart` would fuse
        //       two breaks (a lone '\r' and a lone '\n', or '\r' + the
        //       first byte of a CRLF) into a single CRLF break. Rather
        //       than reason about which sub-cases are safe, fall back to
        //       the slow path whenever the byte just before the edit is
        //       a CR — this only fires when the caret is right after a
        //       CR, which is vanishingly rare in practice.
        //
        // When eligible, we shift `starts[i]` for `i > firstAffectedLineIdx`
        // by `delta` — O(lineCount - firstAffectedLineIdx) integer adds,
        // independent of byte count. For a 30k-line document with an
        // edit near the top this is ≈ 30k adds (~50 µs) versus ~13 ms
        // suffix scan on the slow path.
        let replacementNS = edit.replacement as NSString
        let replacementLen = replacementNS.length
        let replacementHasBreak: Bool = {
            for i in 0..<replacementLen {
                let c = replacementNS.character(at: i)
                if c == 0x0A || c == 0x0D { return true }
            }
            return false
        }()

        let crlfFusionRisk: Bool = {
            guard editStart > 0, editStart <= newText.length else { return false }
            return newText.character(at: editStart - 1) == 0x0D
        }()

        if !replacementHasBreak,
           firstAffectedLineIdx == lastAffectedLineIdx,
           !crlfFusionRisk {
            let delta = replacementLen - edit.range.length
            if delta != 0 {
                // Shift starts strictly after the affected line.
                var i = firstAffectedLineIdx + 1
                while i < starts.count {
                    starts[i] += delta
                    i += 1
                }
            }
            revision &+= 1
            return firstAffectedLineIdx..<(firstAffectedLineIdx + 1)
        }

        // Slow path — back up by one line and rescan to EOF. This handles
        // edits that straddle a `\r\n` boundary: inserting `\n`
        // immediately after a pre-existing `\r` fuses both bytes into a
        // single CRLF break, collapsing what would otherwise look like
        // two separate breaks to a scanner that only sees the post-cursor
        // side.
        //
        // The boundary case `firstAffectedLineIdx == 0` rebuilds from the
        // start, which is equivalent to a full rebuild (still O(N)).
        let safeLineIdx = max(0, firstAffectedLineIdx - 1)
        let spliceOffset = starts[safeLineIdx]
        let tailStarts = LineBreakScanner.lineStartOffsets(in: newText, startingAt: spliceOffset)

        // Drop existing entries from `safeLineIdx` onward and append the
        // recomputed tail. `tailStarts.first == spliceOffset` by
        // construction, so the splice anchor is preserved exactly once.
        starts.removeLast(starts.count - safeLineIdx)
        starts.append(contentsOf: tailStarts)
        revision &+= 1

        return safeLineIdx..<lineCount
    }

    /// 0-based line index containing UTF-16 offset `offset`.
    /// Returns `lineCount - 1` for offsets at or past EOF.
    func lineIndex(forOffset offset: Int) -> Int {
        // Binary search for largest `starts[i] <= offset`.
        guard offset >= 0 else { return 0 }
        var lo = 0
        var hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset {
                lo = mid
            } else {
                hi = mid - 1
            }
        }
        return lo
    }

    /// UTF-16 offset where the `index`-th (0-based) logical line begins.
    /// Returns `nil` for out-of-range indices.
    func startOffset(forLine index: Int) -> Int? {
        guard index >= 0, index < starts.count else { return nil }
        return starts[index]
    }

    /// 1-indexed line / 1-indexed column for UTF-16 offset `offset`. The
    /// canonical replacement for every ad-hoc "scan newlines" loop.
    func lineColumn(forOffset offset: Int) -> (line: Int, column: Int) {
        let idx = lineIndex(forOffset: offset)
        let lineStart = starts[idx]
        return (line: idx + 1, column: max(0, offset - lineStart) + 1)
    }
}

// MARK: - LineBreakScanner extension (NSString offset variant)

extension LineBreakScanner {

    /// Returns line-start offsets in `text` *starting at* `cursor`.
    /// The first returned offset is always `cursor` (so the caller can
    /// splice it into a pre-existing prefix). Used by `LineIndex.apply`
    /// to recompute the affected suffix without traversing the prefix.
    static func lineStartOffsets(in text: NSString, startingAt cursor: Int) -> [Int] {
        let length = text.length
        var starts: [Int] = [cursor]
        guard cursor < length else { return starts }

        var i = cursor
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
}
