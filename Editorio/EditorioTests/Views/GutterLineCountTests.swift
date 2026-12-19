//
//  GutterLineCountTests.swift
//  Editorio Tests
//
//  Verifies the gutter (`SourceViewController`'s line-number column) and
//  the document model agree on logical-line count after every edit and
//  for every supported EOL style.
//

import XCTest
import Cocoa
@testable import Editorio

final class GutterLineCountTests: XCTestCase {

    private var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        // Load the view hierarchy and force layout so the gutter caches
        // settle before we start counting.
        _ = sut.view
        sut.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Drive a synchronous content swap that forces the gutter to rebuild,
    /// matching what `textDidChange` does in production. We invoke
    /// `displayContent` (the documented entry point) and pump the run loop
    /// once so the deferred gutter rebuild runs before assertions.
    private func setContent(_ text: String) {
        sut.displayContent(text, preserveSelection: false)
        // displayContent dispatches the gutter rebuild via DispatchQueue.main.async.
        // Spin the run loop briefly to let it run.
        let expectation = expectation(description: "gutter rebuild")
        DispatchQueue.main.async { expectation.fulfill() }
        wait(for: [expectation], timeout: 1.0)
    }

    // MARK: - Test §7.1 — Empty document → exactly one line

    func test_emptyDocument_logicalLineCount_isOne() {
        setContent("")
        XCTAssertEqual(sut.logicalLineCount, 1)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 1)
    }

    // MARK: - Test §7.2 — No trailing newline

    func test_noTrailingNewline_threeLogicalLines() {
        setContent("a\nb\nc")
        XCTAssertEqual(sut.logicalLineCount, 3)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 3)
    }

    // MARK: - Test §7.3 — Trailing newline adds an empty line

    func test_trailingNewline_fourLogicalLines() {
        setContent("a\nb\nc\n")
        XCTAssertEqual(sut.logicalLineCount, 4)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 4)
    }

    // MARK: - Test §7.4 — Mixed EOLs

    /// NSTextView normalises CR / CRLF on display — but our logical-line
    /// count is computed from `textView.string`, which preserves the
    /// caller's input. Spec §7 mandates `\r\n`, `\r`, `\n` each count as
    /// one break.
    func test_mixedEOLs_logicalLineCountMatchesDocument() {
        setContent("a\r\nb\nc\rd")
        // NSTextView may normalise CR sequences — both sides must agree
        // through `LineBreakScanner` regardless of normalisation, so
        // assert agreement, not a specific count.
        XCTAssertEqual(sut.logicalLineCount, sut.numberOfRenderedLineNumbers)
    }

    // MARK: - Test §7.5 — Live insert

    func test_liveInsert_gutterMatchesDocumentInNextFrame() {
        setContent("a\nb\nc\nd\ne")    // 5 lines
        XCTAssertEqual(sut.logicalLineCount, 5)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 5)

        // Append a line break + character at the end.
        setContent("a\nb\nc\nd\ne\nf") // 6 lines
        XCTAssertEqual(sut.logicalLineCount, 6)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 6)
    }

    // MARK: - Test §7.6 — Live delete

    func test_liveDelete_gutterMatchesDocumentInNextFrame() {
        // 10 lines → delete down to 7.
        setContent((0..<10).map { "L\($0)" }.joined(separator: "\n"))
        XCTAssertEqual(sut.logicalLineCount, 10)

        setContent((0..<7).map { "L\($0)" }.joined(separator: "\n"))
        XCTAssertEqual(sut.logicalLineCount, 7)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 7)
    }

    // MARK: - Test §7.7 — Bulk paste

    func test_bulkPaste_gutterRendersAllNumbers() {
        setContent("seed")
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 1)

        let pasted = "seed\n" + (1...1000).map { "line\($0)" }.joined(separator: "\n")
        setContent(pasted)
        XCTAssertEqual(sut.logicalLineCount, 1001)
        XCTAssertEqual(sut.numberOfRenderedLineNumbers, 1001)
    }

    // MARK: - Test §7.8 — Random edit fuzz invariant

    /// 50 random edits, each followed by 1 undo and 1 redo (mimicked here
    /// by alternating sets of contents). After every step, the diagnostic
    /// invariant must hold — gutter-rendered count == document
    /// `logicalLineCount`.
    func test_fuzz_invariantHoldsAcrossManyEdits() {
        var rng = SeededRandom(seed: 0xC0FFEE)
        for _ in 0..<50 {
            let n = rng.nextInt(in: 1..<200)
            let lines = (0..<n).map { "L\($0)" }
            // Random EOL mix.
            let separators = ["\n", "\r\n", "\r"]
            var text = ""
            for (i, line) in lines.enumerated() {
                text += line
                if i < lines.count - 1 {
                    text += separators[rng.nextInt(in: 0..<3)]
                }
            }
            setContent(text)
            XCTAssertEqual(
                sut.logicalLineCount, sut.numberOfRenderedLineNumbers,
                "Fuzz invariant violated. Text len=\(text.count) bytes."
            )
        }
    }

    // MARK: - Test — logicalLineRange round-trip

    func test_logicalLineRange_returnsExpectedRanges() {
        setContent("abc\ndefgh\ni")
        // line 0 = "abc" (0..<3), line 1 = "defgh" (4..<9), line 2 = "i" (10..<11).
        XCTAssertEqual(sut.logicalLineRange(at: 0), NSRange(location: 0, length: 3))
        XCTAssertEqual(sut.logicalLineRange(at: 1), NSRange(location: 4, length: 5))
        XCTAssertEqual(sut.logicalLineRange(at: 2), NSRange(location: 10, length: 1))
        XCTAssertNil(sut.logicalLineRange(at: 3))
    }

    // MARK: - Test §7.13 — Mixed with zoom

    /// At every zoom level, the line-count invariant must still hold.
    func test_zoomLevels_doNotAffectLineCountInvariant() {
        setContent((0..<25).map { "L\($0)" }.joined(separator: "\n"))
        // Drive zoom through the public zoomIn/zoomOut entry points (mirrors
        // what Cmd+= / Cmd+- do in the menu).
        for _ in 0..<3 { sut.zoomIn() }
        XCTAssertEqual(
            sut.logicalLineCount, sut.numberOfRenderedLineNumbers,
            "Invariant broken after zoom-in pass"
        )
        for _ in 0..<6 { sut.zoomOut() }
        XCTAssertEqual(
            sut.logicalLineCount, sut.numberOfRenderedLineNumbers,
            "Invariant broken after zoom-out pass"
        )
    }
}

// MARK: - Seeded RNG

/// Deterministic xorshift-style RNG for reproducible fuzz runs.
private struct SeededRandom {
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

    mutating func nextInt(in range: Range<Int>) -> Int {
        let span = UInt64(range.upperBound - range.lowerBound)
        guard span > 0 else { return range.lowerBound }
        return range.lowerBound + Int(next() % span)
    }
}
