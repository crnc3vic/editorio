//
//  TabBarViewLayoutTests.swift
//  EditorioTests
//
//  Created on 2026-05-14 (tab-bar follow-up acceptance tests 1–6, 9–13,
//  15).
//
//  Headless layout / behaviour tests for the persistent tab bar's
//  two-zone composition. Covers:
//
//   1. Single row, two zones — zone existence + naming.
//   2. No second strip — no extra toolbars.
//   3. Trailing slot reserved on previewable docs.
//   4. Tabs zone never overlaps trailing zone.
//   5. Trailing slot collapses on non-previewable.
//   6. Conditional visibility cycles md → swift → md.
//   9. Bar height = 30, both zones vertically centered.
//  10. Hit testing — zone boundaries respected.
//  11. Drag containment — `hitTestTab` excludes trailing pills.
//  12. Overflow scroll bounds — trailing slot anchored.
//  13. Cmd+Shift+V scope — silent no-op on non-previewable.
//  15. Reduce Motion — animation duration 0.
//
//  All tests run headlessly: no real document opens, no real window.
//  We construct a `TabBarView` directly and drive its `viewModel`'s
//  `tabs` array via reflection-friendly hooks.
//

import XCTest
import Cocoa
@testable import Editorio

final class TabBarViewLayoutTests: XCTestCase {

    // MARK: - Test fixture

    /// Construct a bar in a fixed-size container and pre-populate its
    /// view model with a synthetic `TabModel`. Returns the bar after
    /// laying out at the given width.
    private func makeBar(
        width: CGFloat = 1280,
        registry: PreviewCapabilityRegistry,
        tabs: [TabModel],
        activeIndex: Int = 0,
        displayMode: TabDisplayMode = .source
    ) -> (TabBarView, NSView) {
        let bar = TabBarView()
        bar.previewRegistry = registry
        // Inject synthetic tabs into the view model via reflection-
        // friendly seam: `seedForTesting`. We add this method below
        // the test if it doesn't exist.
        bar.viewModel.seedForTesting(tabs: tabs, activeIndex: activeIndex, displayMode: displayMode)
        // Trigger the rebuild path that the view-model normally drives
        // via its delegate.
        bar.viewModelDidChangeForTesting()
        // Layout in a fixed-size container.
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

    private func mdRegistry() -> PreviewCapabilityRegistry {
        let r = PreviewCapabilityRegistry()
        r.register(extension: "md")
        return r
    }

    // MARK: - Acceptance Test 1: Single row, two zones

    func testSingleRow_hasTabsZoneAndTrailingZone() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        XCTAssertNotNil(bar.tabsZone)
        XCTAssertNotNil(bar.trailingZone)

        // The bar's direct subviews should include the two zones, the
        // bottom hairline and the active-tab hairline cutout (Safari-
        // style cutout that erases the hairline beneath the active
        // cell). No extra toolbars.
        let direct = bar.subviews
        XCTAssertEqual(direct.count, 4,
                       "TabBarView should contain exactly 4 direct subviews (tabs zone, trailing zone, hairline, active-cutout)")
        XCTAssertTrue(direct.contains(where: { $0 === bar.tabsZone }))
        XCTAssertTrue(direct.contains(where: { $0 === bar.trailingZone }))
    }

    // MARK: - Acceptance Test 2: No second strip

