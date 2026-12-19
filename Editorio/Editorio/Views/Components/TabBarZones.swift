//
//  TabBarZones.swift
//  Editorio
//
//  Extracted from TabBarView.swift on 2026-08-24 (CONTRIBUTING.md, "File size limits" ratchet:
//  TabBarView was 653 code lines, far over the 400 "Never" cap, and the
//  D-A / D-C tab fixes needed to add to it). The two zone container views
//  are a natural seam — they own their own layout, scrolling and pill
//  bookkeeping and share nothing with `TabBarView` except the
//  `TabPillViewDelegate` forwarding contract.
//
//    • `FlippedDocumentView` — top-down coordinate wrapper for the strip.
//    • `TabsZoneView`        — left, flexible, scroll-clipped tab strip.
//    • `TrailingZoneView`    — right, natural width, Source/Preview pills.
//
//  Pure code motion in the extraction commit; behavioural changes to
//  these types are called out by their own dated comments.
//

import Cocoa

// MARK: - TabsZoneView

/// Flipped wrapper used as the `NSScrollView.documentView` so the
/// top-anchor of the pill stack is the visual top of the row. Without
/// this, NSScrollView's non-flipped default coordinate system places
/// the document at the bottom of the scroll content area, which
/// pushes the pills below the visible row.
final class FlippedDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// The tabs zone — left-aligned scroll-clipped strip of `TabPillView`
/// instances. Owns its own `NSScrollView` so overflow scrolls within
/// the zone (spec follow-up §1, §7, §12).
final class TabsZoneView: NSView {

    /// Flipped so the layout system uses top-down y, matching the
    /// flipped documentView and giving us a consistent vertical
    /// coordinate model from the bar down to each pill's subviews.
    override var isFlipped: Bool { true }

    weak var delegate: TabPillViewDelegate?

    private let scrollView: NSScrollView
    private let stack: NSStackView
    private var pillsByTabID: [String: TabPillView] = [:]

    /// Left arrow button — shown when tabs overflow to the left.
    private let leftArrow: NSButton
    /// Right arrow button — shown when tabs overflow to the right.
    private let rightArrow: NSButton

    /// Scroll-view edge constraints, held so `updateArrowVisibility()` can
    /// inset the strip between the overflow arrows when they appear.
    ///
    /// **D-A fix (2026-08-24).** The arrows are siblings stacked ON TOP of
    /// the scroll view, but the scroll view was pinned to the zone's own
    /// leading/trailing edges — despite the comment claiming "between
    /// arrows". A visible arrow therefore covered a 22 pt slice of the
    /// pill underneath it and swallowed clicks meant for that tab: with
    /// six tabs in an 820 pt window the last pill's reachable width fell
    /// from 117 pt to ~31 pt, which is what "tabs 3+ cannot be clicked"
    /// felt like in practice. Insetting the strip while an arrow is shown
    /// makes every rendered pill fully clickable and costs nothing when
    /// the strip does not overflow (arrows hidden → edges restored).
    private var scrollLeadingToZone: NSLayoutConstraint?
    private var scrollLeadingToArrow: NSLayoutConstraint?
    private var scrollTrailingToZone: NSLayoutConstraint?
    private var scrollTrailingToArrow: NSLayoutConstraint?

    /// True from the first `mouseDragged` of a reorder until mouse-up.
    /// While set, the strip does not auto-scroll the active tab into view:
    /// a reorder makes the dragged tab active, and scrolling it into view
    /// mid-gesture shifts every pill under the cursor so the next hit-test
    /// resolves against stale positions (D-C, 2026-08-24). Set by
    /// `TabPillView.mouseDragged` / cleared by `mouseUp`.
    var isReorderDragInProgress: Bool = false

    override init(frame frameRect: NSRect) {
        self.scrollView = NSScrollView()
        self.stack = NSStackView()
        self.leftArrow = NSButton()
        self.rightArrow = NSButton()
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true       // spec follow-up §7: clipsToBounds
        translatesAutoresizingMaskIntoConstraints = false
        setupSubviews()
    }

