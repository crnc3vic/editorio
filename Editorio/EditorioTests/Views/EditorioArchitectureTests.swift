//
//  EditorioArchitectureTests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Acceptance suite for the editor architecture's funnel,
//  paste, and gutter-coupling rules. These are the user-visible bugs
//  the architecture is fixing:
//   - 10,000-line paste latency
//   - Line numbers stuck at 1 after repeated pastes
//   - Text overflow into the gutter by 3-5 px
//

import XCTest
@testable import Editorio

@MainActor
final class EditorioArchitectureTests: XCTestCase {

    // MARK: - Helpers

    /// Build a SourceViewController with a fresh document, force the
    /// view to load, and adopt the document's storage.
    private func makeController(initialContent: String = "") -> (controller: SourceViewController, document: MarkdownDocument) {
        let controller = SourceViewController()
        _ = controller.view  // force loadView
        let document = MarkdownDocument()
        document.applyReplaceAll(initialContent)
        controller.adoptDocument(document)
        return (controller, document)
    }

    // MARK: - Test 1 — funnel correctness: paste calls funnel exactly once

    func test_pasteIncrementsFunnelCounterByOne() {
        let (controller, _) = makeController(initialContent: "")
        let before = SourceViewController.pasteFunnelInvocationCount
        let pasted = String(repeating: "line\n", count: 10_000)
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        let after = SourceViewController.pasteFunnelInvocationCount
        XCTAssertEqual(after - before, 1, "Paste should increment funnel counter by exactly 1")
    }

    // MARK: - Test 2 — line index correctness after large paste

    func test_lineIndexMatchesScannerAfterLargePaste() {
        let (controller, document) = makeController(initialContent: "")
        let pasted = String(repeating: "line\n", count: 10_000)
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        let expected = LineBreakScanner.logicalLineCount(in: document.markdownContent as NSString)
        XCTAssertEqual(document.lineIndex.lineCount, expected,
                       "Document.lineIndex.lineCount must match LineBreakScanner exactly after paste")
        // Also assert controller-side line index.
        XCTAssertEqual(controller.lineIndex.lineCount, expected,
                       "Controller.lineIndex.lineCount must match LineBreakScanner exactly after paste")
    }

    // MARK: - Test 3 — user's exact reproducer (paste long line 10×)

