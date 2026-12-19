//
//  EditorioApplication.swift
//  Editorio
//
//  Custom `NSApplication` subclass that hooks `sendEvent(_:)` to
//  log every input event with a high-resolution timestamp via
//  `PerfLogger`. The captured stream interleaves with action-side
//  events (tab switches, text changes, view toggles) so an
//  analyser can compute end-to-end input → result latencies for
//  every interaction.
//
//  Logged input events:
//    - mouse_down / mouse_up (button + screen coords)
//    - key_down (keycode + character if printable)
//    - scroll_wheel (deltaX / deltaY)
//
//  Disabled in Release via `PerfLogger.action`'s own `#if DEBUG`
//  guard — the override stays in place but writes nothing.
//

import Cocoa

@objc final class EditorioApplication: NSApplication {

    /// Whether we've already logged the cold-launch marker. The
    /// first `sendEvent` call is roughly when the runloop starts
    /// pumping events — useful for "when did the app become
    /// interactive" measurements.
    private var didLogFirstEvent = false

    /// Coalesce scrollWheel events so a single trackpad gesture
    /// produces ~5 log lines instead of ~50. Logs the first event
    /// of a burst and the next one only after a 80 ms gap of
    /// silence.
    private var lastScrollLogTime: TimeInterval = 0

    override func sendEvent(_ event: NSEvent) {
        if !didLogFirstEvent {
            didLogFirstEvent = true
            PerfLogger.action("first_event")
        }

        // Intercept ⌘V (paste) to convert emoji on the pasteboard to
        // :shortcode: format BEFORE any text view processes the paste.
        // This works regardless of which text view (NSTextView,
        // EditorTextView, PlainTextPasteTextView) is first responder.
        switch event.type {
        case .leftMouseDown, .rightMouseDown, .otherMouseDown:
            PerfLogger.action("mouse_down", [
                "button": String(event.buttonNumber),
                "x": String(format: "%.0f", event.locationInWindow.x),
                "y": String(format: "%.0f", event.locationInWindow.y),
                "click_count": String(event.clickCount),
                "window_title": event.window?.title ?? "<none>",
            ])
        case .leftMouseUp, .rightMouseUp, .otherMouseUp:
            PerfLogger.action("mouse_up", [
                "button": String(event.buttonNumber),
                "x": String(format: "%.0f", event.locationInWindow.x),
                "y": String(format: "%.0f", event.locationInWindow.y),
            ])
        case .keyDown:
            let chars = event.charactersIgnoringModifiers ?? ""
            // Only log printable chars verbatim; control / arrow / etc.
            // are logged as the keycode so logs stay parseable.
            let attrs: [String: String]
            if let scalar = chars.unicodeScalars.first, scalar.value >= 0x20 && scalar.value < 0x7F {
                attrs = [
                    "key": chars,
                    "code": String(event.keyCode),
                    "modifiers": modifierFlagsString(event.modifierFlags),
                ]
            } else {
                attrs = [
                    "code": String(event.keyCode),
                    "modifiers": modifierFlagsString(event.modifierFlags),
                ]
            }
            PerfLogger.action("key_down", attrs)
        case .scrollWheel:
            // Coalesce — only log the head of each burst so the log
            // stays focused on user-meaningful events.
            let now = event.timestamp
            if now - lastScrollLogTime > 0.08 {
                PerfLogger.action("scroll", [
                    "dx": String(format: "%.1f", event.scrollingDeltaX),
                    "dy": String(format: "%.1f", event.scrollingDeltaY),
                ])
                lastScrollLogTime = now
            }
        default:
            break
        }

        super.sendEvent(event)
    }

    /// Compact modifier flag dump — `c` for ⌘, `s` for ⇧, `o` for
    /// ⌥, `n` for ⌃. So `cs` means ⌘⇧, `c` alone means ⌘.
    private func modifierFlagsString(_ flags: NSEvent.ModifierFlags) -> String {
        var s = ""
        if flags.contains(.command) { s += "c" }
        if flags.contains(.shift) { s += "s" }
        if flags.contains(.option) { s += "o" }
        if flags.contains(.control) { s += "n" }
        return s.isEmpty ? "-" : s
    }

    /// N2 (RC sweep 6b28a95, HIGH 2/2): `window.isRestorable = false` stops this
    /// build WRITING Resume state, but a state left by a force-quit/crashed 5.7
    /// survived the upgrade and was replayed on the first launch: the closed
    /// document reopened beside the one the user opened, in a 730×300 window.
    /// This is AppKit's single funnel for window restoration; claiming every
    /// window with a nil result means nothing is ever restored, whoever wrote
    /// the state (D-076: closed notes never reopen). Returning true obliges us
    /// to call the handler, which we do immediately.
    override func restoreWindow(withIdentifier identifier: NSUserInterfaceItemIdentifier,
                                state: NSCoder,
                                completionHandler: @escaping (NSWindow?, Error?) -> Void) -> Bool {
        PerfLogger.action("window_restore_refused", ["id": identifier.rawValue])
        completionHandler(nil, nil)
        return true
    }
}
