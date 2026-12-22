//
//  EditingPerformanceFlatScalingTests.swift
//  EditorioTests
//
//  Locks in the per-edit budget that defends against the
//  source-editing performance regression class.
//
//  The performance diagnosis (and the fix) lives in three places:
//
//    1. `MarkdownDocument.applyIncrementalEdit(_:)` — O(replacement +
//       affected lines) document funnel.
//    2. `LineIndex.apply(edit:inText:)` — incremental line-index update.
//    3. `BracketMatcher.match(in:caretIndex:)` — viewport-bounded
//       click-to-edit matcher.
//
//  These ceilings are platform-headroom numbers — actual measurements
//  after the fix are several × better. They exist only to detect a
//  reintroduction of the bug class (full-string handoff, full
//  `lineIndex.rebuild`, full `textStorage.replaceCharacters`,
//  unbounded BracketMatcher walk).
//

import XCTest
@testable import Editorio

final class EditingPerformanceFlatScalingTests: XCTestCase {

    /// Per-edit (typing) budget in milliseconds. The fix's regression-class
    /// guard: per-edit work must never reintroduce the multi-second freeze
    /// that was diagnosed earlier (full-string compare + full-string replace + full
    /// lineIndex rebuild on every keystroke).
    ///
    /// With the fast path (single-line internal-edit fast path in
    /// `LineIndex.apply` — see `docs/design/source-editing-performance.md`), the
    /// dominant residual cost on large docs is the
    /// `NSMutableString(string: markdownContent)` allocation + memmove
    /// in `MarkdownDocument.applyIncrementalEdit` (O(N) bytes copied per
    /// keystroke). That is a separate, larger refactor; until it lands,
    /// the large-doc ceiling must accommodate it.
    static let kSmallDocPerEditBudgetMs: Double = 5.0
    static let kMediumDocPerEditBudgetMs: Double = 15.0
    static let kLargeDocPerEditBudgetMs: Double = 30.0

    /// Click-time bracket-match budget. The 32 768-char cap on
    /// `BracketMatcher.match` bounds this independently of document size.
    static let kClickBudgetMs: Double = 10.0

    /// Worst-case scaling ratio (large vs small) we tolerate before
    /// declaring the bug class returned. The pre-fix regression would
    /// push this to ≥ 100×; with the fast path the funnel itself
    /// is flat in line-index work, but the residual NSMutableString
    /// memmove still scales with document size, so we cap at 50×.
    static let kFlatScalingRatio: Double = 50.0

    // MARK: - Per-keystroke flat scaling (document funnel)

