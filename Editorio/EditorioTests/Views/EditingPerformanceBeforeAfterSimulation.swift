//
//  EditingPerformanceBeforeAfterSimulation.swift
//  EditorioTests
//
//  One-shot helper that simulates the PRE-FIX per-keystroke cost (full
//  string compare + full string replace + full lineIndex.rebuild) on the
//  same machine, so the after-fix numbers in
//  `docs/design/source-editing-performance.md` have a paired before-fix baseline.
//
//  This is not a regression test — it is intentionally skipped by
//  default (returns immediately) and only invoked by the perf-doc
//  generator. Toggle `kRunSimulation` to true and run the test class
//  to refresh the numbers in the perf doc.
//

import XCTest
@testable import Editorio

final class EditingPerformanceBeforeAfterSimulation: XCTestCase {

    /// Set to `true` to actually run the simulation. Tests are skipped
    /// otherwise to keep the regression suite fast and deterministic.
    static let kRunSimulation: Bool = false

    func test_simulateBeforeAndAfter_perKeystrokeCost() throws {
        try XCTSkipUnless(Self.kRunSimulation, "simulation is opt-in via kRunSimulation")

        let small = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 800)
        let medium = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 4_000)
        let large = String(repeating: "Lorem ipsum dolor sit amet.\n", count: 80_000)

        // === BEFORE-FIX SIMULATION ===
        // What the bug class did per keystroke:
        //   1. textView.string materialisation    (we already have the string here)
        //   2. lineIndex.rebuild(from: textView.string)
        //   3. newContent != markdownContent  (full string compare)
        //   4. textStorage.replaceCharacters(in: 0..length, with: newText) — simulated by NSMutableString full-replace
        // We approximate (4) with NSMutableString full-replacement; the
        // PieceTreeTextStorage path was actually slower, so this is a
        // lower bound for the bug.
        print("=== BEFORE-FIX simulation ===")
        for (label, content) in [("small (~22 KB)", small), ("medium (~110 KB)", medium), ("large (~2.2 MB)", large)] {
            var doc = content
            let lineIndex = LineIndex(text: doc)
            var samples: [Double] = []
            let caret = (doc as NSString).length / 2
            for i in 0..<50 {
                let insertAt = min(caret + i, (doc as NSString).length)
                let pre = doc as NSString
                let next = pre.replacingCharacters(in: NSRange(location: insertAt, length: 0), with: "x")

                let start = CFAbsoluteTimeGetCurrent()
                _ = next != doc                                   // (3) full compare
                doc = next                                        // assignment
                lineIndex.rebuild(from: doc)                      // (2) rebuild
                // (4) simulated: NSMutableString full replacement
                let mut = NSMutableString(string: doc)
                mut.replaceCharacters(in: NSRange(location: 0, length: mut.length), with: doc)
                let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
                samples.append(elapsed)
            }
            print("[before] \(label): median \(format(median(samples))) ms  (50 keystrokes)")
        }

        // === AFTER-FIX MEASUREMENT ===
        print("=== AFTER-FIX measurement (the funnel currently in place) ===")
        for (label, content) in [("small (~22 KB)", small), ("medium (~110 KB)", medium), ("large (~2.2 MB)", large)] {
            let document = MarkdownDocument()
            document.applyReplaceAll(content)
            let caret = (document.markdownContent as NSString).length / 2
            var samples: [Double] = []
            for i in 0..<50 {
                let insertAt = min(caret + i, (document.markdownContent as NSString).length)
                let edit = TextEdit(range: NSRange(location: insertAt, length: 0), replacement: "x")
                let start = CFAbsoluteTimeGetCurrent()
                document.applyIncrementalEdit(edit)
                let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
                samples.append(elapsed)
            }
            print("[after]  \(label): median \(format(median(samples))) ms  (50 keystrokes)")
        }

        // Click-to-edit (BracketMatcher cap)
        print("=== BracketMatcher click cost ===")
        let bigUnmatched = String(repeating: "alpha beta gamma delta\n", count: 100_000) + "\n("
        let caret = (bigUnmatched as NSString).length
        let start = CFAbsoluteTimeGetCurrent()
        _ = BracketMatcher.match(in: bigUnmatched, caretIndex: caret)
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        print("[after]  ~2.2 MB unmatched bracket click: \(format(elapsed)) ms (capped)")
    }

    private func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let mid = sorted.count / 2
        return sorted.count % 2 == 0
            ? 0.5 * (sorted[mid - 1] + sorted[mid])
            : sorted[mid]
    }

    private func format(_ d: Double) -> String { String(format: "%.3f", d) }
}
