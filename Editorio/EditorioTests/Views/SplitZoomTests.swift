//
//  SplitZoomTests.swift
//  EditorioTests
//
//  D-SS2 (2026-10-19): in side-by-side split, ⌘= / ⌘- / ⌘0 zoomed only the
//  logical pane, so source and preview rendered at different sizes. Both
//  tests fail on the pre-fix container routing.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitZoomTests: XCTestCase {

    private var savedSideBySide: Bool?

    override func setUp() {
        super.setUp()
        savedSideBySide = SettingsStore.shared.current.sideBySideEnabled
        try? SettingsStore.shared.update { $0.sideBySideEnabled = false }
    }

    override func tearDown() {
        let restore = savedSideBySide
        try? SettingsStore.shared.update { $0.sideBySideEnabled = restore }
        super.tearDown()
    }

    private func drain(_ turns: Int = 1) {
        for _ in 0..<turns {
            let exp = expectation(description: "main queue drained")
            DispatchQueue.main.async { exp.fulfill() }
            wait(for: [exp], timeout: 2.0)
        }
    }

    private func settle(_ seconds: TimeInterval) {
        let exp = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exp.fulfill() }
        wait(for: [exp], timeout: seconds + 3)
    }

    private func makeMarkdownDocument(_ content: String, mode: TabDisplayMode) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(content)
        doc.preferredDisplayMode = mode
        return doc
    }

    private func makeContainer() -> ContentContainerViewController {
        let container = ContentContainerViewController()
        _ = container.view
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        container.view.layoutSubtreeIfNeeded()
        return container
    }

    /// Font size of the first character in a pane's text storage.
    private func storageFontSize(_ textView: NSTextView?) -> CGFloat {
        guard let storage = textView?.textStorage, storage.length > 0,
              let font = storage.attribute(.font, at: 0, effectiveRange: nil) as? NSFont else { return 0 }
        return font.pointSize
    }

    /// D-SS2 (2026-10-19). Before the fix the container routed ⌘= / ⌘- to the
    /// logical pane only, so in split one pane zoomed and the other did not.
    /// Covers both entry modes: split entered from Preview and from Source.
    func test_DSS2_zoomInSplit_scalesBothPanesEqually() {
        for mode in [TabDisplayMode.preview, .source] {
            let container = makeContainer()
            container.applyDocument(makeMarkdownDocument("# Title\n\nbody text\n", mode: mode))
            settle(0.6)
            container.setSplitView(true)
            drain(2)
            guard let source = container.sourceViewController,
                  let preview = container.previewViewController else { return XCTFail("panes missing") }
            let sourceBefore = storageFontSize(source.textView)

            for _ in 0..<5 { container.zoomIn() }
            drain(2)

            XCTAssertGreaterThan(source.zoomLevel, 1.0, "\(mode): source pane must zoom in split")
            XCTAssertGreaterThan(preview.zoomLevel, 1.0, "\(mode): preview pane must zoom in split")
            XCTAssertEqual(source.zoomLevel, preview.zoomLevel, accuracy: 0.001,
                           "\(mode): both panes share one zoom level in split")
            XCTAssertEqual(storageFontSize(source.textView), sourceBefore * source.zoomLevel, accuracy: 0.5,
                           "\(mode): the source TEXT must scale, not only the gutter")

            container.resetZoom()
            drain(2)
            XCTAssertEqual(source.zoomLevel, 1.0, accuracy: 0.001)
            XCTAssertEqual(preview.zoomLevel, 1.0, accuracy: 0.001)
        }
    }

    /// Entering split adopts the zoom of the pane that was showing, so a
    /// reader who zoomed Source to 200 % does not get a 100 % source pane.
    func test_DSS2_enteringSplit_carriesVisiblePaneZoomToTheOtherPane() {
        let container = makeContainer()
        container.applyDocument(makeMarkdownDocument("# Title\n\nbody text\n", mode: .source))
        settle(0.6)
        for _ in 0..<5 { container.zoomIn() }
        drain(2)
        let zoomed = container.sourceViewController?.zoomLevel ?? 1.0
        XCTAssertGreaterThan(zoomed, 1.0, "Precondition: source zoomed")

        container.setSplitView(true)
        drain(2)

        XCTAssertEqual(container.sourceViewController?.zoomLevel ?? 0, zoomed, accuracy: 0.001)
        XCTAssertEqual(container.previewViewController?.zoomLevel ?? 0, zoomed, accuracy: 0.001)
        container.resetZoom()
        drain(2)
    }
}
