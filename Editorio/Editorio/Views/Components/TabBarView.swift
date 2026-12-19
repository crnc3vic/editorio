//
//  TabBarView.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  The persistent, slim tab bar. Lives between the title bar and the
//  editor pane. The bar is a SINGLE 30 pt-tall row composed of two zones:
//
//    [tabs zone (flexible)]   [trailing zone (fixed natural width)]
//
//  Zone separation is enforced by Auto Layout: the tabs zone has
//  `defaultLow` priority and clips its content; the trailing zone has
//  `required` priority and never stretches. The trailing zone is
//  rendered ONLY when the active document declares preview support
//  (via `PreviewCapabilityRegistry`); otherwise it collapses to 0
//  width and the tabs zone reclaims the space.
//
//  Theme-driven: every color comes from `Theme.tabBarPalette`. Zero
//  hardcoded NSColor / hex literals (acceptance test 17).
//

import Cocoa

// MARK: - Notifications

extension Notification.Name {
    /// Posted by `TabBarView` whenever the user toggles the
    /// Source/Preview pills. `userInfo["mode"]` is the new
    /// `TabDisplayMode` raw value.
    static let tabBarDisplayModeDidChange = Notification.Name("EditorioTabBarDisplayModeDidChange")
}

// MARK: - Delegate

protocol TabBarViewDelegate: AnyObject {
    /// User clicked a Source/Preview mode pill. The view has already
    /// pushed the change through the view-model; this hook lets the
    /// container swap the editor surface.
    func tabBarView(_ view: TabBarView, didChangeDisplayMode mode: TabDisplayMode)

    /// User attempted to set Preview on a non-previewable file. The
    /// container is expected to surface a brief status-bar message.
    /// Spec §5: "no alert".
    func tabBarView(_ view: TabBarView, displayModePreviewUnavailableForActiveTab tabTitle: String)
}

// MARK: - TabBarView

/// The persistent, slim tab bar. 30 pt high, theme-driven, zero
/// hardcoded colors. Composed of a tabs zone (left, flexible) and a
/// trailing zone (right, fixed natural width, conditionally hidden).
final class TabBarView: NSView {

    /// Flipped so y=0 is at the top of the bar, matching the flipped
    /// `TabsZoneView` and `TrailingZoneView`. Without this, mixing
    /// flipped and non-flipped containers in a vertical layout chain
    /// causes Auto Layout to pin pills to the bottom of the row.
    override var isFlipped: Bool { true }

    // MARK: Constants

    /// Spec follow-up §1 — slim 30 pt height. Read from `TabBarMetrics`
    /// so the value lives in exactly one place (acceptance test 18).
    static let preferredHeight: CGFloat = TabBarMetrics.barHeight

    // MARK: Public properties

    weak var delegate: TabBarViewDelegate?

    /// View model. Strong reference — the bar owns the model.
    let viewModel: TabBarViewModel

    /// The two zones inside the row. Public read-only so headless tests
    /// can introspect their frames and content (acceptance tests 1, 3,
    /// 4, 5, 6, 9, 10, 11, 12).
    let tabsZone: TabsZoneView
    let trailingZone: TrailingZoneView

    /// Capability registry. Default: the shared instance with the
    /// production whitelist. Tests inject a fresh registry to override.
    var previewRegistry: PreviewCapabilityRegistry = .shared {
        didSet { updateTrailingVisibility(animated: false) }
    }

    // MARK: Private subviews

    private let bottomHairline: NSView
    /// A short overlay view that "cuts out" the bar's bottom hairline
    /// beneath the active tab so the active cell visually merges with
    /// the editor pane below (Safari-style). Painted in the active
    /// tab's background color (== editor.background), it sits on top
    /// of the hairline along the same 1 pt strip and exactly under
    /// the active cell's horizontal range.
    private let activeHairlineCutout: NSView
    private var activeCutoutLeadingConstraint: NSLayoutConstraint?
    private var activeCutoutWidthConstraint: NSLayoutConstraint?
    /// Width = 0 — activated when the trailing zone is hidden
    /// (non-previewable doc).
    private var trailingZoneZeroWidthConstraint: NSLayoutConstraint?
    /// Width = bar.width * 0.20 — activated when the zone is shown.
    /// Drives the 80/20 split.
    private var trailingZoneProportionalWidthConstraint: NSLayoutConstraint?
    /// Width >= naturalWidth — clamps the trailing zone to its
    /// minimum sensible width when the window is so narrow that 20%
    /// would force the buttons to clip.
    private var trailingZoneMinWidthConstraint: NSLayoutConstraint?
    private var zoneGapConstraint: NSLayoutConstraint?
    /// Alternative trailing-edge constraint for the tabs zone — bound
    /// to the bar's trailing edge. Activated when the trailing zone is
    /// hidden so the tabs zone reclaims the full width (spec §4 of
    /// 100/0 layout on non-previewable docs).
    private var tabsTrailingToBarTrailingConstraint: NSLayoutConstraint?

