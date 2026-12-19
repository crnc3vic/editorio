//
//  TabPillView.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  A single tab cell rendered inside `TabBarView`. The
//  visuals are intentionally **native-looking**
//  rather than pill-shaped:
//
//    • Close button on the LEFT (matches macOS NSWindow tab strip).
//    • No file-type icon (text-only).
//    • Flat, full-row appearance (no rounded pill corner radius).
//    • Active tab: brighter `tab.activeBackground` plus a 2 pt bottom
//      accent strip in `editor.caret`.
//    • Same view class also renders the trailing Source / Preview
//      buttons via `kind: .modeToggle(...)` (spec §9: "Do not write a
//      second pill view"). Toggle pills have no close button — the
//      only visible difference from a tab cell.
//
//  Theme-driven, no hardcoded colors.
//

import Cocoa

// MARK: - Pill Kind

/// What this cell represents. Two cases — anything more suggests we're
/// drifting back to a second cell class. Resist.
enum TabPillKind: Equatable {
    /// A regular file tab. Carries a `TabModel`; supports close, drag,
    /// dirty dot, context menu.
    case tab(TabModel)

    /// One of the trailing zone mode-toggle cells. `.modeToggle(.source)`
    /// and `.modeToggle(.preview)` are the only two values used. No close
    /// button, no dirty dot, no drag — just click-to-activate-mode.
    case modeToggle(TabDisplayMode)
}

// MARK: - Delegate

protocol TabPillViewDelegate: AnyObject {
    func tabPillView(_ pill: TabPillView, didActivateTab tab: TabModel)
    func tabPillView(_ pill: TabPillView, didActivateModeToggle mode: TabDisplayMode)
    func tabPillView(_ pill: TabPillView, didCloseTab tab: TabModel)
    func tabPillView(_ pill: TabPillView, didCloseOtherTabsExcept tab: TabModel)
    func tabPillView(_ pill: TabPillView, didCloseTabsToRightOf tab: TabModel)
    func tabPillViewDidRequestCloseAllTabs(_ pill: TabPillView)
    func tabPillView(_ pill: TabPillView, didRequestRevealInFinder tab: TabModel)
    func tabPillView(_ pill: TabPillView, didRequestCopyPath tab: TabModel)
    func tabPillView(_ pill: TabPillView, didRequestCopyRelativePath tab: TabModel)
    func tabPillView(_ pill: TabPillView, didRequestTearOff tab: TabModel)
    func tabPillView(_ pill: TabPillView, didRequestReorderTo destinationPill: TabPillView)
}

// MARK: - TabPillView

/// One tab cell — used both for tabs and the trailing Source/Preview
/// toggle. Single renderer; branching on `kind` only affects which
/// subviews are constructed and which delegate signal an activation
/// fires.
final class TabPillView: NSView {

    /// Flipped to match the parent containers (`TabBarView`,
    /// `TabsZoneView`, `TrailingZoneView`). Keeps the vertical
    /// coordinate system consistent so `topAnchor` is the visual top
    /// edge and `bottomAnchor` is the visual bottom edge of the cell.
    override var isFlipped: Bool { true }

    // MARK: Constants

    private let dirtyDotSize: CGFloat = 8
    private let closeButtonSize: CGFloat = 14
    private let interItemSpacing: CGFloat = 6
    private let tearOffThreshold: CGFloat = 30   // spec §4 of original

    // MARK: State

    /// Pill kind. Fixed for the lifetime of the view.
    let kind: TabPillKind

    /// Convenience: only meaningful when `kind == .tab(_)`.
    var tab: TabModel? {
        if case let .tab(model) = kind { return model }
        return nil
    }

    private(set) var isActive: Bool
    private var isHovered: Bool = false

    /// Whether to render the trailing 1pt vertical separator. Set by
    /// the parent zone after layout: only true when both this cell and
    /// the next sibling cell are inactive. Defaults to false (no
    /// separator) so a freshly-constructed cell never paints one until
    /// the bar tells it to.
    var showsTrailingSeparator: Bool = false {
        didSet {
            guard oldValue != showsTrailingSeparator else { return }
            trailingSeparator.isHidden = !showsTrailingSeparator
        }
    }

    /// Cached shape mask layer that gives the cell its Safari-style
    /// silhouette: rounded top corners, square bottom corners. Recomputed
    /// on every layout pass via `updateShapeMask()`.
    private let shapeMask = CAShapeLayer()

    weak var delegate: TabPillViewDelegate?

    // MARK: Subviews

