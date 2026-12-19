//
//  StatusBarViewTests.swift
//  Editorio Tests
//
//  Created on 2026-02-10. Verifies the
//  conditional-segment status bar (no empty placeholders, ordered per spec).
//

import XCTest
@testable import Editorio

final class StatusBarViewTests: XCTestCase {

    // MARK: - Properties

    var sut: StatusBarView!

    // MARK: - Setup

    override func setUp() {
        super.setUp()
        sut = StatusBarView(frame: NSRect(x: 0, y: 0, width: 400, height: 22))
        sut.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Recursively returns every NSTextField descendant of the status bar.
    private func findLabels() -> [NSTextField] {
        return descendants(of: sut).compactMap { $0 as? NSTextField }
    }

    private func descendants(of view: NSView) -> [NSView] {
        var out: [NSView] = []
        for sub in view.subviews {
            out.append(sub)
            out.append(contentsOf: descendants(of: sub))
        }
        return out
    }

    private func findLabel(withValue value: String) -> NSTextField? {
        return findLabels().first { $0.stringValue == value }
    }

    private func findButtons() -> [NSButton] {
        return descendants(of: sut).compactMap { $0 as? NSButton }
    }

    private func findLineLabel() -> NSTextField? {
        return findLabels().first { $0.stringValue.hasPrefix("Ln") }
    }

    private func findZoomPercentLabel() -> NSTextField? {
        return findLabels().first { $0.stringValue.hasSuffix("%") }
    }

    private func findDocumentTypeLabel() -> NSTextField? {
        // "Text Document" retained for legacy fixtures; `.untitled` now
        // reports "Markdown" (App Store feedback fix A1, 2026-08-23).
        let knownTypes = Set(["Markdown", "Plain Text", "Text Document"])
        if let exact = findLabels().first(where: { knownTypes.contains($0.stringValue) }) {
            return exact
        }
        return findLabels().first {
            let s = $0.stringValue
            return !s.hasPrefix("Ln") && !s.hasSuffix("%") && !s.contains(":")
                && !s.contains("-") && !s.isEmpty
                && !["UTF-8", "UTF-16", "ASCII", "Latin-1", "MacRoman", "LF", "CRLF", "CR"].contains(s)
        }
    }

    // MARK: - Initialization

    func test_init_shouldNotBeNil() {
        let bar = StatusBarView(frame: NSRect(x: 0, y: 0, width: 400, height: 22))
        XCTAssertNotNil(bar)
    }

    func test_init_frameHeight_isTwentyTwo() {
        XCTAssertEqual(sut.frame.height, 22)
    }

    func test_init_wantsLayer_isTrue() {
        XCTAssertTrue(sut.wantsLayer)
    }

    func test_init_defaultLineLabel_showsLn1() {
        XCTAssertNotNil(findLineLabel())
        XCTAssertTrue(findLineLabel()?.stringValue.hasPrefix("Ln 1") ?? false)
    }

    func test_init_defaultZoomLevel_shows100Percent() {
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "100%")
    }

    func test_init_hasZoomButtons() {
        XCTAssertGreaterThanOrEqual(findButtons().count, 2)
    }

    func test_init_hasTopBorderSubview() {
        let borderCandidates = sut.subviews.filter {
            !($0 is NSTextField) && !($0 is NSButton) && !($0 is NSStackView)
        }
        XCTAssertFalse(borderCandidates.isEmpty)
    }

    // MARK: - No empty placeholder segments

    /// §2.1: A fresh status bar has no empty / whitespace-only segments.
    /// Only the always-present line and zoom segments are visible.
    func test_init_hasNoEmptyOrPlaceholderSegments() {
        for label in findLabels() {
            let trimmed = label.stringValue.trimmingCharacters(in: .whitespaces)
            XCTAssertFalse(
                trimmed.isEmpty,
                "Status bar must not contain a blank label. Found one in subview \(label)"
            )
            XCTAssertFalse(
                ["TODO", "—", "nil"].contains(trimmed),
                "Status bar must not contain a placeholder label. Got '\(trimmed)'"
            )
        }
    }

