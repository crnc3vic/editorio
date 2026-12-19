//
//  MinimapGeometryTests.swift
//  EditorioTests
//
//  Sublime-style minimap: fixed line slot, strip scrolls with the editor,
//  bitmap limited to a band around the visible window.
//

import XCTest
import AppKit
@testable import Editorio

final class MinimapGeometryTests: XCTestCase {

    private func geometry(lines: Int, fraction: CGFloat, viewport: CGFloat = 0.01) -> MinimapGeometry {
        MinimapGeometry(lineCount: lines, slot: 3, viewHeight: 600,
                        scrollFraction: fraction, viewportFraction: viewport)
    }

    func test_longDocument_stripScrollsInProportion() {
        // 20 000 lines, 200 fit in the strip.
        XCTAssertEqual(geometry(lines: 20_000, fraction: 0).topLine, 0)
        XCTAssertEqual(geometry(lines: 20_000, fraction: 0.5).topLine, 9_900, accuracy: 0.01)
        XCTAssertEqual(geometry(lines: 20_000, fraction: 1).topLine, 19_800, accuracy: 0.01)
    }

    func test_longDocument_sliderMatchesEditorLinesAndSpansStrip() {
        let g = geometry(lines: 20_000, fraction: 1, viewport: 0.0025)  // editor shows 50 lines
        XCTAssertEqual(g.sliderHeight, 150, accuracy: 0.01)
        XCTAssertEqual(g.trackHeight, 600)
        XCTAssertEqual(g.sliderY, 450, accuracy: 0.01)
        XCTAssertEqual(g.scrollFraction(forSliderTop: 225) ?? -1, 0.5, accuracy: 0.001)
    }

    func test_shortDocument_trackIsContentHeight() {
        let g = geometry(lines: 100, fraction: 1, viewport: 0.5)
        XCTAssertEqual(g.topLine, 0)
        XCTAssertEqual(g.trackHeight, 300)
        XCTAssertEqual(g.sliderHeight, 150)
        XCTAssertEqual(g.sliderY, 150)
    }

    func test_band_coversVisibleWindowAndStaysUnderTextureLimit() {
        for fraction in stride(from: CGFloat(0), through: 1, by: 0.05) {
            let g = geometry(lines: 20_000, fraction: fraction)
            let band = g.band()
            XCTAssertTrue(g.covers(band), "band \(band) must cover top \(g.topLine)")
            XCTAssertLessThanOrEqual(CGFloat(band.count) * g.slot * 2, MinimapGeometry.maxBandPixels)
        }
    }

    func test_band_survivesSmallScrollWithoutRerender() {
        let band = geometry(lines: 20_000, fraction: 0.5).band()
        XCTAssertTrue(geometry(lines: 20_000, fraction: 0.505).covers(band))
        XCTAssertFalse(geometry(lines: 20_000, fraction: 0.6).covers(band))
    }

    // MARK: - View

