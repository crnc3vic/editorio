//
//  MinimapContentScanTests.swift
//  EditorioTests
//
//  Pins the minimap's byte-level line scan (classes, heading levels, lengths)
//  and its cost on a 10 MB bridged NSString — the main-thread stall behind the
//  D-UK 10 MB residual (RC sweep fdb0cae).
//

@testable import Editorio
import XCTest

final class MinimapContentScanTests: XCTestCase {
    func test_classesHeadingLevelsAndLengths() {
        let lines = [
            "# Title", "####### seven", "#nospace", "   ## indented", "> quote", "- item", "-", "*not",
            "12. numbered", "12.x", "    code", "\t", "```swift", "# inside fence", "```", "**bold** text",
            "see [x](y)", "https://e.org", "plain", "",
        ]
        let scan = MinimapContentScan.scan(lines.joined(separator: "\n"))
        XCTAssertEqual(scan.lineClasses, [
            .heading, .body, .body, .heading, .quote, .list, .list, .body,
            .list, .body, .code, .body, .code, .code, .code, .emphasis,
            .link, .link, .body, .body,
        ])
        XCTAssertEqual(scan.headingLevels, [0: 1, 1: 6, 13: 1])
        XCTAssertEqual(scan.lineLengths, lines.map { $0.utf8.count })
    }

    func test_emptyAndTrailingNewline() {
        XCTAssertEqual(MinimapContentScan.scan("").lineLengths, [0])
        XCTAssertEqual(MinimapContentScan.scan("é\n").lineLengths, [2, 0])
    }

    /// A bridged 10 MB NSString (what the large-tier editor hands the minimap)
    /// scans in well under a second even in Debug; the Character-level split
    /// it replaced took ~9 s here.
    func test_tenMegabyteBridgedString_scansQuickly() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["EDITORIO_SKIP_PERF_BUDGETS"] == "1",
                      "Wall-clock budget; skipped on shared CI runners")
        let rows = (1...230_000).map { "row \($0) — padding padding padding padding" }
        let bridged = NSMutableString(string: rows.joined(separator: "\n")) as String
        let start = CFAbsoluteTimeGetCurrent()
        let scan = MinimapContentScan.scan(bridged)
        let elapsed = CFAbsoluteTimeGetCurrent() - start
        XCTAssertEqual(scan.lineLengths.count, 230_000)
        XCTAssertLessThan(elapsed, 1.0, "10 MB minimap scan took \(elapsed) s")
    }
}
