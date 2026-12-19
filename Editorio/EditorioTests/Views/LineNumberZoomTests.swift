//
//  LineNumberZoomTests.swift
//  Editorio Tests
//
//  Verifies that line numbers stay synchronised with the
//  editor body across zoom levels, that the gutter row-height table is
//  invalidated exactly once per zoom step, and that the y ↔ line-index
//  round-trip holds at every clamp boundary.
//

import XCTest
@testable import Editorio

final class LineNumberZoomTests: XCTestCase {

    var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        _ = sut.view
        sut.view.frame = NSRect(x: 0, y: 0, width: 800, height: 600)
        sut.view.layoutSubtreeIfNeeded()
        // Seed a multi-line document so the line-number table is meaningful.
        let document = (1...100).map { "line \($0)" }.joined(separator: "\n")
        sut.displayContent(document)
        // Allow the deferred rebuild + minimap pushes to land.
        let exp = expectation(description: "wait one runloop")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1)
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - §4.1 — gutter and editor share row pitch across zoom

    /// Gutter and editor consume the SAME `LineLayout`,
    /// so by construction their row pitch is identical. This test now
    /// verifies the shared-layout contract: the gutter's `y(forLineNumber:)`
    /// equals `lineLayout.yTop(forLogicalLine:)` (single source) at every
    /// zoom level. The previous test compared `cachedGutterLineHeight`
    /// against a synthetic `currentRowHeight()`; that measurement is no
    /// longer meaningful because the gutter does not store a row height.
    func test_gutterRowHeight_equalsEditorRowHeight_acrossFontSizes() {
        // Issue zoom-in steps and zoom-out steps and verify alignment
        // is preserved at every step.
        let stepsIn = 8
        for _ in 0..<stepsIn {
            sut.zoomIn()
            assertGutterMatchesLayout(at: "after zoomIn")
        }
        sut.resetZoom()
        assertGutterMatchesLayout(at: "after resetZoom")
        for _ in 0..<5 {
            sut.zoomOut()
            assertGutterMatchesLayout(at: "after zoomOut")
        }
    }

    private func assertGutterMatchesLayout(at label: String) {
        guard let canvas = sut.gutterCanvas else {
            XCTFail("Missing gutter canvas at \(label)")
            return
        }
        // Sample a handful of lines — first, last, and a middle one.
        let count = sut.lineIndex.lineCount
        guard count >= 3 else { return }
        let samples = [1, count / 2, count]
        for n in samples {
            let gutterY = canvas.y(forLineNumber: n)
            let layoutY = sut.lineLayout.yTop(forLogicalLine: n - 1)
            XCTAssertEqual(
                gutterY, layoutY,
                "\(label): gutter line \(n) y (\(String(describing: gutterY))) "
                + "must equal layout y (\(String(describing: layoutY))) "
                + "at fontSize \(sut.currentEditorFontSize())"
            )
        }
    }

    // MARK: - §4.4 — y ↔ lineIndex round-trip

    func test_yForLineIndex_lineIndexForVisibleRowAtY_roundTrip() {
        let zoomSteps: [CGFloat] = [8.0/13, 1.0, 36.0/13, 72.0/13]
        let lines = [1, 2, 100, 9999]

        for zoom in zoomSteps {
            sut.setZoomForTesting(zoom)
            for n in lines {
                let y = sut.y(forLineIndex: n)
                let recovered = sut.lineIndex(forVisibleRowAt: y)
                XCTAssertEqual(
                    recovered, n,
                    "Round-trip failed at zoom \(zoom), line \(n): y=\(y) → recovered=\(recovered)"
                )
            }
        }
    }

    // MARK: - §4.3 — exactly one cache invalidation per zoom step

    func test_zoomStep_invalidatesLineNumberCacheExactlyOnce() {
        let before = sut.invalidateLineNumberCacheCallCount
        sut.zoomIn()
        let after = sut.invalidateLineNumberCacheCallCount
        XCTAssertEqual(
            after - before, 1,
            "Each zoom step must invalidate the line-number cache exactly once"
        )

        // Repeating the assertion across multiple zoom steps.
        var deltas: [Int] = []
        for _ in 0..<5 {
            let pre = sut.invalidateLineNumberCacheCallCount
            sut.zoomIn()
            let post = sut.invalidateLineNumberCacheCallCount
            deltas.append(post - pre)
        }
        XCTAssertTrue(deltas.allSatisfy { $0 == 1 }, "Each zoomIn must increment by 1, got \(deltas)")
    }

    // MARK: - §4.5 — Cmd+0 resets to settings default

    func test_resetZoom_returnsToBaseFontSize() {
        sut.zoomIn()
        sut.zoomIn()
        sut.zoomIn()
        sut.resetZoom()
        XCTAssertEqual(sut.zoomLevel, 1.0, accuracy: 0.001)
        // The expected reset value comes
        // from the SettingsStore for the current screen category, with
        // legacy fontSize fallback. The current implementation resets to
        // zoomLevel = 1.0 × baseFontSize = 13 pt — that matches the spec
        // when settings.json's editor.fontSize is 13 (the built-in default).
        let category = ScreenCategory.category(forWindow: sut.view.window)
        let expectedFromSettings = SettingsStore.shared.fontSize(for: category)
        XCTAssertEqual(
            sut.currentEditorFontSize(), CGFloat(expectedFromSettings), accuracy: 0.001,
            "resetZoom must restore the font size that's persisted in settings.json (\(expectedFromSettings) pt for category \(category.rawValue))"
        )
    }

    // MARK: - §4.2 — line numbers reflect the document logical line index

    func test_visibleLineNumbers_matchDocumentLogicalIndex_acrossZoomSteps() {
        // Walk through 5 zoom-in then 5 zoom-out steps, asserting that
        // the line label at row N renders the digit "N+1".
        for _ in 0..<5 { sut.zoomIn() }
        verifyVisibleNumbers()
        for _ in 0..<5 { sut.zoomOut() }
        verifyVisibleNumbers()
    }

    private func verifyVisibleNumbers() {
        // We assert via `lineIndex(forVisibleRowAt:)` on a few sample y
        // offsets. Headless tests don't paint glyphs, but the round-trip
        // mapping is the source of truth used by the production code.
        let rowHeight = sut.currentRowHeight()
        for row in 0..<min(50, 100) {
            let y = CGFloat(row) * rowHeight
            let line = sut.lineIndex(forVisibleRowAt: y)
            XCTAssertEqual(
                line, row + 1,
                "Visible row \(row) at zoom \(sut.zoomLevel) should map to logical line \(row + 1)"
            )
        }
    }
}

// MARK: - Test surface helpers

extension SourceViewController {
    /// Public wrapper used by the §4 test only — the production setZoom is
    /// private. We expose it via a deterministic name so tests do not have
    /// to step zoomIn/zoomOut to land at a target.
    fileprivate func setZoomForTesting(_ zoom: CGFloat) {
        // Issue zoomIn / zoomOut steps until close enough. The internal
        // step size is 0.1; we accept ≤ 0.5 difference for §4.1 thresholds.
        // Simpler approach: just use the zoom-step API repeatedly.
        let target = max(0.5, min(72.0 / 13.0, zoom))
        // Reset first so the iteration is deterministic.
        resetZoom()
        // Bring zoomLevel to 1.0 baseline → step.
        let diff = target - zoomLevel
        let steps = Int(round(diff / 0.1))
        if steps > 0 {
            for _ in 0..<steps { zoomIn() }
        } else if steps < 0 {
            for _ in 0..<(-steps) { zoomOut() }
        }
    }
}
