//
//  KeyBinding.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Data-driven key binding registry.
//

import Cocoa

/// A symbolic identifier for an action. Stable, used in `settings.json`.
public typealias EditorioActionID = String

/// One key binding: a key (e.g. `"l"`, `"return"`, `"f1"`) plus modifiers
/// (`.command`, `.shift`, etc.).
struct KeyBinding: Equatable, Codable {
    let key: String
    /// Stored as a raw bitmask of `NSEvent.ModifierFlags` (deviceIndependent).
    let modifiersRaw: UInt

    init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifiersRaw = modifiers.rawValue
    }

    var modifiers: NSEvent.ModifierFlags {
        return NSEvent.ModifierFlags(rawValue: modifiersRaw)
    }

    /// Render as a human-readable string (`⌘L`, `⇧⌘W`).
    var displayString: String {
        var out = ""
        if modifiers.contains(.control) { out += "⌃" }
        if modifiers.contains(.option)  { out += "⌥" }
        if modifiers.contains(.shift)   { out += "⇧" }
        if modifiers.contains(.command) { out += "⌘" }
        out += key.uppercased()
        return out
    }
}

/// Default + user-overridable key bindings. Loaded from `settings.json` (if
/// present) on app launch; otherwise the built-in defaults are used.
final class KeyBindingRegistry {

    static let shared = KeyBindingRegistry()

    /// Built-in defaults, sourced from spec §3. Maps action ID → binding.
    static let defaults: [EditorioActionID: KeyBinding] = [
        // File
        "file.new":         KeyBinding(key: "n", modifiers: [.command]),
        "file.newTab":      KeyBinding(key: "t", modifiers: [.command]),
        "file.open":        KeyBinding(key: "o", modifiers: [.command]),
        "file.save":        KeyBinding(key: "s", modifiers: [.command]),
        "file.saveAs":      KeyBinding(key: "s", modifiers: [.command, .shift]),
        "file.close":       KeyBinding(key: "w", modifiers: [.command]),
        "file.closeAll":    KeyBinding(key: "w", modifiers: [.command, .shift]),
        "file.print":       KeyBinding(key: "p", modifiers: [.command, .option]),
        "file.exportPDF":   KeyBinding(key: "e", modifiers: [.command, .shift]),

        // Editing
        "edit.undo":        KeyBinding(key: "z", modifiers: [.command]),
        "edit.redo":        KeyBinding(key: "z", modifiers: [.command, .shift]),
        "edit.cut":         KeyBinding(key: "x", modifiers: [.command]),
        "edit.copy":        KeyBinding(key: "c", modifiers: [.command]),
        "edit.paste":       KeyBinding(key: "v", modifiers: [.command]),
        "edit.selectAll":   KeyBinding(key: "a", modifiers: [.command]),
        "edit.selectLine":  KeyBinding(key: "l", modifiers: [.command]),
        "edit.selectNext":  KeyBinding(key: "d", modifiers: [.command]),
        "edit.toggleLineComment":  KeyBinding(key: "/", modifiers: [.command]),
        "edit.toggleBlockComment": KeyBinding(key: "/", modifiers: [.command, .shift]),

        // Search / Nav
        "find.find":            KeyBinding(key: "f", modifiers: [.command]),
        "find.replace":         KeyBinding(key: "f", modifiers: [.command, .option]),
        "find.findNext":        KeyBinding(key: "g", modifiers: [.command]),
        "find.findPrevious":    KeyBinding(key: "g", modifiers: [.command, .shift]),
        "find.projectSearch":   KeyBinding(key: "f", modifiers: [.command, .shift]),
        "nav.quickOpen":        KeyBinding(key: "p", modifiers: [.command]),
        "nav.commandPalette":   KeyBinding(key: "p", modifiers: [.command, .shift]),
        "nav.goToLine":         KeyBinding(key: "g", modifiers: [.control]),

        // View
        "view.zoomIn":          KeyBinding(key: "=", modifiers: [.command]),
        // ⌘+ alias for zoom-in: "+" arrives as its own character (Shift kept in
        // charactersIgnoringModifiers), so it needs its own binding, not [.shift].
        "view.zoomInAlt":       KeyBinding(key: "+", modifiers: [.command]),
        "view.zoomOut":         KeyBinding(key: "-", modifiers: [.command]),
        "view.resetZoom":       KeyBinding(key: "0", modifiers: [.command]),
        "view.toggleSourceView": KeyBinding(key: "u", modifiers: [.command]),
        // NOTE: `view.toggleMinimap` (⌥⌘M) and `view.splitEditor` (⌘⇧L)
        // were removed from the View menu — the minimap is always-on
        // by default and the split-pane implementation never shipped
        // a usable two-viewport experience. Their key bindings are
        // dropped here so the shortcuts don't fire dead actions.
        "view.toggleSidebar":   KeyBinding(key: "b", modifiers: [.command]),
        "view.toggleSidebar2":  KeyBinding(key: "\\", modifiers: [.command]),
        "view.distractionFree": KeyBinding(key: "d", modifiers: [.command, .shift]),
    ]

    /// Live merge of defaults + user overrides.
    private(set) var bindings: [EditorioActionID: KeyBinding] = KeyBindingRegistry.defaults
    private var overrides: [EditorioActionID: KeyBinding] = [:]

    /// Apply a user override (e.g. from `settings.json`).
    func setOverride(_ binding: KeyBinding, for action: EditorioActionID) {
        overrides[action] = binding
        bindings[action] = binding
    }

    /// Reset a single override back to the default.
    func clearOverride(for action: EditorioActionID) {
        overrides.removeValue(forKey: action)
        bindings[action] = KeyBindingRegistry.defaults[action]
    }

    /// Resets all user overrides.
    func resetToDefaults() {
        overrides.removeAll()
        bindings = KeyBindingRegistry.defaults
    }

    /// All current override entries, suitable for serialisation.
    var currentOverrides: [EditorioActionID: KeyBinding] {
        return overrides
    }

    /// Replace overrides with a freshly-loaded set (e.g. from settings.json).
    func loadOverrides(_ entries: [EditorioActionID: KeyBinding]) {
        overrides = entries
        bindings = KeyBindingRegistry.defaults
        for (k, v) in entries {
            bindings[k] = v
        }
    }
}