    // MARK: Cached layout state

    /// Active tab id used for accent-strip bookkeeping. Tracked
    /// separately from the view-model so we can run a fade animation
    /// on transitions.
    private var renderedActiveTabID: String?

    // MARK: Init

    /// Designated initialiser. The bar can be constructed before its
    /// host window is available — call `attach(to:)` once the window
    /// exists to bind the view-model.
    init() {
        self.viewModel = TabBarViewModel()
        self.tabsZone = TabsZoneView()
        self.trailingZone = TrailingZoneView()
        self.bottomHairline = NSView()
        self.activeHairlineCutout = NSView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        layer?.masksToBounds = true
        setupSubviews()
        setupConstraints()
        viewModel.delegate = self
        tabsZone.delegate = self
        trailingZone.delegate = self
        applyTheme()
        rebuildTabs()
        updateTrailingZoneState()
        updateTrailingVisibility(animated: false)

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }

    /// Convenience initialiser for callers that already have a window.
    convenience init(hostWindow: NSWindow) {
        self.init()
        attach(to: hostWindow)
    }

    /// Bind the bar to a window after construction. Idempotent.
    func attach(to window: NSWindow) {
        viewModel.attach(to: window)
    }

    /// Bind the bar to a per-window workspace (Phase 6 of the
    /// in-window-tabs refactor). The bar's view-model reads from the
    /// workspace's `documents` / `activeIndex` from this point on.
    func attach(to workspace: WorkspaceController) {
        viewModel.attach(to: workspace)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TabBarView is created programmatically only.")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Subview setup

    private func setupSubviews() {
        // Tabs zone — flexible width, clips its content (spec §1).
        tabsZone.translatesAutoresizingMaskIntoConstraints = false
        addSubview(tabsZone)

        // Trailing zone — natural width only, never stretches.
        trailingZone.translatesAutoresizingMaskIntoConstraints = false
        addSubview(trailingZone)

        // Bottom hairline — single 1pt line, theme separator color.
        bottomHairline.translatesAutoresizingMaskIntoConstraints = false
        bottomHairline.wantsLayer = true
        addSubview(bottomHairline)

        // Active-tab hairline cutout — sits ON TOP of the hairline,
        // painted in the active tab's background color so the
        // hairline visually disappears beneath the active cell.
        // Frame is updated whenever the active tab changes.
        activeHairlineCutout.translatesAutoresizingMaskIntoConstraints = false
        activeHairlineCutout.wantsLayer = true
        activeHairlineCutout.isHidden = true
        addSubview(activeHairlineCutout, positioned: .above, relativeTo: bottomHairline)

        // Accept dropped files from Finder (spec §4 of original).
        registerForDraggedTypes([.fileURL])
    }

    private func setupConstraints() {
        // 80/20 width split:
        //   • previewable doc → tabsZone is 80% of content width,
        //     trailingZone is 20% of bar width (clamped to natural
        //     width if 20% would clip the buttons).
        //   • non-previewable doc → tabsZone is 100%; trailingZone
        //     collapses to width 0 and tabs anchor to the bar's edge.
        //
        // The split is implemented with three competing width constraints
        // on the trailing zone:
        //   • `trailingZoneProportionalWidthConstraint` — multiplier
        //     0.20 against the bar's width. Active when zone is visible.
        //   • `trailingZoneMinWidthConstraint` — `>= naturalWidth`,
        //     priority .required. Wins over the proportional constraint
        //     when 20% < naturalWidth (very narrow windows).
        //   • `trailingZoneZeroWidthConstraint` — `width == 0`. Active
        //     when zone is hidden.
        // Plus two alternative trailing-edge constraints on the tabs
        // zone — `zoneGapConstraint` (visible) vs
        // `tabsTrailingToBarTrailingConstraint` (hidden).
        tabsZone.setContentHuggingPriority(.defaultLow, for: .horizontal)
        tabsZone.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        trailingZone.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        trailingZone.setContentCompressionResistancePriority(.required, for: .horizontal)

        let zoneGap = TabBarMetrics.zoneGap
        let rightPadding = TabBarMetrics.trailingZoneRightPadding

        // Tabs zone trails into the trailing zone with 8 pt gap.
        let tabsTrailingToTrailingZone = tabsZone.trailingAnchor.constraint(
            equalTo: trailingZone.leadingAnchor,
            constant: -zoneGap
        )
        zoneGapConstraint = tabsTrailingToTrailingZone

        // Alternative: tabs zone trails directly to the bar's edge.
        let tabsTrailingToBarTrailing = tabsZone.trailingAnchor.constraint(
            equalTo: trailingAnchor
        )
        tabsTrailingToBarTrailing.isActive = false
        tabsTrailingToBarTrailingConstraint = tabsTrailingToBarTrailing

        // Visible state — 20% of bar width.
        let proportional = trailingZone.widthAnchor.constraint(
            equalTo: widthAnchor,
            multiplier: TabBarMetrics.trailingZoneWidthRatio
        )
        proportional.priority = .defaultHigh
        proportional.isActive = false
        trailingZoneProportionalWidthConstraint = proportional

        // Visible state — clamp to natural width when 20% < naturalWidth.
        let minWidth = trailingZone.widthAnchor.constraint(
            greaterThanOrEqualToConstant: 0
        )
        minWidth.priority = .required
        minWidth.isActive = false
        trailingZoneMinWidthConstraint = minWidth

        // Hidden state — width = 0.
        let zeroWidth = trailingZone.widthAnchor.constraint(equalToConstant: 0)
        zeroWidth.priority = .required
        zeroWidth.isActive = false
        trailingZoneZeroWidthConstraint = zeroWidth

        let cutoutLeading = activeHairlineCutout.leadingAnchor.constraint(equalTo: leadingAnchor)
        let cutoutWidth = activeHairlineCutout.widthAnchor.constraint(equalToConstant: 0)
        activeCutoutLeadingConstraint = cutoutLeading
        activeCutoutWidthConstraint = cutoutWidth

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: TabBarMetrics.barHeight),

            // Bottom hairline.
            bottomHairline.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomHairline.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomHairline.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomHairline.heightAnchor.constraint(equalToConstant: TabBarMetrics.bottomHairlineHeight),

            // Active hairline cutout — same 1pt strip, x/width updated
            // dynamically to track the active cell.
            activeHairlineCutout.bottomAnchor.constraint(equalTo: bottomAnchor),
            activeHairlineCutout.heightAnchor.constraint(equalToConstant: TabBarMetrics.bottomHairlineHeight),
            cutoutLeading,
            cutoutWidth,

            // Tabs zone — fills the left portion of the row.
            tabsZone.leadingAnchor.constraint(equalTo: leadingAnchor),
            tabsZone.topAnchor.constraint(equalTo: topAnchor),
            tabsZone.bottomAnchor.constraint(equalTo: bottomAnchor),

            // Trailing zone — pinned to the right edge with 8 pt padding.
            trailingZone.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -rightPadding),
            trailingZone.topAnchor.constraint(equalTo: topAnchor),
            trailingZone.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
    }

    // MARK: Theme

    @objc private func themeDidChange() {
        applyTheme()
        tabsZone.applyTheme()
        trailingZone.applyTheme()
    }

    private func applyTheme() {
        let palette = ThemeManager.shared.currentTheme.tabBarPalette
        layer?.backgroundColor = palette.background.cgColor
        bottomHairline.layer?.backgroundColor = palette.barBottomHairline.cgColor
        // Active cutout matches the active tab's background (== editor
        // background) so it visually erases the hairline beneath.
        activeHairlineCutout.layer?.backgroundColor = palette.activeBackground.cgColor
    }

    // MARK: Tab rendering

    /// Rebuild the entire pill stack from `viewModel.tabs`. Cheap
    /// enough at the tab counts we render (typically <50). Called on
    /// composition changes; for incremental updates each pill exposes
    /// `setActive(_:)` for in-place reflows.
    private func rebuildTabs() {
        let showIcons = SettingsStore.shared.current.tabBarShowFileIcons ?? true
        tabsZone.populate(
            tabs: viewModel.tabs,
            activeID: viewModel.activeTabID,
            showIcons: showIcons,
            delegate: self
        )
        renderedActiveTabID = viewModel.activeTabID
        // Defer to next layout pass so the pills have laid out and we
        // can read each cell's frame for cutout / separator decisions.
        DispatchQueue.main.async { [weak self] in
            self?.updateActiveCutoutAndSeparators()
        }
    }

    /// Update each pill's active state without rebuilding the stack.
    private func updateActiveTabHighlight() {
        tabsZone.updateActive(id: viewModel.activeTabID)
        renderedActiveTabID = viewModel.activeTabID
        updateTrailingZoneState()
        updateTrailingVisibility(animated: true)
        DispatchQueue.main.async { [weak self] in
            self?.updateActiveCutoutAndSeparators()
        }
    }

    /// Position the bar's bottom-hairline cutout under the active cell,
    /// and update each cell's `showsTrailingSeparator` so the hairline
    /// only renders between two adjacent inactive cells (Safari-style).
    /// Coalesces the layout updates inside one CATransaction so the
    /// cutout slides in lockstep with the active-cell change.
    private func updateActiveCutoutAndSeparators() {
        // 1) Determine which pill (in either zone) is currently active.
        let activePill: TabPillView? = activeCellPill()

        // 2) Update cell separators based on neighbour state. Both zones use
        // the identical rule, so they share one helper (§7 in-file cleanup,
        // 2026-08-24 — no behavior change; it also offsets this change's
        // one-line growth, CONTRIBUTING.md, "File size limits").
        applyNeighbourSeparators(to: tabsZone.orderedPills())
        applyNeighbourSeparators(to: trailingZone.pills())

        // 3) Update the bottom-hairline cutout to span the active cell's
        // horizontal range. If no cell is active (or the placeholder
        // is "active"), hide the cutout so the hairline is unbroken.
        guard let pill = activePill else {
            activeHairlineCutout.isHidden = true
            return
        }
        let pillFrameInBar = self.convert(pill.bounds, from: pill)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        activeCutoutLeadingConstraint?.constant = pillFrameInBar.minX
        activeCutoutWidthConstraint?.constant = pillFrameInBar.width
        activeHairlineCutout.isHidden = false
        layoutSubtreeIfNeeded()
        CATransaction.commit()
    }

    /// Safari-style hairline rule: a cell shows its trailing separator only
    /// when it and its right-hand neighbour are both inactive. The last cell
    /// never shows one — the bar's own edge already terminates the row.
    private func applyNeighbourSeparators(to pills: [TabPillView]) {
        for (i, pill) in pills.enumerated() {
            let next = i + 1 < pills.count ? pills[i + 1] : nil
            pill.showsTrailingSeparator = !pill.isActive && next?.isActive == false
        }
    }

    /// Locate the currently-active cell across both zones. Returns nil
    /// when only the placeholder tab is "active" (no real cell visible).
    private func activeCellPill() -> TabPillView? {
        // Tab zone first.
        for pill in tabsZone.orderedPills() where pill.isActive {
            // Ignore placeholder tabs — they shouldn't paint a cutout.
            if case let .tab(model) = pill.kind, model.isPlaceholder { continue }
            return pill
        }
        // Trailing zone — Source / Preview cell. Only count as the
        // active cell when the trailing zone is visible.
        if !trailingZone.isHidden && trailingZone.frame.width > 0 {
            for pill in trailingZone.pills() where pill.isActive {
                return pill
            }
        }
        return nil
    }

    // MARK: Trailing zone

    /// Synchronise the trailing zone's pills (active/inactive) with the
    /// view-model's display mode.
    private func updateTrailingZoneState() {
        trailingZone.setActiveMode(viewModel.displayMode)
    }

    /// Re-read the active tab's display mode from the model and repaint the
    /// pills. For callers that changed the mode OUTSIDE the tab bar (⌘U in
    /// `ContentContainerViewController.toggleSourceView`) — D-077.
    /// `refreshNow()` is required, not just the repaint: `viewModel.displayMode`
    /// reads the cached `tabs` snapshot, which only a refresh rebuilds. Never
    /// calls back into `delegate` — the refresh's own delegate path
    /// (`tabBarViewModelDidChangeTabs`) only repaints.
    func syncDisplayModeFromModel() {
        viewModel.refreshNow()
        updateTrailingZoneState()
    }

    /// Show or hide the trailing zone based on whether the active tab
    /// supports preview. Animates (≤80 ms cross-fade + width tween)
    /// when `animated == true` and Reduce Motion is disabled.
    ///
    /// Layout rules:
    ///   • previewable → trailing zone takes 20% of bar width (clamped
    ///     to natural width for stability at narrow widths).
    ///   • non-previewable → trailing zone collapses to 0; tabs zone
    ///     anchors to the bar's trailing edge.
    private func updateTrailingVisibility(animated: Bool) {
        let supports: Bool
        if previewRegistry === PreviewCapabilityRegistry.shared {
            supports = viewModel.isPreviewable
        } else {
            supports = isPreviewableForCurrentTab(via: previewRegistry)
        }
        let shouldShow = supports
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let duration: TimeInterval = (animated && !reduceMotion)
            ? TabBarMetrics.trailingZoneAnimationDuration : 0

        // Capture natural width while the zone is laid out so the min
        // constraint can clamp at it. `naturalWidth()` reads
        // `stack.fittingSize.width` — stable once the trailing pills
        // have been laid out at least once.
        let natural = trailingZone.naturalWidth()

        let apply: () -> Void = { [weak self] in
            guard let self = self else { return }
            self.trailingZone.alphaValue = shouldShow ? 1 : 0
            self.trailingZone.isHidden = !shouldShow
            // Switch which set of constraints owns the trailing zone's
            // width:
            //   • visible → proportional (0.20) + min (>= naturalWidth)
            //   • hidden  → zero (== 0)
            self.trailingZoneZeroWidthConstraint?.isActive = !shouldShow
            self.trailingZoneProportionalWidthConstraint?.isActive = shouldShow
            self.trailingZoneMinWidthConstraint?.constant = shouldShow ? natural : 0
            self.trailingZoneMinWidthConstraint?.isActive = shouldShow
            // Toggle the tabs zone's trailing anchor.
            self.zoneGapConstraint?.isActive = shouldShow
            self.tabsTrailingToBarTrailingConstraint?.isActive = !shouldShow
            self.layoutSubtreeIfNeeded()
        }

        if duration <= 0 {
            apply()
        } else {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = duration
                ctx.allowsImplicitAnimation = true
                apply()
            }
        }
    }

    /// Resolve previewability via an injected registry. Used when tests
    /// swap a fresh registry into place — the view-model's
    /// `isPreviewable` always reads the shared instance, so for a
    /// non-shared registry we have to ask explicitly.
    private func isPreviewableForCurrentTab(via registry: PreviewCapabilityRegistry) -> Bool {
        guard let active = viewModel.tabs.first(where: { $0.id == viewModel.activeTabID }),
              !active.isPlaceholder else { return false }
        if let window = viewModel.window(for: active.id),
           let document = (window.windowController as? DocumentWindowController)?.document as? MarkdownDocument,
           let url = document.fileURL {
            return registry.isPreviewable(
                fileURL: url,
                languageID: document.documentKind.highlightLanguage
            )
        }
        let nsTitle = active.title as NSString
        let ext = nsTitle.pathExtension
        if !ext.isEmpty {
            return registry.isPreviewable(extension: ext)
        }
        return false
    }

    // MARK: Public hooks (used by container)

    /// Programmatically toggle Source ↔ Preview for the active tab.
    /// Wired to ⌘⇧V from the menu / responder chain.
    /// Spec follow-up §6: silent no-op on non-previewable tabs.
    @discardableResult
    func toggleDisplayMode() -> Bool {
        guard viewModel.isPreviewable else {
            let title = viewModel.tabs.first { $0.id == viewModel.activeTabID }?.title ?? ""
            delegate?.tabBarView(self, displayModePreviewUnavailableForActiveTab: title)
            return false
        }
        let didToggle = viewModel.toggleDisplayMode()
        if didToggle {
            updateTrailingZoneState()
            delegate?.tabBarView(self, didChangeDisplayMode: viewModel.displayMode)
        }
        return didToggle
    }

    // MARK: Drag & Drop — Finder files (spec §4 of original)

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        if sender.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: nil) {
            return .copy
        }
        return []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL],
              !urls.isEmpty else {
            return false
        }
        for url in urls {
            NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
        }
        return true
    }

    // MARK: Accessibility

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .group
    }

    override func accessibilityLabel() -> String? {
        return "Tab bar"
    }
}