    func test_pasteSameBlockTenTimesProducesMonotonicLineCount() {
        let (controller, document) = makeController(initialContent: "")
        let oneLine = String(repeating: "x", count: 200) + "\n"
        // Initial paste — one long line.
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: oneLine))
        // Paste the same block 10 more times at the end.
        for _ in 0..<10 {
            let endLoc = (document.markdownContent as NSString).length
            controller.applyPasteEdit(.init(range: NSRange(location: endLoc, length: 0),
                                            replacement: oneLine))
        }
        // 11 lines + 1 trailing empty line = 12 (per LineBreakScanner semantics)
        let expected = LineBreakScanner.logicalLineCount(in: document.markdownContent as NSString)
        XCTAssertEqual(document.lineIndex.lineCount, expected)
        XCTAssertEqual(controller.lineIndex.lineCount, expected)
    }

    // MARK: - Test 4 — mixed-EOL paste

    func test_mixedEOLPasteMatchesScanner() {
        let (controller, document) = makeController(initialContent: "")
        let pasted = "a\nb\r\nc\rd"
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        let expected = LineBreakScanner.logicalLineCount(in: document.markdownContent as NSString)
        XCTAssertEqual(document.lineIndex.lineCount, expected)
        XCTAssertEqual(controller.lineIndex.lineCount, expected)
    }

    // MARK: - Test 5 — lineFragmentPadding is 0

    func test_lineFragmentPaddingIsZero() {
        let (controller, _) = makeController(initialContent: "")
        XCTAssertEqual(controller.textView.textContainer?.lineFragmentPadding, 0,
                       "lineFragmentPadding must be 0 (custom gutter owns the inset)")
    }

    // MARK: - Test 6 — textContainerInset.width tracks gutter width

    func test_textContainerInsetTracksGutterWidth() {
        let (controller, _) = makeController(initialContent: "")
        let inset = controller.textView.textContainerInset.width
        let expected = controller.leadingLineSpacing
        XCTAssertEqual(inset, expected, accuracy: 0.5,
                       "textContainerInset.width must equal leadingLineSpacing (gutterWidth + textGutterPad)")
    }

    // MARK: - Test 7 — initial paint correctness on a fresh document

    func test_initialPaintHasCorrectInset() {
        // No content; controller fresh from makeController.
        let (controller, _) = makeController(initialContent: "")
        let initialInset = controller.textView.textContainerInset.width
        let pad = EditorMetrics.textGutterPad
        let expected = SourceViewController.initialGutterWidth + pad
        XCTAssertGreaterThanOrEqual(initialInset, expected - 0.5,
                                    "Initial inset must already be >= initialGutterWidth + textGutterPad")
    }

    // MARK: - Test 8 — gutter widens at digit boundaries

    func test_gutterWidensAcrossDigitBoundaries() {
        let (controller, _) = makeController(initialContent: "")
        let pasted9 = String(repeating: "x\n", count: 8) + "x"
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted9))
        let nineWidth = controller.gutterCanvas?.widthForCurrentLineCount ?? 0

        let (controller2, _) = makeController(initialContent: "")
        let pasted10 = String(repeating: "x\n", count: 9) + "x"
        controller2.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                         replacement: pasted10))
        let tenWidth = controller2.gutterCanvas?.widthForCurrentLineCount ?? 0
        // Two-digit widths should be >= one-digit widths (monospace fonts
        // give equal width per digit, plus our minimum-2-digits floor is
        // already in widthForCurrentLineCount).
        XCTAssertGreaterThanOrEqual(tenWidth, nineWidth)
    }

    // MARK: - Test 9 — funnel returns from a 10k-line paste in < 1s on Debug

    /// Performance budget. Release target is < 16 ms; Debug is permitted
    /// up to ~10×. Asserts
    /// "didn't freeze" — the hard < 16 ms gate runs only on Release.
    func test_pasteReturnsQuicklyEvenOnDebug() throws {
        try PerfBudget.skipUnlessEnforced()
        let (controller, _) = makeController(initialContent: "")
        let pasted = String(repeating: "line\n", count: 10_000)
        let start = CFAbsoluteTimeGetCurrent()
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        // Debug-friendly threshold (1s). On Release this completes in
        // single-digit ms.
        XCTAssertLessThan(elapsed, 1000,
                          "10k-line paste returned in \(elapsed) ms — funnel is too slow")
    }

    // MARK: - Test 10 — controller-side funnel (no document)

    func test_controllerSideFunnelStillWorks() {
        let controller = SourceViewController()
        _ = controller.view
        let pasted = String(repeating: "line\n", count: 1000)
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        let expected = LineBreakScanner.logicalLineCount(in: controller.textView.string as NSString)
        XCTAssertEqual(controller.lineIndex.lineCount, expected)
    }

    // MARK: - Test 11 — combined regression bridge

    func test_combinedReproducerStaysCoherent() {
        let (controller, document) = makeController(initialContent: "")
        let block = String(repeating: "line\n", count: 1000)
        // Initial paste of 1000 lines.
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: block))
        // 10 more pastes at the end.
        for _ in 0..<10 {
            let endLoc = (document.markdownContent as NSString).length
            controller.applyPasteEdit(.init(range: NSRange(location: endLoc, length: 0),
                                            replacement: block))
        }
        let scanner = LineBreakScanner.logicalLineCount(in: document.markdownContent as NSString)
        XCTAssertEqual(document.lineIndex.lineCount, scanner,
                       "lineIndex.lineCount must equal scanner count after 11 pastes")
        XCTAssertEqual(controller.lineIndex.lineCount, scanner)
        // Inset should still be coupled.
        let inset = controller.textView.textContainerInset.width
        XCTAssertEqual(inset, controller.leadingLineSpacing, accuracy: 0.5)
    }

    // MARK: - Test 12 — every glyph in a bulk paste has an explicit foreground color

    /// Regression catch — earlier `applyClearForeground` removed the
    /// `.foregroundColor` attribute on bulk-paste regions, leaving runs
    /// without an explicit color. AppKit's renderer falls back to
    /// `NSColor.textColor` (system default — black in light appearance,
    /// white in dark) for those runs, producing the user-reported
    /// "some white some black" mixed-color paste. The architecture now
    /// always sets `.foregroundColor = theme.textColor` over the paste
    /// scope; per-token highlighter overrides land on top.
    func test_bulkPasteAssignsExplicitForegroundColorToEveryRun() {
        let (controller, _) = makeController(initialContent: "")
        let pasted = String(repeating: "line\n", count: 10_000)
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        guard let storage = controller.textView.textStorage, storage.length > 0 else {
            XCTFail("Text storage missing or empty after paste")
            return
        }
        let fullRange = NSRange(location: 0, length: storage.length)
        var runsMissingColor = 0
        storage.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, _, _ in
            if value as? NSColor == nil { runsMissingColor += 1 }
        }
        XCTAssertEqual(
            runsMissingColor, 0,
            "Bulk paste left \(runsMissingColor) run(s) without an explicit .foregroundColor — would render in NSColor.textColor"
        )
    }

    // MARK: - Test 14 — gutter / inset coupling holds across digit-boundary edits
    //
    // Regression for the user-reported "first letter of content swallowed
    // by the gutter when line numbers cross into 3 digits". Earlier
    // `leadingLineSpacing` read `gutterView.frame.width`, which can lag
    // the constraint constant inside the textDidChange CATransaction.
    // The fix routes through `gutterWidthConstraint.constant` (target
    // width, set synchronously) so the inset always matches the gutter
    // even on the very same frame the digit boundary is crossed.

    func test_insetTracksGutterAcrossDigitBoundary99to100() {
        let (controller, _) = makeController(initialContent: "")
        // 99-line document — 2-digit gutter.
        let small = String(repeating: "x\n", count: 98) + "x"
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: small))
        let inset99 = controller.textView.textContainerInset.width
        let lead99 = controller.leadingLineSpacing
        XCTAssertEqual(inset99, lead99, accuracy: 0.5,
                       "After 99-line paste: textContainerInset.width must equal leadingLineSpacing")
        // Append one more line — crosses 99 → 100, gutter MAY widen.
        controller.applyPasteEdit(.init(range: NSRange(location: small.count, length: 0),
                                        replacement: "\nx"))
        let inset100 = controller.textView.textContainerInset.width
        let lead100 = controller.leadingLineSpacing
        XCTAssertEqual(inset100, lead100, accuracy: 0.5,
                       "After 100-line paste: textContainerInset.width must equal leadingLineSpacing — content must not be hidden under the gutter")
        // The inset must never DECREASE across an append-only edit —
        // shrinking would leave previously-correctly-placed glyphs
        // overdrawing the gutter.
        XCTAssertGreaterThanOrEqual(inset100, inset99 - 0.5,
                                    "Inset must not shrink when appending content — would clip first glyph")
    }

    func test_insetTracksGutterAcrossDigitBoundary999to1000() {
        let (controller, _) = makeController(initialContent: "")
        let nineNineNine = String(repeating: "x\n", count: 998) + "x"
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: nineNineNine))
        let inset999 = controller.textView.textContainerInset.width
        let lead999 = controller.leadingLineSpacing
        XCTAssertEqual(inset999, lead999, accuracy: 0.5,
                       "After 999-line paste: textContainerInset.width must equal leadingLineSpacing")
        // Cross into 4 digits.
        controller.applyPasteEdit(.init(range: NSRange(location: nineNineNine.count, length: 0),
                                        replacement: "\nx"))
        let inset1000 = controller.textView.textContainerInset.width
        let lead1000 = controller.leadingLineSpacing
        XCTAssertEqual(inset1000, lead1000, accuracy: 0.5,
                       "After 1000-line paste: textContainerInset.width must equal leadingLineSpacing")
        // Gutter must have widened (or stayed the same) — never shrunk.
        XCTAssertGreaterThanOrEqual(inset1000, inset999 - 0.5,
                                    "Inset must not shrink when crossing 999 → 1000")
    }

    // MARK: - Test 15 — small paste also assigns explicit foreground color

    func test_smallPasteAssignsExplicitForegroundColorToEveryRun() {
        let (controller, _) = makeController(initialContent: "")
        let pasted = "hello\nworld\n"
        controller.applyPasteEdit(.init(range: NSRange(location: 0, length: 0),
                                        replacement: pasted))
        guard let storage = controller.textView.textStorage, storage.length > 0 else {
            XCTFail("Text storage missing or empty after paste")
            return
        }
        let fullRange = NSRange(location: 0, length: storage.length)
        var runsMissingColor = 0
        storage.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, _, _ in
            if value as? NSColor == nil { runsMissingColor += 1 }
        }
        XCTAssertEqual(
            runsMissingColor, 0,
            "Small paste left \(runsMissingColor) run(s) without an explicit .foregroundColor"
        )
    }
}
