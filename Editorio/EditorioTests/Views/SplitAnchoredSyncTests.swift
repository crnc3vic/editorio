//
//  SplitAnchoredSyncTests.swift
//  EditorioTests
//
//  Created on 2026-08-25.
//
//  Integration cover for content-anchored split-view scroll sync.
//
//  **These tests assert CONTENT correspondence, not pixel position.** That
//  is the whole point: the defect being fixed
//  ("when it equalizes, the text isn't the same … the minimap visually
//  appears in the same location but doesn't display the same text") is
//  invisible to any assertion about scroll offsets, because the panes were
//  already at matching fractions when the reader complained. So every
//  assertion here reads the text at the top of each pane and checks the
//  two describe the same section.
//
//  The fixture is built so that fraction sync and anchored sync give
//  *materially different* answers — a tall code block in the middle of the
//  source that renders far shorter than it occupies as raw text. Without
//  that asymmetry a proportional mapping would pass by accident and the
//  test would prove nothing.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitAnchoredSyncTests: XCTestCase {

    // MARK: - Harness

    /// A window is required: `NSLayoutManager` will not lay out glyphs for a
    /// text view with no window, so every offset↔Y conversion would decline
    /// and the anchored path would never engage — the test would silently
    /// exercise the fallback instead.
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 400),
                          styleMask: [.titled], backing: .buffered, defer: false)
    }

    override func tearDown() {
        window = nil
        super.tearDown()
    }

    /// A scrollable `NSTextView` pane, laid out and attached to the window.
    private func makeTextPane(_ content: NSAttributedString,
                              clipHeight: CGFloat = 400) -> (NSScrollView, NSTextView) {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: clipHeight))
        let textView = NSTextView(frame: NSRect(x: 0, y: 0, width: 420, height: clipHeight))
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.textContainer?.containerSize = NSSize(width: 420,
                                                       height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainerInset = NSSize(width: 16, height: 20)
        textView.textStorage?.setAttributedString(content)
        scrollView.documentView = textView
        scrollView.hasVerticalScroller = true
        // Never let the scroller appear/disappear mid-test: its appearance
        // narrows the text container and re-wraps every line. In the real app
        // the panes are fully laid out (scrollers settled) before sync is
        // installed, so a mid-write re-wrap is a harness artifact, not a
        // production condition -- see `makeAnchoredPair`.
        scrollView.autohidesScrollers = false
        scrollView.scrollerStyle = .legacy
        window.contentView?.addSubview(scrollView)
        // Let AppKit settle the scroll view (the vertical scroller narrows the
        // text container, which changes wrapping and therefore every offset's
        // Y), then let the text view size ITSELF via `sizeToFit`.
        //
        // Hand-computing `frame.height = usedRect + inset` here was wrong and
        // cost real debugging time: it under-measured by ~216 pt, AppKit then
        // clamped the anchored write, and the failure looked exactly like a
        // mapping bug in production code. `sizeToFit` is the supported way to
        // ask a text view how tall it needs to be. Legitimate in a test (small
        // fixtures); production must never force whole-document layout — see
        // `SplitAnchorScroll`'s header.
        scrollView.layoutSubtreeIfNeeded()
        if let lm = textView.layoutManager, let tc = textView.textContainer {
            lm.ensureLayout(for: tc)
        }
        textView.sizeToFit()
        return (scrollView, textView)
    }

    /// Post a bounds change and drain the controller's settle hop.
    private func scroll(_ scrollView: NSScrollView, toY y: CGFloat) {
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: scrollView.contentView)
        let exp = expectation(description: "settle drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    /// Plain-text rendering of the raw markdown, standing in for the source
    /// pane's editor content (the source pane shows raw markdown verbatim).
    private func sourceAttributed(_ markdown: String) -> NSAttributedString {
        NSAttributedString(string: markdown,
                           attributes: [.font: NSFont.monospacedSystemFont(ofSize: 12,
                                                                           weight: .regular)])
    }

    /// The first non-empty line visible at the top of a pane — the "what
    /// does the reader actually see" probe these tests are built around.
    private func topVisibleLine(of scrollView: NSScrollView,
                                textView: NSTextView) -> String {
        guard let offset = SplitAnchorScroll.topVisibleOffset(in: textView,
                                                              scrollView: scrollView) else {
            return "<no viewport>"
        }
        let ns = textView.string as NSString
        var start = max(0, min(offset, max(0, ns.length - 1)))
        // Walk forward to the next non-empty line so a blank separator line
        // does not read as "different content".
        while start < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: start, length: 0))
            let line = ns.substring(with: lineRange)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { return line }
            start = NSMaxRange(lineRange)
            if lineRange.length == 0 { break }
        }
        return ""
    }

    /// Markdown whose rendered height diverges sharply from its raw length:
    /// section two is a long code block (many raw lines, compact rendered
    /// output) so an equal-fraction mapping lands in the wrong section.
    ///
    /// Every heading the tests target sits comfortably mid-document, with a
    /// long prose tail after the last one. That is not cosmetic: a heading
    /// inside the final viewport-worth of a pane CANNOT be brought to the top
    /// — an `isVerticallyResizable` NSTextView stops scrolling once its last
    /// line reaches the bottom of the viewport, which is correct AppKit
    /// behaviour. Asserting "this heading is at the top" against such a
    /// heading tests the clamp, not the mapping.
    private func distortedMarkdown() -> String {
        var md = "# Alpha Section\n\nAlpha prose paragraph one.\n\nAlpha prose paragraph two.\n\n"
        md += "# Bravo Section\n\n```\n"
        for i in 1...80 { md += "code line \(i) with some trailing content\n" }
        md += "```\n\n# Charlie Section\n\nCharlie prose paragraph.\n\n"
        md += "# Delta Section\n\nDelta prose paragraph.\n\n"
        // Tail: keeps Charlie and Delta clear of both panes' final viewport.
        md += "# Echo Section\n\n"
        for i in 1...60 { md += "Echo prose sentence number \(i) padding the document tail.\n\n" }
        return md
    }

    /// Build both panes plus a sync controller with the anchor table
    /// installed, or fail the test if the table was rejected.
    ///
    /// The `layoutSubtreeIfNeeded` on the window is load-bearing: until it
    /// runs, the panes' text containers are still at their pre-scroller width
    /// (measured 420 pt vs the settled 403 pt), and every offset's Y is
    /// computed against the wrong wrap. A test that skips it measures the
    /// geometry of a layout the reader never sees.
    private func makeAnchoredPair(_ markdown: String) throws
        -> (source: (NSScrollView, NSTextView),
            preview: (NSScrollView, NSTextView),
            sync: SplitScrollSyncController) {
        let ast = try XCTUnwrap(MarkdownParser.parse(markdown))
        let rendered = MarkdownRenderer.render(ast)
        let map = try XCTUnwrap(SplitAnchorBuilder.build(rawMarkdown: markdown as NSString,
                                                         rendered: rendered),
                                "anchor table must pair for this fixture")
        let source = makeTextPane(sourceAttributed(markdown))
        let preview = makeTextPane(rendered)
        // Settle both panes to their final width/wrap before anything reads
        // or writes geometry.
        window.contentView?.layoutSubtreeIfNeeded()
        for pane in [source, preview] {
            pane.0.layoutSubtreeIfNeeded()
            if let lm = pane.1.layoutManager, let tc = pane.1.textContainer {
                lm.ensureLayout(for: tc)
            }
            pane.1.sizeToFit()
        }
        let sync = SplitScrollSyncController(
            sourceScrollView: source.0,
            previewScrollView: preview.0,
            previewDocumentView: preview.1,
            settleDelay: 0)
        sync.updateAnchors(map)
        return (source, preview, sync)
    }

    // MARK: - The user's complaint, both directions

    /// **The defect, asserted directly.** Drive the source to each heading
    /// and require the preview's top line to name the SAME section.
    func test_sourceDrivesPreview_landsOnSameHeading() throws {
        let markdown = distortedMarkdown()
        let pair = try makeAnchoredPair(markdown)
        defer { pair.sync.invalidate() }

        let ns = markdown as NSString
        for section in ["# Bravo Section", "# Charlie Section", "# Delta Section"] {
            let headingOffset = ns.range(of: section).location
            XCTAssertNotEqual(headingOffset, NSNotFound)
            // Put that heading at the top of the SOURCE pane.
            XCTAssertTrue(SplitAnchorScroll.scroll(pair.source.0,
                                                   documentView: pair.source.1,
                                                   toOffset: headingOffset))
            NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                            object: pair.source.0.contentView)
            // Poll (≤ 1 s): TextKit's async layout can take more than one turn
            // under full-suite load (review 7b3a778 F2: 1/4 red on one turn).
            let expected = section.replacingOccurrences(of: "# ", with: "")
            let deadline = Date().addingTimeInterval(1.0)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            while Date() < deadline
                && !topVisibleLine(of: pair.preview.0, textView: pair.preview.1).hasPrefix(expected)

            XCTAssertTrue(pair.sync.lastSyncUsedAnchors,
                          "anchored path must be the one that ran for \(section)")
            let previewTop = topVisibleLine(of: pair.preview.0, textView: pair.preview.1)
            XCTAssertTrue(previewTop.hasPrefix(expected),
                          "preview showed \"\(previewTop)\", expected \"\(expected)\"")
        }
    }

    /// Same assertion driving from the preview side, because the reader can
    /// scroll either pane and D-SV-A made both drivers.
    func test_previewDrivesSource_landsOnSameHeading() throws {
        let markdown = distortedMarkdown()
        let pair = try makeAnchoredPair(markdown)
        defer { pair.sync.invalidate() }

        let previewText = pair.preview.1.string as NSString
        for section in ["Charlie Section", "Delta Section"] {
            let headingOffset = previewText.range(of: section).location
            XCTAssertNotEqual(headingOffset, NSNotFound)
            XCTAssertTrue(SplitAnchorScroll.scroll(pair.preview.0,
                                                   documentView: pair.preview.1,
                                                   toOffset: headingOffset))
            NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                            object: pair.preview.0.contentView)
            let deadline = Date().addingTimeInterval(1.0)
            repeat { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
            while Date() < deadline
                && !topVisibleLine(of: pair.source.0, textView: pair.source.1).contains(section)

            XCTAssertTrue(pair.sync.lastSyncUsedAnchors)
            let sourceTop = topVisibleLine(of: pair.source.0, textView: pair.source.1)
            XCTAssertTrue(sourceTop.contains(section),
                          "source showed \"\(sourceTop)\", expected to contain \"\(section)\"")
        }
    }

    /// **Fail-without / pass-with, made explicit.** The same reader gesture
    /// is run against two independently-built pane pairs — one with the
    /// anchor table installed, one without — and the two must land on
    /// different content. Anchored lands on Charlie; proportional does not.
    /// That difference *is* the defect this change fixes, demonstrated
    /// rather than asserted in prose.
    ///
    /// Two separate pairs rather than one pair reconfigured: the
    /// proportional path is stateful (`SplitScrollFollower` converges from
    /// wherever the follower currently is), so reusing a pane that the
    /// anchored leg already moved would measure convergence-from-Charlie
    /// instead of the mapping under test.
    func test_anchoredSyncBeatsProportionalOnDistortedDocument() throws {
        let markdown = distortedMarkdown()
        let charlieOffset = (markdown as NSString).range(of: "# Charlie Section").location
        XCTAssertNotEqual(charlieOffset, NSNotFound)

        /// Drive the source pane to Charlie and report what the preview shows.
        func previewTopAfterDrive(withAnchors: Bool) throws -> String {
            let pair = try makeAnchoredPair(markdown)
            defer { pair.sync.invalidate() }
            if !withAnchors { pair.sync.updateAnchors(nil) }
            XCTAssertEqual(pair.sync.hasAnchors, withAnchors)

            SplitAnchorScroll.scroll(pair.source.0,
                                     documentView: pair.source.1,
                                     toOffset: charlieOffset)
            scroll(pair.source.0, toY: pair.source.0.contentView.bounds.origin.y)
            XCTAssertEqual(pair.sync.lastSyncUsedAnchors, withAnchors,
                           "the wrong sync strategy ran")
            return topVisibleLine(of: pair.preview.0, textView: pair.preview.1)
        }

        let anchoredTop = try previewTopAfterDrive(withAnchors: true)
        XCTAssertTrue(anchoredTop.hasPrefix("Charlie Section"),
                      "anchored sync must land on Charlie, got \"\(anchoredTop)\"")

        let proportionalTop = try previewTopAfterDrive(withAnchors: false)
        XCTAssertFalse(proportionalTop.hasPrefix("Charlie Section"),
                       """
                       Proportional sync landed on Charlie too, so this fixture no longer \
                       distinguishes the two mappings and the test proves nothing. \
                       Increase the code-block distortion.
                       """)
    }

    // MARK: - Fallback behaviour

    /// A rejected table must leave sync working, not broken: the reader gets
    /// the old proportional behaviour, silently.
    func test_rejectedTable_fallsBackToProportionalSync() throws {
        let markdown = distortedMarkdown()
        let pair = try makeAnchoredPair(markdown)
        defer { pair.sync.invalidate() }

        // Simulate the valve rejecting (mismatched heading counts).
        pair.sync.updateAnchors(SplitAnchorMap.paired(
            source: [.init(offset: 0, title: "A"), .init(offset: 10, title: "B")],
            preview: [.init(offset: 0, title: "A")],
            sourceLength: 100, previewLength: 100))
        XCTAssertFalse(pair.sync.hasAnchors, "a rejected pairing must install nothing")

        scroll(pair.source.0, toY: 200)
        XCTAssertFalse(pair.sync.lastSyncUsedAnchors)
        XCTAssertGreaterThan(pair.preview.0.contentView.bounds.origin.y, 0,
                             "the preview must still follow via the fraction path")
    }

    /// An unusable map (no anchors) must be refused at the door, so the
    /// controller cannot end up anchoring on a degenerate table.
    func test_unusableMapIsNotInstalled() {
        let source = makeTextPane(sourceAttributed("# A\n\nbody\n"))
        let preview = makeTextPane(sourceAttributed("A\n\nbody\n"))
        let sync = SplitScrollSyncController(sourceScrollView: source.0,
                                            previewScrollView: preview.0,
                                            previewDocumentView: preview.1,
                                            settleDelay: 0)
        defer { sync.invalidate() }
        sync.updateAnchors(SplitAnchorMap(anchors: [], sourceLength: 10, previewLength: 10))
        XCTAssertFalse(sync.hasAnchors)
    }

    /// Anchors are keyed on character offsets, so a pane resize must NOT
    /// invalidate them — rebuilding on geometry would put a document scan on
    /// the resize path for no benefit.
    func test_anchorsSurviveResize() throws {
        let markdown = distortedMarkdown()
        let pair = try makeAnchoredPair(markdown)
        defer { pair.sync.invalidate() }

        pair.preview.0.frame.size.width = 300
        pair.preview.1.frame.size.width = 300
        pair.preview.0.layoutSubtreeIfNeeded()
        XCTAssertTrue(pair.sync.hasAnchors, "resize must not drop the anchor table")

        scroll(pair.source.0, toY: 150)
        XCTAssertTrue(pair.sync.lastSyncUsedAnchors,
                      "anchoring must still be the active strategy after a resize")
    }

    // MARK: - Offset ↔ Y primitives

    func test_topVisibleOffset_tracksScrollPosition() {
        let long = (1...200).map { "line \($0)" }.joined(separator: "\n")
        let (scrollView, textView) = makeTextPane(sourceAttributed(long))
        let atTop = SplitAnchorScroll.topVisibleOffset(in: textView, scrollView: scrollView)
        XCTAssertEqual(atTop, 0)

        scrollView.contentView.scroll(to: NSPoint(x: 0, y: 600))
        scrollView.reflectScrolledClipView(scrollView.contentView)
        let scrolled = SplitAnchorScroll.topVisibleOffset(in: textView, scrollView: scrollView)
        XCTAssertNotNil(scrolled)
        XCTAssertGreaterThan(scrolled ?? 0, 0, "the reported offset must advance with scroll")
    }

    /// A plain `NSView` document view (what the pre-existing
    /// `SplitScrollSyncTests` harness uses) cannot report a viewport. It must
    /// answer `nil` — read as "cannot anchor", never as offset 0, which would
    /// scroll the reader to the top of the document on every sync.
    func test_topVisibleOffset_nilForNonTextDocumentView() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 2000))
        XCTAssertNil(SplitAnchorScroll.topVisibleOffset(in: scrollView.documentView!,
                                                        scrollView: scrollView))
    }

    func test_scrollToOffset_declinesForNonTextDocumentView() {
        let scrollView = NSScrollView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        scrollView.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 2000))
        XCTAssertFalse(SplitAnchorScroll.scroll(scrollView,
                                                documentView: scrollView.documentView!,
                                                toOffset: 500))
    }
}
