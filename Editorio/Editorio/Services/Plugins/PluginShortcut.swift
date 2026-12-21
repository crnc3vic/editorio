//
//  PluginShortcut.swift
//  Editorio
//
//  "ctrl+alt+u" in a plugin becomes ⌃⌥U in the Plugins menu.
//

import Cocoa

struct PluginShortcut: Equatable {
    let key: String
    let modifiers: NSEvent.ModifierFlags

    init(key: String, modifiers: NSEvent.ModifierFlags) {
        self.key = key
        self.modifiers = modifiers
    }

    /// Nil for anything that is not one character plus Command or Control: a bare key would swallow typing.
    init?(_ text: String) {
        var flags: NSEvent.ModifierFlags = []
        var key: String?
        for part in text.lowercased().split(separator: "+").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            switch part {
            case "cmd", "command": flags.insert(.command)
            case "ctrl", "control": flags.insert(.control)
            case "alt", "option", "opt": flags.insert(.option)
            case "shift": flags.insert(.shift)
            default:
                guard key == nil, part.count == 1 else { return nil }
                key = part
            }
        }
        guard let key, flags.contains(.command) || flags.contains(.control) else { return nil }
        self.init(key: key, modifiers: flags)
    }

    /// Whether `menu` already uses this shortcut. The app's own shortcuts always win.
    func isTaken(in menu: NSMenu?) -> Bool {
        guard let menu else { return false }
        return menu.items.contains { item in
            if let submenu = item.submenu { return isTaken(in: submenu) }
            guard !item.keyEquivalent.isEmpty else { return false }
            var flags = item.keyEquivalentModifierMask.intersection([.command, .control, .option, .shift])
            // AppKit reads an upper-case key equivalent as Shift.
            if item.keyEquivalent != item.keyEquivalent.lowercased() { flags.insert(.shift) }
            return item.keyEquivalent.lowercased() == key && flags == modifiers
        }
    }
}
