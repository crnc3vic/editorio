//
//  OpenDocumentRegistry.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Global registry of open `MarkdownDocument` windows. Exists because
//  the tab bar sets
//  `NSWindow.tabbingMode = .disallowed` on every document window, which
//  prevents the macOS system tab bar from ever appearing — solving the
//  "two stacked tab bars" complaint at the source. With system tabbing
//  off, `NSWindow.tabbedWindows` only ever returns the host window
//  itself, so our custom `TabBarView` can no longer rely on it to
//  enumerate the user's open files. This registry takes over that role:
//  a single shared list of all currently-open document windows, ordered
//  by registration time, observable via NotificationCenter.
//
//  Threading: all mutation and read access on the main thread. Posting
//  the change notification synchronously preserves the same ordering
//  guarantees the previous `tabbedWindows` flow had.
//

import Cocoa

extension Notification.Name {
    /// Posted by `OpenDocumentRegistry` whenever the set of open
    /// document windows changes (register / unregister / reorder).
    /// `userInfo["windows"]` is the new ordered array of windows.
    static let openDocumentRegistryDidChange =
        Notification.Name("EditorioOpenDocumentRegistryDidChange")
}

final class OpenDocumentRegistry {

    // MARK: Singleton

    static let shared = OpenDocumentRegistry()

    // MARK: Storage

    /// Ordered list of currently-open document windows. Order matches
    /// the user's tab order — register appends, reorder permutes.
    /// Public read; mutations only via the dedicated methods.
    private(set) var windows: [NSWindow] = []

    // MARK: Init

    init() {}

    // MARK: Mutation

    /// Append `window` to the registry if not already present.
    /// Idempotent — repeated calls with the same window are no-ops.
    /// Also makes the new window the **only**
    /// visible document window. With `tabbingMode = .disallowed`, each
    /// document opens in its own NSWindow at the AppKit level, but the
    /// user wants a single-window UX where Cmd+T appears to "add a
    /// tab" to the current window. We achieve that by showing only
    /// the most recently registered window and hiding the rest. Each
    /// window's custom `TabBarView` still lists every open document
    /// (driven by this registry's notifications), so clicking any tab
    /// brings the corresponding window forward and hides the others.
    func register(_ window: NSWindow) {
        guard !windows.contains(where: { $0 === window }) else { return }
        windows.append(window)
        notifyDidChange()
        // Immediately make this newly-registered window the only
        // visible one. Done synchronously so there's no flicker
        // between the new window appearing and the old one hiding.
        makeOnlyVisible(window)
    }

    /// Remove `window` from the registry if present. When the unregistered window was the visible one, automatically
    /// promote the next remaining document window so the user always
    /// sees one window after closing a tab.
    func unregister(_ window: NSWindow) {
        let originalCount = windows.count
        windows.removeAll { $0 === window }
        if windows.count != originalCount {
            notifyDidChange()
        }
        // If a window remains, make sure exactly one is visible.
        if let next = windows.last {
            makeOnlyVisible(next)
        }
    }

    /// Show the given window and hide every other registered document
    /// window. Caller is responsible for the window already being in
    /// the registry. Idempotent — re-applying when the visible window
    /// is already correct just re-asserts key status. Public so
    /// `TabBarViewModel.activate(id:)` can call it from tab clicks.
    ///
    /// **Flicker elimination:** wraps the visibility swap in
    /// `NSAnimationContext.beginGrouping` with implicit animation
    /// disabled, hides every other registered window FIRST, then
    /// orders the target window to the front. AppKit's screen-update
    /// coalescing (via `NSDisableScreenUpdates`) batches both
    /// operations into a single frame so the user never sees an
    /// intermediate state where two windows are visible side-by-side
    /// or the new window paints before the old one disappears.
    func makeOnlyVisible(_ window: NSWindow) {
        // Defer all screen redraws until after the swap so the user
        // never observes the half-completed state. The matching
        // `NSEnableScreenUpdates()` happens at the end of this call.
        NSDisableScreenUpdates()
        defer { NSEnableScreenUpdates() }

        NSAnimationContext.beginGrouping()
        NSAnimationContext.current.duration = 0
        NSAnimationContext.current.allowsImplicitAnimation = false
        defer { NSAnimationContext.endGrouping() }

        // Hide every OTHER visible window first so the screen-update
        // coalesce sees a single combined transition rather than a
        // two-step show-then-hide that flashes.
        for w in windows where w !== window && w.isVisible {
            w.orderOut(nil)
        }
        // Then bring the target window to the front and make it key.
        window.makeKeyAndOrderFront(nil)
    }

    /// Reorder a window from `fromIndex` to `toIndex`.
    func reorder(fromIndex: Int, toIndex: Int) {
        guard fromIndex >= 0, fromIndex < windows.count,
              toIndex >= 0, toIndex < windows.count,
              fromIndex != toIndex else { return }
        let moving = windows.remove(at: fromIndex)
        let clampedTo = max(0, min(toIndex, windows.count))
        windows.insert(moving, at: clampedTo)
        notifyDidChange()
    }

    /// Bring a registered window to the front (key + main).
    func makeKey(_ window: NSWindow) {
        guard windows.contains(where: { $0 === window }) else { return }
        window.makeKeyAndOrderFront(nil)
    }

    /// Test seam — empty the registry. Production code should never
    /// call this; tests use it to start from a clean slate.
    func unregisterAllForTesting() {
        windows.removeAll()
        notifyDidChange()
    }

    /// Test seam — directly inject a synthetic window list.
    func seedForTesting(_ windows: [NSWindow]) {
        self.windows = windows
        notifyDidChange()
    }

    // MARK: Notify

    private func notifyDidChange() {
        NotificationCenter.default.post(
            name: .openDocumentRegistryDidChange,
            object: self,
            userInfo: ["windows": windows]
        )
    }
}
