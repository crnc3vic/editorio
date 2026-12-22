//
//  LargeFileOpenPerfTests.swift
//  EditorioTests
//
//  Performance regression suite for the large-file open path
//  (Don Quixote.md — 2.1 MB / ~37 k lines). Covers the three QA-flagged
//  blockers fixed on 2026-05-19:
//
//    1. `allowsNonContiguousLayout = true` (viewport-only layout).
//    2. `LineLayout.totalHeight` is a getter — never forces full layout.
//    3. `displayContent` takes a viewport-first fast path above
//       `largeFileHighlightThreshold`, deferring per-token coloring to
//       the async viewport pass.
//
//  Budget (Debug build, M-series Mac): the synchronous portion of
//  `displayContent` for a 2.1 MB markdown file must complete in
//  well under 200 ms. We assert 500 ms to leave headroom for slower
//  CI hardware while still catching any regression that reintroduces
//  full-document layout or full-document tokenization on load.
//

import XCTest
import AppKit
@testable import Editorio

final class LargeFileOpenPerfTests: XCTestCase {

    private var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = sut.view
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Synthetic 2 MB / 37 k-line input

    /// Builds a Don-Quixote-shaped markdown input without depending on
    /// the on-disk fixture. Roughly 2.1 MB and ~37 k lines, which puts
    /// the document well above `largeFileHighlightThreshold` (100 KB)
    /// and into the regression range that previously caused a 5-15 s
    /// freeze on open.
    private func buildLargeMarkdown() -> String {
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. " +
                   "Quixote rode through La Mancha with Sancho at his side."
        let block = (1...370).map { "\($0). \(line)" }.joined(separator: "\n")
        return (1...100).map { "## Chapter \($0)\n\n\(block)" }
            .joined(separator: "\n\n")
    }

    // MARK: - Synchronous open budget

    func test_displayContent_2MBMarkdown_synchronousBudget_isUnder500ms() throws {
        try PerfBudget.skipUnlessEnforced()
        let big = buildLargeMarkdown()
        XCTAssertGreaterThan((big as NSString).length,
                              SourceViewController.largeFileHighlightThreshold,
                              "Fixture must exceed the large-file threshold to exercise the fast path")

        let start = CFAbsoluteTimeGetCurrent()
        sut.displayContent(big)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // The synchronous portion is the user-visible freeze. Anything
        // above ~500 ms in Debug indicates a regression that reintroduced
        // full-document layout or full-document tokenization on load.
        XCTAssertLessThan(elapsed, 0.5,
                          "displayContent for 2 MB markdown must return in well under 500 ms (was \(Int(elapsed * 1000)) ms)")
    }

    func test_displayContent_largeFile_takesDeferredHighlightPath() {
        let big = buildLargeMarkdown()
        sut.displayContent(big)

        // Above the threshold, displayContent now activates the
        // EditorTextView-backed `LargeFileEditorView`. The legacy
        // NSTextView storage is intentionally not populated on the
        // large-file path; the content lives in the EditorTextView's text
        // content storage. Assert that the active large-file editor
        // received the content and that the controller is in the
        // large-file mode.
        XCTAssertTrue(sut.isUsingLargeFileEditor,
                      "Large file must take the EditorTextView fast path")
        guard let editor = sut.largeFileEditor else {
            return XCTFail("LargeFileEditor must be activated for large files")
        }
        XCTAssertGreaterThan(editor.text.count, 200,
                             "LargeFileEditor must contain the loaded markdown")
    }

    // MARK: - LineLayout.totalHeight must be O(1)

