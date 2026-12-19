//
//  BuiltInThemesTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class BuiltInThemesTests: XCTestCase {

    func test_atLeastTenBuiltInThemes() {
        // Spec §10 mandates ≥10 built-in themes.
        XCTAssertGreaterThanOrEqual(Theme.builtInThemes.count, 10)
    }

    func test_idsAreUnique() {
        let ids = Theme.builtInThemes.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count, "Theme ids must be unique")
    }

    func test_idsCanBeRoundTripped() {
        for theme in Theme.builtInThemes {
            let resolved = Theme.builtIn(byId: theme.id)
            XCTAssertEqual(resolved.id, theme.id)
        }
    }

    func test_builtIn_unknownId_fallsBackToDark() {
        let theme = Theme.builtIn(byId: "klingon-tattoo")
        XCTAssertEqual(theme.id, "default-dark")
    }

    func test_includesLightAndDarkVariants() {
        let ids = Set(Theme.builtInThemes.map(\.id))
        XCTAssertTrue(ids.contains("default-light"))
        XCTAssertTrue(ids.contains("default-dark"))
        XCTAssertTrue(ids.contains("solarized-light"))
        XCTAssertTrue(ids.contains("solarized-dark"))
        XCTAssertTrue(ids.contains("dracula"))
        XCTAssertTrue(ids.contains("nord"))
    }

    func test_eachTheme_hasNonEmptyName() {
        for theme in Theme.builtInThemes {
            XCTAssertFalse(theme.name.isEmpty)
        }
    }
}
