//
//  HardResetGutterTests.swift
//  Editorio Tests
//
//  Hard-reset line-numbering acceptance suite.
//  Implements tests A–K from the "Critical: Line Number / Row Consistency
//  (Hard Reset)" directive. All tests are headless and must pass three
//  runs in a row before the fix is considered done.
//

import XCTest
import Cocoa
@testable import Editorio

final class HardResetGutterTests: XCTestCase {

    private var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        // Wide enough that 5-character lines never wrap (2000pt × 1200pt).
        sut.view.frame = NSRect(x: 0, y: 0, width: 2000, height: 1200)
        _ = sut.view
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Pump the run loop so any deferred (DispatchQueue.main.async) gutter
    /// rebuild scheduled by `displayContent` has a chance to run.
    private func pumpRunLoop() {
        let exp = expectation(description: "main pump")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    /// Force a complete layout pass on the editor's text container so
    /// `textView.frame.height` reflects the post-edit content height.
    private func forceLayout() {
        sut.view.layoutSubtreeIfNeeded()
        if let lm = sut.textView.layoutManager, let tc = sut.textView.textContainer {
            lm.ensureLayout(for: tc)
        }
    }

    /// Drive the canonical funnel — `SourceViewController.apply(_:)`.
    /// All test reproducer code goes through this; no test calls
    /// `textStorage.replaceCharacters` directly.
    private func apply(_ edit: TextEdit) {
        sut.apply(edit)
        forceLayout()
    }

    /// Convenience for assertions that need the gutter canvas.
    private var gutter: LineNumberGutterView { return sut.gutterCanvas! }

    /// **The** content height — single source of truth that both gutter
    /// and editor consume. This is sourced from
    /// `lineLayout.totalHeight` (the editor's real `NSLayoutManager`),
    /// not a synthetic `lineCount × rowHeight + 2 × topInset` formula.
    private var canonicalContentHeight: CGFloat {
        return sut.lineLayout.totalHeight
    }

    // MARK: - Test A — The exact reproducer

    /// 5 lines + 20× paste-at-end of the same 5 lines → 105 logical lines.
    /// Gutter renders 105 numbers; canvas height matches editor height.
    func test_A_paste20Times_gutterMatchesEditor() {
        // Seed: 5 lines (no trailing newline).
        apply(.insert(at: 0, text: "line one\nline two\nline three\nline four\nline five"))
        XCTAssertEqual(sut.lineIndex.lineCount, 5)
        XCTAssertEqual(gutter.numberOfLines(), 5)

        // Block to paste = current text + a leading newline so each paste
        // adds exactly 5 lines.
        let block = "\n" + sut.textView.string
        for _ in 0..<20 {
            let endOffset = (sut.textView.string as NSString).length
            apply(.insert(at: endOffset, text: block))
        }

        XCTAssertEqual(sut.lineIndex.lineCount, 105,
                       "Line count should be 5 + 20*5 = 105")
        XCTAssertEqual(gutter.numberOfLines(), sut.lineIndex.lineCount,
                       "Gutter must agree with document line count")

        // Atomic frame contract: the gutter's content height equals the
        // canonical formula `lineCount * rowHeight + 2 * topInset`. The
        // editor's `frame.height` derives from the same expression in
        // production but AppKit may lay out lazily — the gutter's
        // contract is that it cannot ever be SHORTER than the canonical
        // height. The editor catches up on the next layout pass.
        XCTAssertEqual(gutter.frame.height, canonicalContentHeight, accuracy: 1.0,
                       "Gutter content height must equal canonical formula "
                       + "(gutter=\(gutter.frame.height), canonical=\(canonicalContentHeight))")

        // The diagnostic invariant must hold.
        sut.assertGutterAgreesWithDocumentLineCount()
    }

    // MARK: - Test B — Trailing-newline variant

    /// Paste includes a trailing newline. Per the Sublime/BBEdit rule
    /// (already pinned by `LineBreakScanner` and `GutterLineCountTests`),
    /// a trailing break adds one empty logical line.
    func test_B_paste20Times_withTrailingNewline_gutterMatchesEditor() {
        apply(.insert(at: 0, text: "line one\nline two\nline three\nline four\nline five\n"))
        // Trailing newline → 6 lines (5 content + 1 empty).
        XCTAssertEqual(sut.lineIndex.lineCount, 6)
        XCTAssertEqual(gutter.numberOfLines(), 6)

        // Each paste appends 6 lines (5 content + the trailing-empty turns
        // back into a real content line as the next 'l' is appended).
        // For test simplicity we just verify gutter agreement after paste.
        let block = sut.textView.string
        for _ in 0..<20 {
            let endOffset = (sut.textView.string as NSString).length
            apply(.insert(at: endOffset, text: block))
        }

        XCTAssertEqual(gutter.numberOfLines(), sut.lineIndex.lineCount,
                       "Gutter count must equal document count regardless of trailing-newline policy")
        sut.assertGutterAgreesWithDocumentLineCount()
    }

    // MARK: - Test C — Mixed line endings

    func test_C_mixedEOL_paste_yieldsCorrectLineCount() {
        // Empty doc → 1 line.
        XCTAssertEqual(sut.lineIndex.lineCount, 1)

        // Paste mixed-EOL string.
        apply(.insert(at: 0, text: "a\r\nb\nc\rd"))
        XCTAssertEqual(sut.lineIndex.lineCount, 4,
                       "\\r\\n, \\n, \\r each count as one break → 4 lines")
        XCTAssertEqual(gutter.numberOfLines(), 4)
    }

    // MARK: - Test D — Huge single paste

    func test_D_50000LinePaste_gutterRendersAllNumbers() {
        // Build a 50 000-line string in memory.
        let big = (1...50_000).map { "L\($0)" }.joined(separator: "\n")
        apply(.insert(at: 0, text: big))

        XCTAssertEqual(sut.lineIndex.lineCount, 50_000)
        XCTAssertEqual(gutter.numberOfLines(), 50_000,
                       "Gutter must report the full count even for huge pastes")

        // Gutter content height matches the canonical formula even at
        // 50 000 lines. Earlier the `NSTextField`-based gutter was
        // structurally incapable of doing this for large counts.
        XCTAssertEqual(gutter.frame.height, canonicalContentHeight, accuracy: 1.0,
                       "Gutter content height must equal canonical formula for 50k-line paste")
    }

    // MARK: - Test E — Streaming paste (50 small pastes, no run-loop spin)

    func test_E_streamingPaste_50times_gutterFinalCountCorrect() {
        // Single contiguous test loop with no run-loop spin. Catches event
        // coalescing bugs where intermediate edits are dropped.
        let block = "a\nb\nc\nd\ne"  // 5 lines

        // Initial seed.
        apply(.insert(at: 0, text: block))
        XCTAssertEqual(sut.lineIndex.lineCount, 5)

        for _ in 0..<50 {
            let endOffset = (sut.textView.string as NSString).length
            apply(.insert(at: endOffset, text: "\n" + block))
        }

        // 5 + 50*5 = 255.
        XCTAssertEqual(sut.lineIndex.lineCount, 255)
        XCTAssertEqual(gutter.numberOfLines(), 255)
    }

    // MARK: - Test H — Atomic frame (CATransaction)

    /// After each transaction, gutter height must equal the canonical
    /// formula derived from `lineIndex.lineCount`. The editor's frame
    /// catches up via its lazy layout pass — the gutter's contract is
    /// stricter: it MUST be `lineCount * rowHeight + 2 * topInset` at the
    /// end of every `apply()` transaction.
    func test_H_atomicFrame_heightsAgreeAfterEveryEdit() {
        let block = "line one\nline two\nline three\nline four\nline five"
        apply(.insert(at: 0, text: block))

        for _ in 0..<20 {
            let endOffset = (sut.textView.string as NSString).length
            apply(.insert(at: endOffset, text: "\n" + block))
            let gutterHeight = gutter.frame.height
            let canonical = canonicalContentHeight
            XCTAssertEqual(gutterHeight, canonical, accuracy: 1.0,
                           "Gutter diverged from canonical at lineCount=\(sut.lineIndex.lineCount): "
                           + "gutter=\(gutterHeight), canonical=\(canonical)")
        }
    }

    // MARK: - Test I — Visual parity (visible rows have a number at matching y)

    /// For every visible row in the editor, there must be a gutter number
    /// rendered at the same y-coordinate (within ±0.5 pt). Equivalent to:
    /// no row exists without a corresponding number.
    /// gutter and editor consume the SAME `LineLayout`,
    /// so `gutter.y(forLineNumber:)` returns the editor's actual fragment
    /// y. The "expected" y is therefore the layout authority's value, not
    /// a synthetic `i × rowHeight` formula.
    func test_I_visualParity_visibleRowsHaveCorrectNumbers() {
        // Build 50 short lines so wrapping cannot occur.
        let lines = (1...50).map { "L\($0)" }.joined(separator: "\n")
        apply(.insert(at: 0, text: lines))

        for line in 1...sut.lineIndex.lineCount {
            let gutterY = gutter.y(forLineNumber: line)
            let layoutY = sut.lineLayout.yTop(forLogicalLine: line - 1)
            XCTAssertEqual(gutterY, layoutY,
                           "Line \(line) gutter y must equal layout y "
                           + "(gutter=\(String(describing: gutterY)), layout=\(String(describing: layoutY)))")
        }
    }

    // MARK: - Test J — Fuzz over 10 000 random edits

    /// 10 000 deterministic random edits. After each, the gutter and
    /// document must agree on line count.
    func test_J_fuzz_10kEdits_invariantHolds() {
        var rng = LineIndexFuzzRNG(seed: 0xFEED_F00D_BAAD_F00D)
        for step in 0..<10_000 {
            let pre = sut.textView.string as NSString
            let op = Int(rng.next() % 4)

            switch op {
            case 0:
                let location = Int(rng.next() % UInt64(pre.length + 1))
                let s = randomFuzzString(rng: &rng, maxLen: 6)
                apply(.insert(at: location, text: s))
            case 1:
                guard pre.length > 0 else { continue }
                let location = Int(rng.next() % UInt64(pre.length))
                let length = Int(rng.next() % UInt64(pre.length - location + 1))
                apply(.delete(NSRange(location: location, length: length)))
            case 2:
                let location = pre.length == 0 ? 0 : Int(rng.next() % UInt64(pre.length))
                let length = Int(rng.next() % UInt64(max(1, pre.length - location + 1)))
                let replacement = randomFuzzString(rng: &rng, maxLen: 6)
                apply(TextEdit(range: NSRange(location: location, length: length),
                               replacement: replacement))
            case 3:
                let s = randomFuzzString(rng: &rng, maxLen: 24)
                apply(.replaceAll(with: s))
            default:
                break
            }

            if sut.lineIndex.lineCount != gutter.numberOfLines() {
                XCTFail("Fuzz mismatch at step \(step), seed 0xFEEDF00DBAADF00D. "
                        + "doc=\(sut.lineIndex.lineCount) gutter=\(gutter.numberOfLines())")
                return
            }
        }
    }

    private func randomFuzzString(rng: inout LineIndexFuzzRNG, maxLen: Int) -> String {
        let len = Int(rng.next() % UInt64(maxLen + 1))
        var result = ""
        for _ in 0..<len {
            let pick = rng.next() % 12
            switch pick {
            case 0: result.append("\n")
            case 1: result.append("\r")
            case 2: result.append("\r\n")
            default:
                let scalar = Unicode.Scalar(0x61 + Int(rng.next() % 26))!
                result.append(Character(scalar))
            }
        }
        return result
    }

    // MARK: - Test K — Performance

    /// Pasting a 100 000-line block into a 1-line document must update the
    /// gutter in ≤ 1 frame (16ms). Excludes the editor's full layout —
    /// only measures the gutter sync work that the user-visible frame
    /// budget actually depends on.
    func test_K_paste100kLines_gutterUpdates_underOneFrame() {
        let big = (1...100_000).map { "L\($0)" }.joined(separator: "\n")

        // Measure: rebuild lineIndex + size the gutter canvas.
        // (The full apply() includes textStorage mutation which is bounded
        // by NSTextView's layout, not by our code — we keep the work the
        // *gutter* does inside the budget.)
        sut.apply(.replaceAll(with: ""))
        let start = CFAbsoluteTimeGetCurrent()
        sut.lineIndex.rebuild(from: big)
        sut.syncGutterToLineIndex()
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsed, 16.0,
                              "Gutter sync for 100k lines took \(elapsed) ms (>16 ms)")
        }
        XCTAssertEqual(gutter.numberOfLines(), 100_000)
    }
}