    func testNoSecondStrip_inHierarchy() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        // No NSToolbar anywhere in the bar's subtree.
        XCTAssertFalse(containsAny(bar, ofClass: NSToolbar.self))
        // No view named secondaryToolbar / previewToolbar / etc.
        let forbiddenIdentifiers: Set<String> = [
            "secondaryToolbar", "previewToolbar", "editorControlsBar",
            "editor.controls.row", "tabBar.secondary", "previewBar"
        ]
        for v in flatten(bar) {
            if let id = v.identifier?.rawValue {
                XCTAssertFalse(forbiddenIdentifiers.contains(id),
                               "Forbidden secondary-strip identifier present: \(id)")
            }
        }
    }

    // MARK: - Acceptance Test 3: Trailing slot reserved on previewable

    func testTrailingZone_isReservedAndAnchored_onPreviewableDoc() {
        let (bar, _) = makeBar(width: 1280,
                                registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        XCTAssertGreaterThan(bar.trailingZone.frame.width, 0)
        // Trailing zone's right edge sits 8 pt before the bar's right edge.
        XCTAssertEqual(bar.trailingZone.frame.maxX,
                       bar.frame.maxX - TabBarMetrics.trailingZoneRightPadding,
                       accuracy: 0.5)
    }

    // MARK: - Acceptance Test 4: Tabs zone never extends past trailing

    func testTabsZone_neverExtends_pastTrailingZone_atVariousWidths() {
        for width in [1280.0, 1440.0, 1728.0, 2560.0] {
            let (bar, _) = makeBar(width: CGFloat(width),
                                    registry: mdRegistry(),
                                    tabs: [TabModel.synthetic(title: "doc.md")])
            XCTAssertLessThanOrEqual(
                bar.tabsZone.frame.maxX,
                bar.trailingZone.frame.minX,
                "At width \(width), tabsZone ends past trailingZone start")
        }
    }

    // MARK: - Acceptance Test 5: Trailing slot collapses on non-previewable

    func testTrailingZone_collapses_onNonPreviewableDoc() {
        // The registry has only md → so swift is non-previewable.
        let (bar, _) = makeBar(width: 1280,
                                registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "main.swift")])
        XCTAssertTrue(bar.trailingZone.isHidden || bar.trailingZone.frame.width == 0,
                       "Trailing zone should be hidden or 0-width on non-previewable docs")
    }

    // MARK: - Acceptance Test 6: Visibility cycles md → swift → md

    func testTrailingZone_visibilityCycles_acrossDocTypes() {
        let bar = TabBarView()
        bar.previewRegistry = mdRegistry()
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 1280, height: 64))
        host.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            bar.topAnchor.constraint(equalTo: host.topAnchor),
        ])

        // 1. md → visible.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "a.md")], activeIndex: 0, displayMode: .preview)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.trailingZone.isHidden)

        // 2. swift → hidden.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "b.swift")], activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertTrue(bar.trailingZone.isHidden || bar.trailingZone.frame.width == 0)

        // 3. md again → visible.
        bar.viewModel.seedForTesting(tabs: [TabModel.synthetic(title: "c.md")], activeIndex: 0, displayMode: .preview)
        bar.viewModelDidChangeForTesting()
        host.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar.trailingZone.isHidden)
    }

    // MARK: - Acceptance Test 9: Bar height + vertical centering

    func testBarHeight_is30_andZonesVerticallyCentered() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        XCTAssertEqual(bar.frame.height, TabBarMetrics.barHeight)
        // Zones live in the bar's coordinate system, so we compare
        // their midY to the bar's bounds.midY (== height / 2), not to
        // its frame.midY (which depends on where the bar sits in its
        // superview).
        XCTAssertEqual(bar.tabsZone.frame.midY, bar.bounds.midY, accuracy: 0.5)
        XCTAssertEqual(bar.trailingZone.frame.midY, bar.bounds.midY, accuracy: 0.5)
    }

    // MARK: - Acceptance Test 10/11: Hit testing — drag containment

    func testHitTestTab_excludesTrailingZonePills() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")])
        // Hit-test inside the trailing zone — must NOT return any pill
        // because `hitTestTab` only considers tab-kind pills.
        let trailingCenter = NSPoint(
            x: bar.trailingZone.frame.midX,
            y: bar.trailingZone.frame.midY
        )
        let pointInBar = bar.convert(trailingCenter, from: bar.superview)
        let result = bar.hitTestTab(at: pointInBar)
        XCTAssertNil(result, "hitTestTab inside trailing zone should not match any tab pill")
    }

    // MARK: - UX-08 regression: hitTestTab must find real tab pills

    /// **Why this test exists (UX-08, 2026-08-24).** Drag-reorder was dead
    /// (7/7 failures in UI testing) because `hitTestTab`
    /// returned nil for *every* point: it passed a point already converted into
    /// the bar to `self.hitTest`, which expects **superview** coordinates, and
    /// the pills sit under a scroll-view clip / flipped document view that
    /// `hitTest` stops on anyway.
    ///
    /// The pre-existing coverage above only asserted the NEGATIVE case, which
    /// a function returning nil unconditionally satisfies — which is exactly
    /// how this shipped. These tests assert the positive direction: a point
    /// inside a known pill resolves to *that* pill.
    func testHitTestTab_returnsPillContainingPoint() {
        let (bar, _) = makeBar(registry: mdRegistry(), tabs: [
            TabModel.synthetic(title: "one.md"),
            TabModel.synthetic(title: "two.md"),
            TabModel.synthetic(title: "three.md"),
        ])
        let pills = bar.tabsZone.orderedPills().filter {
            if case .tab = $0.kind { return true }
            return false
        }
        XCTAssertEqual(pills.count, 3, "fixture should produce three tab pills")

        for (index, pill) in pills.enumerated() {
            // `hitTestTab` takes WINDOW coordinates. With no window these
            // resolve against the top-level container, which is the same
            // convention `TabPillView.mouseDragged` uses via
            // `event.locationInWindow`.
            let centerInWindow = pill.convert(NSPoint(x: pill.bounds.midX, y: pill.bounds.midY), to: nil)
            let hit = bar.hitTestTab(at: centerInWindow)
            XCTAssertTrue(hit === pill,
                          "point at the center of pill \(index) must resolve to that pill, got \(String(describing: hit))")
        }
    }

    /// A drag that crosses from one pill into the next must report the *new*
    /// pill — the property `mouseDragged` depends on to request a reorder.
    /// Guards against an implementation that always returns the first pill.
    func testHitTestTab_distinguishesAdjacentPills() {
        let (bar, _) = makeBar(registry: mdRegistry(), tabs: [
            TabModel.synthetic(title: "one.md"),
            TabModel.synthetic(title: "two.md"),
        ])
        let pills = bar.tabsZone.orderedPills().filter {
            if case .tab = $0.kind { return true }
            return false
        }
        XCTAssertEqual(pills.count, 2)

        let firstCenter = pills[0].convert(
            NSPoint(x: pills[0].bounds.midX, y: pills[0].bounds.midY), to: nil)
        let secondCenter = pills[1].convert(
            NSPoint(x: pills[1].bounds.midX, y: pills[1].bounds.midY), to: nil)
        XCTAssertNotEqual(firstCenter.x, secondCenter.x, accuracy: 0.5,
                          "adjacent pills must occupy distinct x ranges for this test to mean anything")

        XCTAssertTrue(bar.hitTestTab(at: firstCenter) === pills[0])
        XCTAssertTrue(bar.hitTestTab(at: secondCenter) === pills[1],
                      "dragging into the second pill must report the second pill, not the first")
    }

    /// Off-strip points (far right of the row, past every pill) stay nil, so a
    /// drag that leaves the tab area does not request a bogus reorder.
    func testHitTestTab_returnsNilBeyondLastPill() {
        let (bar, container) = makeBar(registry: mdRegistry(),
                                        tabs: [TabModel.synthetic(title: "one.md")])
        let farRight = NSPoint(x: container.bounds.maxX + 200, y: bar.bounds.midY)
        XCTAssertNil(bar.hitTestTab(at: farRight))
    }

    // MARK: - D-A regression: pills 3+ and clipped / scrolled strips

    /// **Why this test exists (D-A, 2026-08-24).** The retest reported "tabs at
    /// position 3 and beyond cannot be clicked". Live investigation found two
    /// causes; this is the app-side one. With enough tabs to overflow the zone,
    /// `hitTestTab` returned pills whose geometric frame extended *past* the
    /// clip view — at 820 pt with six tabs the last pill claimed window-x
    /// 585…702 while only 0…618 was on screen. Points beyond the clip are over
    /// the trailing zone or bare bar, so a drag that strayed right requested
    /// reorders against a tab the user could not see.
    ///
    /// Every returned pill must lie inside the strip's visible rectangle.
    func testHitTestTab_neverReturnsPillOutsideVisibleStrip() {
        // 8 tabs at 820 pt forces overflow (8 × 100 pt min > tabs-zone width).
        let tabs = (1...8).map { TabModel.synthetic(title: "over\($0).md") }
        let (bar, container) = makeBar(width: 820, registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()

        let strip = bar.tabsZone.visibleStripRectInWindow
        XCTAssertGreaterThan(strip.width, 0, "strip must have a visible width")

        let barInWindow = bar.convert(bar.bounds, to: nil)
        var returnedAny = false
        // Walk the whole bar, not just the strip, so points over the trailing
        // zone and the bare bar are covered too.
        for step in stride(from: barInWindow.minX, to: barInWindow.maxX, by: 3) {
            let point = NSPoint(x: step, y: barInWindow.midY)
            guard let hit = bar.hitTestTab(at: point) else { continue }
            returnedAny = true
            XCTAssertTrue(strip.contains(point),
                          "hitTestTab returned a pill for x=\(step), which is outside the visible strip \(strip)")
            let hitFrame = hit.convert(hit.bounds, to: nil)
            XCTAssertFalse(hitFrame.intersection(strip).isEmpty,
                           "returned pill at x=\(step) has no on-screen area")
        }
        XCTAssertTrue(returnedAny, "fixture must produce at least one hittable pill")
    }

    /// Pills 3, 4, 5 and 6 — the ones the retest could not click — each resolve
    /// to themselves at the centre of their *hittable* region. Asserting the
    /// centre of the geometric frame would silently pass for a clipped pill,
    /// which is how the original defect hid.
    func testHitTestTab_resolvesPillsThreeThroughSix() {
        let tabs = (1...6).map { TabModel.synthetic(title: "t\($0).md") }
        let (bar, container) = makeBar(width: 820, registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()

        let strip = bar.tabsZone.visibleStripRectInWindow
        let pills = bar.tabsZone.orderedPills()
        XCTAssertEqual(pills.count, 6)

        for index in 2..<6 {
            let pill = pills[index]
            let hittable = pill.convert(pill.bounds, to: nil).intersection(strip)
            guard !hittable.isEmpty else {
                // A pill entirely scrolled out is legitimately unreachable;
                // the point of the fix is that it is not *falsely* reachable.
                XCTAssertNil(bar.hitTestTab(at: NSPoint(x: pill.convert(pill.bounds, to: nil).midX,
                                                        y: strip.midY)),
                             "fully clipped pill \(index) must not be hittable")
                continue
            }
            let centre = NSPoint(x: hittable.midX, y: hittable.midY)
            XCTAssertTrue(bar.hitTestTab(at: centre) === pill,
                          "centre of pill \(index)'s visible area must resolve to pill \(index)")
        }
    }

    /// A scrolled strip must map points to the pill actually rendered there.
    /// `convert(_:to: nil)` already accounts for the scroll offset; this pins
    /// that the visible-rect clamp did not break it.
    func testHitTestTab_followsScrollOffset() {
        let tabs = (1...10).map { TabModel.synthetic(title: "s\($0).md") }
        let (bar, container) = makeBar(width: 820, registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()

        bar.tabsZone.scrollForTesting(toX: 150)
        container.layoutSubtreeIfNeeded()

        let strip = bar.tabsZone.visibleStripRectInWindow
        for pill in bar.tabsZone.orderedPills() {
            let hittable = pill.convert(pill.bounds, to: nil).intersection(strip)
            guard hittable.width > 4 else { continue }
            let centre = NSPoint(x: hittable.midX, y: hittable.midY)
            XCTAssertTrue(bar.hitTestTab(at: centre) === pill,
                          "after scrolling, the visible centre of a pill must resolve to that pill")
        }
    }

    /// The overflow arrows are siblings drawn on top of the strip, so while one
    /// is visible the strip must be inset by its width — otherwise the arrow
    /// eats clicks aimed at the pill beneath it (the second half of D-A).
    func testVisibleStrip_isInsetWhileOverflowArrowShown() {
        let tabs = (1...10).map { TabModel.synthetic(title: "a\($0).md") }
        let (bar, container) = makeBar(width: 820, registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()
        bar.tabsZone.updateArrowVisibility()
        container.layoutSubtreeIfNeeded()

        let zoneWidth = bar.tabsZone.bounds.width
        let stripWidth = bar.tabsZone.visibleStripRectInWindow.width
        XCTAssertTrue(bar.tabsZone.overflowArrowsVisibleForTesting.right,
                      "10 tabs at 820 pt must overflow and show the right arrow")
        XCTAssertLessThan(stripWidth, zoneWidth,
                          "strip must be inset while an overflow arrow is on screen")

        // Two tabs never overflow, so no arrow and no inset.
        let (bar2, container2) = makeBar(width: 1280, registry: mdRegistry(), tabs: [
            TabModel.synthetic(title: "one.md"),
            TabModel.synthetic(title: "two.md"),
        ])
        container2.layoutSubtreeIfNeeded()
        bar2.tabsZone.updateArrowVisibility()
        container2.layoutSubtreeIfNeeded()
        XCTAssertFalse(bar2.tabsZone.overflowArrowsVisibleForTesting.left)
        XCTAssertFalse(bar2.tabsZone.overflowArrowsVisibleForTesting.right)
        XCTAssertEqual(bar2.tabsZone.visibleStripRectInWindow.width,
                       bar2.tabsZone.bounds.width, accuracy: 0.5,
                       "with no arrows the strip must span the full zone")
    }

    // MARK: - D-C regression: a reorder must not destroy the dragged pill

    /// **Why this test exists (D-C, 2026-08-24).** Multi-slot drag-reorder was
    /// capped at exactly one position per gesture. AppKit routes the rest of a
    /// drag to the view that received `mouseDown`; `TabsZoneView.populate` tore
    /// down and rebuilt every pill on each model change, so the first swap
    /// deallocated the pill under the cursor and `mouseDragged` was never
    /// called again. Proven live: the drag trace stopped on the same event as
    /// the first `reorder from=5 to=4`.
    ///
    /// A pure reorder (same ids, new order) must therefore reuse the pill
    /// objects — identity, not just equality.
    func testPopulate_reusesPillObjects_onPureReorder() {
        let tabs = (1...4).map { TabModel.synthetic(title: "r\($0).md") }
        let (bar, container) = makeBar(registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()

        let before = bar.tabsZone.orderedPills()
        XCTAssertEqual(before.count, 4)
        let movedPill = before[3]
        let identitiesBefore = before.map { ObjectIdentifier($0) }

        // Same set of tabs, last one moved to the front.
        let reordered = [tabs[3], tabs[0], tabs[1], tabs[2]]
        bar.viewModel.seedForTesting(tabs: reordered, activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        container.layoutSubtreeIfNeeded()

        let after = bar.tabsZone.orderedPills()
        XCTAssertEqual(after.count, 4)
        XCTAssertEqual(after.map { $0.tab?.title },
                       ["r4.md", "r1.md", "r2.md", "r3.md"],
                       "the strip must render the new order")
        XCTAssertTrue(after[0] === movedPill,
                      "the dragged pill must be the SAME object after a reorder — "
                      + "recreating it kills AppKit's mouse grab and caps the drag at one slot")
        XCTAssertEqual(Set(after.map { ObjectIdentifier($0) }), Set(identitiesBefore),
                       "a pure reorder must not create or destroy any pill")
        XCTAssertNotNil(movedPill.superview, "the reused pill must stay in the view hierarchy")
    }

    /// The reuse path is deliberately narrow: anything other than a permutation
    /// must still rebuild, or a renamed / newly-dirty tab would render a stale
    /// `TabModel` snapshot forever.
    func testPopulate_rebuilds_whenTabSetChanges() {
        let tabs = (1...3).map { TabModel.synthetic(title: "c\($0).md") }
        let (bar, container) = makeBar(registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()
        let firstBefore = bar.tabsZone.orderedPills()[0]

        // Close one tab — not a permutation.
        bar.viewModel.seedForTesting(tabs: [tabs[0], tabs[1]], activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.tabsZone.orderedPills().count, 2)

        // A title change on the same id must also rebuild so the label updates.
        let renamed = TabModel.synthetic(title: "renamed.md", id: tabs[0].id)
        bar.viewModel.seedForTesting(tabs: [renamed, tabs[1]], activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        container.layoutSubtreeIfNeeded()
        let titles = bar.tabsZone.orderedPills().compactMap { $0.tab?.title }
        XCTAssertEqual(titles.first, "renamed.md",
                       "a retitled tab must re-render, not reuse the stale snapshot")
        XCTAssertFalse(bar.tabsZone.orderedPills()[0] === firstBefore,
                       "a non-permutation change must build fresh pills")
    }

    /// While a reorder drag is live the strip must not auto-scroll: a reorder
    /// makes the dragged tab active, and scrolling it into view mid-gesture
    /// shifts every pill under the cursor so the next hit-test reads stale
    /// positions. The flag is owned by `TabPillView`'s mouse handlers.
    func testReorderDragFlag_suppressesAutoScroll() {
        let tabs = (1...12).map { TabModel.synthetic(title: "d\($0).md") }
        let (bar, container) = makeBar(width: 820, registry: mdRegistry(), tabs: tabs)
        container.layoutSubtreeIfNeeded()

        bar.tabsZone.scrollForTesting(toX: 0)
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.tabsZone.scrollOffsetForTesting, 0, accuracy: 0.5)

        // With the drag flag set, activating a far-right tab must not scroll.
        bar.tabsZone.isReorderDragInProgress = true
        bar.viewModel.seedForTesting(tabs: tabs, activeIndex: 11, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        container.layoutSubtreeIfNeeded()
        XCTAssertEqual(bar.tabsZone.scrollOffsetForTesting, 0, accuracy: 0.5,
                       "no auto-scroll may happen while a reorder drag is in progress")

        // Clearing the flag restores normal behaviour.
        bar.tabsZone.isReorderDragInProgress = false
        bar.viewModel.seedForTesting(tabs: tabs, activeIndex: 0, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        bar.viewModel.seedForTesting(tabs: tabs, activeIndex: 11, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        container.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(bar.tabsZone.scrollOffsetForTesting, 0,
                             "with no drag in progress the active tab is scrolled into view")
    }

    // MARK: - Acceptance Test 12: Overflow scroll bounds

    func testTrailingZone_anchorStable_underTabOverflow() {
        // Build 30 tabs at a 1280-wide window. The trailing zone's
        // leading edge must remain anchored regardless of scroll
        // position.
        let manyTabs = (0..<30).map { TabModel.synthetic(title: "t\($0).md") }
        let (bar, _) = makeBar(width: 1280,
                                registry: mdRegistry(),
                                tabs: manyTabs,
                                activeIndex: 0,
                                displayMode: .source)
        let leadingBefore = bar.trailingZone.frame.minX
        // Force the tabs zone scroll view to be near the right edge
        // by activating the last tab.
        bar.viewModel.seedForTesting(tabs: manyTabs, activeIndex: 29, displayMode: .source)
        bar.viewModelDidChangeForTesting()
        bar.layoutSubtreeIfNeeded()
        let leadingAfter = bar.trailingZone.frame.minX
        XCTAssertEqual(leadingBefore, leadingAfter, accuracy: 0.5)
    }

    // MARK: - Acceptance Test 13: Cmd+Shift+V scope

    func testToggleDisplayMode_isNoOp_onNonPreviewableTab() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "main.swift")],
                                displayMode: .source)
        let modeBefore = bar.viewModel.displayMode
        let didToggle = bar.toggleDisplayMode()
        XCTAssertFalse(didToggle, "toggleDisplayMode must be a no-op on non-previewable tabs")
        XCTAssertEqual(bar.viewModel.displayMode, modeBefore)
    }

    func testToggleDisplayMode_succeeds_onPreviewableTab() {
        let (bar, _) = makeBar(registry: mdRegistry(),
                                tabs: [TabModel.synthetic(title: "doc.md")],
                                displayMode: .source)
        let didToggle = bar.toggleDisplayMode()
        XCTAssertTrue(didToggle, "toggleDisplayMode must succeed on previewable tabs")
    }

    // MARK: - Acceptance Test 15: Reduce Motion = animation duration 0

    func testTrailingZoneAnimationDuration_metricRespectsBudget() {
        // Spec §4: trailing slot animates within ≤80 ms. Reduce Motion
        // forces 0; here we just pin the metric. The runtime override
        // is tested via Apple's `AXReduceMotionEnabled` defaults — out
        // of scope for unit tests.
        XCTAssertLessThanOrEqual(TabBarMetrics.trailingZoneAnimationDuration, 0.080001)
    }

    // MARK: - Helpers

    private func containsAny<T: NSObject>(_ root: NSView, ofClass cls: T.Type) -> Bool {
        for v in flatten(root) {
            if v.isKind(of: cls) { return true }
        }
        return false
    }

    private func flatten(_ root: NSView) -> [NSView] {
        var out: [NSView] = [root]
        for child in root.subviews {
            out.append(contentsOf: flatten(child))
        }
        return out
    }
}

// MARK: - Test seam

extension TabBarViewModel {
    /// Convenience override for tests that pass a `displayMode`.
    /// The base seam (`seedForTesting(tabs:activeIndex:)`) doesn't take
    /// a mode because `displayMode` is computed from the active tab's
    /// `TabModel.displayMode` field; pass tabs whose models already
    /// carry the desired mode.
    func seedForTesting(tabs: [TabModel], activeIndex: Int, displayMode: TabDisplayMode) {
        var rewritten = tabs
        if !rewritten.isEmpty {
            let idx = max(0, min(activeIndex, rewritten.count - 1))
            let active = rewritten[idx]
            rewritten[idx] = TabModel(
                testID: active.id,
                title: active.title,
                tooltip: active.tooltip,
                iconSymbol: active.iconSymbol,
                isDirty: active.isDirty,
                isPlaceholder: active.isPlaceholder,
                supportsPreview: active.supportsPreview,
                displayMode: displayMode
            )
        }
        seedForTesting(tabs: rewritten, activeIndex: activeIndex)
    }
}

extension TabBarView {
    /// Test-only seam — drives the bar's rebuild path the same way the
    /// view-model's delegate would.
    func viewModelDidChangeForTesting() {
        tabBarViewModelDidChangeTabs(viewModel)
        tabBarViewModelDidChangeActiveTab(viewModel)
    }
}

// MARK: - Synthetic TabModel for tests

extension TabModel {
    /// Build a TabModel directly from a title string, bypassing the
    /// NSWindow-based initialiser. Useful for headless tests that
    /// don't have a real document/window.
    static func synthetic(title: String, id: String? = nil) -> TabModel {
        let resolvedID = id ?? "test-\(title)"
        // Use the persistedDisplayMode default for the kind. Markdown
        // titles get `.preview`, everything else gets `.source`.
        let nsTitle = title as NSString
        let ext = nsTitle.pathExtension.lowercased()
        let isMd = (["md", "markdown", "mdown", "mkd", "mkdn"].contains(ext))
        let displayMode: TabDisplayMode = isMd ? .preview : .source
        return TabModel(
            testID: resolvedID,
            title: title,
            tooltip: nil,
            iconSymbol: "doc.text",
            isDirty: false,
            isPlaceholder: false,
            supportsPreview: isMd,
            displayMode: displayMode
        )
    }
}
