//
//  LineIndexTests.swift
//  Editorio Tests
//
//  Hard-reset line-numbering subsystem.
//  Verifies the canonical authority's contract: every supported edit
//  shape, every supported EOL sequence, deterministic fuzz over 10k
//  random ops.
//

import XCTest
@testable import Editorio

final class LineIndexTests: XCTestCase {

    // MARK: - Empty / Init

    func test_emptyIndex_hasOneLine() {
        let idx = LineIndex()
        XCTAssertEqual(idx.lineCount, 1)
        XCTAssertEqual(idx.startOffset(forLine: 0), 0)
    }

    func test_initFromEmptyText_isOneLine() {
        let idx = LineIndex(text: "")
        XCTAssertEqual(idx.lineCount, 1)
    }

    // MARK: - Rebuild

    func test_rebuild_simpleNewlines() {
        let idx = LineIndex()
        idx.rebuild(from: "a\nb\nc")
        XCTAssertEqual(idx.lineCount, 3)
        XCTAssertEqual(idx.startOffset(forLine: 0), 0)
        XCTAssertEqual(idx.startOffset(forLine: 1), 2)
        XCTAssertEqual(idx.startOffset(forLine: 2), 4)
    }

    func test_rebuild_trailingNewlineAddsLine() {
        let idx = LineIndex(text: "a\nb\n")
        XCTAssertEqual(idx.lineCount, 3)
    }

    func test_rebuild_classicCR() {
        let idx = LineIndex(text: "a\rb\rc")
        XCTAssertEqual(idx.lineCount, 3)
    }

    func test_rebuild_CRLF_isOneBreak() {
        let idx = LineIndex(text: "a\r\nb")
        XCTAssertEqual(idx.lineCount, 2)
    }

    func test_rebuild_mixedEOLs() {
        let idx = LineIndex(text: "a\r\nb\nc\rd")
        XCTAssertEqual(idx.lineCount, 4)
    }

    // MARK: - Apply (incremental)

    func test_apply_insert_inMiddleOfLine() {
        let idx = LineIndex(text: "abc\ndef\nghi")
        // insert "XYZ" between 'd' and 'e' (offset 5)
        let edit = TextEdit.insert(at: 5, text: "XYZ")
        let _ = idx.apply(edit: edit, inText: "abc\ndXYZef\nghi" as NSString)
        XCTAssertEqual(idx.lineCount, 3)
        XCTAssertEqual(idx.startOffset(forLine: 0), 0)
        XCTAssertEqual(idx.startOffset(forLine: 1), 4)
        XCTAssertEqual(idx.startOffset(forLine: 2), 11)
    }

    func test_apply_insert_newline_addsLine() {
        let idx = LineIndex(text: "abc\ndef\nghi")
        let edit = TextEdit.insert(at: 5, text: "\n")
        let _ = idx.apply(edit: edit, inText: "abc\nd\nef\nghi" as NSString)
        XCTAssertEqual(idx.lineCount, 4)
        XCTAssertEqual(idx.startOffset(forLine: 0), 0)
        XCTAssertEqual(idx.startOffset(forLine: 1), 4)
        XCTAssertEqual(idx.startOffset(forLine: 2), 6)
        XCTAssertEqual(idx.startOffset(forLine: 3), 9)
    }

    func test_apply_delete_collapsesLines() {
        let idx = LineIndex(text: "abc\ndef\nghi")
        // delete "\ndef\n" (offset 3, length 5)
        let edit = TextEdit.delete(NSRange(location: 3, length: 5))
        let _ = idx.apply(edit: edit, inText: "abcghi" as NSString)
        XCTAssertEqual(idx.lineCount, 1)
        XCTAssertEqual(idx.startOffset(forLine: 0), 0)
    }

    func test_apply_replace_keepsLineCount() {
        let idx = LineIndex(text: "abc\ndef\nghi")
        // replace "def" with "DEF"
        let edit = TextEdit(range: NSRange(location: 4, length: 3), replacement: "DEF")
        let _ = idx.apply(edit: edit, inText: "abc\nDEF\nghi" as NSString)
        XCTAssertEqual(idx.lineCount, 3)
        XCTAssertEqual(idx.startOffset(forLine: 1), 4)
        XCTAssertEqual(idx.startOffset(forLine: 2), 8)
    }