    /// §2.2: With no selection, the selection segment must NOT be present
    /// in the view hierarchy.
    func test_init_selectionSegment_absentByDefault() {
        // Selection segment shows e.g. "12 chars, 2 lines". Nothing matching
        // that template should exist on a freshly constructed bar.
        for label in findLabels() {
            XCTAssertFalse(
                label.stringValue.contains(" chars, "),
                "Selection segment must be absent when there is no selection. Found '\(label.stringValue)'"
            )
        }
    }

    /// §2.3: With a 12 char / 2 line selection, segment shows the spec format.
    func test_updateSelection_showsExpectedFormat() {
        sut.updateSelection(chars: 12, lines: 2)
        sut.layoutSubtreeIfNeeded()
        let expected = StatusBarView.selectionString(chars: 12, lines: 2)
        XCTAssertEqual(expected, "12 chars, 2 lines",
                       "Spec §2.3 mandates '<n> chars, <m> lines' format")
        XCTAssertNotNil(findLabel(withValue: expected),
                        "Selection segment must appear with text '\(expected)' after updateSelection(chars: 12, lines: 2)")
    }

    /// §2.4 — Single char / single line selection gets singular nouns.
    func test_updateSelection_singularNouns() {
        sut.updateSelection(chars: 1, lines: 1)
        sut.layoutSubtreeIfNeeded()
        XCTAssertNotNil(findLabel(withValue: "1 char, 1 line"))
    }

    /// §2.5 — Setting selection back to 0 chars removes the segment from the view.
    func test_updateSelection_zero_removesSegment() {
        sut.updateSelection(chars: 12, lines: 2)
        sut.layoutSubtreeIfNeeded()
        XCTAssertNotNil(findLabel(withValue: StatusBarView.selectionString(chars: 12, lines: 2)))
        sut.updateSelection(chars: 0, lines: 0)
        sut.layoutSubtreeIfNeeded()
        XCTAssertNil(findLabel(withValue: StatusBarView.selectionString(chars: 12, lines: 2)),
                     "Selection segment must be removed when selection length goes to 0")
    }

    /// §2.6 — Setting an empty docType removes the segment cleanly.
    func test_updateDocumentType_emptyString_removesSegment() {
        sut.updateDocumentType("Swift")
        sut.layoutSubtreeIfNeeded()
        XCTAssertNotNil(findLabel(withValue: "Swift"))
        sut.updateDocumentType("")
        sut.layoutSubtreeIfNeeded()
        XCTAssertNil(findLabel(withValue: "Swift"),
                     "Empty doc-type must remove the segment, not leave a blank placeholder")
        // No empty label should exist anywhere.
        for label in findLabels() {
            XCTAssertFalse(label.stringValue.trimmingCharacters(in: .whitespaces).isEmpty)
        }
    }

    /// §2.7 — Encoding update with an empty value removes the segment.
    func test_updateEncoding_emptyString_removesSegment() {
        sut.updateEncoding("UTF-8")
        XCTAssertNotNil(findLabel(withValue: "UTF-8"))
        sut.updateEncoding("")
        XCTAssertNil(findLabel(withValue: "UTF-8"))
    }

    /// §2.8 — EOL update with an empty value removes the segment.
    func test_updateLineEnding_emptyString_removesSegment() {
        sut.updateLineEnding("LF")
        XCTAssertNotNil(findLabel(withValue: "LF"))
        sut.updateLineEnding("")
        XCTAssertNil(findLabel(withValue: "LF"))
    }

    /// §2.9 — Indent update with an empty value removes the segment.
    func test_updateIndentation_emptyString_removesSegment() {
        sut.updateIndentation("Spaces: 4")
        XCTAssertNotNil(findLabel(withValue: "Spaces: 4"))
        sut.updateIndentation("")
        XCTAssertNil(findLabel(withValue: "Spaces: 4"))
    }

    // MARK: - Update methods (sanity)

    func test_updateLineNumber_setsCorrectValue() {
        sut.updateLineNumber(42)
        XCTAssertEqual(findLineLabel()?.stringValue, "Ln 42")
    }