    func test_lineLayoutTotalHeight_doesNotForceFullLayout_onLargeDocument() throws {
        try PerfBudget.skipUnlessEnforced()
        let big = buildLargeMarkdown()
        sut.displayContent(big)

        // Drain the deferred gutter sync queued by displayContent so we
        // isolate the property access we want to measure.
        let drain = expectation(description: "drain main queue")
        DispatchQueue.main.async { drain.fulfill() }
        wait(for: [drain], timeout: 1.0)

        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<1000 {
            _ = sut.lineLayout.totalHeight
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        // 1000 calls must complete in well under 100 ms — i.e. each
        // call is O(1) and never forces full-document layout.
        XCTAssertLessThan(elapsed, 0.1,
                          "totalHeight must be O(1) — 1000 calls took \(Int(elapsed * 1000)) ms")
    }

    // MARK: - allowsNonContiguousLayout contract

    func test_layoutManager_runsInNonContiguousLayoutMode() {
        XCTAssertTrue(sut.textView.layoutManager?.allowsNonContiguousLayout ?? false,
                      "Editor must run with allowsNonContiguousLayout = true (viewport-only layout)")
    }

    // MARK: - 4th-regression hardening: setZoom must NOT do full-document highlight on large files

    /// Regression guard for the catastrophic synchronous highlight that
    /// fired from `viewDidAppear → applyPersistedZoom → setZoom` on
    /// every open. The legacy NSTextView highlight path runs the
    /// JavaScriptCore-backed Highlightr over `currentContent`; for a
    /// multi-MB document this freezes the main thread for many seconds
    /// (and is multi-minute / OOM on multi-hundred-MB inputs). The fix
    /// gates the path on `!isUsingLargeFileEditor && length <=
    /// largeFileHighlightThreshold` — verified here by asserting that
    /// changing the zoom on a large document returns within a tight
    /// budget. A regression that re-introduces the synchronous
    /// full-document highlight will turn this red immediately.
    func test_setZoom_onLargeDocument_doesNotBlockMainThread() throws {
        try PerfBudget.skipUnlessEnforced()
        let big = buildLargeMarkdown()
        sut.displayContent(big)

        // Drain any deferred work scheduled by displayContent.
        let drain = expectation(description: "drain main queue")
        DispatchQueue.main.async { drain.fulfill() }
        wait(for: [drain], timeout: 1.0)

        // `setZoom` is called from `applyPersistedZoom` on every
        // viewDidAppear. Simulate that hot path by triggering a zoom
        // change. The synchronous portion must complete in well under
        // the synchronous-open budget — anything above 500 ms is a
        // regression that re-introduced the full-document highlight.
        let start = CFAbsoluteTimeGetCurrent()
        sut.zoomIn()
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertLessThan(elapsed, 0.5,
                          "setZoom on a large document must not run synchronous full-document highlight (was \(Int(elapsed * 1000)) ms)")
    }

    // MARK: - Real-world fixture: Don Quixote.md

    /// Loads the real 2.1 MB / ~37 k-line Don Quixote markdown that QA
    /// flagged as the canonical "large file" reproducer and asserts the
    /// synchronous open is fast. The fixture lives outside the repo:
    /// point `EDITORIO_DON_QUIXOTE_FIXTURE` at a local copy (the public
    /// domain Project Gutenberg text, converted to Markdown). The test is
    /// skipped when it isn't set so the suite stays green on CI.
    func test_displayContent_realDonQuixote_synchronousBudget_isUnder500ms() throws {
        try PerfBudget.skipUnlessEnforced()
        guard let fixturePath = ProcessInfo.processInfo.environment["EDITORIO_DON_QUIXOTE_FIXTURE"],
              FileManager.default.fileExists(atPath: fixturePath) else {
            throw XCTSkip("Set EDITORIO_DON_QUIXOTE_FIXTURE to run this test")
        }
        let big = try String(contentsOfFile: fixturePath, encoding: .utf8)
        XCTAssertGreaterThan((big as NSString).length, 1_000_000,
                              "Fixture should be at least 1 MB")

        let start = CFAbsoluteTimeGetCurrent()
        sut.displayContent(big)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertLessThan(elapsed, 0.5,
                          "displayContent for Don Quixote.md must return in well under 500 ms (was \(Int(elapsed * 1000)) ms)")
        print("[perf] Don Quixote.md displayContent synchronous: \(Int(elapsed * 1000)) ms")
    }
}