    func test_apply_replaceAll_rebuilds() {
        let idx = LineIndex(text: "abc")
        let _ = idx.apply(edit: .replaceAll(with: "x\ny\nz\n"),
                          inText: "x\ny\nz\n" as NSString)
        XCTAssertEqual(idx.lineCount, 4)
    }

    // MARK: - lineColumn

    func test_lineColumn_forVariousOffsets() {
        let idx = LineIndex(text: "ab\ncde\nfghij")
        // offset 0 → line 1 col 1
        XCTAssertEqual(idx.lineColumn(forOffset: 0).line, 1)
        XCTAssertEqual(idx.lineColumn(forOffset: 0).column, 1)
        // offset 2 (the \n) → line 1 col 3
        XCTAssertEqual(idx.lineColumn(forOffset: 2).line, 1)
        // offset 3 (start of line 2) → line 2 col 1
        XCTAssertEqual(idx.lineColumn(forOffset: 3).line, 2)
        XCTAssertEqual(idx.lineColumn(forOffset: 3).column, 1)
        // end of doc (offset 12) → line 3 col 6
        XCTAssertEqual(idx.lineColumn(forOffset: 12).line, 3)
        XCTAssertEqual(idx.lineColumn(forOffset: 12).column, 6)
    }

    // MARK: - Revision counter

    func test_revision_advancesOnMutation() {
        let idx = LineIndex(text: "a")
        let before = idx.revision
        idx.rebuild(from: "a\nb")
        XCTAssertGreaterThan(idx.revision, before)
        let mid = idx.revision
        let _ = idx.apply(edit: .insert(at: 0, text: "x"), inText: "xa\nb" as NSString)
        XCTAssertGreaterThan(idx.revision, mid)
    }

    // MARK: - Determinism: agrees with full rebuild over fuzz

    /// 10 000 random edits on an empty document. After every edit, the
    /// incrementally-maintained `LineIndex` must equal the line index of a
    /// full rebuild from the post-edit text.
    func test_fuzz_incrementalEqualsFullRebuild() {
        var rng = LineIndexFuzzRNG(seed: 0xC0FFEE_DEADBEEF)
        let live = LineIndex(text: "")
        var text: String = ""
        var opLog: [String] = []

        for step in 0..<10_000 {
            let pre = text as NSString
            let op = Int(rng.next() % 4)

            switch op {
            case 0:
                // Insert random short string at random offset.
                let location = Int(rng.next() % UInt64(pre.length + 1))
                let insertion = randomString(rng: &rng, maxLen: 8)
                let edit = TextEdit.insert(at: location, text: insertion)
                opLog.append("step=\(step) op=insert loc=\(location) text=\(debugRepr(insertion))")
                text = pre.replacingCharacters(in: NSRange(location: location, length: 0), with: insertion)
                _ = live.apply(edit: edit, inText: text as NSString)

            case 1:
                // Delete random range.
                guard pre.length > 0 else { continue }
                let location = Int(rng.next() % UInt64(pre.length))
                let length = Int(rng.next() % UInt64(pre.length - location + 1))
                let edit = TextEdit.delete(NSRange(location: location, length: length))
                opLog.append("step=\(step) op=delete range=\(edit.range)")
                text = pre.replacingCharacters(in: edit.range, with: "")
                _ = live.apply(edit: edit, inText: text as NSString)

            case 2:
                // Replace random range with random string.
                let location = pre.length == 0 ? 0 : Int(rng.next() % UInt64(pre.length))
                let length = Int(rng.next() % UInt64(max(1, pre.length - location + 1)))
                let replacement = randomString(rng: &rng, maxLen: 8)
                let edit = TextEdit(range: NSRange(location: location, length: length),
                                    replacement: replacement)
                opLog.append("step=\(step) op=replace range=\(edit.range) with=\(debugRepr(replacement))")
                text = pre.replacingCharacters(in: edit.range, with: replacement)
                _ = live.apply(edit: edit, inText: text as NSString)

            case 3:
                // Full replace.
                let replacement = randomString(rng: &rng, maxLen: 32)
                opLog.append("step=\(step) op=replaceAll text=\(debugRepr(replacement))")
                _ = live.apply(edit: .replaceAll(with: replacement),
                               inText: replacement as NSString)
                text = replacement

            default:
                break
            }

            // Cross-check: full rebuild must match incremental.
            let oracle = LineIndex(text: text)
            if oracle.lineCount != live.lineCount {
                let lastOps = opLog.suffix(5).joined(separator: "\n  ")
                XCTFail("Fuzz mismatch at step \(step). text len=\(text.count). live=\(live.lineCount), oracle=\(oracle.lineCount).\n  Recent ops:\n  \(lastOps)\n  text=\(debugRepr(text))\n  live.starts=\(live.starts) oracle.starts=\(oracle.starts)")
                return
            }
            for i in 0..<oracle.lineCount {
                if oracle.startOffset(forLine: i) != live.startOffset(forLine: i) {
                    let lastOps = opLog.suffix(5).joined(separator: "\n  ")
                    XCTFail("Fuzz start-offset mismatch at step \(step), line \(i). live=\(String(describing: live.startOffset(forLine: i))), oracle=\(String(describing: oracle.startOffset(forLine: i)))\n  Recent ops:\n  \(lastOps)\n  text=\(debugRepr(text))")
                    return
                }
            }
        }
    }

