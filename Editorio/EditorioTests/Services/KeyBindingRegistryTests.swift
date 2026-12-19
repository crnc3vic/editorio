//
//  KeyBindingRegistryTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
import Cocoa
@testable import Editorio

final class KeyBindingRegistryTests: XCTestCase {

    override func setUp() {
        super.setUp()
        KeyBindingRegistry.shared.resetToDefaults()
    }

    override func tearDown() {
        KeyBindingRegistry.shared.resetToDefaults()
        super.tearDown()
    }

    func test_defaults_includeAllSpecActions() {
        // Spot-check against §3 of the spec.
        let r = KeyBindingRegistry.shared
        XCTAssertEqual(r.bindings["edit.selectLine"]?.key, "l")
        XCTAssertEqual(r.bindings["edit.selectLine"]?.modifiers, [.command])
        XCTAssertEqual(r.bindings["edit.selectNext"]?.key, "d")
        XCTAssertEqual(r.bindings["nav.commandPalette"]?.modifiers, [.command, .shift])
        XCTAssertEqual(r.bindings["nav.goToLine"]?.modifiers, [.control])
    }

    func test_setOverride_replacesBinding() {
        let r = KeyBindingRegistry.shared
        r.setOverride(KeyBinding(key: "x", modifiers: [.command, .option]), for: "edit.selectLine")
        XCTAssertEqual(r.bindings["edit.selectLine"]?.key, "x")
        XCTAssertEqual(r.bindings["edit.selectLine"]?.modifiers, [.command, .option])
        XCTAssertEqual(r.currentOverrides.count, 1)
    }

    func test_clearOverride_revertsToDefault() {
        let r = KeyBindingRegistry.shared
        r.setOverride(KeyBinding(key: "x", modifiers: [.command]), for: "edit.selectLine")
        r.clearOverride(for: "edit.selectLine")
        XCTAssertEqual(r.bindings["edit.selectLine"]?.key, "l")
        XCTAssertEqual(r.currentOverrides.count, 0)
    }

    func test_resetToDefaults_clearsAllOverrides() {
        let r = KeyBindingRegistry.shared
        r.setOverride(KeyBinding(key: "x", modifiers: [.command]), for: "edit.selectLine")
        r.setOverride(KeyBinding(key: "y", modifiers: [.command]), for: "edit.selectNext")
        r.resetToDefaults()
        XCTAssertEqual(r.bindings["edit.selectLine"]?.key, "l")
        XCTAssertEqual(r.bindings["edit.selectNext"]?.key, "d")
        XCTAssertEqual(r.currentOverrides.count, 0)
    }

    func test_displayString_rendersModifiers() {
        let b = KeyBinding(key: "p", modifiers: [.command, .shift])
        XCTAssertEqual(b.displayString, "⇧⌘P")
    }

    func test_loadOverrides_replacesAll() {
        let r = KeyBindingRegistry.shared
        r.loadOverrides([
            "edit.selectLine": KeyBinding(key: "x", modifiers: [.command])
        ])
        XCTAssertEqual(r.bindings["edit.selectLine"]?.key, "x")
        XCTAssertEqual(r.currentOverrides.count, 1)
    }
}
