//
//  ContentContainerViewController+Minimap.swift
//  Editorio
//
//  Created 2026-09-16 — minimap show/hide toggle (View menu, ⇧⌘M, persisted).
//
//  WHY THIS FILE EXISTS
//  --------------------
//  `ContentContainerViewController` is over the CONTRIBUTING.md, "File size limits" cap and frozen,
//  so the minimap visibility state machine was extracted here instead of
//  growing it. It owns three concerns the main file no longer does:
//
//    1. WHICH VIEW is actually collapsed. The legacy `minimapView`
//       (`MinimapView`) is DEAD — `setupViews()` never adds it to the view
//       hierarchy and `minimapWidthConstraint` is therefore never assigned.
//       The old `toggleMinimap()` flipped that nil constraint and a nil
//       view's `isHidden`, i.e. it was a **visual no-op**: `isShowingMinimap`
//       moved but the user saw nothing. The minimap the user actually sees is
//       the unified `EditorMinimapView` (`editorMinimap`, plus
//       `splitSourceMinimap` while side-by-side is active), whose width
//       constraint was created anonymously inline in `setupConstraints()`.
//       This file locates those constraints (see
//       `minimapWidthConstraints()`) so collapsing them is possible
//       at all. Without that lookup there is nothing to collapse and the
//       menu item would be another no-op.
//
//    2. PERSISTENCE + BROADCAST, kept OFF the behaviour-only path. See
//       `setMinimapVisible(_:persist:broadcast:)`. Distraction-free mode
//       brackets the minimap by calling `toggleMinimap()`; if that path
//       persisted, ⇧⌘D would rewrite the user's GLOBAL preference and shove
//       it into every other window. So `toggleMinimap()` stays
//       behaviour-only (persist: false, broadcast: false) and the
//       user-facing menu entry goes through `userToggleMinimap()`.
//
//    3. CROSS-WINDOW PROPAGATION via `.minimapVisibilityDidChange`, mirroring
//       the `themeDidChange` broadcast pattern. The observer applies only
//       (never re-persists, never re-posts) so two windows cannot ping-pong.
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

    // MARK: - Constraint capture

    /// Grabs the width constraints of the *live* minimaps so they can be
    /// collapsed to zero.
    ///
    /// Necessary because `setupConstraints()` creates
    /// `editorMinimap.widthAnchor.constraint(...)` inline and anonymously —
    /// nothing retained it, so there was no handle to collapse. Rather than
    /// growing the frozen main file with a stored property, the constraint
    /// is looked up from the view's own constraint list on demand each call
    /// (the list is tiny; the lookup is cheap).
    ///
    /// `splitSourceMinimap` is included because side-by-side mode installs a
    /// second minimap; users perceive "the minimap" as one thing, so hiding
    /// must collapse both.
    private func minimapWidthConstraints() -> [NSLayoutConstraint] {
        var found: [NSLayoutConstraint] = []
        for minimap in [editorMinimap, splitSourceMinimapForVisibility].compactMap({ $0 }) {
            // The width constraint lives on the *superview* (it was activated
            // there), so search both the minimap's own list and its parent's.
            let candidates = minimap.constraints + (minimap.superview?.constraints ?? [])
            for c in candidates where c.firstAttribute == .width
                && c.firstItem as? NSView === minimap
                && c.secondItem == nil {
                found.append(c)
            }
        }
        return found
    }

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
    /// **Instant, not animated (perf fix 2026-09-16).** This used to run
    /// inside a 200 ms `NSAnimationContext` group, which editorio-perf
    /// measured at ~545–585 ms perceived per toggle
    /// against
    /// a prime-directive target of instant. Animating was not merely 200 ms of
    /// waiting, it was actively expensive: `EditorMinimapView.renderContent()`
    /// keys its bitmap cache on `widthPt` (EditorMinimapView.swift:452), so
    /// every interpolated width is a cache MISS — each animation frame forced a
    /// fresh O(document) character scan plus a `CGContext` bitmap allocation,
    /// roughly a dozen times per toggle, all on the main thread. A width tween
    /// is therefore the one animation this view cannot afford. Flipping the
    /// constant once and laying out immediately renders exactly one bitmap, at
    /// the final width, and matches Sublime's instant hide.
    ///
    /// No parameter controls this: an `animated:` flag would only invite a
    /// caller to re-enable the expensive path. The other chrome toggles are
    /// unaffected — the sidebar (⌘B) keeps its 0.18 s slide because its
    /// content is a plain `NSOutlineView` that AppKit re-lays-out cheaply,
    /// with no per-width bitmap to rebuild.
    ///
    /// The large-file tier is NOT consulted here on purpose: `isShowingMinimap`
    /// is the authoritative user gate and the tier check in
    /// `toggleSourceView`'s animation block is an *additional* suppressor
    /// (the tier logic is the most regression-prone code in
    /// the app and is left exactly as it was).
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

        for c in minimapWidthConstraints() {
            c.constant = SplitMinimapWiring.width(visible: visible)
        }
        editorMinimap?.isHidden = !visible
        splitSourceMinimapForVisibility?.isHidden = !visible
        // Legacy dead minimap kept in sync so any residual reader
        // (e.g. FindReplaceTests' fallback) sees a coherent state.
        minimapView?.isHidden = !visible
        view.layoutSubtreeIfNeeded()

        // Repopulate after reveal: while hidden the minimap receives no
        // content pushes, so it would otherwise paint empty. Runs after the
        // layout pass above so the push lands at the final width — one
        // render, not one per animation frame.
        if visible, isShowingSource {
            sourceViewController?.updateMinimapContent()
        }
    }

    /// Shows a memory-mapped file in both minimaps.
    func setMinimapContent(of file: MemoryMappedTextFile) {
        editorMinimap?.setContent(of: file)
        splitSourceMinimapForVisibility?.setContent(of: file)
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