    func test_updateLineColumn_setsCorrectValue() {
        sut.updateLineColumn(line: 5, column: 12)
        XCTAssertEqual(findLineLabel()?.stringValue, "Ln 5, Col 12")
    }

    func test_updateDocumentType_setsMarkdown() {
        sut.updateDocumentType("Markdown")
        XCTAssertEqual(findDocumentTypeLabel()?.stringValue, "Markdown")
    }

    func test_updateDocumentType_multipleUpdates() {
        sut.updateDocumentType("Swift")
        XCTAssertNotNil(findLabel(withValue: "Swift"))
        sut.updateDocumentType("Python")
        XCTAssertNotNil(findLabel(withValue: "Python"))
        XCTAssertNil(findLabel(withValue: "Swift"))
    }

    // MARK: - updateZoomLevel Tests

    func test_updateZoomLevel_100Percent() {
        sut.updateZoomLevel(1.0)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "100%")
    }

    func test_updateZoomLevel_150Percent() {
        sut.updateZoomLevel(1.5)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "150%")
    }

    func test_updateZoomLevel_50Percent() {
        sut.updateZoomLevel(0.5)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "50%")
    }

    func test_updateZoomLevel_200Percent() {
        sut.updateZoomLevel(2.0)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "200%")
    }

    func test_updateZoomLevel_75Percent() {
        sut.updateZoomLevel(0.75)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "75%")
    }

    func test_updateZoomLevel_roundsToNearest() {
        sut.updateZoomLevel(1.124)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "112%")
    }

    func test_updateZoomLevel_roundsUp() {
        sut.updateZoomLevel(1.125)
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "113%")
    }

    // MARK: - Zoom callbacks

    func test_onZoomIn_callbackFires() {
        let expectation = self.expectation(description: "onZoomIn callback fires")
        sut.onZoomIn = { expectation.fulfill() }
        for button in findButtons() {
            if let action = button.action, NSStringFromSelector(action).contains("zoomIn") {
                button.performClick(nil)
                break
            }
        }
        waitForExpectations(timeout: 1.0)
    }

    func test_onZoomOut_callbackFires() {
        let expectation = self.expectation(description: "onZoomOut callback fires")
        sut.onZoomOut = { expectation.fulfill() }
        for button in findButtons() {
            if let action = button.action, NSStringFromSelector(action).contains("zoomOut") {
                button.performClick(nil)
                break
            }
        }
        waitForExpectations(timeout: 1.0)
    }

    func test_onZoomIn_nilCallback_doesNotCrash() {
        sut.onZoomIn = nil
        for button in findButtons() {
            button.performClick(nil)
        }
    }

    // MARK: - Theme

    func test_themeDidChange_doesNotCrash() {
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
    }

    func test_themeDidChange_updatesLabelColors() {
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
        XCTAssertNotNil(findLineLabel()?.textColor)
        if let color = findLineLabel()?.textColor {
            XCTAssertEqual(color.alphaComponent, 0.7, accuracy: 0.01)
        }
    }

    func test_themeDidChange_updatesBackgroundLayer() {
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
        XCTAssertNotNil(sut.layer?.backgroundColor)
    }

    func test_deinit_removesObserver() {
        var bar: StatusBarView? = StatusBarView(frame: NSRect(x: 0, y: 0, width: 400, height: 22))
        XCTAssertNotNil(bar)
        bar = nil
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
    }

    // MARK: - Combined state

    func test_updateAll_stateIsConsistent() {
        sut.updateLineNumber(10)
        sut.updateDocumentType("Swift")
        sut.updateZoomLevel(1.25)
        XCTAssertEqual(findLineLabel()?.stringValue, "Ln 10")
        XCTAssertNotNil(findLabel(withValue: "Swift"))
        XCTAssertEqual(findZoomPercentLabel()?.stringValue, "125%")
    }

    /// §2.10 — Segment ordering matches the spec when all segments are present.
    /// Order: Ln/Col → selection → indent → EOL → encoding → docType.
    func test_segmentOrder_matchesSpec() {
        sut.updateLineNumber(1)
        sut.updateSelection(chars: 5, lines: 1)
        sut.updateIndentation("Spaces: 4")
        sut.updateLineEnding("LF")
        sut.updateEncoding("UTF-8")
        sut.updateDocumentType("Markdown")
        sut.layoutSubtreeIfNeeded()

        let order = findLabels()
            .map { $0.stringValue }
            .filter { !$0.hasSuffix("%") } // exclude zoom%
        let lineIdx = order.firstIndex { $0.hasPrefix("Ln ") } ?? -1
        let selIdx = order.firstIndex { $0.contains(" chars, ") } ?? -1
        let indentIdx = order.firstIndex(of: "Spaces: 4") ?? -1
        let eolIdx = order.firstIndex(of: "LF") ?? -1
        let encIdx = order.firstIndex(of: "UTF-8") ?? -1
        let docIdx = order.firstIndex(of: "Markdown") ?? -1

        XCTAssertGreaterThanOrEqual(lineIdx, 0)
        XCTAssertLessThan(lineIdx, selIdx)
        XCTAssertLessThan(selIdx, indentIdx)
        XCTAssertLessThan(indentIdx, eolIdx)
        XCTAssertLessThan(eolIdx, encIdx)
        XCTAssertLessThan(encIdx, docIdx)
    }

    // MARK: - §2.4 — Narrow window: no overlap, no truncation without tooltip

    /// Populate every conditional segment, then resize the bar
    /// to a narrow width. Adjacent labels must not overlap, and any label
    /// that has been visually truncated must carry a tooltip so the user
    /// can hover to see the full value.
    func test_narrowWindow_noSegmentsOverlap_andTruncatedSegmentsHaveTooltip() {
        // Populate every conditional segment with a deliberately wide value.
        sut.updateLineColumn(line: 999_999, column: 999)
        sut.updateSelection(chars: 12_345, lines: 67)
        sut.updateIndentation("Spaces: 4")
        sut.updateLineEnding("CRLF")
        sut.updateEncoding("ISO-8859-15")
        sut.updateDocumentType("Some-Long-Language-Name")
        sut.updateZoomLevel(1.25)
        // Resize narrow.
        sut.frame = NSRect(x: 0, y: 0, width: 320, height: 22)
        sut.layoutSubtreeIfNeeded()

        // Walk all NSTextField descendants and verify pairwise non-overlap.
        let labels = findLabels().filter { !$0.stringValue.isEmpty }
        let frames = labels.map { ($0, sut.convert($0.bounds, from: $0)) }

        // Sort by minX so we can compare adjacent pairs.
        let sorted = frames.sorted { $0.1.minX < $1.1.minX }
        for index in 0..<(sorted.count - 1) {
            let lhs = sorted[index]
            let rhs = sorted[index + 1]
            XCTAssertLessThanOrEqual(
                lhs.1.maxX, rhs.1.minX + 1,  // 1pt fudge for stack-view spacing
                "Segments must not overlap horizontally — '\(lhs.0.stringValue)' (maxX \(lhs.1.maxX)) bumps '\(rhs.0.stringValue)' (minX \(rhs.1.minX))"
            )
        }

        // Any label whose intrinsic content size exceeds its rendered width
        // is visually truncated. Spec requires those to expose a toolTip.
        for label in labels {
            let intrinsic = label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0,
                                                                     width: .greatestFiniteMagnitude,
                                                                     height: label.bounds.height)).width ?? 0
            let rendered = label.bounds.width
            if intrinsic > rendered + 0.5 {
                // Skip the immutable "Ln" and zoom labels — those are sized
                // to fit small numeric content.
                let isCore = label.stringValue.hasPrefix("Ln ") || label.stringValue.hasSuffix("%")
                if isCore { continue }
                XCTAssertNotNil(
                    label.toolTip,
                    "Truncated label '\(label.stringValue)' (intrinsic \(intrinsic) > rendered \(rendered)) must expose a toolTip per spec §2.4"
                )
                XCTAssertFalse(
                    label.toolTip?.isEmpty ?? true,
                    "Truncated label '\(label.stringValue)' has an empty toolTip"
                )
            }
        }
    }
}
