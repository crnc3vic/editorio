//
//  TabBarCleanupTests.swift
//  EditorioTests
//
//  Created on 2026-05-14 (tab bar cleanup, acceptance tests 1–16).
//
//  Pins the cleanup behaviour: one tab strip only, no icons, close
//  button on the left, 80/20 width split, conditional Source/Preview
//  visibility, no second pill class, no hardcoded colors. Headless
//  layout / structural tests against the rebuilt `TabBarView` and
//  `TabPillView`.
//

import XCTest
import Cocoa
@testable import Editorio

final class TabBarCleanupTests: XCTestCase {

    // MARK: Test fixture

    private func mdRegistry() -> PreviewCapabilityRegistry {
        let r = PreviewCapabilityRegistry()
        r.register(extension: "md")
        return r
    }

    /// Construct a bar pre-seeded with synthetic tabs and laid out at
    /// the given width.
    private func makeBar(
        width: CGFloat = 1280,
        registry: PreviewCapabilityRegistry,
        tabs: [TabModel],
        activeIndex: Int = 0,
        displayMode: TabDisplayMode = .source
    ) -> (TabBarView, NSView) {
        let bar = TabBarView()
        bar.previewRegistry = registry
        bar.viewModel.seedForTesting(tabs: tabs, activeIndex: activeIndex, displayMode: displayMode)
        bar.viewModelDidChangeForTesting()
        let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 64))
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.topAnchor.constraint(equalTo: container.topAnchor),
        ])
        container.layoutSubtreeIfNeeded()
        return (bar, container)
    }

    private func tabPills(in bar: TabBarView) -> [TabPillView] {
        return collectPills(in: bar.tabsZone)
    }

    private func trailingPills(in bar: TabBarView) -> [TabPillView] {
        return collectPills(in: bar.trailingZone)
    }

    private func collectPills(in root: NSView) -> [TabPillView] {
        var out: [TabPillView] = []
        for sub in root.subviews {
            if let pill = sub as? TabPillView { out.append(pill) }
            out.append(contentsOf: collectPills(in: sub))
        }
        return out
    }

    private func flatten(_ root: NSView) -> [NSView] {
        var out: [NSView] = [root]
        for child in root.subviews {
            out.append(contentsOf: flatten(child))
        }
        return out
    }

    // MARK: - Acceptance Test 1: One tab strip only

    func testOnlyOneTabStripExists() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        // The view hierarchy should contain exactly one container that
        // hosts tab pills (the tabsZone). No "secondary" tab strip.
        let tabZones = flatten(bar).compactMap { $0 as? TabsZoneView }
        XCTAssertEqual(tabZones.count, 1,
                       "Bar must contain exactly one TabsZoneView; found \(tabZones.count)")

        // No pre-existing forbidden classes.
        for view in flatten(bar) {
            let name = NSStringFromClass(type(of: view))
            XCTAssertFalse(name.contains("PillTab"))
            XCTAssertFalse(name.contains("IconTab"))
            XCTAssertFalse(name.contains("SVGTab"))
            XCTAssertFalse(name.contains("SecondaryTabBar"))
        }
    }

    // MARK: - Acceptance Test 2: No icons on tabs

    func testTabsHaveNoIconViews() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md"),
                                       TabModel.synthetic(title: "main.swift")])
        for pill in tabPills(in: bar) {
            let imageViews = flatten(pill).compactMap { $0 as? NSImageView }
            // The close button is an NSButton with an image — that's
            // allowed. We forbid stand-alone NSImageView subviews.
            XCTAssertEqual(imageViews.count, 0,
                           "Tab pill \(pill.tab?.title ?? "?") should not contain NSImageView subviews")
        }
    }

    // MARK: - Acceptance Test 3: Close button on the LEFT

    func testCloseButtonIsOnLeftSide() {
        // Force the close button to be visible by setting the tab
        // active. Inactive non-hovered tabs hide the close button.
        let model = TabModel.synthetic(title: "doc.md")
        let pill = TabPillView(kind: .tab(model), isActive: true)
        // Realize a frame so the subviews lay out.
        pill.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        pill.layoutSubtreeIfNeeded()

        // Spec §3 / acceptance test 3: closeButton.midX < titleLabel.midX.
        XCTAssertLessThan(pill.closeButtonFrame.midX, pill.titleLabelFrame.midX,
                          "Close button must be on the LEFT of the tab label")
    }

    // MARK: - Acceptance Test 4: Single row

    func testBarIsSingleRowWithTwoChildren() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        // Bar's direct subviews: tabsZone + trailingZone + bottom
        // hairline + active hairline cutout. Safari-style: the cutout
        // sits over the hairline beneath the active cell so the active
        // cell visually merges with the editor pane below.
        let direct = bar.subviews
        XCTAssertEqual(direct.count, 4,
                       "Bar must have exactly 4 direct children (tabsZone, trailingZone, hairline, active-cutout)")
        XCTAssertTrue(direct.contains(where: { $0 === bar.tabsZone }))
        XCTAssertTrue(direct.contains(where: { $0 === bar.trailingZone }))
    }

    // MARK: - Acceptance Test 5: 80/20 on previewable

    func testWidthSplit_80_20_OnPreviewable() {
        for width in [1280.0, 1440.0, 1728.0, 2560.0] {
            let (bar, _) = makeBar(width: CGFloat(width),
                                    registry: mdRegistry(),
                                    tabs: [TabModel.synthetic(title: "doc.md")])
            let contentWidth = bar.frame.width - TabBarMetrics.trailingZoneRightPadding
            let trailingRatio = bar.trailingZone.frame.width / contentWidth
            // Spec §4 of cleanup: 0.18 ≤ ratio ≤ 0.22 (allowing for
            // natural-width clamping at the lower bound — we expect
            // exactly 0.20 at all tested widths because the pills'
            // natural width is well below 20% of even 1280 px).
            XCTAssertGreaterThanOrEqual(trailingRatio, 0.18,
                                         "At width \(width), trailing ratio \(trailingRatio) below 0.18 floor")
            XCTAssertLessThanOrEqual(trailingRatio, 0.22,
                                      "At width \(width), trailing ratio \(trailingRatio) exceeds 0.22 ceiling")
            // Trailing zone right edge = bar.maxX - rightPadding.
            XCTAssertEqual(bar.trailingZone.frame.maxX,
                           bar.frame.maxX - TabBarMetrics.trailingZoneRightPadding,
                           accuracy: 0.5,
                           "Trailing zone must be flush against the right padding")
        }
    }

    // MARK: - Acceptance Test 6: 100/0 on non-previewable

    func testWidthSplit_100_0_OnNonPreviewable() {
        for width in [1280.0, 1440.0, 1728.0, 2560.0] {
            let (bar, _) = makeBar(width: CGFloat(width),
                                    registry: mdRegistry(),
                                    tabs: [TabModel.synthetic(title: "main.swift")])
            // Trailing zone hidden — width 0 OR isHidden true.
            XCTAssertTrue(bar.trailingZone.isHidden || bar.trailingZone.frame.width == 0,
                           "At width \(width), trailing zone must collapse on non-previewable docs")
            // Tabs zone consumes full width.
            XCTAssertEqual(bar.tabsZone.frame.width, bar.frame.width, accuracy: 0.5,
                            "At width \(width), tabs zone must be 100% of bar width")
        }
    }

    // MARK: - Acceptance Test 7: Switch reflow

    func testSwitchReflow_80_20_to_100_0_to_80_20() {
        let bar = TabBarView()
        bar.previewRegistry = mdRegistry()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 64))
        host.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bar.topAnchor.constraint(equalTo: host.topAnchor),
        ])

        // Phase 1: previewable — 80/20.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "a.md")],
                                      activeIndex: 0, displayMode: .preview)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(bar.trailingZone.frame.width, 0)

        // Phase 2: non-previewable — 100/0.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "b.swift")],
                                      activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.trailingZone.isHidden || bar.trailingZone.frame.width == 0)
        XCTAssertEqual(bar.tabsZone.frame.width, bar.frame.width, accuracy: 0.5)

        // Phase 3: previewable again — 80/20 restored.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "c.md")],
                                      activeIndex: 0, displayMode: .preview)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(bar.trailingZone.frame.width, 0)
    }

    // MARK: - Acceptance Test 8: Source/Preview presence

    func testSourcePreviewPresentOnlyWhenPreviewable() {
        // Previewable: both pills exist in the view hierarchy.
        let (mdBar, _) = makeBar(registry: mdRegistry(),
                                  tabs: [TabModel.synthetic(title: "doc.md")])
        let mdToggles = trailingPills(in: mdBar)
        XCTAssertEqual(mdToggles.count, 2,
                       "Previewable doc must expose Source + Preview")
        XCTAssertTrue(mdToggles.contains(where: { isModeToggle($0, mode: .source) }))
        XCTAssertTrue(mdToggles.contains(where: { isModeToggle($0, mode: .preview) }))

        // Non-previewable: trailing zone is hidden / 0-width — pills
        // either don't exist in the visible hierarchy or are inside a
        // hidden container.
        let (swiftBar, _) = makeBar(registry: mdRegistry(),
                                     tabs: [TabModel.synthetic(title: "main.swift")])
        XCTAssertTrue(swiftBar.trailingZone.isHidden ||
                       swiftBar.trailingZone.frame.width == 0,
                       "Trailing zone must be absent on non-previewable")
    }

    // MARK: - Acceptance Test 9: No new pill class

    func testNoSecondPillClassExists() {
        let regex = try! NSRegularExpression(
            pattern: #"class\s+\w*(Pill|TogglePill|ModePill|SVG|Icon)Tab\w*\b"#
        )
        let files = ["TabBarView.swift", "TabPillView.swift", "TabBarMetrics.swift"]
        for file in files {
            guard let path = try? sourcePath(for: file) else {
                XCTFail("Source not found: \(file)")
                continue
            }
            let source = try! String(contentsOfFile: path, encoding: .utf8)
            let stripped = TabBarMetricsTests.stripComments(source)
            let range = NSRange(stripped.startIndex..., in: stripped)
            let matches = regex.matches(in: stripped, range: range)
            XCTAssertEqual(matches.count, 0,
                           "\(file) declares a forbidden second pill class")
        }
    }

    // MARK: - Acceptance Test 11: No hardcoded colors

    func testNoHardcodedColorsInTabBarFiles() {
        let files = ["TabBarView.swift", "TabPillView.swift", "TabBarMetrics.swift"]
        let patterns = [
            #"NSColor\(red:"#,
            #"\bColor\(red:"#,
            #"NSColor\(hex:"#,
        ]
        for file in files {
            guard let path = try? sourcePath(for: file) else { continue }
            let source = try! String(contentsOfFile: path, encoding: .utf8)
            let stripped = TabBarMetricsTests.stripComments(source)
            for pattern in patterns {
                let regex = try! NSRegularExpression(pattern: pattern)
                let range = NSRange(stripped.startIndex..., in: stripped)
                let matches = regex.matches(in: stripped, range: range)
                XCTAssertEqual(matches.count, 0,
                               "\(file) contains hardcoded color literal `\(pattern)`")
            }
        }
    }

    // MARK: - Acceptance Test 12: Reduce Motion duration

    func testReduceMotion_animationDurationConstantBudget() {
        // Spec test 12: animation duration ≤ 80 ms in the show/hide
        // code path. Reduce Motion forces 0; the constant pinned in
        // TabBarMetrics expresses the cap.
        XCTAssertLessThanOrEqual(TabBarMetrics.trailingZoneAnimationDuration, 0.080001)
    }

    // MARK: - Acceptance Test 15: Cmd+Shift+V scope

    func testToggleDisplayMode_isNoOp_onNonPreviewable() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "main.swift")],
                                displayMode: .source)
        let modeBefore = bar.viewModel.displayMode
        let didToggle = bar.toggleDisplayMode()
        XCTAssertFalse(didToggle)
        XCTAssertEqual(bar.viewModel.displayMode, modeBefore)
    }

    func testToggleDisplayMode_succeeds_onPreviewable() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")],
                                displayMode: .source)
        let didToggle = bar.toggleDisplayMode()
        XCTAssertTrue(didToggle)
    }

    // MARK: - Acceptance Test 16: Accessibility labels

    func testAccessibilityLabels_includeRoleAndState() {
        // Tab pill — active.
        let activeTab = TabPillView(kind: .tab(TabModel.synthetic(title: "README.md")),
                                     isActive: true)
        let activeLabel = activeTab.accessibilityLabel() ?? ""
        XCTAssertTrue(activeLabel.contains("Tab"))
        XCTAssertTrue(activeLabel.contains("README.md"))
        XCTAssertTrue(activeLabel.contains("active"))

        // Mode toggle — Source selected.
        let selectedSource = TabPillView(kind: .modeToggle(.source), isActive: true)
        let sourceLabel = selectedSource.accessibilityLabel() ?? ""
        XCTAssertTrue(sourceLabel.contains("Display mode"))
        XCTAssertTrue(sourceLabel.contains("Source"))
        XCTAssertTrue(sourceLabel.contains("selected"))

        // Mode toggle — Preview not selected.
        let inactivePreview = TabPillView(kind: .modeToggle(.preview), isActive: false)
        let previewLabel = inactivePreview.accessibilityLabel() ?? ""
        XCTAssertTrue(previewLabel.contains("Display mode"))
        XCTAssertTrue(previewLabel.contains("Preview"))
        XCTAssertFalse(previewLabel.contains(", selected"),
                       "Inactive Preview must not say 'selected'")
    }

    // MARK: - Helpers

    private func isModeToggle(_ pill: TabPillView, mode: TabDisplayMode) -> Bool {
        if case let .modeToggle(m) = pill.kind { return m == mode }
        return false
    }

    private func sourcePath(for filename: String) throws -> String {
        let thisFile = URL(fileURLWithPath: #file)
        let repoRoot = thisFile
            .deletingLastPathComponent()  // Views
            .deletingLastPathComponent()  // EditorioTests
            .deletingLastPathComponent()  // Editorio
            .deletingLastPathComponent()  // repo root
        let candidate = repoRoot
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Views")
            .appendingPathComponent("Components")
            .appendingPathComponent(filename)
        if FileManager.default.fileExists(atPath: candidate.path) {
            return candidate.path
        }
        throw NSError(domain: "TabBarCleanupTests", code: 1)
    }

    // MARK: - QA Probe (feedback round 2, Issue B): flipped layout

    func test_QA_tabPillTitleLabel_isWithinPillBounds_at30ptHeight() {
        let model = TabModel.synthetic(title: "doc.md")
        let pill = TabPillView(kind: .tab(model), isActive: true)
        pill.frame = NSRect(x: 0, y: 0, width: 160, height: TabBarMetrics.barHeight)
        pill.layoutSubtreeIfNeeded()

        let label = pill.titleLabelFrame
        XCTAssertGreaterThanOrEqual(label.minY, 0,
            "Title minY negative — sits above the pill.")
        XCTAssertLessThanOrEqual(label.maxY, pill.bounds.height,
            "Title maxY (\(label.maxY)) outside pill height (\(pill.bounds.height)) — Issue B not fixed.")
    }

    func test_QA_tabBarChain_allFlipped() {
        let bar = TabBarView()
        XCTAssertTrue(bar.isFlipped, "TabBarView must be flipped.")
        XCTAssertTrue(bar.tabsZone.isFlipped, "TabsZoneView must be flipped.")
        XCTAssertTrue(bar.trailingZone.isFlipped, "TrailingZoneView must be flipped.")
        let pill = TabPillView(kind: .tab(TabModel.synthetic(title: "x.md")), isActive: true)
        XCTAssertTrue(pill.isFlipped, "TabPillView must be flipped.")
    }

    func test_QA_tabsZone_documentView_isFlipped() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        let scrollViews = bar.tabsZone.subviews.compactMap { $0 as? NSScrollView }
        guard let sv = scrollViews.first, let docView = sv.documentView else {
            return XCTFail("TabsZoneView must host NSScrollView with a documentView.")
        }
        XCTAssertTrue(docView.isFlipped,
            "documentView must be flipped (FlippedDocumentView) — otherwise pills sink to the bottom of the row.")
    }

    func test_QA_tabPillTitleLabel_visibleInsideFullBarLayout() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        let pills = tabPills(in: bar)
        guard let pill = pills.first else {
            return XCTFail("No tab pill rendered.")
        }
        let labelInBar = bar.convert(pill.titleLabelFrame, from: pill)
        XCTAssertGreaterThanOrEqual(labelInBar.minY, 0,
            "Title label above bar surface.")
        XCTAssertLessThanOrEqual(labelInBar.maxY, bar.bounds.height,
            "Title label below bar surface (maxY=\(labelInBar.maxY), bar=\(bar.bounds.height)) — Issue B not fixed.")
    }
}
