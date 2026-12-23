//
//  ContentContainerViewController+Minimap.swift
//  Editorio
//
//  Created 2026-09-16 — minimap show/hide toggle (View menu, ⇧⌘M, persisted).
//
//  Which pane each minimap shows, and whether they show at all.
//
//  A change of the visibility by the user is saved and goes to every other window
//  (`userToggleMinimap`). Distraction-free mode hides the minimap for a while and
//  brings it back: that is `toggleMinimap`, which saves nothing. A window that hears
//  of a change only applies it, so two windows never answer each other.
//

import Cocoa

extension ContentContainerViewController {

    // MARK: - Persisted preference

    /// The user's global minimap preference, default visible.
    ///
    /// Read at container init so a new window (or a relaunch) lands in the
    /// user's chosen state. This is a cheap in-memory read: `SettingsStore`
    /// decoded `settings.json` once during
    /// `applicationWillFinishLaunching`, so calling this on the view-load
    /// path adds no disk I/O (CONTRIBUTING.md, "Engineering standards" — nothing heavy goes on main).
    static var persistedMinimapVisible: Bool {
        SettingsStore.shared.current.minimapVisible ?? true
    }

    // MARK: - What they show

    /// The right strip belongs to the pane on show; in split view to the preview,
    /// and the strip beside the source pane to the source.
    func wireMinimaps() {
        let source = sourceViewController?.minimapSource, preview = previewViewController?.minimapSource
        let showsSource = isShowingSource && !isSplitView
        editorMinimap?.source = showsSource ? source : preview
        splitSourceMinimapForVisibility?.source = source
        refreshMinimaps()
    }

    func refreshMinimaps() {
        editorMinimap?.refresh()
        splitSourceMinimapForVisibility?.refresh()
    }

    func applyThemeToMinimaps() {
        let background = ThemeManager.shared.currentTheme.backgroundColor
        editorMinimap?.applyTheme(background: background)
        splitSourceMinimapForVisibility?.applyTheme(background: background)
    }

    /// The search hits of a pane and their colour. Nil for the pane that is not searched.
    func findMarks(inSource: Bool) -> (ranges: [NSRange], color: NSColor)? {
        guard inSource == isShowingSource, !findMatches.isEmpty else { return nil }
        return (findMatches, Self.findMatchColor)
    }

    /// Of a search hit, in the text and in the minimap.
    static var findMatchColor: NSColor { ThemeManager.shared.currentTheme.selectionBackgroundColor.withAlphaComponent(0.4) }

    // MARK: - Authoritative setter

    /// Applies minimap visibility, optionally persisting it globally and
    /// broadcasting it to the other open windows.
    ///
    /// - Parameters:
    ///   - visible: target state.
    ///   - persist: write to `settings.json`. FALSE for internal bracketing
    ///     (distraction-free) so a transient hide never becomes the user's
    ///     saved preference.
    ///   - broadcast: post `.minimapVisibilityDidChange` so sibling windows
    ///     follow. FALSE on the observer path — that is what prevents a
    ///     notification loop between two containers.
    func setMinimapVisible(_ visible: Bool,
                           persist: Bool,
                           broadcast: Bool) {
        applyMinimapVisibility(visible)

        if persist {
            try? SettingsStore.shared.update { s in s.minimapVisible = visible }
        }

        if broadcast {
            NotificationCenter.default.post(
                name: .minimapVisibilityDidChange,
                object: self,
                userInfo: ["visible": visible]
            )
        }
    }

    /// The user-facing entry point: what ⇧⌘M and the View-menu item invoke.
    /// Persists and broadcasts, because this *is* the user expressing a
    /// global preference.
    func userToggleMinimap() {
        setMinimapVisible(!isShowingMinimap, persist: true, broadcast: true)
    }

    // MARK: - Visibility application (no persistence, no broadcast)

    /// Moves the actual UI. Deliberately free of persistence/broadcast so
    /// every caller (user toggle, observer, restore, distraction-free) shares
    /// one implementation of "what hidden looks like".
    ///
    /// At once, as in Sublime Text: each step of an animation would wrap the text anew.
    /// The minimap stands in for the vertical scroller: every pane shows one
    /// of the two, never both and never neither (Lovre, 2026-11-30). All four
    /// scroll views follow the flag, hidden panes included, so ⌘U, split view
    /// and a backend swap never reveal a pane with a stale scroller. The
    /// large-file panes (EditorTextView) have their own scroll views.
    func syncScrollersWithMinimap() {
        let hide = isShowingMinimap
        sourceViewController?.scrollView.hasVerticalScroller = !hide
        sourceViewController?.largeFileEditor?.setScrollBarHidden(hide)
        previewViewController?.scrollView.hasVerticalScroller = !hide
        previewViewController?.setLargePreviewScrollBarHidden(hide)
    }

    func applyMinimapVisibility(_ visible: Bool) {
        setIsShowingMinimapFlag(visible)

        syncScrollersWithMinimap()

        editorMinimap?.isShown = visible
        splitSourceMinimapForVisibility?.isShown = visible
        view.layoutSubtreeIfNeeded()
        refreshMinimaps()
    }

    // MARK: - Restore + cross-window observation

    /// Applies the persisted preference and subscribes to sibling windows.
    /// Called from `viewDidLoad`; safe to call once per container.
    func restoreAndObserveMinimapVisibility() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(minimapVisibilityDidChangeExternally(_:)),
            name: .minimapVisibilityDidChange,
            object: nil
        )

        let visible = ContentContainerViewController.persistedMinimapVisible
        // Only touch the UI when the preference differs from the built-in
        // default, so the common case costs nothing on the open path.
        if visible != isShowingMinimap {
            applyMinimapVisibility(visible)
        }
    }

    /// Another window changed the preference — mirror it.
    ///
    /// Guards: ignore our own post, and ignore a value we already hold.
    /// Applies only (no persist, no re-broadcast), which is what makes the
    /// propagation terminate instead of echoing between windows.
    @objc func minimapVisibilityDidChangeExternally(_ note: Notification) {
        guard (note.object as? ContentContainerViewController) !== self else { return }
        guard let visible = note.userInfo?["visible"] as? Bool else { return }
        guard visible != isShowingMinimap else { return }
        applyMinimapVisibility(visible)
    }
}