    // MARK: - Single-line internal-edit fast path

    /// Fast path: insert a single ASCII char into the middle of a line.
    /// Starts after the affected line must shift by `+1`; affected line's
    /// own start is unchanged. Validates the result is byte-for-byte
    /// identical to a full rebuild from the post-edit text.
    func test_apply_singleCharInsert_midParagraph_takesFastPath_andStartsRemainCorrect() {
        let pre = "alpha\nbravo\ncharlie\ndelta"
        let idx = LineIndex(text: pre)
        let preStarts = idx.starts
        let preRev = idx.revision

        // Insert "X" between 'b' and 'r' on line 1 (offset 7).
        let edit = TextEdit.insert(at: 7, text: "X")
        let post = "alpha\nbXravo\ncharlie\ndelta"
        let changed = idx.apply(edit: edit, inText: post as NSString)

        // Fast-path return shape: a single-line range.
        XCTAssertEqual(changed, 1..<2)
        XCTAssertEqual(idx.revision, preRev &+ 1)

        // Line 0 untouched, lines 1+ shifted by +1.
        XCTAssertEqual(idx.startOffset(forLine: 0), preStarts[0])
        XCTAssertEqual(idx.startOffset(forLine: 1), preStarts[1])      // line 1's own start unchanged
        XCTAssertEqual(idx.startOffset(forLine: 2), preStarts[2] + 1)
        XCTAssertEqual(idx.startOffset(forLine: 3), preStarts[3] + 1)

        // Cross-check against full rebuild.
        let oracle = LineIndex(text: post)
        XCTAssertEqual(idx.starts, oracle.starts)
    }

    /// Fast path: backspace a single ASCII char in the middle of a line.
    /// Starts after the affected line must shift by `-1`.
    func test_apply_singleCharDelete_midParagraph_takesFastPath_andStartsRemainCorrect() {
        let pre = "alpha\nbravo\ncharlie\ndelta"
        let idx = LineIndex(text: pre)
        let preStarts = idx.starts

        // Delete the 'r' at offset 7 (line 1).
        let edit = TextEdit.delete(NSRange(location: 7, length: 1))
        let post = "alpha\nbavo\ncharlie\ndelta"
        let changed = idx.apply(edit: edit, inText: post as NSString)

        XCTAssertEqual(changed, 1..<2)
        XCTAssertEqual(idx.startOffset(forLine: 0), preStarts[0])
        XCTAssertEqual(idx.startOffset(forLine: 1), preStarts[1])
        XCTAssertEqual(idx.startOffset(forLine: 2), preStarts[2] - 1)
        XCTAssertEqual(idx.startOffset(forLine: 3), preStarts[3] - 1)

        let oracle = LineIndex(text: post)
        XCTAssertEqual(idx.starts, oracle.starts)
    }

