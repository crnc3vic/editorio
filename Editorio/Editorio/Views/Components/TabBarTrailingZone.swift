//
//  TabBarTrailingZone.swift
//  Editorio
//
//  Split out of TabBarZones.swift on 2026-08-24 so each zone container is one
//  file within the §6 view budget. `TrailingZoneView` is independent of the
//  tabs strip: it renders the two Source/Preview mode pills at natural width
//  and forwards their delegate signals to the bar.
//
//  Pure code motion; no behavioural change.
//

import Cocoa

/// The trailing zone — Source / Preview pills rendered with the same
/// `TabPillView` class as ordinary tabs. Natural width only; never
/// stretches. Hidden when the active document is non-previewable
/// (spec follow-up §1, §4, §9).
final class TrailingZoneView: NSView {

    /// Flipped to match `TabsZoneView` and the bar — keeps the
    /// vertical coordinate system consistent across the whole row.
    override var isFlipped: Bool { true }

    weak var delegate: TabPillViewDelegate?

    private let stack: NSStackView
    private var sourcePill: TabPillView
    private var previewPill: TabPillView

    /// Currently-selected mode; mirrors the view-model's displayMode.
    private(set) var activeMode: TabDisplayMode = .source

    override init(frame frameRect: NSRect) {
        self.stack = NSStackView()
        self.sourcePill = TabPillView(kind: .modeToggle(.source), isActive: true)
        self.previewPill = TabPillView(kind: .modeToggle(.preview), isActive: false)
        super.init(frame: frameRect)
        wantsLayer = true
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
        stack.translatesAutoresizingMaskIntoConstraints = false
        stack.orientation = .horizontal
        // Native-style: cells edge-to-edge, separator handled per pill.
        stack.spacing = 0
        stack.alignment = .centerY
        stack.distribution = .fillEqually
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)
        addSubview(stack)

        // Wire delegate forwarding.
        sourcePill.delegate = self
        previewPill.delegate = self

        stack.addArrangedSubview(sourcePill)
        stack.addArrangedSubview(previewPill)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),

            sourcePill.heightAnchor.constraint(equalTo: stack.heightAnchor),
            previewPill.heightAnchor.constraint(equalTo: stack.heightAnchor),
        ])
    }

    /// Update which pill is the "active" one (rendered with active-tab
    /// styling). Called whenever the view-model's display mode changes.
    func setActiveMode(_ mode: TabDisplayMode) {
        activeMode = mode
        sourcePill.setActive(mode == .source)
        previewPill.setActive(mode == .preview)
    }

    /// Force-recompute the pills' theme — called on theme switch.
    func applyTheme() {
        sourcePill.applyTheme()
        previewPill.applyTheme()
    }

    /// Returns the natural laid-out width of the zone. Used by the bar
    /// to set the explicit-width constraint when the zone is being
    /// shown / hidden.
    func naturalWidth() -> CGFloat {
        return stack.fittingSize.width
    }

    /// Public accessor for tests that need to assert pill identity.
    func pills() -> [TabPillView] {
        return [sourcePill, previewPill]
    }
}

extension TrailingZoneView: TabPillViewDelegate {
    // Forward the only delegate signal a mode-toggle pill can fire.
    func tabPillView(_ pill: TabPillView, didActivateModeToggle mode: TabDisplayMode) {
        delegate?.tabPillView(pill, didActivateModeToggle: mode)
    }

    // Tab-only delegate methods — never fire for mode-toggle pills.
    // Forward them through anyway so the protocol is satisfied; in
    // practice the bar's delegate sees nothing.
    func tabPillView(_ pill: TabPillView, didActivateTab tab: TabModel) {
        delegate?.tabPillView(pill, didActivateTab: tab)
    }
    func tabPillView(_ pill: TabPillView, didCloseTab tab: TabModel) {
        delegate?.tabPillView(pill, didCloseTab: tab)
    }
    func tabPillView(_ pill: TabPillView, didCloseOtherTabsExcept tab: TabModel) {
        delegate?.tabPillView(pill, didCloseOtherTabsExcept: tab)
    }
    func tabPillView(_ pill: TabPillView, didCloseTabsToRightOf tab: TabModel) {
        delegate?.tabPillView(pill, didCloseTabsToRightOf: tab)
    }
    func tabPillViewDidRequestCloseAllTabs(_ pill: TabPillView) {
        delegate?.tabPillViewDidRequestCloseAllTabs(pill)
    }
    func tabPillView(_ pill: TabPillView, didRequestRevealInFinder tab: TabModel) {
        delegate?.tabPillView(pill, didRequestRevealInFinder: tab)
    }
    func tabPillView(_ pill: TabPillView, didRequestCopyPath tab: TabModel) {
        delegate?.tabPillView(pill, didRequestCopyPath: tab)
    }
    func tabPillView(_ pill: TabPillView, didRequestCopyRelativePath tab: TabModel) {
        delegate?.tabPillView(pill, didRequestCopyRelativePath: tab)
    }
    func tabPillView(_ pill: TabPillView, didRequestTearOff tab: TabModel) {
        delegate?.tabPillView(pill, didRequestTearOff: tab)
    }
    func tabPillView(_ pill: TabPillView, didRequestReorderTo destinationPill: TabPillView) {
        delegate?.tabPillView(pill, didRequestReorderTo: destinationPill)
    }
}
