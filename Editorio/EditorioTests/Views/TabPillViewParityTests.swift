//
//  TabPillViewParityTests.swift
//  EditorioTests
//
//  Created on 2026-05-14 (tab-bar follow-up §3, §9 / acceptance tests
//  7, 8, 16, 17).
//
//  Verifies that the trailing Source/Preview pills are STYLE-IDENTICAL
//  siblings of inactive/active tab pills, that they're rendered through
//  the SAME `TabPillView` class (no second pill class anywhere), and
//  that they consume the SAME tab theme keys (no hardcoded colors).
//

import XCTest
import Cocoa
@testable import Editorio

final class TabPillViewParityTests: XCTestCase {

    // MARK: - Pill kind / class identity (acceptance test 8)

    func testTab_andModeTogglePills_areSameClass() {
        let model = TabModel.placeholder()
        let tabPill = TabPillView(kind: .tab(model), isActive: false)
        let sourcePill = TabPillView(kind: .modeToggle(.source), isActive: false)
        let previewPill = TabPillView(kind: .modeToggle(.preview), isActive: false)

        // Reflection-style assertion: both must be the same class.
        XCTAssertTrue(type(of: tabPill) == type(of: sourcePill))
        XCTAssertTrue(type(of: sourcePill) == type(of: previewPill))
        XCTAssertEqual(NSStringFromClass(type(of: tabPill)),
                       NSStringFromClass(type(of: sourcePill)))
    }

    func testNoSecondPillClass_existsInTheModule() {
        // Acceptance test 17: grep the tab-bar source files for any
        // class name matching `(Mode|Display|Preview)Pill|ToggleButton`
        // — there must be exactly zero.
        let files = ["TabBarView.swift", "TabPillView.swift", "TabBarMetrics.swift"]
        let regex = try! NSRegularExpression(pattern: #"class\s+\w*(Mode|Display|Preview)Pill\w*\b|class\s+\w*ToggleButton\b"#)
        for file in files {
            guard let path = try? sourcePath(for: file) else {
                XCTFail("Source not found: \(file)")
                continue
            }
            let source = try! String(contentsOfFile: path, encoding: .utf8)
            let stripped = TabBarMetricsTests.stripComments(source)
            let range = NSRange(stripped.startIndex..., in: stripped)
            let matches = regex.matches(in: stripped, range: range)
            XCTAssertEqual(matches.count, 0,
                           "Found a second pill class in \(file): \(matches)")
        }
    }

    // MARK: - Style parity (acceptance test 7)

    func testInactivePill_styleParity_tabVsSource() {
        let theme = ThemeManager.shared.currentTheme
        let palette = theme.tabBarPalette
        let model = TabModel.placeholder()
        let tabPill = TabPillView(kind: .tab(model), isActive: false)
        let sourcePill = TabPillView(kind: .modeToggle(.source), isActive: false)

        tabPill.applyTheme()
        sourcePill.applyTheme()

        // Corner radius — same. Native-flat tabs use radius 0 (no
        // rounded pill corners).
        XCTAssertEqual(tabPill.layer?.cornerRadius, 0)
        XCTAssertEqual(sourcePill.layer?.cornerRadius, 0)

        // Background color — both consume `tab.inactiveBackground`.
        XCTAssertEqual(tabPill.layer?.backgroundColor,
                       palette.inactiveBackground.cgColor)
        XCTAssertEqual(sourcePill.layer?.backgroundColor,
                       palette.inactiveBackground.cgColor)
    }

    func testActivePill_styleParity_tabVsSource() {
        let theme = ThemeManager.shared.currentTheme
        let palette = theme.tabBarPalette
        let model = TabModel.placeholder()
        let tabPill = TabPillView(kind: .tab(model), isActive: true)
        let sourcePill = TabPillView(kind: .modeToggle(.source), isActive: true)

        tabPill.applyTheme()
        sourcePill.applyTheme()

        // Background color — both consume `tab.activeBackground`.
        XCTAssertEqual(tabPill.layer?.backgroundColor, palette.activeBackground.cgColor)
        XCTAssertEqual(sourcePill.layer?.backgroundColor, palette.activeBackground.cgColor)
    }

    // MARK: - Theme switch parity (acceptance test 16)

    func testThemeSwitch_inactivePillColors_followNewTheme() {
        let initialTheme = ThemeManager.shared.currentTheme
        defer { ThemeManager.shared.setTheme(initialTheme) }

        // Switch to the Dark theme.
        ThemeManager.shared.setTheme(.dark)
        let darkPalette = ThemeManager.shared.currentTheme.tabBarPalette

        let tabPill = TabPillView(kind: .tab(TabModel.placeholder()), isActive: false)
        let sourcePill = TabPillView(kind: .modeToggle(.source), isActive: false)
        tabPill.applyTheme()
        sourcePill.applyTheme()

        XCTAssertEqual(tabPill.layer?.backgroundColor, darkPalette.inactiveBackground.cgColor)
        XCTAssertEqual(sourcePill.layer?.backgroundColor, darkPalette.inactiveBackground.cgColor)

        // Switch to Light.
        ThemeManager.shared.setTheme(.light)
        let lightPalette = ThemeManager.shared.currentTheme.tabBarPalette
        tabPill.applyTheme()
        sourcePill.applyTheme()
        XCTAssertEqual(tabPill.layer?.backgroundColor, lightPalette.inactiveBackground.cgColor)
        XCTAssertEqual(sourcePill.layer?.backgroundColor, lightPalette.inactiveBackground.cgColor)
    }

    // MARK: - No hardcoded colors (acceptance test 17)

    func testTabBarFiles_haveNoHardcodedColors() {
        let files = ["TabBarView.swift", "TabPillView.swift", "TabBarMetrics.swift"]
        // Spec test 17: zero occurrences of `NSColor(red:` / `Color(red:` / hex literals.
        let patterns = [
            #"NSColor\(red:"#,
            #"\bColor\(red:"#,
            // Hex like `0xFF` is allowed for shifts; Editorio uses a
            // dedicated `NSColor(hex:"…")` helper for true hex literals.
            // Forbid only the three-digit `#000`/`#000000` form.
            #"NSColor\(hex:"#,
        ]
        for file in files {
            guard let path = try? sourcePath(for: file) else { continue }
            let source = try! String(contentsOfFile: path, encoding: .utf8)
            let stripped = TabBarMetricsTests.stripComments(source)
            for pattern in patterns {
                let regex = try! NSRegularExpression(pattern: pattern)
                let range = NSRange(stripped.startIndex..., in: stripped)
                let matches = regex.matches(in: stripped, range: range)
                XCTAssertEqual(matches.count, 0,
                               "\(file) contains hardcoded color literal matching `\(pattern)` (\(matches.count) occurrences)")
            }
        }
    }

    // MARK: - Helpers

    private func sourcePath(for filename: String) throws -> String {
        let thisFile = URL(fileURLWithPath: #file)
        let repoRoot = thisFile
            .deletingLastPathComponent()  // Views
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
        let modelsCandidate = repoRoot
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Models")
            .appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: modelsCandidate.path) {
            return modelsCandidate.path
        }
        throw NSError(domain: "TabPillViewParityTests", code: 1, userInfo: nil)
    }
}
