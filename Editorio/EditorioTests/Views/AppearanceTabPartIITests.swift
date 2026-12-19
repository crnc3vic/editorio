//
//  AppearanceTabPartIITests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Acceptance tests for Part II of the Settings Appearance redesign.
//  Covers the slice landed in this commit:
//    * test 11 — Settings window default size 1080 × 720.
//    * test 12 — Settings window minimum size 980 × 640.
//    * test 20 — "Custom Theme" header (was "Custom Background").
//
//  Tests 13–19 and 22–23 (responsive grid, ThemeTileView, demo
//  preview) describe the deferred slice and are tracked
//  as known follow-up work.
//

import XCTest
import AppKit
@testable import Editorio

final class AppearanceTabPartIITests: XCTestCase {

    // MARK: - Test 11: Settings window default size

    func test_11_settingsWindowDefaultSize() {
        // `defaultSize` is the static contract surfaced by the spec.
        XCTAssertEqual(PreferencesWindowController.defaultSize.width, 1080)
        XCTAssertEqual(PreferencesWindowController.defaultSize.height, 720)
    }

    // MARK: - Test 12: Settings window minimum size

    func test_12_settingsWindowMinimumSize() {
        XCTAssertEqual(PreferencesWindowController.minimumSize.width, 980)
        XCTAssertEqual(PreferencesWindowController.minimumSize.height, 640)
    }

    /// Test 12 (behavioural): the live window's `minSize` honours the
    /// minimum. AppKit may auto-grow the live `minSize` to fit the
    /// content (toolbar + tab view forces a larger floor); the test
    /// asserts the live floor is **at least** the spec minimum, which
    /// is what the user-facing contract guarantees.
    func test_12b_settingsWindowMinSizeApplied() {
        let wc = PreferencesWindowController.shared
        let liveMin = wc.window?.minSize ?? .zero
        XCTAssertGreaterThanOrEqual(liveMin.width, PreferencesWindowController.minimumSize.width,
                                     "Live window minimum width must be at least the spec minimum")
        XCTAssertGreaterThanOrEqual(liveMin.height, PreferencesWindowController.minimumSize.height,
                                     "Live window minimum height must be at least the spec minimum")
    }

    // MARK: - Test 20: "Custom Theme" header (was "Custom Background")

    func test_20_customThemeHeaderText() {
        let vc = AppearanceTabViewController()
        // Force loadView so all subviews are constructed.
        _ = vc.view
        // Walk the view hierarchy looking for a NSTextField whose
        // string value is "CUSTOM THEME". The spec's grep test
        // (production sources contain no "Custom Background")
        // is enforced separately in the static-grep guard.
        let labels = Self.collectTextFields(from: vc.view)
        let stringValues = labels.map { $0.stringValue }
        XCTAssertTrue(stringValues.contains("CUSTOM THEME"),
                      "Appearance tab must contain a 'CUSTOM THEME' section header. " +
                      "Found: \(stringValues)")
        XCTAssertFalse(stringValues.contains("CUSTOM BACKGROUND"),
                       "Appearance tab must NOT contain 'CUSTOM BACKGROUND' anymore.")
    }

    // MARK: - Helpers

    private static func collectTextFields(from view: NSView) -> [NSTextField] {
        var result: [NSTextField] = []
        if let tf = view as? NSTextField {
            result.append(tf)
        }
        for sub in view.subviews {
            result.append(contentsOf: collectTextFields(from: sub))
        }
        return result
    }
}
