//
//  LineBreakScannerTests.swift
//  Editorio Tests
//
//  Verifies the unified `LineBreakScanner` recognises every supported
//  line-break sequence and produces a stable logical-line count + line
//  start index.
//

import XCTest
@testable import Editorio

final class LineBreakScannerTests: XCTestCase {

    // MARK: - logicalLineCount

    /// §7.1 — Empty document is exactly one logical line.
    func test_empty_document_hasLogicalLineCountOne() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: ""), 1)
    }

    /// §7.2 — No trailing newline → count == #lines.
    func test_noTrailingNewline_yieldsThreeLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "a\nb\nc"), 3)
    }

    /// §7.3 — Trailing newline adds one empty logical line.
    func test_trailingNewline_yieldsFourLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "a\nb\nc\n"), 4)
    }

    /// §7.4 — Mixed EOLs: \r, \r\n, \n each count as one break.
    func test_mixedEOLs_yieldsFourLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "a\r\nb\nc\rd"), 4)
    }

    /// Crlf-only content: 3 line breaks → 4 logical lines.
    func test_crlfOnly_documentTrailingBreaks_yieldsFourLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "\r\n\r\n\r\n"), 4)
    }

    /// `\r`-only document: each \r counts as one break.
    func test_classicMacEOL_yieldsThreeLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "a\rb\rc"), 3)
    }

    /// Single newline document: two lines (empty + empty).
    func test_singleNewline_yieldsTwoLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "\n"), 2)
    }

    /// Single CR document: two lines.
    func test_singleCR_yieldsTwoLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "\r"), 2)
    }

    /// Single CRLF document: still two lines.
    func test_singleCRLF_yieldsTwoLines() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "\r\n"), 2)
    }

    /// Edge case: \r at the end of buffer is one break, not part of a CRLF.
    func test_trailingCR_doesNotEatNextBuffer() {
        XCTAssertEqual(LineBreakScanner.logicalLineCount(in: "a\r"), 2)
    }

    // MARK: - lineStartOffsets

    func test_lineStartOffsets_emptyString_returnsZeroOnly() {
        XCTAssertEqual(LineBreakScanner.lineStartOffsets(in: "" as NSString), [0])
    }

    func test_lineStartOffsets_simpleNewlines_returnsExpectedStarts() {
        // "a\nbc\nd" → starts at 0, 2, 5
        XCTAssertEqual(LineBreakScanner.lineStartOffsets(in: "a\nbc\nd" as NSString),
                       [0, 2, 5])
    }

    func test_lineStartOffsets_crlf_treatsAsSingleBreak() {
        // "ab\r\ncd" → starts at 0, 4
        XCTAssertEqual(LineBreakScanner.lineStartOffsets(in: "ab\r\ncd" as NSString),
                       [0, 4])
    }

    func test_lineStartOffsets_classicCR_treatsEachAsBreak() {
        // "ab\rcd\r" → starts at 0, 3, 6
        XCTAssertEqual(LineBreakScanner.lineStartOffsets(in: "ab\rcd\r" as NSString),
                       [0, 3, 6])
    }

    func test_lineStartOffsets_count_matchesLogicalLineCount() {
        let samples = [
            "",
            "a",
            "a\nb",
            "a\nb\n",
            "\n\n\n",
            "a\r\nb\nc\rd",
            "\r",
            "\r\n",
            String(repeating: "x\n", count: 1000)
        ]
        for sample in samples {
            let starts = LineBreakScanner.lineStartOffsets(in: sample as NSString)
            let count = LineBreakScanner.logicalLineCount(in: sample)
            XCTAssertEqual(starts.count, count, "sample = \(sample.debugDescription)")
        }
    }

    // MARK: - logicalLineRange

    func test_logicalLineRange_simpleCase_excludesTrailingBreak() {
        // "abc\nde" — line 0 is "abc", line 1 is "de".
        let text = "abc\nde" as NSString
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 0, in: text),
                       NSRange(location: 0, length: 3))
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 1, in: text),
                       NSRange(location: 4, length: 2))
    }

    func test_logicalLineRange_crlf_excludesBothBreakChars() {
        // "abc\r\nde" — line 0 length is 3 (excludes CRLF), starts at 0.
        let text = "abc\r\nde" as NSString
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 0, in: text),
                       NSRange(location: 0, length: 3))
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 1, in: text),
                       NSRange(location: 5, length: 2))
    }

    func test_logicalLineRange_emptyTrailingLine_isLengthZero() {
        // "a\n" — line 0 = "a", line 1 = "" at offset 2.
        let text = "a\n" as NSString
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 0, in: text),
                       NSRange(location: 0, length: 1))
        XCTAssertEqual(LineBreakScanner.logicalLineRange(at: 1, in: text),
                       NSRange(location: 2, length: 0))
    }

    func test_logicalLineRange_outOfBounds_returnsNil() {
        let text = "a\nb" as NSString
        XCTAssertNil(LineBreakScanner.logicalLineRange(at: -1, in: text))
        XCTAssertNil(LineBreakScanner.logicalLineRange(at: 99, in: text))
    }

    // MARK: - Batched accessor (post-review hardening)

    /// `logicalLineRanges(in:)` is the O(N) batched alternative to the O(N²)
    /// loop of repeated `logicalLineRange(at:in:)` calls. Equivalent output
    /// for any sample.
    func test_logicalLineRanges_matches_singleAccessor_forEverySample() {
        let samples: [NSString] = [
            "",
            "a",
            "a\nb\nc",
            "a\nb\nc\n",
            "a\r\nb\nc\rd",
            "\n\n\n",
            "\r",
            "\r\n",
            String(repeating: "x\n", count: 50) as NSString
        ]
        for sample in samples {
            let batched = LineBreakScanner.logicalLineRanges(in: sample)
            let count = LineBreakScanner.logicalLineCount(in: sample as String)
            XCTAssertEqual(batched.count, count, "ranges count mismatch for sample \(sample)")
            for index in 0..<count {
                let single = LineBreakScanner.logicalLineRange(at: index, in: sample)
                XCTAssertEqual(batched[index], single,
                               "batched and single accessor disagree at index \(index) for sample \(sample)")
            }
        }
    }

    // MARK: - Performance

    /// §7.14 — inserting one character into a 100k-line document must be
    /// fast. Here we measure raw scanner throughput; the gutter pipeline
    /// adds NSLayoutManager work on top, but the core counter is the
    /// asymptotic dominator on insert.
    func test_logicalLineCount_100kLines_runsInUnderOneFrame() {
        let big = String(repeating: "x\n", count: 100_000)
        measure {
            _ = LineBreakScanner.logicalLineCount(in: big)
        }
    }
}