// MARK: - TabBarViewModelDelegate

extension TabBarView: TabBarViewModelDelegate {
    func tabBarViewModelDidChangeTabs(_ viewModel: TabBarViewModel) {
        rebuildTabs()
        updateTrailingZoneState()
        updateTrailingVisibility(animated: true)
    }

    func tabBarViewModelDidChangeActiveTab(_ viewModel: TabBarViewModel) {
        updateActiveTabHighlight()
    }
}

// MARK: - TabPillViewDelegate (forwards to view-model)

extension TabBarView: TabPillViewDelegate {
    func tabPillView(_ pill: TabPillView, didActivateTab tab: TabModel) {
        viewModel.activate(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didActivateModeToggle mode: TabDisplayMode) {
        // Spec follow-up §4: the mode pills are only ever rendered for
        // previewable docs, so this should always succeed. Defensive
        // check anyway.
        guard viewModel.isPreviewable else {
            let title = viewModel.tabs.first { $0.id == viewModel.activeTabID }?.title ?? ""
            delegate?.tabBarView(self, displayModePreviewUnavailableForActiveTab: title)
            return
        }
        viewModel.setDisplayMode(mode)
        updateTrailingZoneState()
        delegate?.tabBarView(self, didChangeDisplayMode: mode)
        NotificationCenter.default.post(
            name: .tabBarDisplayModeDidChange,
            object: self,
            userInfo: ["mode": mode.rawValue]
        )
    }

    func tabPillView(_ pill: TabPillView, didCloseTab tab: TabModel) {
        viewModel.closeTab(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didCloseOtherTabsExcept tab: TabModel) {
        viewModel.closeOtherTabs(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didCloseTabsToRightOf tab: TabModel) {
        viewModel.closeTabsToRight(id: tab.id)
    }

    func tabPillViewDidRequestCloseAllTabs(_ pill: TabPillView) {
        viewModel.closeAllTabs()
    }

    func tabPillView(_ pill: TabPillView, didRequestRevealInFinder tab: TabModel) {
        viewModel.revealInFinder(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didRequestCopyPath tab: TabModel) {
        viewModel.copyPath(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didRequestCopyRelativePath tab: TabModel) {
        viewModel.copyRelativePath(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didRequestTearOff tab: TabModel) {
        viewModel.tearOff(id: tab.id)
    }

    func tabPillView(_ pill: TabPillView, didRequestReorderTo destinationPill: TabPillView) {
        let reduceMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        // **D-C (2026-08-24):** during a live drag the pills must land at their
        // new positions *before* the next `mouseDragged` arrives, otherwise the
        // hit-test reads mid-flight frames and the gesture stalls after one
        // swap. Animating only the programmatic case (Window menu, restore)
        // keeps the polish where it is actually visible.
        let animate = !reduceMotion && !tabsZone.isReorderDragInProgress
        let duration: TimeInterval = animate ? 0.12 : 0.0
        guard let from = tabsZone.indexOf(pill: pill),
              let to = tabsZone.indexOf(pill: destinationPill) else {
            return
        }
        // **UX-08 (2026-08-24):** `mouseDragged` fires this on every motion
        // event, so before the hit-test was fixed the no-op case never arose —
        // the hit-test returned nil and nothing ran. With reorder actually
        // working, a drag held inside one pill's bounds would otherwise request
        // the same permutation dozens of times per second, each starting a
        // 0.12 s animation group on top of the last. Dropping the identity case
        // keeps one animation per real index change.
        guard from != to else { return }
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = duration
            ctx.allowsImplicitAnimation = animate
            self.viewModel.reorder(fromIndex: from, toIndex: to)
        }
        // A drag needs the new order to be live before the next motion event:
        // `viewModel.reorder` only mutates the workspace, whose change
        // notification refreshes the model on a later run-loop turn. Without
        // this synchronous settle, `indexOf(pill:)` keeps reading the
        // pre-swap stack and every further event recomputes the same
        // permutation — which is exactly how the gesture capped at one slot.
        if tabsZone.isReorderDragInProgress {
            viewModel.refreshNow()
            layoutSubtreeIfNeeded()
        }
    }
}