    func test_view_longDocument_bitmapIsBandNotWholeDocument() {
        let view = EditorMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 600))
        view.layoutSubtreeIfNeeded()
        view.setContent((0..<20_000).map { "line \($0) text" }.joined(separator: "\n"))
        view.updateViewport(scrollFraction: 1, viewportFraction: 0.0025)
        guard let content = view.layer?.sublayers?.first,
              let image = content.contents.map({ $0 as! CGImage }) else {  // swiftlint:disable:this force_cast
            return XCTFail("content bitmap missing")
        }
        XCTAssertEqual(view.lastRenderMode, .granular)
        XCTAssertLessThanOrEqual(CGFloat(image.height), MinimapGeometry.maxBandPixels)
        XCTAssertLessThan(content.frame.minY, 600)
        XCTAssertGreaterThanOrEqual(content.frame.maxY, 600, "band must reach the strip's bottom edge")
    }

    func test_renderer_drawsRunsOnlyForInkedLines() {
        let text = Array("ab  c\n\nxyz".utf8)
        let layout = MinimapCellRenderer.Layout(width: 20, slot: 3, cellHeight: 2, cellWidth: 1,
                                                leftMargin: 0, maxColumns: 200, scale: 1)
        let image = text.withUnsafeBufferPointer {
            MinimapCellRenderer.render(bytes: $0, lineStarts: [0, 6, 7], band: 0..<3, layout: layout) { _ in
                CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            }
        }
        XCTAssertEqual(image?.width, 20)
        XCTAssertEqual(image?.height, 9)
    }

    /// The layer shows the bitmap's first row at the band's top, so line 0 must
    /// be the first rows in memory (RC sweep 541cda7: the band showed mirrored).
    func test_renderer_firstLineIsTopRowOfBitmap() {
        let text = Array("abc\n\n".utf8)
        let layout = MinimapCellRenderer.Layout(width: 4, slot: 3, cellHeight: 2, cellWidth: 1,
                                                leftMargin: 0, maxColumns: 4, scale: 1)
        let image = text.withUnsafeBufferPointer {
            MinimapCellRenderer.render(bytes: $0, lineStarts: [0, 4, 5], band: 0..<3, layout: layout) { _ in
                CGColor(red: 1, green: 1, blue: 1, alpha: 1)
            }
        }
        guard let image, let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else {
            return XCTFail("no bitmap")
        }
        func alpha(row: Int) -> UInt8 { bytes[row * image.bytesPerRow + 3] }
        XCTAssertEqual(alpha(row: 0), 255, "line 0 is inked at the top row")
        XCTAssertEqual(alpha(row: 8), 0, "the bottom row is empty")
    }

    // MARK: - Editor line anchor

    func test_anchor_mapsUTF16OffsetsToLinesAndBack() {
        let text = "é😀a\nb\n\nlast"  // multi-byte and a surrogate pair on line 0
        let scan = MinimapContentScan.scan(text)
        var offset = 0
        let starts = scan.lineLengths.map { length in defer { offset += length + 1 }; return offset }
        let utf16Starts = [0, 5, 7, 8]
        for (line, start) in utf16Starts.enumerated() {
            XCTAssertEqual(MinimapEditorAnchor.line(forUTF16Offset: start, in: text, lineStarts: starts), line)
            XCTAssertEqual(MinimapEditorAnchor.utf16Offset(ofLine: line, in: text, lineStarts: starts), start)
        }
        XCTAssertEqual(MinimapEditorAnchor.line(forUTF16Offset: 3, in: text, lineStarts: starts), 0)
        XCTAssertNil(MinimapEditorAnchor.line(forUTF16Offset: 99, in: text, lineStarts: starts))
    }

    func test_view_followsEditorLinesOverEstimatedFraction() {
        let view = EditorMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 600))
        view.layoutSubtreeIfNeeded()
        let lines = (0..<20_000).map { "line \($0)" }
        view.setContent(lines.joined(separator: "\n"))
        // Editor shows lines 5000..<5050; its estimated fraction says 0.30.
        let top = lines[0..<5_000].reduce(0) { $0 + $1.utf16.count + 1 }
        view.editorViewport = { MinimapEditorAnchor.Viewport(topOffset: top, visibleLines: 50) }
        view.updateViewport(scrollFraction: 0.30, viewportFraction: 0.0025)
        XCTAssertEqual(view.currentScrollFraction, 5_000.0 / 19_950.0, accuracy: 0.0001)
        let g = MinimapGeometry(lineCount: 20_000, slot: 3, viewHeight: 600,
                                scrollFraction: view.currentScrollFraction, viewportFraction: 50.0 / 20_000)
        XCTAssertEqual((5_000 - g.topLine) * 3, g.sliderY, accuracy: 0.5, "slider top sits on the editor's top line")
    }

    /// RC sweep dfbc18e, row 2: a tick without an exact top (TextKit 2 not laid
    /// out yet) left the strip ~200 lines off. It must keep the last exact line,
    /// then follow the editor once its layout settles.
    func test_view_tickWithoutExactTop_keepsLastLineThenRealigns() {
        let view = EditorMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: 600))
        view.layoutSubtreeIfNeeded()
        let lines = (0..<20_000).map { "line \($0)" }
        view.setContent(lines.joined(separator: "\n"))
        func offset(_ line: Int) -> Int { lines[0..<line].reduce(0) { $0 + $1.utf16.count + 1 } }
        var top: Int? = offset(5_000)
        view.editorViewport = { MinimapEditorAnchor.Viewport(topOffset: top, visibleLines: 50) }
        view.updateViewport(scrollFraction: 0.30, viewportFraction: 0.0025)
        let exact = 5_000.0 / 19_950.0
        XCTAssertEqual(view.currentScrollFraction, exact, accuracy: 0.0001)

        top = nil  // jumped; the editor has not laid out its new top yet
        view.updateViewport(scrollFraction: 0.20, viewportFraction: 0.0025)
        XCTAssertEqual(view.currentScrollFraction, exact, accuracy: 0.0001, "never the estimate")

        top = offset(6_000)  // layout settled
        let settled = expectation(description: "realigned")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settled.fulfill() }
        wait(for: [settled], timeout: 1)
        XCTAssertEqual(view.currentScrollFraction, 6_000.0 / 19_950.0, accuracy: 0.0001)
    }
}
