//
//  CommandRegistry.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Builds a `[PaletteItem]` list from the live menu hierarchy for the
//  command palette. Each leaf menu item becomes one palette entry whose
//  action invokes the menu item via the responder chain.
//

import Cocoa

enum CommandRegistry {

    /// Walks `mainMenu` and emits a flat list of selectable commands.
    /// Excludes separators and items with no action (parent items, etc.).
    static func collectAllCommands(from mainMenu: NSMenu?) -> [PaletteItem] {
        guard let mainMenu = mainMenu else { return [] }
        var items: [PaletteItem] = []
        for top in mainMenu.items {
            walk(top, prefix: "", into: &items)
        }
        return items
    }

    private static func walk(_ menuItem: NSMenuItem, prefix: String, into items: inout [PaletteItem]) {
        if menuItem.isSeparatorItem { return }
        let label: String
        if prefix.isEmpty {
            label = menuItem.title
        } else {
            label = prefix + " › " + menuItem.title
        }
        if let submenu = menuItem.submenu {
            for child in submenu.items {
                walk(child, prefix: label, into: &items)
            }
            return
        }
        guard menuItem.action != nil, !menuItem.title.isEmpty else { return }
        let shortcut = shortcutDescription(for: menuItem)
        items.append(PaletteItem(
            id: label,
            title: menuItem.title,
            subtitle: prefix + (shortcut.isEmpty ? "" : "  •  " + shortcut),
            action: { [weak menuItem] in
                guard let menuItem = menuItem else { return }
                NSApp.sendAction(menuItem.action!, to: menuItem.target, from: menuItem)
            }
        ))
    }

    private static func shortcutDescription(for item: NSMenuItem) -> String {
        let key = item.keyEquivalent
        if key.isEmpty { return "" }
        let mods = item.keyEquivalentModifierMask
        var desc = ""
        if mods.contains(.control) { desc += "⌃" }
        if mods.contains(.option)  { desc += "⌥" }
        if mods.contains(.shift)   { desc += "⇧" }
        if mods.contains(.command) { desc += "⌘" }
        desc += key.uppercased()
        return desc
    }
}
