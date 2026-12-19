//
//  TabBarSizingPartIVTests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Acceptance tests for the Part IV tab sizing rule. Covers the
//  slice landed in this commit:
//    * test 38 — 1 or 2 tabs render at max width (220).
//    * test 39 — 3 tabs share equally, clamped to [100, 220].
//    * test 40 — width clamps at minimum (100) when overflow active.
//    * test 50 — width math invariants on resize (width sharing).
//
//  Tests 41–49, 51–52 (chevron buttons, NSScrollView wrapping,
//  auto-scroll behaviour) describe the deferred slice and are tracked
//  as known follow-up work.
//

import XCTest
import AppKit
@testable import Editorio

final class TabBarSizingPartIVTests: XCTestCase {

    // MARK: - Test 38: one or two tabs render at max width

    func test_38_oneTabRendersAtMaxWidth() {
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 1280, tabCount: 1)
        XCTAssertEqual(width, TabBarMetrics.tabMaxWidth)
        XCTAssertEqual(width, 220)
    }

    func test_38_twoTabsRenderAtMaxWidth() {
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 1280, tabCount: 2)
        XCTAssertEqual(width, TabBarMetrics.tabMaxWidth)
        XCTAssertEqual(width, 220)
    }

    // MARK: - Test 39: three tabs share equally

    func test_39_threeTabsShareEqually() {
        // 1280 / 3 = 426.6...; clamped to 220 (max).
        let widthCapped = TabBarMetrics.tabWidth(forTabsZoneWidth: 1280, tabCount: 3)
        XCTAssertEqual(widthCapped, 220, "Equal share above max clamps to 220")

        // 600 / 3 = 200 — within [100, 220].
        let widthMid = TabBarMetrics.tabWidth(forTabsZoneWidth: 600, tabCount: 3)
        XCTAssertEqual(widthMid, 200, "600 / 3 = 200")

        // 480 / 3 = 160 — within [100, 220].
        let widthSmaller = TabBarMetrics.tabWidth(forTabsZoneWidth: 480, tabCount: 3)
        XCTAssertEqual(widthSmaller, 160)
    }

    // MARK: - Test 40: width clamps at minimum when overflow

    func test_40_widthClampsAtMinimum() {
        // 30 tabs × 100 pt = 3000 pt needed; only 800 available — overflow.
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 800, tabCount: 30)
        XCTAssertEqual(width, TabBarMetrics.tabMinWidth)
        XCTAssertEqual(width, 100)
        // Overflow flag matches.
        XCTAssertTrue(TabBarMetrics.tabsZoneOverflows(width: 800, tabCount: 30))
    }

    func test_40_overflowFlag_offByOne() {
        // Exactly fits: 8 tabs × 100 = 800 pt.
        XCTAssertFalse(TabBarMetrics.tabsZoneOverflows(width: 800, tabCount: 8))
        // One more tab pushes us over.
        XCTAssertTrue(TabBarMetrics.tabsZoneOverflows(width: 800, tabCount: 9))
    }

    // MARK: - Test 50: width math invariants on resize

    func test_50_fiveTabsAtWideWidth_renderAtMax() {
        // 5 × 220 = 1100 < 1280 - trailing zone (~256). All at max.
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 1280, tabCount: 5)
        XCTAssertEqual(width, 220)
    }

    func test_50_fiveTabsAtMediumWidth_shareEqually() {
        // 5 tabs in 800 pt: floor(800/5) = 160, clamped → 160.
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 800, tabCount: 5)
        XCTAssertEqual(width, 160)
        XCTAssertGreaterThanOrEqual(width, TabBarMetrics.tabMinWidth)
        XCTAssertLessThanOrEqual(width, TabBarMetrics.tabMaxWidth)
    }

    func test_50_fiveTabsAtNarrowWidth_clampToMin() {
        // 5 tabs in 400 pt: floor(400/5) = 80; clamped to min (100).
        let width = TabBarMetrics.tabWidth(forTabsZoneWidth: 400, tabCount: 5)
        XCTAssertEqual(width, 100)
        XCTAssertTrue(TabBarMetrics.tabsZoneOverflows(width: 400, tabCount: 5))
    }

    // MARK: - Test 52: magic-number constants live exclusively in TabBarMetrics

    func test_52_constantsExposed() {
        // Sanity check: every constant the spec calls out lives on
        // `TabBarMetrics` and matches the spec's literal value. The
        // grep guard for "no other occurrences" is enforced via CI;
        // this test just pins the canonical values.
        XCTAssertEqual(TabBarMetrics.tabMinWidth, 100)
        XCTAssertEqual(TabBarMetrics.tabMaxWidth, 220)
        XCTAssertEqual(TabBarMetrics.comfortThresholdTabCount, 2)
        XCTAssertEqual(TabBarMetrics.chevronWidth, 24)
        XCTAssertEqual(TabBarMetrics.chevronStepTabs, 2)
        XCTAssertEqual(TabBarMetrics.chevronAutoScrollDelayMs, 400)
        XCTAssertEqual(TabBarMetrics.chevronAutoScrollPtPerSec, 600)
        XCTAssertEqual(TabBarMetrics.activeTabBufferTabs, 4)
    }
}
