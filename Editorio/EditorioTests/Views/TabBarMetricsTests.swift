//
//  TabBarMetricsTests.swift
//  EditorioTests
//
//  Created on 2026-05-14 (tab-bar follow-up §10 / acceptance test 18).
//
//  Pins the compactness numbers against drift. Spec §10:
//    • tab horizontal padding = 12 pt
//    • inter-tab spacing       = 4 pt
//    • pill corner radius      = 6 pt
//    • bar height              = 30 pt
//    • zone gap (between tabs zone and trailing zone) = 8 pt
//
//  Plus a grep-style guard that forbids these literals from appearing
//  outside the metrics struct.
//

import XCTest
@testable import Editorio

final class TabBarMetricsTests: XCTestCase {

    // MARK: - Pinned values

    func testPillHorizontalPadding_is12pt() {
        XCTAssertEqual(TabBarMetrics.pillHorizontalPadding, 12)
    }

    func testInterPillSpacing_is0pt() {
        // Safari-style: cells sit edge-to-edge with no spacing — the
        // separator hairlines between adjacent inactive cells provide
        // the only visual division.
        XCTAssertEqual(TabBarMetrics.interPillSpacing, 0)
    }

    func testPillCornerRadius_is6pt() {
        XCTAssertEqual(TabBarMetrics.pillCornerRadius, 6)
    }

    func testBarHeight_is30pt() {
        XCTAssertEqual(TabBarMetrics.barHeight, 30)
    }

    func testZoneGap_is8pt() {
        XCTAssertEqual(TabBarMetrics.zoneGap, 8)
    }

    func testTrailingZoneRightPadding_is8pt() {
        XCTAssertEqual(TabBarMetrics.trailingZoneRightPadding, 8)
    }

    func testVerticalBreathingRoom_is4pt() {
        XCTAssertEqual(TabBarMetrics.verticalBreathingRoom, 4)
    }

    func testPillInteriorHeight_matchesBarMinusBreathingRoom() {
        XCTAssertEqual(TabBarMetrics.pillInteriorHeight,
                       TabBarMetrics.barHeight - 2 * TabBarMetrics.verticalBreathingRoom)
    }

    func testActiveAccentHeight_is2pt() {
        XCTAssertEqual(TabBarMetrics.activeAccentHeight, 2)
    }

    func testBottomHairline_is1pt() {
        XCTAssertEqual(TabBarMetrics.bottomHairlineHeight, 1)
    }

    func testTrailingZoneAnimationDuration_isAtMost80ms() {
        // Spec §4: trailing slot animates in/out within ≤80 ms.
        XCTAssertLessThanOrEqual(TabBarMetrics.trailingZoneAnimationDuration, 0.080001)
    }

    // MARK: - Grep guard (acceptance test 18)

    /// Walk the tab-bar source files and assert that the magic numbers
    /// 12, 4, 6, and 30 don't appear as raw `CGFloat` / numeric literals
    /// in code outside `TabBarMetrics`. This is the regression guard
    /// the spec demands — if a future contributor reintroduces a
    /// hardcoded `12` for tab padding, this test catches it.
    ///
    /// We allow exemptions for:
    ///   - documentation comment markers (`§4`, `§30`, etc.)
    ///   - keyboard shortcut numerics (e.g. `Cmd+0`)
    ///   - structural Auto Layout constants we deliberately set per-pill
    ///     (e.g. icon size `12`, dirty dot `8`, close button `12`) —
    ///     those are part of the pill's interior layout, not the tab
    ///     bar's overall metrics, and are isolated to TabPillView.swift.
    /// To keep the guard tight while honouring the exemptions, we
    /// limit the grep to TabBarView.swift (the bar's structural file)
    /// and assert it only references metrics via `TabBarMetrics.…`.
    func testTabBarView_referencesAllNumericMetricsViaTabBarMetrics() throws {
        let path = try sourcePath(for: "TabBarView.swift")
        let source = try String(contentsOfFile: path, encoding: .utf8)

        // Strip line comments and block comments to avoid matching
        // documentation references like "30 pt-tall" or "spec §10".
        let stripped = TabBarMetricsTests.stripComments(source)

        // Forbidden: raw `12`, `4`, `6`, `30`, `8` as standalone CGFloat
        // / numeric literals in code. Whitelist common false positives
        // (alpha components, RGB tuples) by requiring the digit be
        // followed by `)`/`,`/whitespace plus NOT preceded by `0.`.
        let metricsValues: [Int] = [12, 4, 6, 30, 8]
        for value in metricsValues {
            // Match a standalone whole-number literal, not a substring
            // of a larger number.
            let pattern = "(?<![0-9.])\(value)(?![0-9])"
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(stripped.startIndex..., in: stripped)
            let matches = regex.matches(in: stripped, range: range)

            // Any matches must be inside a `TabBarMetrics.` access.
            for match in matches {
                guard let r = Range(match.range, in: stripped) else { continue }
                let prefixStart = stripped.index(r.lowerBound,
                                                  offsetBy: -min(40, stripped.distance(from: stripped.startIndex, to: r.lowerBound)))
                let prefix = stripped[prefixStart..<r.lowerBound]
                XCTAssertTrue(prefix.contains("TabBarMetrics."),
                              "TabBarView.swift uses literal `\(value)` outside a TabBarMetrics access — context: …\(prefix)\(stripped[r])…")
            }
        }
    }

    // MARK: - Helpers

    /// Locate a source file in the project tree relative to the test
    /// bundle's resource root (which is the `EditorioTests.xctest`
    /// directory). We climb up to the repo root and then descend into
    /// the known source layout.
    private func sourcePath(for filename: String) throws -> String {
        let thisFile = URL(fileURLWithPath: #file)
        // #file is …/EditorioTests/Models/TabBarMetricsTests.swift
        let repoRoot = thisFile
            .deletingLastPathComponent()  // Models
            .deletingLastPathComponent()  // EditorioTests
            .deletingLastPathComponent()  // Editorio (project root)
            .deletingLastPathComponent()  // repo root
        let candidate = repoRoot
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Views")
            .appendingPathComponent("Components")
            .appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate.path
        }
        XCTFail("Could not locate \(filename) starting from \(thisFile.path)")
        throw NSError(domain: "TabBarMetricsTests", code: 1, userInfo: nil)
    }

    /// Remove `// …` line comments and `/* … */` block comments. Keeps
    /// string literals intact (they don't contain comment markers in
    /// the tab-bar files we inspect).
    static func stripComments(_ source: String) -> String {
        var out = ""
        var i = source.startIndex
        while i < source.endIndex {
            // Block comment.
            if source[i] == "/" && source.index(after: i) < source.endIndex && source[source.index(after: i)] == "*" {
                if let end = source.range(of: "*/", range: i..<source.endIndex) {
                    i = end.upperBound
                    continue
                } else {
                    break
                }
            }
            // Line comment.
            if source[i] == "/" && source.index(after: i) < source.endIndex && source[source.index(after: i)] == "/" {
                if let nl = source.range(of: "\n", range: i..<source.endIndex) {
                    i = nl.upperBound
                    continue
                } else {
                    break
                }
            }
            out.append(source[i])
            i = source.index(after: i)
        }
        return out
    }
}