    /// Drives the SAME funnel as the typing path
    /// (`MarkdownDocument.applyIncrementalEdit`) without booting AppKit
    /// (`textDidChange` requires a window + gutter that cannot exist in a
    /// pure unit-test harness — see
    /// `assertGutterAgreesWithDocumentLineCount`). The funnel itself is
    /// what the fix touched; the AppKit shim merely captures `editedRange`
    /// + `changeInLength` and forwards to this same call. Measuring the
    /// funnel is the right granularity to lock the bug class out.
    func test_perKeystroke_funnel_isFlat_acrossDocumentSizes() throws {
        try PerfBudget.skipUnlessEnforced()
        let small = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 800)         // ~22 KB
        let medium = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 4_000)       // ~110 KB
        let large = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 80_000)       // ~2.2 MB

        let smallMedian = funnelEditLatencyMillis(content: small, edits: 50)
        let mediumMedian = funnelEditLatencyMillis(content: medium, edits: 50)
        let largeMedian  = funnelEditLatencyMillis(content: large, edits: 50)

        XCTAssertLessThan(smallMedian, Self.kSmallDocPerEditBudgetMs,
                          "small per-edit budget exceeded: \(smallMedian) ms")
        XCTAssertLessThan(mediumMedian, Self.kMediumDocPerEditBudgetMs,
                          "medium per-edit budget exceeded: \(mediumMedian) ms")
        XCTAssertLessThan(largeMedian, Self.kLargeDocPerEditBudgetMs,
                          "large per-edit budget exceeded: \(largeMedian) ms")

        // Flat-ish scaling: the bug class would push large/small > 100×.
        // Floor the baseline at 0.05 ms so we don't divide by zero on
        // insanely fast small-doc runs (hot CPU / cold doc).
        let baseline = max(smallMedian, 0.05)
        XCTAssertLessThan(largeMedian, Self.kFlatScalingRatio * baseline,
                          "per-edit funnel time scales with document length beyond budget (small=\(smallMedian) ms, large=\(largeMedian) ms — ratio \(largeMedian / baseline)×)")

        // Diagnostic on success: log the numbers so the perf doc can lift
        // them without re-instrumenting.
        print("[perf] funnel keystroke median ms — small=\(format(smallMedian)) medium=\(format(mediumMedian)) large=\(format(largeMedian))  ratio=\(format(largeMedian / baseline))×")
    }

    // MARK: - LineIndex flat scaling (the splice that used to be a rebuild)

    /// `LineIndex.apply(edit:inText:)` is the hot path inside the
    /// document funnel. The fix removed the per-keystroke O(N)
    /// `lineIndex.rebuild` (originally at SourceViewController.swift:2502)
    /// and routes through this incremental splice. The splice still
    /// rescans the affected tail (see `LineIndex.swift:139-144`) — that
    /// residual cost is what we budget for here.
    func test_lineIndex_apply_isFlat_acrossDocumentSizes() throws {
        try PerfBudget.skipUnlessEnforced()
        let small = NSMutableString(string: String(repeating: "Lorem ipsum dolor sit amet.\n", count: 800))
        let large = NSMutableString(string: String(repeating: "Lorem ipsum dolor sit amet.\n", count: 80_000))

        let smallMedian = lineIndexApplyMedian(text: small, edits: 100)
        let largeMedian = lineIndexApplyMedian(text: large, edits: 100)

        XCTAssertLessThan(smallMedian, Self.kSmallDocPerEditBudgetMs,
                          "small LineIndex.apply budget exceeded: \(smallMedian) ms")
        XCTAssertLessThan(largeMedian, Self.kLargeDocPerEditBudgetMs,
                          "large LineIndex.apply budget exceeded: \(largeMedian) ms")
        let baseline = max(smallMedian, 0.05)
        XCTAssertLessThan(largeMedian, Self.kFlatScalingRatio * baseline,
                          "LineIndex.apply scales beyond budget across document sizes (small=\(smallMedian) ms, large=\(largeMedian) ms — ratio \(largeMedian / baseline)×)")
    }

    // MARK: - Click-to-edit flat scaling (BracketMatcher cap)

    func test_clickToEditBracketMatch_isFlat_acrossDocumentSizes() throws {
        try PerfBudget.skipUnlessEnforced()
        // No matching bracket exists in either fixture — this is the
        // worst-case (walk-to-EOF) before the budget cap.
        let small = String(repeating: "alpha beta gamma delta\n", count: 1_000)
        let large = String(repeating: "alpha beta gamma delta\n", count: 100_000) + "\n("
        let smallTime = clickBracketMatchMillis(content: small, caretAtEnd: true)
        let largeTime = clickBracketMatchMillis(content: large, caretAtEnd: true)
        XCTAssertLessThan(smallTime, Self.kClickBudgetMs,
                          "small click budget exceeded: \(smallTime) ms")
        XCTAssertLessThan(largeTime, Self.kClickBudgetMs,
                          "large click budget exceeded: \(largeTime) ms")
        let baseline = max(smallTime, 0.05)
        XCTAssertLessThan(largeTime, Self.kFlatScalingRatio * baseline,
                          "bracket match time must not scale with document length (small=\(smallTime) ms, large=\(largeTime) ms)")
    }

    // MARK: - Correctness under rapid incremental edits

    /// Apply 200 random insertions/deletions/replacements via
    /// `MarkdownDocument.applyIncrementalEdit` and assert that
    /// `lineIndex.lineCount` matches the ground truth from
    /// `LineBreakScanner.logicalLineCount` after every step.
    func test_funnel_lineIndexStaysCorrect_underRapidIncrementalEdits() {
        let document = MarkdownDocument()
        let initial = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 200) // 200 lines + trailing
        document.applyReplaceAll(initial)

        var rng = SplittableRandomGenerator(seed: 0xDEADBEEF_CAFEBABE)
        for step in 0..<200 {
            let length = (document.markdownContent as NSString).length
            let kind = rng.next() % 3
            let location = length > 0 ? Int(rng.next() % UInt64(max(1, length))) : 0
            let safeLoc = max(0, min(location, length))

            let edit: TextEdit
            switch kind {
            case 0: // insertion
                let inserts = ["x", "\n", "ab", "\nxy", "Hello\nWorld"]
                let s = inserts[Int(rng.next() % UInt64(inserts.count))]
                edit = TextEdit(range: NSRange(location: safeLoc, length: 0), replacement: s)
            case 1: // deletion
                let cap = max(1, length - safeLoc)
                let deleteLen = cap > 1 ? Int(rng.next() % UInt64(min(10, cap))) : 0
                edit = TextEdit(range: NSRange(location: safeLoc, length: deleteLen), replacement: "")
            default: // replacement
                let cap = max(1, length - safeLoc)
                let replLen = cap > 1 ? Int(rng.next() % UInt64(min(5, cap))) : 0
                let inserts = ["", "z", "\n", "qq"]
                let s = inserts[Int(rng.next() % UInt64(inserts.count))]
                edit = TextEdit(range: NSRange(location: safeLoc, length: replLen), replacement: s)
            }

            document.applyIncrementalEdit(edit)

            // Invariant: lineIndex.lineCount == LineBreakScanner ground truth.
            let expected = LineBreakScanner.logicalLineCount(in: document.markdownContent)
            XCTAssertEqual(document.lineIndex.lineCount, expected,
                           "step \(step): lineIndex drifted from ground truth (got \(document.lineIndex.lineCount), expected \(expected)) after edit \(edit)")
        }
    }

    // MARK: - Helpers

    private func funnelEditLatencyMillis(content: String, edits: Int) -> Double {
        let document = MarkdownDocument()
        document.applyReplaceAll(content)
        // Drain debounce timer.
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))

        let initialLength = (document.markdownContent as NSString).length
        let caret = initialLength / 2
        var samples: [Double] = []
        samples.reserveCapacity(edits)

        for i in 0..<edits {
            let length = (document.markdownContent as NSString).length
            let insertAt = min(caret + i, length)
            let edit = TextEdit(range: NSRange(location: insertAt, length: 0), replacement: "x")
            let start = CFAbsoluteTimeGetCurrent()
            document.applyIncrementalEdit(edit)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            samples.append(elapsed)
        }
        return median(samples)
    }

    private func lineIndexApplyMedian(text: NSMutableString, edits: Int) -> Double {
        let lineIndex = LineIndex()
        lineIndex.rebuild(from: text)

        let caret = text.length / 2
        var samples: [Double] = []
        samples.reserveCapacity(edits)

        for i in 0..<edits {
            let insertAt = min(caret + i, text.length)
            // Mutate the mutable string IN PLACE — same NSMutableString
            // memmove the document funnel uses, so the LineIndex.apply
            // call below sees the post-edit text.
            text.replaceCharacters(in: NSRange(location: insertAt, length: 0), with: "x")
            let edit = TextEdit(range: NSRange(location: insertAt, length: 0), replacement: "x")
            let start = CFAbsoluteTimeGetCurrent()
            lineIndex.apply(edit: edit, inText: text)
            let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            samples.append(elapsed)
        }
        return median(samples)
    }

    private func clickBracketMatchMillis(content: String, caretAtEnd: Bool) -> Double {
        let caret = caretAtEnd ? (content as NSString).length : 0
        // Warm up once (string bridging cache, etc).
        _ = BracketMatcher.match(in: content, caretIndex: caret)
        let start = CFAbsoluteTimeGetCurrent()
        _ = BracketMatcher.match(in: content, caretIndex: caret)
        return (CFAbsoluteTimeGetCurrent() - start) * 1000.0
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0
            ? 0.5 * (sorted[mid - 1] + sorted[mid])
            : sorted[mid]
    }

    private func format(_ d: Double) -> String {
        return String(format: "%.3f", d)
    }
}

// MARK: - Deterministic PRNG (xorshift64)

/// Splittable / deterministic xorshift64 PRNG — not security-grade but
/// reproducible across runs. Used to drive the incremental-edit fuzz so
/// failures are bisectable.
private struct SplittableRandomGenerator {
    var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0xDEADBEEF : seed }
    mutating func next() -> UInt64 {
        var x = state
        x ^= x << 13
        x ^= x >> 7
        x ^= x << 17
        state = x
        return x
    }
}
