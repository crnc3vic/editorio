//
//  EditorioSettingsTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class EditorioSettingsTests: XCTestCase {

    func test_defaultSettings_haveAllNilFields() {
        let s = EditorioSettings()
        XCTAssertNil(s.fontFamily)
        XCTAssertNil(s.fontSize)
        XCTAssertNil(s.theme)
        XCTAssertNil(s.tabSize)
        XCTAssertNil(s.keyBindings)
    }

    func test_decode_emptyJSON_returnsDefaults() {
        let json = "{}".data(using: .utf8)!
        let s = EditorioSettings.decode(from: json)
        XCTAssertNil(s.fontFamily)
        XCTAssertNil(s.tabSize)
    }

    func test_decode_partialJSON_loadsKnownFields() {
        let json = """
            {
              "fontFamily": "SF Mono",
              "fontSize": 14,
              "tabSize": 2,
              "minimapVisible": false
            }
            """.data(using: .utf8)!
        let s = EditorioSettings.decode(from: json)
        XCTAssertEqual(s.fontFamily, "SF Mono")
        XCTAssertEqual(s.fontSize, 14)
        XCTAssertEqual(s.tabSize, 2)
        XCTAssertEqual(s.minimapVisible, false)
        // Unspecified fields stay nil.
        XCTAssertNil(s.theme)
    }

    func test_encode_roundTrip() throws {
        var s = EditorioSettings()
        s.fontFamily = "JetBrains Mono"
        s.fontSize = 13
        s.tabSize = 4
        s.indentUsingTabs = false
        s.smartPairing = true
        s.lineWrap = false
        s.theme = "default-dark"
        let data = try s.encoded()
        let decoded = EditorioSettings.decode(from: data)
        XCTAssertEqual(decoded, s)
    }

    // MARK: - Side-by-side split view (docs/design/split-view.md)

    func test_sideBySideFields_defaultToNil() {
        let s = EditorioSettings()
        XCTAssertNil(s.sideBySideEnabled)
        XCTAssertNil(s.sideBySideFraction)
    }

    func test_sideBySideFields_roundTrip() throws {
        var s = EditorioSettings()
        s.sideBySideEnabled = true
        s.sideBySideFraction = 0.62
        let data = try s.encoded()
        let decoded = EditorioSettings.decode(from: data)
        XCTAssertEqual(decoded.sideBySideEnabled, true)
        XCTAssertEqual(decoded.sideBySideFraction, 0.62)
        XCTAssertEqual(decoded, s)
    }

    func test_sideBySideFields_decodeFromPartialJSON() {
        let json = """
            {
              "sideBySideEnabled": true,
              "sideBySideFraction": 0.35
            }
            """.data(using: .utf8)!
        let s = EditorioSettings.decode(from: json)
        XCTAssertEqual(s.sideBySideEnabled, true)
        XCTAssertEqual(s.sideBySideFraction, 0.35)
        // Split state must not bleed into the opening-mode contract
        // — `defaultDisplayMode` stays untouched.
        XCTAssertNil(s.defaultDisplayMode)
    }

    func test_sideBySideFields_absentFromLegacyJSON_staysNil() {
        // Existing users' settings.json has no split keys; decoding must
        // leave both nil (== feature off) rather than defaulting to on.
        let json = """
            { "fontSize": 13, "theme": "default-dark" }
            """.data(using: .utf8)!
        let s = EditorioSettings.decode(from: json)
        XCTAssertNil(s.sideBySideEnabled)
        XCTAssertNil(s.sideBySideFraction)
    }

    func test_decode_invalidJSON_returnsDefaults() {
        let data = "not json".data(using: .utf8)!
        let s = EditorioSettings.decode(from: data)
        XCTAssertNil(s.fontFamily)
    }

    func test_keyBindingEntry_roundTripWithKeyBinding() {
        let original = KeyBinding(key: "p", modifiers: [.command, .shift])
        let entry = EditorioSettings.KeyBindingEntry(from: original)
        XCTAssertEqual(entry.key, "p")
        XCTAssertTrue(entry.modifiers.contains("command"))
        XCTAssertTrue(entry.modifiers.contains("shift"))

        let restored = entry.toBinding()
        XCTAssertEqual(restored, original)
    }

    func test_settingsStore_loadFromMissingFile_returnsDefaults() {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "editorio-test-\(UUID().uuidString).json"
        )
        let store = SettingsStore.shared
        let s = store.load(from: tempURL)
        XCTAssertNil(s.fontFamily)
    }

    func test_settingsStore_saveAndLoad_roundTrip() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "editorio-test-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var snapshot = EditorioSettings()
        snapshot.fontFamily = "TestFont"
        snapshot.tabSize = 3
        let data = try snapshot.encoded()
        try data.write(to: tempURL)

        let loaded = SettingsStore.shared.load(from: tempURL)
        XCTAssertEqual(loaded.fontFamily, "TestFont")
        XCTAssertEqual(loaded.tabSize, 3)
    }

    func test_settingsStore_appliesKeyBindingOverrides() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "editorio-test-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: tempURL) }

        var snapshot = EditorioSettings()
        snapshot.keyBindings = [
            "edit.selectLine": EditorioSettings.KeyBindingEntry(key: "x", modifiers: ["command", "option"])
        ]
        try snapshot.encoded().write(to: tempURL)

        // Mutate registry to non-default
        KeyBindingRegistry.shared.resetToDefaults()
        XCTAssertEqual(KeyBindingRegistry.shared.bindings["edit.selectLine"]?.key, "l")

        // Load + apply.
        _ = SettingsStore.shared.load(from: tempURL)
        XCTAssertEqual(KeyBindingRegistry.shared.bindings["edit.selectLine"]?.key, "x")

        // Cleanup
        KeyBindingRegistry.shared.resetToDefaults()
    }

    // MARK: - Fix 5: defaultDisplayMode fallback in TabModel.persistedDisplayMode

    /// Helper that temporarily overrides `SettingsStore.shared.current.defaultDisplayMode`
    /// and restores it after `body` runs. Uses `SettingsStore.update { }` (the only
    /// public mutation API) and saves a copy of the full settings snapshot for restore.
    private func withDefaultDisplayMode(_ value: String?, body: () -> Void) {
        // Capture a full snapshot before mutation.
        let snapshot = SettingsStore.shared.current
        // Mutate in-memory (and save to disk atomically through update).
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = value
            s.tabBarDisplayModeByURL = nil   // legacy field — always nil after migration
        }
        defer {
            // Restore unconditionally via update so in-memory AND disk are both restored.
            try? SettingsStore.shared.update { s in s = snapshot }
        }
        body()
    }

    /// When `defaultDisplayMode == "source"` in settings and the markdown
    /// document has no `preferredDisplayMode` in-memory pin,
    /// `persistedDisplayMode(for:)` must return `.source`.
    ///
    /// Before Fix 5 the method hardcoded `.preview` as the fallback and
    /// never consulted `defaultDisplayMode`.
    func test_persistedDisplayMode_returnsSource_whenDefaultDisplayModeIsSource() {
        withDefaultDisplayMode("source") {
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.setDocumentKind(.markdown)
            doc.applyReplaceAll("# Test\n")
            doc.preferredDisplayMode = nil

            let mode = TabModel.persistedDisplayMode(for: doc)
            XCTAssertEqual(mode, .source,
                           "Fix 5: persistedDisplayMode must fall back to settings.defaultDisplayMode='source' when no per-document override exists")
        }
    }

    /// Complement: when `defaultDisplayMode == "preview"`, the fallback
    /// must be `.preview` — the historic default for markdown docs.
    func test_persistedDisplayMode_returnsPreview_whenDefaultDisplayModeIsPreview() {
        withDefaultDisplayMode("preview") {
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.setDocumentKind(.markdown)
            doc.applyReplaceAll("# Test\n")
            doc.preferredDisplayMode = nil

            let mode = TabModel.persistedDisplayMode(for: doc)
            XCTAssertEqual(mode, .preview,
                           "Fix 5: persistedDisplayMode must return .preview when defaultDisplayMode='preview'")
        }
    }

    /// When `defaultDisplayMode` is nil (no explicit preference), the
    /// fallback must be `.preview` — the original, pre-Fix-5 behaviour
    /// is preserved so no regression is introduced on upgrades.
    func test_persistedDisplayMode_returnsPreview_whenDefaultDisplayModeIsNil() {
        withDefaultDisplayMode(nil) {
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.setDocumentKind(.markdown)
            doc.applyReplaceAll("# Test\n")
            doc.preferredDisplayMode = nil

            // After update { s.defaultDisplayMode = nil }, the in-memory
            // value is nil. TabModel.persistedDisplayMode reads:
            //   SettingsStore.shared.current.defaultDisplayMode ?? "preview"
            // → "preview" → .preview
            let mode = TabModel.persistedDisplayMode(for: doc)
            XCTAssertEqual(mode, .preview,
                           "Fix 5: when defaultDisplayMode is nil, persistedDisplayMode must still return .preview (nil ?? 'preview' fallback)")
        }
    }

    // MARK: - Schema backward compat: tabBarDisplayModeByURL decodes but is dead

    /// The deprecated `tabBarDisplayModeByURL` field must still decode
    /// from legacy settings.json files (backward compat). The field is
    /// functionally dead but must not cause decode failures.
    func test_tabBarDisplayModeByURL_decodesFromLegacyJSON() {
        let json = """
            {
              "defaultDisplayMode": "preview",
              "tabBarDisplayModeByURL": {
                "file:///tmp/a.md": "source",
                "file:///tmp/b.md": "preview"
              }
            }
            """.data(using: .utf8)!
        let s = EditorioSettings.decode(from: json)
        // The field decodes successfully.
        XCTAssertNotNil(s.tabBarDisplayModeByURL,
                        "Legacy tabBarDisplayModeByURL must still decode for backward compat")
        XCTAssertEqual(s.tabBarDisplayModeByURL?["file:///tmp/a.md"], "source")
    }

    /// After SettingsStore.load(), any legacy `tabBarDisplayModeByURL`
    /// entries must be cleared.
    func test_settingsStore_load_clearsLegacyPerURLEntries() throws {
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent(
            "editorio-test-migration-\(UUID().uuidString).json"
        )
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Write a settings file with legacy per-URL entries.
        var snapshot = EditorioSettings()
        snapshot.defaultDisplayMode = "preview"
        snapshot.tabBarDisplayModeByURL = ["file:///tmp/stale.md": "source"]
        try snapshot.encoded().write(to: tempURL)

        // Load — migration should clear the field.
        let loaded = SettingsStore.shared.load(from: tempURL)
        XCTAssertNil(loaded.tabBarDisplayModeByURL,
                     "SettingsStore.load must clear legacy tabBarDisplayModeByURL")

        // Verify it was also persisted to disk.
        let reloaded = EditorioSettings.decode(from: try Data(contentsOf: tempURL))
        XCTAssertNil(reloaded.tabBarDisplayModeByURL,
                     "Migration must persist the nil to disk")
    }
}