    convenience init() {
        self.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func setupSubviews() {
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasHorizontalScroller = false  // Hidden — arrow buttons replace it
        scrollView.hasVerticalScroller = false
        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.borderType = .noBorder
        addSubview(scrollView)

        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        // Native-style tabs sit edge-to-edge with no spacing between
        // them — the trailing-edge separator on each cell provides the
        // visual division.
        stack.spacing = 0
        stack.alignment = .centerY
        stack.distribution = .fillEqually
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)

        let docView = FlippedDocumentView()
        docView.translatesAutoresizingMaskIntoConstraints = false
        docView.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: docView.topAnchor),
            stack.bottomAnchor.constraint(equalTo: docView.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: docView.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: docView.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: docView.heightAnchor),
        ])
        scrollView.documentView = docView

        // Arrow buttons for tab overflow navigation.
        setupArrowButton(leftArrow, symbolName: "chevron.left", action: #selector(scrollTabsLeft))
        setupArrowButton(rightArrow, symbolName: "chevron.right", action: #selector(scrollTabsRight))
        addSubview(leftArrow)
        addSubview(rightArrow)
        leftArrow.isHidden = true
        rightArrow.isHidden = true

        // Pin the docView's height to the scroll view's content area
        // height. Without this, NSScrollView sizes the documentView to
        // its intrinsic content (~16 pt for a single-line label) and
        // positions it at the BOTTOM of the non-flipped scroll content,
        // pushing the pills to the bottom of the row. The constraint
        // forces the docView to fill the full 30 pt vertical area.
        let arrowWidth: CGFloat = 22
        // Two alternative edge constraints per side; `updateArrowVisibility()`
        // swaps them so the strip is inset only while an arrow is on screen
        // (D-A fix — see the property comments above).
        let leadZone = scrollView.leadingAnchor.constraint(equalTo: leadingAnchor)
        let leadArrow = scrollView.leadingAnchor.constraint(equalTo: leftArrow.trailingAnchor)
        let trailZone = scrollView.trailingAnchor.constraint(equalTo: trailingAnchor)
        let trailArrow = scrollView.trailingAnchor.constraint(equalTo: rightArrow.leadingAnchor)
        leadArrow.isActive = false
        trailArrow.isActive = false
        scrollLeadingToZone = leadZone
        scrollLeadingToArrow = leadArrow
        scrollTrailingToZone = trailZone
        scrollTrailingToArrow = trailArrow
        NSLayoutConstraint.activate([
            // Left arrow.
            leftArrow.leadingAnchor.constraint(equalTo: leadingAnchor),
            leftArrow.topAnchor.constraint(equalTo: topAnchor),
            leftArrow.bottomAnchor.constraint(equalTo: bottomAnchor),
            leftArrow.widthAnchor.constraint(equalToConstant: arrowWidth),

            // Right arrow — at the trailing edge of the tabs zone.
            rightArrow.trailingAnchor.constraint(equalTo: trailingAnchor),
            rightArrow.topAnchor.constraint(equalTo: topAnchor),
            rightArrow.bottomAnchor.constraint(equalTo: bottomAnchor),
            rightArrow.widthAnchor.constraint(equalToConstant: arrowWidth),

            // Scroll view — inset between the arrows only when they show.
            leadZone,
            trailZone,
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            docView.heightAnchor.constraint(equalTo: scrollView.contentView.heightAnchor),
        ])

        // Observe scroll position to show/hide arrows.
        scrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(tabsScrollDidChange),
            name: NSView.boundsDidChangeNotification,
            object: scrollView.contentView
        )
    }

    private func setupArrowButton(_ button: NSButton, symbolName: String, action: Selector) {
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .smallSquare
        button.isBordered = false
        button.wantsLayer = true
        button.layer?.backgroundColor = ThemeManager.shared.currentTheme.tabBarPalette.background.cgColor
        if let img = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            let config = NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold)
            button.image = img.withSymbolConfiguration(config)
        }
        button.imagePosition = .imageOnly
        button.contentTintColor = ThemeManager.shared.currentTheme.tabBarPalette.inactiveForeground
        button.target = self
        button.action = action
        button.alphaValue = 1.0
    }

    @objc private func scrollTabsLeft() {
        let visibleRect = scrollView.contentView.bounds
        let scrollAmount = visibleRect.width * 0.6
        let newX = max(0, visibleRect.origin.x - scrollAmount)
        // SCROLL-KERNEL-EXEMPT: horizontal tab strip scroll, not document scrolling
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.allowsImplicitAnimation = true
            scrollView.contentView.bounds.origin.x = newX
        }
    }

    @objc private func scrollTabsRight() {
        let visibleRect = scrollView.contentView.bounds
        let docWidth = scrollView.documentView?.frame.width ?? 0
        let maxX = max(0, docWidth - visibleRect.width)
        let scrollAmount = visibleRect.width * 0.6
        let newX = min(maxX, visibleRect.origin.x + scrollAmount)
        // SCROLL-KERNEL-EXEMPT: horizontal tab strip scroll, not document scrolling
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.2
            ctx.allowsImplicitAnimation = true
            scrollView.contentView.bounds.origin.x = newX
        }
    }

    @objc private func tabsScrollDidChange() {
        updateArrowVisibility()
    }

    /// Shows/hides arrow buttons based on whether content overflows, and
    /// insets the scrollable strip so a visible arrow never sits on top of
    /// a pill (D-A fix, 2026-08-24 — see `scrollLeadingToArrow`).
    func updateArrowVisibility() {
        let visibleRect = scrollView.contentView.bounds
        let docWidth = scrollView.documentView?.frame.width ?? 0
        let overflows = docWidth > visibleRect.width + 1

        let atLeftEdge = visibleRect.origin.x <= 1
        let atRightEdge = visibleRect.origin.x + visibleRect.width >= docWidth - 1

        let showLeft = overflows && !atLeftEdge
        let showRight = overflows && !atRightEdge
        leftArrow.isHidden = !showLeft
        rightArrow.isHidden = !showRight

        applyStripInsets(left: showLeft, right: showRight)
    }

    /// Point the scroll view's edges at the arrows that are currently
    /// visible, and back at the zone's own edges when they are not.
    /// Deactivate before activate so the two alternatives never coexist
    /// (which would make the layout unsatisfiable for one pass).
    private func applyStripInsets(left: Bool, right: Bool) {
        let wantLead = left ? scrollLeadingToArrow : scrollLeadingToZone
        let wantTrail = right ? scrollTrailingToArrow : scrollTrailingToZone
        guard wantLead?.isActive == false || wantTrail?.isActive == false else { return }
        if wantLead?.isActive == false {
            (left ? scrollLeadingToZone : scrollLeadingToArrow)?.isActive = false
            wantLead?.isActive = true
        }
        if wantTrail?.isActive == false {
            (right ? scrollTrailingToZone : scrollTrailingToArrow)?.isActive = false
            wantTrail?.isActive = true
        }
        needsLayout = true
    }

    /// Replace the entire pill list with a fresh set built from `tabs`.
    /// `showIcons` is retained for binary-compat but ignored — native-
    /// look tabs render text only.
    ///
    /// **D-C fix (2026-08-24): a pure reorder re-arranges, never rebuilds.**
    /// Multi-slot drag-reorder was capped at exactly one position per gesture
    /// (3/3 failures in UI testing)
    /// and the cause was here, not in the reorder guard. AppKit routes the rest
    /// of a drag to the view that received `mouseDown` via an implicit mouse
    /// grab; destroying that view ends the grab. This method tore down every
    /// pill on each model change, so the first swap deallocated the pill under
    /// the cursor and `mouseDragged` was never called again — proven live: the
    /// `[TABPROBE] drag` trace stops on the same event as `reorder from=5 to=4`.
    /// When the tab *set* is unchanged (same ids, different order — exactly the
    /// reorder case) the existing pills are re-arranged instead, so the dragged
    /// view stays alive and keeps reporting motion until mouse-up.
    func populate(tabs: [TabModel], activeID: String, showIcons: Bool, delegate: TabPillViewDelegate?) {
        _ = showIcons
        self.delegate = delegate

        if rearrangeInPlace(tabs: tabs, activeID: activeID, delegate: delegate) {
            scrollActiveTabIntoView(activeID: activeID)
            return
        }

        for view in stack.arrangedSubviews {
            stack.removeArrangedSubview(view)
            view.removeFromSuperview()
        }
        pillsByTabID.removeAll()

        for tab in tabs {
            let pill = TabPillView(kind: .tab(tab),
                                   isActive: tab.id == activeID)
            pill.translatesAutoresizingMaskIntoConstraints = false
            pill.delegate = delegate
            stack.addArrangedSubview(pill)
            NSLayoutConstraint.activate([
                pill.heightAnchor.constraint(equalTo: stack.heightAnchor),
                pill.widthAnchor.constraint(greaterThanOrEqualToConstant: TabBarMetrics.minTabWidth),
                pill.widthAnchor.constraint(lessThanOrEqualToConstant: TabBarMetrics.maxTabWidth),
            ])
            pillsByTabID[tab.id] = pill
        }
        scrollActiveTabIntoView(activeID: activeID)
    }

    /// Re-arrange the live pills to match `tabs` without creating or
    /// destroying any, and report whether that was possible.
    ///
    /// Only valid when the incoming ids are exactly the ids already on
    /// screen — a permutation. Anything else (open, close, title or dirty
    /// change) needs the full rebuild, because a pill renders an immutable
    /// `TabModel` snapshot captured at construction. Restricting the fast
    /// path to permutations keeps this a reorder optimisation and cannot mask
    /// a stale title or dirty dot.
    private func rearrangeInPlace(tabs: [TabModel],
                                  activeID: String,
                                  delegate: TabPillViewDelegate?) -> Bool {
        let incoming = tabs.map(\.id)
        let current = orderedPills().compactMap { $0.tab?.id }
        guard incoming.count == current.count,
              !incoming.isEmpty,
              Set(incoming) == Set(current),
              incoming.count == Set(incoming).count,   // ids must be unique
              incoming != current else { return false }

        var reused: [TabPillView] = []
        reused.reserveCapacity(incoming.count)
        for id in incoming {
            guard let pill = pillsByTabID[id] else { return false }
            reused.append(pill)
        }
        // `insertArrangedSubview` on an already-arranged view moves it, so the
        // views (and their mouse grabs, tracking areas and constraints) live on.
        for (index, pill) in reused.enumerated() {
            pill.delegate = delegate
            stack.insertArrangedSubview(pill, at: index)
            pill.setActive(pill.tab?.id == activeID)
        }
        return true
    }

    /// Highlight the active pill, leaving all others inactive.
    func updateActive(id activeID: String) {
        for (id, pill) in pillsByTabID {
            pill.setActive(id == activeID)
        }
        scrollActiveTabIntoView(activeID: activeID)
    }

    /// Scroll the active tab into the visible region.
    private func scrollActiveTabIntoView(activeID: String) {
        // Never during a reorder drag — see `isReorderDragInProgress`.
        guard !isReorderDragInProgress else { return }
        guard let activePill = pillsByTabID[activeID] else { return }
        let pillFrameInContainer = stack.convert(activePill.frame, from: activePill.superview)
        scrollView.contentView.scrollToVisible(pillFrameInContainer)
        // Update arrow visibility after scroll position changes.
        DispatchQueue.main.async { [weak self] in
            self?.updateArrowVisibility()
        }
    }

    /// Apply theme to every contained pill.
    func applyTheme() {
        let palette = ThemeManager.shared.currentTheme.tabBarPalette
        for pill in pillsByTabID.values {
            pill.applyTheme()
        }
        // Update arrow button colors.
        leftArrow.layer?.backgroundColor = palette.background.cgColor
        rightArrow.layer?.backgroundColor = palette.background.cgColor
        leftArrow.contentTintColor = palette.inactiveForeground
        rightArrow.contentTintColor = palette.inactiveForeground
    }

    /// Index of the given pill in the arrangement, used by the bar's
    /// reorder dispatcher.
    func indexOf(pill: TabPillView) -> Int? {
        return stack.arrangedSubviews.firstIndex(of: pill)
    }

    /// Pills in the order they appear in the bar (left-to-right).
    /// Used by `TabBarView.updateActiveCutoutAndSeparators()` to walk
    /// the cells and decide neighbour-based separator visibility.
    func orderedPills() -> [TabPillView] {
        return stack.arrangedSubviews.compactMap { $0 as? TabPillView }
    }

    /// The strip's currently-visible rectangle in WINDOW coordinates — the
    /// clip view's frame, i.e. the region where pills are actually drawn and
    /// therefore clickable. `hitTestTab` intersects candidate pill frames with
    /// this so an overflowing strip cannot report a pill scrolled or clipped
    /// out of sight (D-A fix, 2026-08-24).
    var visibleStripRectInWindow: NSRect {
        let clip = scrollView.contentView
        return clip.convert(clip.bounds, to: nil)
    }

    // MARK: Test seams (D-A / D-C coverage)

    /// Current horizontal scroll offset of the strip.
    var scrollOffsetForTesting: CGFloat { scrollView.contentView.bounds.origin.x }

    /// Which overflow arrows are currently on screen.
    var overflowArrowsVisibleForTesting: (left: Bool, right: Bool) {
        (!leftArrow.isHidden, !rightArrow.isHidden)
    }

    /// Scroll the strip without animation so a test can assert hit-testing
    /// against a known offset.
    func scrollForTesting(toX x: CGFloat) {
        scrollView.contentView.bounds.origin.x = x
        scrollView.reflectScrolledClipView(scrollView.contentView)
        updateArrowVisibility()
    }
}
