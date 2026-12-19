//
//  ResponsiveLayoutTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//
//  Spec §19 — verify the content container lays out without crashing or
//  truncating critical regions across the four target widths (1280 / 1440 /
//  1728 / ultrawide). Headless: instantiates the controller in memory and
//  inspects the constraint-derived frame.
//

import XCTest
import Cocoa
@testable import Editorio

final class ResponsiveLayoutTests: XCTestCase {

    private func makeContainer(width: CGFloat, height: CGFloat = 900) -> ContentContainerViewController {
        let container = ContentContainerViewController()
        _ = container.view  // force loadView
        container.view.frame = NSRect(x: 0, y: 0, width: width, height: height)
        container.view.layoutSubtreeIfNeeded()
        return container
    }

    func test_layout_at1280_doesNotCrash() {
        let c = makeContainer(width: 1280)
        XCTAssertNotNil(c.statusBar)
        XCTAssertGreaterThan(c.view.bounds.width, 0)
    }

    func test_layout_at1440_doesNotCrash() {
        let c = makeContainer(width: 1440)
        XCTAssertNotNil(c.statusBar)
    }

    func test_layout_at1728_doesNotCrash() {
        let c = makeContainer(width: 1728)
        XCTAssertNotNil(c.statusBar)
    }

    func test_layout_atUltrawide_doesNotCrash() {
        let c = makeContainer(width: 3440)
        XCTAssertNotNil(c.statusBar)
        // Sanity: status bar still spans the full window width (no clipping).
        c.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(c.statusBar?.frame.width ?? 0, 3440, accuracy: 1.0)
    }

    func test_sidebarToggle_atNarrowWidth_doesNotCrash() {
        let c = makeContainer(width: 1024)
        c.toggleSidebar()
        c.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(c.statusBar)
        c.toggleSidebar()
        c.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(c.statusBar)
    }
}