    /// Replacement with a newline must NOT take the fast path — line
    /// structure changes, so we need the full splice. Verify correctness
    /// of resulting starts against the oracle.
    func test_apply_replacementWithNewline_fallsBackToSlowPath() {
        let pre = "alpha\nbravo\ncharlie"
        let idx = LineIndex(text: pre)

        // Insert "X\nY" inside "bravo".
        let edit = TextEdit(range: NSRange(location: 7, length: 0), replacement: "X\nY")
        let post = "alpha\nbX\nYravo\ncharlie"
        let changed = idx.apply(edit: edit, inText: post as NSString)

        // Slow path returns a multi-line range starting at safeLineIdx.
        XCTAssertGreaterThan(changed.upperBound - changed.lowerBound, 1,
                             "expected slow-path multi-line return for newline-bearing edit")

        let oracle = LineIndex(text: post)
        XCTAssertEqual(idx.starts, oracle.starts)
        XCTAssertEqual(idx.lineCount, 4)
    }

    /// Deletion that crosses a line boundary must NOT take the fast path
    /// (existing breaks were removed). Verify against oracle.
    func test_apply_deletionAcrossLineBoundary_fallsBackToSlowPath() {
        let pre = "alpha\nbravo\ncharlie\ndelta"
        let idx = LineIndex(text: pre)

        // Delete from offset 4 (the 'a' on line 0) through offset 8 (the
        // 'r' on line 1) — spans the '\n' boundary.
        let edit = TextEdit.delete(NSRange(location: 4, length: 4))
        let post = "alphavo\ncharlie\ndelta"
        let changed = idx.apply(edit: edit, inText: post as NSString)

        // Slow path: returned range covers multiple lines (the splice).
        XCTAssertGreaterThan(changed.upperBound - changed.lowerBound, 1,
                             "expected slow-path multi-line return for cross-boundary deletion")

        let oracle = LineIndex(text: post)
        XCTAssertEqual(idx.starts, oracle.starts)
        XCTAssertEqual(idx.lineCount, 3)
    }

    /// CRLF fusion guard: edit immediately after a '\r' must fall back
    /// to the slow path (a deletion there could fuse a lone '\r' and a
    /// following '\n' into a single CRLF break, changing line count).
    func test_apply_editRightAfterCR_fallsBackToSlowPath() {
        // pre: "a\r\nb" — line 0 = "a", line 1 = "b". starts = [0, 3].
        // Delete the '\n' at offset 2; post is "a\rb" — still 2 lines
        // (the lone CR breaks). The fast path's eligibility check sees
        // newText[editStart-1] == '\r' (the CR at offset 1 in post),
        // and bails out.
        let pre = "a\r\nb"
        let idx = LineIndex(text: pre)
        XCTAssertEqual(idx.starts, [0, 3])

        let edit = TextEdit.delete(NSRange(location: 2, length: 1))
        let post = "a\rb"
        _ = idx.apply(edit: edit, inText: post as NSString)

        let oracle = LineIndex(text: post)
        XCTAssertEqual(idx.starts, oracle.starts,
                       "CRLF guard must keep starts consistent with full rebuild")
        XCTAssertEqual(idx.lineCount, oracle.lineCount)
    }