    private let titleLabel: NSTextField
    private let closeButton: NSButton
    private let dirtyDot: NSView
    private let bottomAccent: NSView
    /// 1 pt vertical separator on the trailing edge of every tab so
    /// the strip reads as a row of contiguous cells (Safari-like).
    /// Hidden on the rightmost tab and on the active tab.
    private let trailingSeparator: NSView

    // MARK: Drag state (reorder + tear-off; tab kind only)

    private var dragStartPoint: NSPoint?
    private var isDragging = false

    // MARK: Tracking

    private var hoverTrackingArea: NSTrackingArea?

    // MARK: Init

    init(kind: TabPillKind, isActive: Bool) {
        self.kind = kind
        self.isActive = isActive
        switch kind {
        case .tab(let tab):
            self.titleLabel = NSTextField(labelWithString: TabModel.middleTruncated(tab.title))
        case .modeToggle(let mode):
            self.titleLabel = NSTextField(labelWithString: mode == .preview ? "Preview" : "Source")
        }
        self.closeButton = NSButton()
        self.dirtyDot = NSView()
        self.bottomAccent = NSView()
        self.trailingSeparator = NSView()
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        wantsLayer = true
        // Do NOT mask to bounds via cornerRadius — we use a CAShapeLayer
        // mask that rounds only the top corners (Safari-style). Setting
        // layer.cornerRadius alone would round all four corners, which
        // is the wrong silhouette for tabs that should merge with the
        // editor pane below.
        layer?.masksToBounds = true
        layer?.cornerRadius = 0
        layer?.mask = shapeMask
        setupSubviews()
        setupConstraints()
        applyTheme()
        toolTip = (kind.tabModel?.tooltip)
        setAccessibilityRole(.button)
        updateAccessibility()
    }

    /// Backwards-compat shim.
    convenience init(tab: TabModel, isActive: Bool, showIcon: Bool = false) {
        // `showIcon` parameter retained for binary-compat with callers,
        // but ignored — native-look tabs never render icons.
        _ = showIcon
        self.init(kind: .tab(tab), isActive: isActive)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TabPillView is created programmatically only.")
    }

    // MARK: Setup

    private func setupSubviews() {
        // Title label — same font for tabs and toggles.
        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.lineBreakMode = .byTruncatingMiddle
        titleLabel.font = NSFont.systemFont(ofSize: 12, weight: weightForTitle())
        if case let .tab(tab) = kind, tab.isPlaceholder {
            // Italic placeholder.
            if let italic = NSFontManager.shared.font(
                withFamily: titleLabel.font!.familyName ?? "",
                traits: .italicFontMask,
                weight: 5,
                size: 12
            ) {
                titleLabel.font = italic
            }
        }
        titleLabel.maximumNumberOfLines = 1
        titleLabel.cell?.lineBreakMode = .byTruncatingMiddle
        titleLabel.alignment = .center
        addSubview(titleLabel)

        // Close button — tabs only. On the LEFT side
        // (matches macOS NSWindow tab strip).
        closeButton.translatesAutoresizingMaskIntoConstraints = false
        closeButton.bezelStyle = .regularSquare
        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark",
                                     accessibilityDescription: "Close tab")
        (closeButton.cell as? NSButtonCell)?.imageScaling = .scaleProportionallyDown
        closeButton.target = self
        closeButton.action = #selector(closeClicked(_:))
        closeButton.isHidden = true
        addSubview(closeButton)

        // Dirty dot — tabs only. Renders in the close button's slot
        // when the tab is unsaved and not hovered (Safari-style).
        dirtyDot.translatesAutoresizingMaskIntoConstraints = false
        dirtyDot.wantsLayer = true
        dirtyDot.layer?.cornerRadius = dirtyDotSize / 2
        if case let .tab(tab) = kind {
            dirtyDot.isHidden = !tab.isDirty
        } else {
            dirtyDot.isHidden = true
        }
        addSubview(dirtyDot)

        // Active accent strip — REMOVED in the Safari-style design.
        // Kept as a hidden zero-height view for binary-compat with any
        // older test that grabs `bottomAccent` by reflection. Active
        // state is now communicated by the lifted background plus the
        // bar's bottom-hairline cutout under the active cell.
        bottomAccent.translatesAutoresizingMaskIntoConstraints = false
        bottomAccent.wantsLayer = true
        bottomAccent.isHidden = true
        addSubview(bottomAccent)

