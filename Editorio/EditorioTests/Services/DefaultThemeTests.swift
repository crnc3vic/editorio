//
//  DefaultThemeTests.swift
//  EditorioTests
//

import XCTest
@testable import Editorio

/// The default theme: new Macs get it, Macs on the old default move once, and a pick stays.
final class DefaultThemeTests: XCTestCase {
    private let manager = ThemeManager.shared
    private let prefs = PreferencesManager.shared
    private var selected: String?
    private var moved = false
    private var follow = false

    override func setUp() {
        super.setUp()
        manager.discoverThemes()
        (selected, follow) = (prefs.selectedThemeID, prefs.followSystemAppearance)
        moved = UserDefaults.standard.bool(forKey: ThemeManager.defaultMoveKey)
    }

    override func tearDown() {
        prefs.followSystemAppearance = follow
        prefs.selectedThemeID = selected
        manager.reevaluateSystemAppearance()  // the variant for this Mac's light or dark mode
        UserDefaults.standard.set(moved, forKey: ThemeManager.defaultMoveKey)
        super.tearDown()
    }

    private func launch(selected id: String?, moved: Bool = false) -> String? {
        prefs.selectedThemeID = id
        UserDefaults.standard.set(moved, forKey: ThemeManager.defaultMoveKey)
        manager.performMigrationIfNeeded()
        return prefs.selectedThemeID
    }

    func test_theDefaultPair_isInTheList() throws {
        let dark = try XCTUnwrap(manager.registry[ThemeManager.defaultDarkID])
        let light = try XCTUnwrap(manager.registry[ThemeManager.defaultLightID])
        XCTAssertEqual([dark.name, light.name], ["Heather Dark", "Heather Light"])
        XCTAssertEqual([dark.appearance, light.appearance], [.dark, .light])
        XCTAssertEqual([dark.pairedThemeID, light.pairedThemeID], [light.id, dark.id])
    }

    func test_aNewMac_getsTheDefault() {
        XCTAssertEqual(launch(selected: nil), "heather-dark")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: ThemeManager.defaultMoveKey))
    }

    func test_aMacOnTheOldDefault_movesOnce() {
        XCTAssertEqual(launch(selected: "default-dark"), "heather-dark")
        XCTAssertTrue(UserDefaults.standard.bool(forKey: ThemeManager.defaultMoveKey), "the move is remembered")
        XCTAssertEqual(launch(selected: "default-light"), "heather-light")
        // Back to the old one by choice: the next launch keeps it.
        XCTAssertEqual(launch(selected: "default-dark", moved: true), "default-dark")
    }

    func test_aPick_stays() {
        for id in ["nord", "velvet-light", "solarized-dark", ThemeManager.customThemeID, "my-own-theme"] {
            XCTAssertEqual(launch(selected: id), id)
        }
    }

    func test_theMove_leavesFollowSystemAlone() {
        for value in [true, false] {
            prefs.followSystemAppearance = value
            _ = launch(selected: "default-light")
            XCTAssertEqual(prefs.followSystemAppearance, value)
        }
        prefs.followSystemAppearance = false
        XCTAssertEqual(manager.effectiveThemeID, "heather-light", "a light window stays light")
    }

    func test_ownThemeFile_withTheOldName_isAPick() throws {
        let file = manager.userThemesDirectoryURL().appendingPathComponent("default-dark.editorio-theme")
        try XCTSkipIf(FileManager.default.fileExists(atPath: file.path))
        let css = try String(contentsOf: try XCTUnwrap(manager.registry["nord"]).cssFileURL, encoding: .utf8)
        try css.write(to: file, atomically: true, encoding: .utf8)
        defer {
            try? FileManager.default.removeItem(at: file)
            manager.discoverThemes()
        }
        manager.discoverThemes()
        XCTAssertEqual(launch(selected: "default-dark"), "default-dark")
    }
}
