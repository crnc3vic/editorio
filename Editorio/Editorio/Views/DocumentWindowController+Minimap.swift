//
//  DocumentWindowController+Minimap.swift
//  Editorio
//
//  Created 2026-09-16 — minimap show/hide toggle (View menu, ⇧⌘M, persisted).
//
//  Extracted from `DocumentWindowController.swift`, which is over the
//  CONTRIBUTING.md, "File size limits" "Never" cap and frozen: it may not grow. This file holds the
//  window-level minimap actions and their menu validation.
//
//  The two-entry-point split is the important part. `toggleMinimap()` is
//  behaviour-only and is what `DistractionFreeController` brackets with;
//  `userToggleMinimap()` is what ⇧⌘M and the View-menu item invoke, and it
//  alone persists the global preference and propagates it to sibling windows.
//  Collapsing these into one method would make entering/leaving
//  distraction-free rewrite the user's saved preference for every window.
//

import Cocoa

extension DocumentWindowController {

    // MARK: - Actions

    /// Toggles minimap visibility for this window only, without touching the
    /// persisted preference. Internal bracketing path (distraction-free).
    @objc func toggleMinimap() {
        contentContainer?.toggleMinimap()
    }

    /// The user-facing ⇧⌘M / View → Hide Minimap action: applies, persists
    /// globally, and propagates to every open window.
    @objc func userToggleMinimap() {
        contentContainer?.userToggleMinimap()
    }

    /// Whether the minimap is currently visible in this window.
    var isShowingMinimap: Bool {
        contentContainer?.isShowingMinimap ?? false
    }

    // MARK: - Menu validation

    /// Validates the minimap menu items.
    ///
    /// Returns `nil` when `menuItem` is not a minimap item, so the caller's
    /// remaining `validateMenuItem` chain continues unchanged — the branch
    /// reads as a normal early-exit rather than a special case.
    ///
    /// Title mirroring follows the sibling Sidebar item: the item names the
    /// action it will perform, not the current state.
    func validateMinimapMenuItem(_ menuItem: NSMenuItem) -> Bool? {
        guard menuItem.action == #selector(userToggleMinimap)
            || menuItem.action == #selector(toggleMinimap) else { return nil }
        menuItem.title = isShowingMinimap ? "Hide Minimap" : "Show Minimap"
        return true
    }
}
