//
//  EscapeDismissibleWindow.swift
//  Editorio
//
//  Created on 2026-08-24 (UX-17).
//
//  An `NSWindow` that closes itself on Esc.
//
//  Why the window and not the window controller: AppKit routes Esc as
//  `cancelOperation(_:)` starting at the window's *first responder* and walking
//  the responder chain. For the About and Preferences panels the chain ends at
//  the window — `NSWindowController` is not part of it — so an override on the
//  controller is never reached (measured: an instrumented
//  `PreferencesWindowController.cancelOperation` logged zero hits while Esc was
//  confirmed delivered to the app). `NSWindow` is the last link that both
//  panels share, so one subclass fixes both without touching either content
//  hierarchy.
//
//  Deliberately does NOT implement ⌘W: that key equivalent is claimed by the
//  File menu's `closeActiveTab(_:)` item and is resolved by menu-item
//  validation, not by `keyDown`, so it is answered by the window *controllers*
//  instead.
//

import Cocoa

/// A panel-style window that treats Esc as "close me" — the standard macOS
/// gesture for About boxes and Settings.
final class EscapeDismissibleWindow: NSWindow {

    override func cancelOperation(_ sender: Any?) {
        // `performClose` (not `close`) so the standard close path runs:
        // delegate consultation, the window's own animation, and correct
        // key-window hand-back to the document window underneath.
        performClose(sender)
    }
}
