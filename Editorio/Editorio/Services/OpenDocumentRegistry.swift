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
    func register(_ window: NSWindow) {
        guard !windows.contains(where: { $0 === window }) else { return }
        windows.append(window)
        notifyDidChange()
    }

    /// Remove `window` from the registry if present.
    func unregister(_ window: NSWindow) {
        let originalCount = windows.count
        windows.removeAll { $0 === window }
        if windows.count != originalCount { notifyDidChange() }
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
