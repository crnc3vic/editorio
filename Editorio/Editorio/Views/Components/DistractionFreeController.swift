//
//  DistractionFreeController.swift
//  Editorio
//
//  Created 2026-08-23 (Batch C, fix C2).
//
//  WHY THIS FILE EXISTS
//  --------------------
//  App Store feedback: "Distraction free mode doesn't change anything."
//  It was accurate. The previous implementation lived inline in
//  `DocumentWindowController.toggleDistractionFree(_:)` and hid exactly
//  two things — the sidebar and the minimap — while its own docstring
//  promised the status bar and view-mode toggle too. The sidebar is
//  hidden by default (2026-05-21) and users who had also dismissed the
//  minimap therefore saw *literally nothing happen* on ⌘⇧D.
//
//  The logic lives here rather than in the window controller because
//  `DocumentWindowController` is over the CONTRIBUTING.md, "File size limits" "Never" cap (881
//  code lines) and frozen: it may not grow. Extracting the snapshot +
//  apply/restore state machine into a focused type keeps the call site a
//  two-liner and gives the behaviour a testable home.
//

import AppKit

/// Owns distraction-free mode for a single document window: which chrome
/// was visible before entering, hiding it on enter, and putting it back
/// on exit.
///
/// **Restore semantics (the edge case that matters).** The snapshot is
/// taken once, on entry, and is authoritative on exit. If the user
/// toggles a chrome element *manually* while distraction-free is active
/// (e.g. presses ⌘B to peek at the sidebar), exiting still restores the
/// pre-entry state — the manual toggle is treated as a temporary peek,
/// not a new baseline.
///
/// That rule is chosen because it is the only one that is *predictable
/// without memory*: "⌘⇧D off returns the window to exactly how it looked
/// before ⌘⇧D on." The alternative (manual toggles rewrite the snapshot)
/// makes the exit result depend on an invisible history the user cannot
/// inspect, and it silently loses the original layout. Predictability
/// wins over cleverness for a reversible view command.
final class DistractionFreeController {

    /// Chrome visibility captured at the moment distraction-free mode was
    /// entered. Every field is "was this visible before we hid things".
    struct Snapshot {
        var sidebar: Bool
        var minimap: Bool
        var statusBar: Bool
        var tabBar: Bool
        /// Window title/titlebar chrome state. Restored verbatim so a
        /// window that was already borderless-ish stays that way.
        var titleVisibility: NSWindow.TitleVisibility
        var titlebarAppearsTransparent: Bool
    }

    /// Whether distraction-free mode is currently active.
    private(set) var isActive: Bool = false

    /// Non-nil exactly while `isActive` is true.
    private(set) var snapshot: Snapshot?

    // MARK: - Entry / exit

    /// Toggles distraction-free mode for `container` in `window`.
    ///
    /// Returns the new active state so the caller can drive menu item
    /// state without duplicating the flag.
    @discardableResult
    func toggle(container: ContentContainerViewController?, window: NSWindow?) -> Bool {
        if isActive {
            exit(container: container, window: window)
        } else {
            enter(container: container, window: window)
        }
        return isActive
    }

    /// Hides sidebar, minimap, status bar, tab bar and the window's title
    /// text, after recording what was visible.
    private func enter(container: ContentContainerViewController?, window: NSWindow?) {
        // Capture BEFORE mutating anything, so the snapshot describes the
        // user's real layout rather than a half-collapsed one.
        let snap = Snapshot(
            sidebar: container?.isShowingSidebar ?? false,
            minimap: container?.isShowingMinimap ?? true,
            statusBar: container?.isShowingStatusBar ?? true,
            tabBar: container?.isShowingTabBar ?? true,
            titleVisibility: window?.titleVisibility ?? .visible,
            titlebarAppearsTransparent: window?.titlebarAppearsTransparent ?? false
        )
        snapshot = snap
        isActive = true

        // Sidebar / minimap are toggle-style APIs (no setter), so only
        // call them when the current state differs from the target.
        if snap.sidebar { container?.toggleSidebar() }
        if snap.minimap { container?.toggleMinimap() }
        container?.setStatusBarHidden(true)
        container?.setTabBarHidden(true)
        applyTitlebarChrome(hidden: true, window: window)
    }

    /// Restores the snapshot taken on entry. Tolerant of the user having
    /// changed things in between: every element is compared against the
    /// snapshot and only moved if it disagrees.
    private func exit(container: ContentContainerViewController?, window: NSWindow?) {
        isActive = false
        guard let snap = snapshot else { return }
        snapshot = nil

        if (container?.isShowingSidebar ?? false) != snap.sidebar {
            container?.toggleSidebar()
        }
        if (container?.isShowingMinimap ?? false) != snap.minimap {
            container?.toggleMinimap()
        }
        container?.setStatusBarHidden(!snap.statusBar)
        container?.setTabBarHidden(!snap.tabBar)

        // Restore the exact prior titlebar state rather than assuming the
        // app default — a future preference could legitimately ship a
        // transparent titlebar, and this must not clobber it.
        window?.titleVisibility = snap.titleVisibility
        window?.titlebarAppearsTransparent = snap.titlebarAppearsTransparent
    }

    // MARK: - Titlebar

    /// Hides the window's *title text* while keeping the titlebar itself
    /// (and therefore the traffic lights) intact.
    ///
    /// **Deliberately conservative.** We set `titleVisibility` /
    /// `titlebarAppearsTransparent` only; we do NOT remove `.titled` from
    /// the style mask and do NOT switch to a full-size content view.
    /// Removing `.titled` destroys the traffic lights and, because this
    /// window disables native tabbing and hosts its own tab bar pinned to
    /// `view.topAnchor`, it would also drop the in-window tab bar under
    /// the rounded window corners. Style-mask surgery would additionally
    /// need bespoke fullscreen handling, and there is none in this
    /// window controller today (no toolbar and no
    /// `willEnterFullScreen`/`didEnterFullScreen` hooks exist), so
    /// entering fullscreen while distraction-free would be untested
    /// territory on a shipped app. Title-text hiding is the cheap, safe
    /// 90% — reversible, no layout impact, no fullscreen interaction.
    private func applyTitlebarChrome(hidden: Bool, window: NSWindow?) {
        guard let window = window else { return }
        window.titleVisibility = hidden ? .hidden : .visible
        window.titlebarAppearsTransparent = hidden
    }
}