    /// Performance: with the fast path, single-char insertion mid-document
    /// completes in well under 5 ms even on a 2.2 MB document. The fast
    /// path is O(lines-after-edit) integer additions — flat in *bytes*
    /// but proportional to *line count* (which the test fixtures here
    /// scale together with bytes, so the small→large ratio reflects line
    /// count, not byte count). The pre-fix slow path was O(suffix bytes)
    /// — ~13 ms on the large fixture.
    func test_apply_fastPathPerformance_isFlat_acrossDocumentSizes() throws {
        try PerfBudget.skipUnlessEnforced()
        let small = NSMutableString(string: String(repeating: "Lorem ipsum dolor sit amet.\n", count: 800))      // ~22 KB,   800 lines
        let medium = NSMutableString(string: String(repeating: "Lorem ipsum dolor sit amet.\n", count: 4_000))   // ~110 KB,  4 000 lines
        let large = NSMutableString(string: String(repeating: "Lorem ipsum dolor sit amet.\n", count: 80_000))   // ~2.2 MB, 80 000 lines

        let smallMs = fastPathMedianMillis(text: small, edits: 50)
        let mediumMs = fastPathMedianMillis(text: medium, edits: 50)
        let largeMs = fastPathMedianMillis(text: large, edits: 50)

        // Absolute ceiling: even the 2.2 MB document must complete a
        // fast-path apply in well under 5 ms — comfortably below the
        // 16 ms one-frame budget. The pre-fix slow path took ~13 ms.
        XCTAssertLessThan(largeMs, 5.0,
                          "fast-path LineIndex.apply on 2.2 MB doc exceeded 5 ms budget: \(largeMs) ms")

        // Shape check: the per-line cost must stay bounded. Time/line
        // shouldn't grow more than ~3× across the 100× line-count range
        // (a real regression — e.g. accidentally falling back to the
        // suffix scan — would push this to ≥ 100×).
        let smallPerLine = smallMs / 800.0
        let largePerLine = largeMs / 80_000.0
        let perLineRatio = largePerLine / max(smallPerLine, 1e-9)
        XCTAssertLessThan(perLineRatio, 3.0,
                          "fast-path per-line cost grew unexpectedly (small=\(smallPerLine) ms/line, large=\(largePerLine) ms/line — ratio \(perLineRatio)×)")

        print("[perf] LineIndex.apply fast-path median ms — small=\(String(format: "%.4f", smallMs)) medium=\(String(format: "%.4f", mediumMs)) large=\(String(format: "%.4f", largeMs))  per-line ratio=\(String(format: "%.2f", perLineRatio))×")
    }

    private func fastPathMedianMillis(text: NSMutableString, edits: Int) -> Double {
        let lineIndex = LineIndex()
        lineIndex.rebuild(from: text)

        let caret = text.length / 2
        var samples: [Double] = []
        samples.reserveCapacity(edits)

        for i in 0..<edits {
            let insertAt = min(caret + i, text.length)
            // Mutate the mutable string in place — same shape as the
            // document funnel — so the fast path observes the post-edit
            // text.
            text.replaceCharacters(in: NSRange(location: insertAt, length: 0), with: "x")
            let edit = TextEdit(range: NSRange(location: insertAt, length: 0), replacement: "x")
            let start = CFAbsoluteTimeGetCurrent()
            lineIndex.apply(edit: edit, inText: text)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            samples.append(elapsed)
        }
        samples.sort()
        let mid = samples.count / 2
        return samples.count % 2 == 0 ? 0.5 * (samples[mid - 1] + samples[mid]) : samples[mid]
    }

    private func debugRepr(_ s: String) -> String {
        return s.replacingOccurrences(of: "\n", with: "\\n")
                .replacingOccurrences(of: "\r", with: "\\r")
    }

    private func randomString(rng: inout LineIndexFuzzRNG, maxLen: Int) -> String {
        let len = Int(rng.next() % UInt64(maxLen + 1))
        var result = ""
        for _ in 0..<len {
            let pick = rng.next() % 16
            switch pick {
            case 0: result.append("\n")
            case 1: result.append("\r")
            case 2: result.append("\r\n")
            case 3...4: result.append(" ")
            default:
                let scalar = Unicode.Scalar(0x61 + Int(rng.next() % 26))!
                result.append(Character(scalar))
            }
        }
        return result
    }
}

// MARK: - Fuzz RNG

/// Deterministic xorshift RNG. Reproducible from a 64-bit seed.
struct LineIndexFuzzRNG {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed | 1 }

    mutating func next() -> UInt64 {
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        return x
    }
}
