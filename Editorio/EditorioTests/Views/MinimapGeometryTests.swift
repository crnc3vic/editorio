//
//  MinimapGeometryTests.swift
//  EditorioTests
//
//  The size and the movement of the minimap, by the rules measured in Sublime Text 4 (docs/design/minimap.md).
//

import XCTest
@testable import Editorio

final class MinimapGeometryTests: XCTestCase {
    /// 1000 rows of 17 points in a window of 48 rows; the strip is as high as the window.
    private func geometry(rows: CGFloat = 1000, top: CGFloat = 0) -> MinimapGeometry {
        MinimapGeometry(documentHeight: rows * 17, lineHeight: 17, viewportTop: top, viewportHeight: 816, stripHeight: 816)
    }

    func test_rowIsTwoPointsHigh_andTheBoxIsTheWindowAtThatScale() {
        let shown = geometry()
        XCTAssertEqual(shown.contentHeight, 2000)
        XCTAssertEqual(shown.boxHeight, 96, accuracy: 0.001)
    }

    func test_boxKeepsItsHeight_onAShortText() {
        let shown = geometry(rows: 3)
        XCTAssertEqual(shown.boxHeight, 96, accuracy: 0.001)
        XCTAssertEqual([shown.boxTop, shown.offset], [0, 0])
        XCTAssertFalse(shown.isScrollable)
    }

    func test_textAndBox_moveInStep_fromEndToEnd() {
        let last: CGFloat = 17_000 - 816
        for part: CGFloat in [0, 0.25, 0.5, 1] {
            let shown = geometry(top: last * part)
            XCTAssertEqual(shown.offset, ((2000 - 816) * part).rounded(.down))
            XCTAssertEqual(shown.boxTop, (816 - 96) * part, accuracy: 1)
            // The box lies over the rows that the editor shows.
            XCTAssertEqual(shown.offset + shown.boxTop, shown.viewportTop * shown.scale, accuracy: 0.51)
        }
    }

    /// Places read from Sublime Text: 60,003 rows of 15 points.
    func test_pixels_areThoseMeasured() {
        for (top, offset, box, bottom): (CGFloat, CGFloat, CGFloat, CGFloat) in [
            (3_000, 397, 3, 112), (3_397, 450, 3, 112), (3_794, 502, 4, 113), (4_191, 555, 4, 113), (4_588, 608, 4, 113), (4_985, 660, 5, 113)
        ] {
            let shown = MinimapGeometry(documentHeight: 60_003 * 15, lineHeight: 15, viewportTop: top, viewportHeight: 816, stripHeight: 816)
            XCTAssertEqual([shown.offset, shown.boxTop, shown.boxBottom], [offset, box, bottom], "at \(top)")
        }
    }

    /// The same on a Retina screen: the text still moves by whole points, the box by half points.
    func test_pixels_areThoseMeasured_onRetina() {
        for (top, offset, box, bottom): (CGFloat, CGFloat, CGFloat, CGFloat) in [
            (3_000, 397, 3, 112), (3_350, 444, 2.5, 111.5), (4_985, 660, 4.5, 113.5), (18_086, 2_397, 14.5, 123.5), (18_880, 2_502, 15.5, 124)
        ] {
            let shown = MinimapGeometry(documentHeight: 60_003 * 15 + 1, lineHeight: 15, viewportTop: top, viewportHeight: 816, stripHeight: 816, pixel: 0.5)
            XCTAssertEqual([shown.offset, shown.boxTop, shown.boxBottom], [offset, box, bottom], "at \(top)")
        }
    }

    func test_textThatFitsOnTheStrip_staysWhereItIs() {
        let shown = geometry(rows: 200, top: 200 * 17 - 816)
        XCTAssertEqual(shown.offset, 0)
        XCTAssertEqual(shown.boxTop, 400 - 96)
    }

    func test_width_isTheShareOfThePane() {
        // Sublime Text, Menlo 13, a pane of 917 points without line numbers: 96.
        XCTAssertEqual(MinimapGeometry.width(paneWidth: 917, lineHeight: 17), 96)
        XCTAssertEqual(MinimapGeometry.width(paneWidth: 1_800, lineHeight: 17), 150)
        XCTAssertEqual(MinimapGeometry.width(paneWidth: 0, lineHeight: 17), 0)
    }

    func test_press_centresTheRow_withinTheText() {
        let shown = geometry(top: 5_000)
        XCTAssertEqual(shown.top(centring: 9_000), 9_000 - 408)
        XCTAssertEqual(shown.top(centring: 10), 0)
        XCTAssertEqual(shown.top(centring: 1e6), 17_000 - 816)
    }

    func test_drag_keepsTheBoxUnderThePointer() {
        let shown = geometry()
        for distance: CGFloat in [1, 100, 719] {
            var moved = shown
            moved.viewportTop = shown.top(draggedFrom: 0, by: distance)
            XCTAssertEqual(moved.boxTop, distance, accuracy: 1)
        }
        XCTAssertEqual(shown.top(draggedFrom: 0, by: -50), 0)
        XCTAssertEqual(shown.top(draggedFrom: 0, by: 5_000), 17_000 - 816)
    }
}
