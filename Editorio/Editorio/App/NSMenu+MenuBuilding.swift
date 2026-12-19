//
//  NSMenu+MenuBuilding.swift
//  Editorio
//
//  Extracted from AppDelegate+Menu.swift on 2026-08-25 (CONTRIBUTING.md, "File size limits" ratchet —
//  the ⌘+ zoom-alias fix in da05dc0 pushed AppDelegate+Menu.swift to 304 code
//  lines, over the 300 "Never" cap for a service, with no offsetting
//  extraction). Moving these two helpers out brings that file back to ~279.
//
//  A clean seam: both helpers are pure NSMenu convenience wrappers with no
//  knowledge of AppDelegate, the menu layout, or any app state. `internal`
//  rather than the previous `private` only because they now live in a separate
//  file; they are not intended for use outside menu construction.
//
//  Pure code motion; no behavioural change. (The two doc comments were
//  mis-paired with their functions in the source file — a leftover from the
//  2026-08-24 §7 cleanup — and are re-paired here, comments only.)
//

import Cocoa

// MARK: - Menu construction helpers

extension NSMenu {
    /// Append an item whose action targets `target` (the app delegate), for the
    /// menu commands the delegate implements itself rather than routing through
    /// the responder chain.
    ///
    /// Collapses the create / set-target / add triple that was repeated
    /// verbatim six times (§7 in-file cleanup, 2026-08-24 — no behaviour
    /// change; it also offsets the About-item growth, CONTRIBUTING.md, "File size limits").
    @discardableResult
    func addTargetedItem(_ title: String,
                         _ action: Selector,
                         _ keyEquivalent: String,
                         target: AnyObject) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = target
        addItem(item)
        return item
    }

    /// Append an item whose action routes through the **responder chain**
    /// (`target = nil`), which is how a focused text view gets to handle
    /// Cut/Copy/Paste/Undo and friends.
    ///
    /// Collapses the four-line create / set-mask / nil-target / add sequence
    /// that was repeated verbatim for every such item (§7 in-file cleanup,
    /// 2026-08-24 — no behavior change; it also offsets the session-restore
    /// growth in this file, CONTRIBUTING.md, "File size limits"). `.command` is implicit in
    /// `keyEquivalent:`, so `modifiers` is only passed when an item needs more.
    ///
    /// Returns the created item so callers can set the rarer per-item flags
    /// (e.g. the hidden ⌘+ zoom alias needs `allowsKeyEquivalentWhenHidden`).
    @discardableResult
    func addResponderItem(_ title: String,
                          _ action: Selector,
                          _ keyEquivalent: String,
                          _ modifiers: NSEvent.ModifierFlags? = nil) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        if let modifiers = modifiers { item.keyEquivalentModifierMask = modifiers }
        item.target = nil
        addItem(item)
        return item
    }
}