        // Trailing separator — 1 pt vertical line on the right edge.
        // Only shown when both this cell and the NEXT cell are
        // inactive (Safari-style). Hidden by default; the parent zone
        // updates `showsTrailingSeparator` after layout.
        trailingSeparator.translatesAutoresizingMaskIntoConstraints = false
        trailingSeparator.wantsLayer = true
        trailingSeparator.isHidden = true
        addSubview(trailingSeparator)
    }

    private func setupConstraints() {
        let pad = TabBarMetrics.pillHorizontalPadding
        // Safari-style: no bottom accent strip exists, so the title is
        // centered exactly on the cell's vertical midpoint. The title
        // and the close-button slot share the same centerY anchor.
        var constraints: [NSLayoutConstraint] = [
            titleLabel.centerYAnchor.constraint(equalTo: centerYAnchor),

            // Active accent strip — kept as a hidden zero-height view
            // for reflection-style test compatibility. Pinned at the
            // bottom but with height 0 so it doesn't paint.
            bottomAccent.leadingAnchor.constraint(equalTo: leadingAnchor),
            bottomAccent.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottomAccent.bottomAnchor.constraint(equalTo: bottomAnchor),
            bottomAccent.heightAnchor.constraint(equalToConstant: 0),

            // Trailing separator — 1 pt × ~vertical span on the right edge.
            trailingSeparator.trailingAnchor.constraint(equalTo: trailingAnchor),
            trailingSeparator.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            trailingSeparator.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
            trailingSeparator.widthAnchor.constraint(equalToConstant: 1),
        ]

        switch kind {
        case .tab:
            // Close button + dirty dot share the LEFT slot. Vertical
            // centering matches the title — both on the cell's centerY
            // (no accent-half offset since the accent strip is gone).
            constraints += [
                closeButton.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
                closeButton.centerYAnchor.constraint(equalTo: centerYAnchor),
                closeButton.widthAnchor.constraint(equalToConstant: closeButtonSize),
                closeButton.heightAnchor.constraint(equalToConstant: closeButtonSize),

                dirtyDot.leadingAnchor.constraint(equalTo: leadingAnchor,
                                                   constant: pad + (closeButtonSize - dirtyDotSize) / 2),
                dirtyDot.centerYAnchor.constraint(equalTo: centerYAnchor),
                dirtyDot.widthAnchor.constraint(equalToConstant: dirtyDotSize),
                dirtyDot.heightAnchor.constraint(equalToConstant: dirtyDotSize),

                // Title is centered between the close-button slot and
                // the trailing edge.
                titleLabel.leadingAnchor.constraint(greaterThanOrEqualTo: closeButton.trailingAnchor,
                                                     constant: interItemSpacing),
                titleLabel.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor,
                                                      constant: -pad),
                titleLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            ]
        case .modeToggle:
            // No close button; title fills the full padded width.
            constraints += [
                titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor, constant: pad),
                titleLabel.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -pad),
            ]
        }

        NSLayoutConstraint.activate(constraints)
    }

    private func weightForTitle() -> NSFont.Weight {
        if case let .tab(tab) = kind, tab.isPlaceholder { return .regular }
        return .regular   // native macOS tabs use regular weight
    }

    // MARK: Theme

    func applyTheme() {
        let palette = ThemeManager.shared.currentTheme.tabBarPalette

        // Background — flat fill (with rounded-top mask). Active = the
        // editor's editor.background exactly (lifted slab); hover =
        // midpoint of inactive and active; otherwise inactive.
        let background: NSColor
        if isActive {
            background = palette.activeBackground
        } else if isHovered {
            background = palette.hoverBackground
        } else {
            background = palette.inactiveBackground
        }
        layer?.backgroundColor = background.cgColor

        // Foreground.
        let fg: NSColor
        if isActive {
            fg = palette.activeForeground
        } else if isHovered {
            fg = palette.inactiveForeground
        } else {
            // Spec: inactive foreground at 60% alpha.
            fg = palette.inactiveForeground.withAlphaComponent(0.6)
        }
        if case let .tab(tab) = kind, tab.isPlaceholder {
            titleLabel.textColor = palette.inactiveForeground.withAlphaComponent(0.6)
        } else {
            titleLabel.textColor = fg
        }

        // Dirty dot.
        dirtyDot.layer?.backgroundColor = palette.dirtyIndicator.cgColor

        // Close glyph — same family as the foreground, slightly subdued.
        // No background hover halo — pure tint shift per spec.
        closeButton.contentTintColor = fg.withAlphaComponent(0.7)

        // Active accent strip — Safari-style: REMOVED. Kept hidden /
        // zero-height so layout doesn't shift.
        bottomAccent.layer?.backgroundColor = palette.activeAccent.cgColor
        bottomAccent.isHidden = true

        // Trailing separator — uses the new dedicated cellSeparator
        // color (editor.foreground @ 8% alpha). Visibility is owned
        // by `showsTrailingSeparator`, set by the parent zone after
        // it knows each cell's neighbour state.
        trailingSeparator.layer?.backgroundColor = palette.cellSeparator.cgColor
        trailingSeparator.isHidden = !showsTrailingSeparator
    }

    private func blendedHoverBackground(palette: TabBarPalette) -> NSColor {
        // Retained for any external callers; the canonical hover color
        // now lives directly on `TabBarPalette.hoverBackground`.
        return palette.hoverBackground
    }

    /// Build a CGPath for the cell's silhouette: top corners rounded
    /// at `pillCornerRadius`, bottom corners square. Used by the
    /// CAShapeLayer mask in `updateShapeMask()`. The bar is flipped
    /// (y=0 at top), so the rounded corners are at the visual top of
    /// the cell.
    static func shapePath(in rect: CGRect, cornerRadius: CGFloat) -> CGPath {
        let path = CGMutablePath()
        let r = min(cornerRadius, min(rect.width, rect.height) / 2)
        // Start at bottom-left.
        path.move(to: CGPoint(x: rect.minX, y: rect.maxY))
        // Up the left side to the start of the top-left curve.
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r))
        // Top-left rounded corner.
        path.addArc(center: CGPoint(x: rect.minX + r, y: rect.minY + r),
                    radius: r,
                    startAngle: .pi,
                    endAngle: 3 * .pi / 2,
                    clockwise: false)
        // Top edge to top-right curve.
        path.addLine(to: CGPoint(x: rect.maxX - r, y: rect.minY))
        // Top-right rounded corner.
        path.addArc(center: CGPoint(x: rect.maxX - r, y: rect.minY + r),
                    radius: r,
                    startAngle: 3 * .pi / 2,
                    endAngle: 0,
                    clockwise: false)
        // Right edge down.
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        // Bottom edge.
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }

    /// Recompute the shape mask path. Called from `layout()` so the
    /// silhouette tracks the cell's bounds during reflow.
    private func updateShapeMask() {
        let rect = bounds
        let path = TabPillView.shapePath(in: rect, cornerRadius: TabBarMetrics.pillCornerRadius)
        // Disable implicit animations so the mask snaps to the new
        // bounds in a single frame.
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        shapeMask.frame = rect
        shapeMask.path = path
        CATransaction.commit()
    }

    override func layout() {
        super.layout()
        updateShapeMask()
    }

    func setActive(_ active: Bool) {
        guard active != isActive else { return }
        isActive = active
        updateCloseDirtyVisibility()
        applyTheme()
        updateAccessibility()
    }

    /// Test seam — exposes the close button frame so the spec §3
    /// "close on left" assertion can read it directly.
    var closeButtonFrame: NSRect { closeButton.frame }

    /// Test seam — exposes the title label frame.
    var titleLabelFrame: NSRect { titleLabel.frame }

    // MARK: Hover tracking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = hoverTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        hoverTrackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if case let .tab(tab) = kind, tab.isPlaceholder { return }
        isHovered = true
        applyTheme()
        updateCloseDirtyVisibility()
    }

    override func mouseExited(with event: NSEvent) {
        isHovered = false
        applyTheme()
        updateCloseDirtyVisibility()
    }

    /// Reveal close on hover or for the active tab; otherwise show
    /// the dirty dot when the document is unsaved.
    private func updateCloseDirtyVisibility() {
        guard case let .tab(tab) = kind else {
            closeButton.isHidden = true
            dirtyDot.isHidden = true
            return
        }
        guard !tab.isPlaceholder else {
            closeButton.isHidden = true
            dirtyDot.isHidden = true
            return
        }
        let revealClose = isHovered || isActive
        if tab.isDirty {
            // Dirty dot shows when not hovered; close shows on hover.
            dirtyDot.isHidden = isHovered
            closeButton.isHidden = !isHovered
        } else {
            dirtyDot.isHidden = true
            closeButton.isHidden = !revealClose
        }
    }

    override func cursorUpdate(with event: NSEvent) {
        NSCursor.arrow.set()
    }

    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .arrow)
    }

    // MARK: Mouse handling

    override func mouseDown(with event: NSEvent) {
        if case let .tab(tab) = kind, tab.isPlaceholder { return }
        dragStartPoint = event.locationInWindow
        isDragging = false
    }

    override func mouseDragged(with event: NSEvent) {
        guard case let .tab(tab) = kind, !tab.isPlaceholder, let start = dragStartPoint else { return }
        let now = event.locationInWindow
        let dx = abs(now.x - start.x)
        let dy = abs(now.y - start.y)
        if dx > 4 || dy > 4 {
            isDragging = true
            if let bar = enclosingTabBar {
                let local = bar.convert(now, from: nil)
                let outside = !bar.bounds.insetBy(dx: 0, dy: 0).contains(local)
                let verticalDistance = abs(local.y - bar.bounds.midY)
                if outside && verticalDistance > tearOffThreshold {
                    delegate?.tabPillView(self, didRequestTearOff: tab)
                    dragStartPoint = nil
                    bar.tabsZone.isReorderDragInProgress = false
                    return
                }
                // Tell the strip a drag is live so it neither auto-scrolls the
                // active tab into view nor animates the swap — both would move
                // pills out from under the cursor mid-gesture and desync the
                // next hit-test (D-C, 2026-08-24).
                bar.tabsZone.isReorderDragInProgress = true
                if let target = bar.hitTestTab(at: now), target !== self {
                    delegate?.tabPillView(self, didRequestReorderTo: target)
                }
            }
        }
    }

    override func mouseUp(with event: NSEvent) {
        enclosingTabBar?.tabsZone.isReorderDragInProgress = false
        defer {
            dragStartPoint = nil
            isDragging = false
        }
        if isDragging { return }
        switch kind {
        case .tab(let tab):
            if tab.isPlaceholder { return }
            delegate?.tabPillView(self, didActivateTab: tab)
        case .modeToggle(let mode):
            delegate?.tabPillView(self, didActivateModeToggle: mode)
        }
    }

    override func otherMouseUp(with event: NSEvent) {
        guard case let .tab(tab) = kind, !tab.isPlaceholder, event.buttonNumber == 2 else { return }
        delegate?.tabPillView(self, didCloseTab: tab)
    }

    override func rightMouseUp(with event: NSEvent) {
        guard case let .tab(tab) = kind, !tab.isPlaceholder else { return }
        showContextMenu(at: event.locationInWindow, for: tab)
    }

    // MARK: Context menu

    /// One context-menu entry: its title and the delegate call it forwards.
    /// Table-driven so adding an item is one line and there is no per-item
    /// `@objc` selector whose only job is to unwrap `tab` and forward
    /// (§7 in-file cleanup, 2026-08-24 — no behaviour change; it also offsets
    /// this change's growth in this file, CONTRIBUTING.md, "File size limits").
    private static let contextMenuItems: [(title: String,
                                          send: (TabPillView, TabModel) -> Void)] = [
        ("Close", { $0.delegate?.tabPillView($0, didCloseTab: $1) }),
        ("Close Other Tabs", { $0.delegate?.tabPillView($0, didCloseOtherTabsExcept: $1) }),
        ("Close Tabs to the Right", { $0.delegate?.tabPillView($0, didCloseTabsToRightOf: $1) }),
        ("Close All Tabs", { pill, _ in pill.delegate?.tabPillViewDidRequestCloseAllTabs(pill) }),
        ("", { _, _ in }),                                   // separator
        ("Reveal in Finder", { $0.delegate?.tabPillView($0, didRequestRevealInFinder: $1) }),
        ("Copy Path", { $0.delegate?.tabPillView($0, didRequestCopyPath: $1) }),
        ("Copy Relative Path", { $0.delegate?.tabPillView($0, didRequestCopyRelativePath: $1) }),
    ]

    private func showContextMenu(at locationInWindow: NSPoint, for tab: TabModel) {
        let menu = NSMenu()
        for (index, entry) in Self.contextMenuItems.enumerated() {
            guard !entry.title.isEmpty else {
                menu.addItem(NSMenuItem.separator())
                continue
            }
            let item = NSMenuItem(title: entry.title,
                                  action: #selector(contextMenuItemChosen(_:)),
                                  keyEquivalent: "")
            item.target = self
            item.tag = index
            menu.addItem(item)
        }
        let local = convert(locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: local, in: self)
    }

    @objc private func contextMenuItemChosen(_ sender: NSMenuItem) {
        guard let tab = tab,
              Self.contextMenuItems.indices.contains(sender.tag) else { return }
        Self.contextMenuItems[sender.tag].send(self, tab)
    }

    // MARK: Close button

    @objc private func closeClicked(_ sender: NSButton) {
        guard let tab = tab else { return }
        let mods = NSApp.currentEvent?.modifierFlags ?? []
        if mods.contains(.option) {
            delegate?.tabPillView(self, didCloseOtherTabsExcept: tab)
        } else if mods.contains(.command) {
            delegate?.tabPillView(self, didCloseTabsToRightOf: tab)
        } else {
            delegate?.tabPillView(self, didCloseTab: tab)
        }
    }

    // MARK: Accessibility

    private func updateAccessibility() {
        switch kind {
        case .tab(let tab):
            var components: [String] = ["Tab", tab.title]
            if tab.isDirty { components.append("dirty") }
            components.append(isActive ? "active" : "inactive")
            setAccessibilityLabel(components.joined(separator: ", "))
        case .modeToggle(let mode):
            let modeName = (mode == .preview) ? "Preview" : "Source"
            // Spec §16: "Display mode, Source, selected" pattern.
            let state = isActive ? "selected" : "not selected"
            setAccessibilityLabel("Display mode, \(modeName), \(state)")
        }
    }

    // MARK: Helpers

    private var enclosingTabBar: TabBarView? {
        var view: NSView? = superview
        while view != nil {
            if let bar = view as? TabBarView { return bar }
            view = view?.superview
        }
        return nil
    }
}

