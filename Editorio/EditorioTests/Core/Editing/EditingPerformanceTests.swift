//
//  EditingPerformanceTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//
//  Performance baselines for hot-path engines using XCTClockMetric.
//  Spec §16 (performance) and "Performance tests use XCTMetric".
//

import XCTest
@testable import Editorio

final class EditingPerformanceTests: XCTestCase {

    func test_perf_commentToggle_largeBuffer() {
        let lines = (0..<5000).map { "    let x_\($0) = compute(\($0)) // comment" }.joined(separator: "\n")
        measure(metrics: [XCTClockMetric()]) {
            let _ = CommentToggle.toggleLine(
                in: lines,
                selection: NSRange(location: 0, length: (lines as NSString).length),
                syntax: .cFamily
            )
        }
    }

    func test_perf_fuzzyMatcher_thousandCandidates() {
        let candidates = (0..<1000).map { "candidate_\($0)_filename.swift" }
        measure(metrics: [XCTClockMetric()]) {
            _ = FuzzyMatcher.search("cand123swift", in: candidates) { $0 }
        }
    }

    func test_perf_indentDetector_fiveThousandLines() {
        let lines = (0..<5000).map { "    line \($0)" }.joined(separator: "\n")
        measure(metrics: [XCTClockMetric()]) {
            _ = IndentationDetector.detect(in: lines)
        }
    }

    func test_perf_eolDetector_largeBuffer() {
        let buffer = String(repeating: "a\nb\r\nc\n", count: 5000)
        measure(metrics: [XCTClockMetric()]) {
            _ = EOLDetector.detect(in: buffer)
        }
    }

    func test_perf_symbolOutline_swiftFile() {
        var lines: [String] = []
        for i in 0..<800 {
            lines.append("// section \(i)")
            lines.append("func f_\(i)() { return }")
            lines.append("class C_\(i) {}")
        }
        let src = lines.joined(separator: "\n")
        measure(metrics: [XCTClockMetric()]) {
            _ = SymbolOutline.symbols(in: src, language: "swift")
        }
    }
}
