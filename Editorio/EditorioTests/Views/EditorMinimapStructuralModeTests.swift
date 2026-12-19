//
//  EditorMinimapStructuralModeTests.swift
//  EditorioTests
//
//  Regression suite for Defect 3 — minimap rendering breaks down on
//  very large documents.
//
//  A structural rendering mode replaces per-line drawing once a document
//  exceeds `maxLinesForCharCellRender` lines (150 000 in the app). These
//  tests lower the threshold to 400 so small documents exercise it.
//
//  Tests verify mode selection and that the structural
//  layer captures heading positions and section breaks via the
//  `lastStructuralMarks` test seam.
//

import XCTest
import AppKit
@testable import Editorio

final class EditorMinimapStructuralModeTests: XCTestCase {

    /// All assertions use a 600 pt-tall minimap; that corresponds to
    /// "structural at L > 400 (slot < 1.5pt), granular at L < 300
    /// (slot > 2.0pt)" with the implemented hysteresis.
    private static let viewHeight: CGFloat = 600

    private var sut: EditorMinimapView!

    override func setUp() {
        super.setUp()
        sut = EditorMinimapView(frame: NSRect(x: 0, y: 0, width: 100, height: Self.viewHeight))
        sut.maxLinesForCharCellRender = 400 // structural past 400 lines on a 600 pt minimap
        sut.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Mode selection

    func test_granularMode_selectedWhenLineCountFitsHeight() {
        sut.setContent(makeMultilineDoc(lines: 100))
        XCTAssertEqual(sut.lastRenderMode, .granular)
    }

    func test_structuralMode_selectedWhenLineCountExceedsHeight() {
        // Comfortably above the 600-line threshold.
        sut.setContent(makeMultilineDoc(lines: 5_000))
        XCTAssertEqual(sut.lastRenderMode, .structural)
    }

    func test_donQuixoteScale_selectsStructuralMode() {
        sut.setContent(makeMultilineDoc(lines: 37_000))
        XCTAssertEqual(sut.lastRenderMode, .structural,
                       "37k lines on a 600pt minimap must render in structural mode")
    }

    // MARK: - Hysteresis

    func test_hysteresis_stayInGranular_withinBand() {
        // Start firmly in granular (slot = 600/200 = 3.0 > 1.5).
        sut.setContent(makeMultilineDoc(lines: 200))
        XCTAssertEqual(sut.lastRenderMode, .granular)

        // 390 lines — slot = 600/390 ≈ 1.54, still granular (> 1.5).
        sut.setContent(makeMultilineDoc(lines: 390))
        XCTAssertEqual(sut.lastRenderMode, .granular)
    }

    func test_modeFollowsThreshold_withoutHysteresis() {
        sut.setContent(makeMultilineDoc(lines: 1_000))
        XCTAssertEqual(sut.lastRenderMode, .structural)

        // The renderer has no hysteresis: dropping below the threshold
        // returns to granular mode immediately.
        sut.setContent(makeMultilineDoc(lines: 350))
        XCTAssertEqual(sut.lastRenderMode, .granular)
    }

    func test_hysteresis_exitToGranular_belowBand() {
        sut.setContent(makeMultilineDoc(lines: 1_000))
        XCTAssertEqual(sut.lastRenderMode, .structural)

        // 250 lines → slot = 600/250 = 2.4 > 2.0. Must exit structural.
        sut.setContent(makeMultilineDoc(lines: 250))
        XCTAssertEqual(sut.lastRenderMode, .granular)
    }

    // MARK: - Structural mark capture

    func test_structuralMode_capturesHeadingPositions() {
        // Doc that exceeds H so structural mode kicks in. Three known
        // H1s sprinkled through the body.
        let body = makeMultilineDoc(lines: 5_000)
        let withHeadings = "# Alpha\n" + body + "\n# Beta\n" + body + "\n# Gamma\n"
        sut.setContent(withHeadings)
        XCTAssertEqual(sut.lastRenderMode, .structural)

        let headings = sut.lastStructuralMarks.filter {
            if case .heading = $0.kind { return true } else { return false }
        }
        XCTAssertGreaterThanOrEqual(headings.count, 3,
                                    "Three H1 headings must surface in lastStructuralMarks")

        // Each heading mark must have y ∈ [0, viewHeight].
        for h in headings {
            XCTAssertGreaterThanOrEqual(h.y, 0)
            XCTAssertLessThanOrEqual(h.y, Self.viewHeight)
        }
    }

    func test_structuralMode_emitsSectionMarkers() {
        // Body with explicit ≥3-blank-line runs (paragraph blocks).
        let block = (1...100).map { "Line \($0)" }.joined(separator: "\n")
        let blankRun = "\n\n\n\n"
        let doc = (1...20).map { "## Block \($0)\n\(block)\(blankRun)" }
            .joined()
        sut.setContent(doc)
        XCTAssertEqual(sut.lastRenderMode, .structural)

        let sections = sut.lastStructuralMarks.filter {
            if case .section = $0.kind { return true } else { return false }
        }
        XCTAssertGreaterThanOrEqual(sections.count, 1,
                                    "Section markers must surface for explicit ≥3-blank-line runs")
    }

    func test_granularMode_doesNotEmitStructuralMarks() {
        // Granular mode must clear stale structural marks from any
        // previous structural render — otherwise tests / visual code
        // could observe stale data. Seed structural mode with a doc
        // that has at least one heading so `lastStructuralMarks` is
        // genuinely populated before the granular pass clears it.
        let big = "# Alpha\n" + makeMultilineDoc(lines: 5_000)
        sut.setContent(big)                                  // structural
        XCTAssertEqual(sut.lastRenderMode, .structural)
        XCTAssertFalse(sut.lastStructuralMarks.isEmpty,
                       "Structural pass with a heading must produce at least one mark")

        sut.setContent(makeMultilineDoc(lines: 100))         // granular
        XCTAssertEqual(sut.lastRenderMode, .granular)
        XCTAssertTrue(sut.lastStructuralMarks.isEmpty,
                      "Granular renders must clear stale structural marks")
    }

    // MARK: - Helpers

    private func makeMultilineDoc(lines: Int) -> String {
        return (0..<lines).map { "Line \($0) text body" }.joined(separator: "\n")
    }
}