// MARK: - TabPillKind helpers

private extension TabPillKind {
    var tabModel: TabModel? {
        if case let .tab(model) = self { return model }
        return nil
    }
}

// MARK: - TabBarView hit-test helper used by drag-reorder

extension TabBarView {
    /// Returns the *tab* cell under `pointInWindow`, or nil if the
    /// point is over a mode-toggle / off any cell. Used by
    /// `TabPillView.mouseDragged` to drive live reorder. The mode
    /// toggles are excluded so reorder cannot accidentally insert a
    /// tab between Source and Preview.
    ///
    /// **UX-08 fix (2026-08-24): direct frame testing, no `hitTest`.**
    /// This used to be `hitTest(convert(pointInWindow, from: nil))`, which is
    /// two bugs in one line and made drag-reorder dead (7/7 failures, 3
    /// techniques, in UI testing):
    ///
    ///   1. `NSView.hitTest(_:)` takes a point in the **superview's**
    ///      coordinate system, not the receiver's. Converting into `self` and
    ///      then calling `self.hitTest` applies the bar's own frame offset a
    ///      second time, so the tested point is displaced by the bar's origin.
    ///   2. Even with a correct point, the pills live inside a
    ///      `TabsZoneView` → `NSScrollView` → clip view → flipped document
    ///      view chain. `hitTest` stops at the first view that claims the
    ///      point, and the clip / document views claim it, so the walk up
    ///      `superview` started from a non-pill and returned nil.
    ///
    /// Testing each pill's own bounds converted to window coordinates sidesteps
    /// both: `convert(_:to: nil)` composes the whole ancestor chain, so a
    /// scrolled strip reports true on-screen positions and clipped pills simply
    /// fail containment. Pill count is a handful, so the linear scan is
    /// cheaper than the hit-test recursion it replaces.
    ///
    /// **D-A follow-up (2026-08-24): intersect with the visible clip rect.**
    /// The claim above that "clipped pills simply fail containment" was wrong.
    /// `convert(_:to: nil)` reports a pill's *geometric* frame, which for an
    /// overflowing strip extends past the clip view — a 6-tab, 820 pt window
    /// put pill 6 at window-x 585…702 while only 0…640 was on screen. Points
    /// in 640…702 are over the trailing zone or bare bar, yet this function
    /// happily returned the invisible pill, so a drag that wandered right of
    /// the strip requested reorders against a tab the user could not see.
    /// Clamping each candidate to the strip's visible rectangle keeps the
    /// answer to what is actually hittable.
    func hitTestTab(at pointInWindow: NSPoint) -> TabPillView? {
        let visibleStrip = tabsZone.visibleStripRectInWindow
        for pill in tabsZone.orderedPills() {
            guard case .tab = pill.kind else { continue }
            let frameInWindow = pill.convert(pill.bounds, to: nil)
            // Only the on-screen part of the pill is a legitimate target.
            let hittable = frameInWindow.intersection(visibleStrip)
            if !hittable.isEmpty && hittable.contains(pointInWindow) {
                return pill
            }
        }
        return nil
    }
}

