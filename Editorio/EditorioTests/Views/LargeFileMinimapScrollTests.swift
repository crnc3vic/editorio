//
//  LargeFileMinimapScrollTests.swift
//  EditorioTests
//
//  Regression suite for the minimap-scroll-on-source-large-file bug
//  reported 2026-05-21:
//
//    "When I pull this test.md and I'm in the source. I also can't
//     scroll the minimap. ... make sure that this minimap can be
//     scrolled even with extremely large documents."
//
//  Root cause: `LargeFileEditorView.stableDocumentHeight` previously used
//  `editorView.frame.height` for
//  the document size estimate. TextKit 2 only lays out the visible
//  range, so for a multi-MB file the frame height stays at one
//  viewport's worth of pixels until the user scrolls. The minimap
//  computed `viewportFraction = visibleHeight / docHeight ≈ 1.0`,
//  hit the `isScrollable` guard (`< 0.99`) and refused to scroll.
//  Even worse, the drag callback derived
//  `maxScroll`, which was zero — so dragging the slider produced no
//  visible movement.
//
//  These tests pin the post-fix behaviour: line-count-based estimate
//  yields a `viewportFraction` well below 1.0 for a 100 K-line
//  fixture, and `scrollToFraction(_:)` actually moves the visible
//  viewport.
//

import XCTest
import AppKit
@testable import Editorio

final class LargeFileMinimapScrollTests: XCTestCase {

    private var editor: LargeFileEditorView!

    override func setUp() {
        super.setUp()
        editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        editor.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        editor = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// Builds a markdown body with ~`lineCount` newline-separated
    /// lines. Used to assert minimap scroll state on a large doc
    /// without paying the cost of reading from disk.
    private func buildLargeText(lineCount: Int) -> String {
        return (0..<lineCount).map { "Line \($0): the quick brown fox jumps over the lazy dog." }
            .joined(separator: "\n")
    }

    // MARK: - Acceptance tests

    /// T1 — A 100 K-line document must report a `viewportFraction`
    /// well below the `isScrollable` threshold (0.99), so the unified
    /// minimap is draggable from the first frame. Pre-fix the value
    /// was ~1.0 because `frame.height` reflected only the laid-out
    /// viewport.
    func test_T1_largeDocument_viewportFractionMakesMinimapScrollable() {
        let content = buildLargeText(lineCount: 100_000)
        editor.setContent(content, document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()

        // Compute the heightFraction the way `notifyScrollChange()`
        // does — visibleHeight / stableDocumentHeight.
        let visibleHeight = editor.editorScrollView.contentView.bounds.height
        let docHeight = editor.stableDocumentHeight
        XCTAssertGreaterThan(docHeight, visibleHeight * 10,
                             "T1: stableDocumentHeight must reflect the full line count, not just the laid-out viewport")
        let viewportFraction = visibleHeight / docHeight
        XCTAssertLessThan(viewportFraction, 0.99,
                          "T1: viewportFraction must be below the minimap's isScrollable threshold; got \(viewportFraction)")
    }

    /// T2 — `stableDocumentHeight` must also reflect the line-count-
    /// based estimate so the minimap drag callback's `maxScroll`
    /// computation is non-zero. Without this, dragging the slider
    /// did nothing on multi-MB files (regression observed before
    /// 2026-05-21).
    func test_T2_largeDocument_documentHeightMatchesLineCount() {
        let content = buildLargeText(lineCount: 50_000)
        editor.setContent(content, document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()

        let visibleHeight = editor.editorScrollView.contentView.bounds.height
        let trueHeight = editor.stableDocumentHeight
        let maxScroll = trueHeight - visibleHeight
        XCTAssertGreaterThan(maxScroll, 1000,
                             "T2: maxScroll must be positive and substantial for 50 K-line doc; got \(maxScroll)")
    }

    /// T3 — `scrollToFraction(_:)` actually moves the clip view to
    /// the requested position. End-to-end the minimap drag should
    /// produce visible movement.
    func test_T3_scrollToFraction_changesContentViewOrigin() {
        let content = buildLargeText(lineCount: 30_000)
        editor.setContent(content, document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()

        let originBefore = editor.editorScrollView.contentView.bounds.origin.y
        editor.scrollToFraction(0.5)
        // Allow the layout pipeline to settle.
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let originAfter = editor.editorScrollView.contentView.bounds.origin.y
        XCTAssertGreaterThan(originAfter, originBefore + 100,
                             "T3: scrollToFraction(0.5) must move the clip view origin meaningfully; before=\(originBefore), after=\(originAfter)")
    }

    /// T4 — small documents that fit in one viewport report
    /// `viewportFraction == 1.0` and the minimap correctly refuses to
    /// scroll. This locks in the existing (correct) behaviour for
    /// short files so the line-count estimate doesn't accidentally
    /// flip them into the scrollable bucket.
    func test_T4_smallDocument_viewportFractionRemainsAtOne() {
        editor.setContent("Just a few lines.\nLine 2.\nLine 3.\n", document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()

        let visibleHeight = editor.editorScrollView.contentView.bounds.height
        let docHeight = editor.stableDocumentHeight
        // For a 3-line doc, docHeight should not exceed the viewport;
        // the `max(..., visibleHeight)` floor in stableDocumentHeight
        // ensures viewportFraction == 1.0 exactly.
        let viewportFraction = visibleHeight / docHeight
        XCTAssertEqual(viewportFraction, 1.0, accuracy: 0.01,
                       "T4: small doc's viewportFraction must remain 1.0 — minimap correctly not scrollable")
    }

    // MARK: - Stable geometry (2026-10-21: wheel "hit the top halfway")

    /// T5 — the wrap model counts greedy word-wrapped rows, CRLF as one break,
    /// and the extra line after a trailing newline.
    func test_T5_heightModel_wrapsWordsAndLines() {
        // 10 columns: "aaaa bbbb " fits, "cccc" wraps → 2 rows; "x" → 1; "" → 1.
        let model = StableHeightModel.build("aaaa bbbb cccc\r\nx\n" as NSString, columns: 10)
        XCTAssertEqual(model.lineStarts, [0, 16, 18])
        XCTAssertEqual(model.rowPrefix, [0, 2, 3, 4])
        XCTAssertEqual(model.rowsBefore(offset: 17), 2)
        XCTAssertEqual(model.offset(atRow: 3), 18)
        // A word longer than a row breaks by character: 25 chars / 10 → 3 rows.
        XCTAssertEqual(StableHeightModel.build(String(repeating: "z", count: 25) as NSString, columns: 10).totalRows, 3)
    }

    // MARK: Windowed fixtures (TextKit 2 only misbehaves with real layout)

    @MainActor
    func makeWindowedEditor(sections: Int, text: String? = nil) -> (NSWindow, LargeFileEditorView, Int) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        window.contentView = editor
        window.orderFront(nil)
        editor.syntaxHighlighter = SyntaxHighlighter()
        editor.highlightLanguage = "markdown"
        var parts: [String] = []
        for i in 0..<sections {  // varied paragraph lengths: what makes TextKit 2's estimate swing
            let para = String(repeating: "Lorem **ipsum** dolor sit `amet`, consectetur adipiscing elit. ",
                              count: 1 + (i * 7919) % 13)
            parts.append("## Heading \(i)\n\n\(para)\n\n- item a\n- item b\n\n```swift\nlet x = \(i)\n```\n")
        }
        let content = text ?? parts.joined(separator: "\n")
        editor.setContent(content, document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(5)
        while editor.scrollGeometry?.documentHeight == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        return (window, editor, (content as NSString).length)
    }

    /// First character on screen, read from the live viewport's fragments.
    /// (`textLayoutFragment(for: point)` can answer with a stale fragment from
    /// before a relocation, so it is not a sound oracle here.)
    @MainActor
    func topChar(_ editor: LargeFileEditorView) -> Int {
        let layoutManager = editor.editorView.textKit2LayoutManager
        guard let content = layoutManager.textContentManager,
              let viewport = layoutManager.textViewportLayoutController.viewportRange else { return -1 }
        let clipTop = editor.editorScrollView.contentView.bounds.minY
        var offset = -1
        layoutManager.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            guard fragment.layoutFragmentFrame.maxY > clipTop else { return true }
            offset = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            return false
        }
        return offset
    }

    /// Whether the document's last line is inside the visible rect.
    @MainActor
    func showsDocumentEnd(_ editor: LargeFileEditorView) -> Bool {
        let layoutManager = editor.editorView.textKit2LayoutManager
        guard let content = layoutManager.textContentManager,
              let viewport = layoutManager.textViewportLayoutController.viewportRange,
              viewport.endLocation.compare(content.documentRange.endLocation) == .orderedSame,
              let last = layoutManager.textLayoutFragment(for: viewport.endLocation)
                ?? layoutManager.textLayoutFragment(for: content.location(viewport.endLocation, offsetBy: -1)!)
        else { return false }
        return editor.editorScrollView.contentView.bounds.intersects(last.layoutFragmentFrame)
    }

    /// Mouse-wheel ticks through NSScrollView's own handler until the clip
    /// view stops moving. Returns the number of ticks sent.
    @MainActor
    @discardableResult
    func wheel(_ editor: LargeFileEditorView, up: Bool, by delta: Int32 = 300, tick: TimeInterval = 0.01, onTick: (() -> Void)? = nil) -> Int {
        let clip = editor.editorScrollView.contentView
        var stalls = 0, ticks = 0
        while stalls < 10, ticks < 3000 {
            let before = clip.bounds.origin.y
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: up ? delta : -delta, wheel2: 0, wheel3: 0)!
            editor.editorScrollView.scrollWheel(with: NSEvent(cgEvent: event)!)
            RunLoop.main.run(until: Date().addingTimeInterval(tick))
            onTick?()
            stalls = abs(clip.bounds.origin.y - before) < 0.5 ? stalls + 1 : 0
            ticks += 1
        }
        return ticks
    }

    /// T6 — the modelled height is within 3 % of TextKit 2's real height
    /// after a full layout (pre-fix the frame read 335 K–900 K pt for a
    /// 356 K pt document).
    @MainActor
    func test_T6_modelHeight_matchesFullLayout() throws {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let modelled = try XCTUnwrap(editor.scrollGeometry?.documentHeight)
        let layoutManager = editor.editorView.textKit2LayoutManager
        layoutManager.ensureLayout(for: layoutManager.documentRange)
        let real = layoutManager.usageBoundsForTextContainer.height
        XCTAssertEqual(modelled / real, 1, accuracy: 0.03, "modelled \(modelled) vs laid out \(real)")
    }

    /// T7 — wheel scrolling down then up crosses the whole document: the
    /// bottom shows the last line, the top shows the first character (the
    /// reported defect stopped at a false top mid-document), and the frame
    /// height never swings back and forth.
    ///
    /// TextKit 2 drops the layout of text scrolled past and places the text
    /// after it from its estimate, so over one wheel run it can put this
    /// document's end 72 % below the modelled height (measured: 245,214 pt
    /// against an exact 142,416 pt after a full layout). The frame grows to
    /// keep that end reachable; it must never shrink back under the reader.
    @MainActor
    func test_T7_wheel_reachesRealEndsWithStableHeight() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        var heights: [CGFloat] = []
        let sample = { heights.append(editor.editorView.frame.height) }
        wheel(editor, up: false, onTick: sample)
        let clip = editor.editorScrollView.contentView.bounds
        XCTAssertTrue(showsDocumentEnd(editor), "bottom must show the document end")
        XCTAssertEqual(clip.maxY, editor.editorView.frame.height, accuracy: 1)
        editor.scrollToFraction(0.6)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        wheel(editor, up: true, onTick: sample)
        // Under CPU load the last tick's layout pass may not have run yet; the
        // read below takes the live viewport, so let it be laid out first.
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        editor.layoutSubtreeIfNeeded()
        XCTAssertEqual(editor.editorScrollView.contentView.bounds.origin.y, 0, accuracy: 0.5)
        XCTAssertEqual(topChar(editor), 0, "top must show the first character")
        var worstDrop: CGFloat = 0, peak: CGFloat = 0
        for height in heights {
            peak = max(peak, height)
            worstDrop = max(worstDrop, (peak - height) / peak)
        }
        XCTAssertLessThan(worstDrop, 0.02, "frame height swung back by \(worstDrop * 100) %")
    }

    /// T8 — a fraction jump lands on the text the model places there, within
    /// one screen (pre-fix 0.5 landed on the last line and 1.0 at 94.7 %).
    @MainActor
    func test_T8_scrollToFraction_landsOnMatchingText() throws {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let geometry = try XCTUnwrap(editor.scrollGeometry)
        let model = try XCTUnwrap(geometry.model)
        let screenRows = Int(editor.editorScrollView.contentView.bounds.height / geometry.rowHeight)
        for fraction in [0.25, 0.5, 0.75] as [CGFloat] {
            editor.scrollToFraction(fraction)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            // The model's row at that fraction of its scrollable range (TextKit's
            // own coordinates drift from the model's by a few per cent).
            let maxScroll = CGFloat(model.totalRows) * geometry.rowHeight - editor.editorScrollView.contentView.bounds.height
            let expectedRow = Int(fraction * maxScroll / geometry.rowHeight)
            let landedRow = model.rowsBefore(offset: topChar(editor))
            XCTAssertLessThanOrEqual(abs(landedRow - expectedRow), screenRows,
                                     "fraction \(fraction): row \(landedRow), model says \(expectedRow)")
        }
        editor.scrollToFraction(1)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        let lm = editor.editorView.textKit2LayoutManager
        let endRect = lm.textContentManager.flatMap {
            lm.textSegmentFrame(in: NSTextRange(location: $0.documentRange.endLocation), type: .standard) }
        let vpEnd = lm.textContentManager.flatMap { c in
            lm.textViewportLayoutController.viewportRange.map { c.offset(from: c.documentRange.location, to: $0.endLocation) } }
        let clipNow = editor.editorScrollView.contentView.bounds
        XCTAssertTrue(showsDocumentEnd(editor), "fraction 1 must show the document end: clip \(Int(clipNow.minY))…\(Int(clipNow.maxY)) "
                      + "frame \(Int(editor.editorView.frame.height)) endRect \(endRect.map { "\(Int($0.minY))" } ?? "nil") viewportEnd \(vpEnd ?? -1)")
    }

    // MARK: - ⌘U carry by character (D-TOGGLEPOS) and live anchor read (D-TK2TOP)

    /// T9 — writing a character position and reading it back is a fixed
    /// point on the large-file editor: the read lands on the written line, and
    /// a second write/read does not move (pre-fix a ⌘U round trip moved the
    /// reader 29.1 % → 8.3 % of the text).
    @MainActor
    func test_T9_offsetRoundTrip_isStable() throws {
        let (window, editor, length) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let pane = (editor.editorScrollView!, editor.editorView! as NSView)
        func read() -> Int { SplitAnchorScroll.topVisibleOffset(in: pane.1, scrollView: pane.0) ?? -1 }
        for fraction in [0.1, 0.29, 0.6, 0.9] {
            let target = Int(Double(length) * fraction)
            XCTAssertTrue(SplitAnchorScroll.scroll(pane.0, documentView: pane.1, toOffset: target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let first = read()
            let clip = editor.editorScrollView.contentView.bounds
            let clampedAtEnd = clip.maxY >= editor.editorView.frame.height - 1
            if !clampedAtEnd { XCTAssertLessThanOrEqual(first, target, "\(fraction): read past the target") }
            XCTAssertLessThan(abs(target - first), 1_200, "\(fraction): read \(first) for target \(target)")
            XCTAssertTrue(SplitAnchorScroll.scroll(pane.0, documentView: pane.1, toOffset: first))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            // The fixed point is the visual row (≈110 columns in this window):
            // a read can name any character of the row at the clip top.
            XCTAssertLessThanOrEqual(abs(read() - first), 120, "\(fraction): second round trip moved the reader")
        }
    }

    /// T10 — after a jump, the top-offset read comes from the live viewport,
    /// never from a fragment left over from the previous position.
    @MainActor
    func test_T10_topOffsetRead_usesLiveViewport() throws {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let layoutManager = editor.editorView.textKit2LayoutManager
        let content = try XCTUnwrap(layoutManager.textContentManager)
        for fraction in [0.5, 0.75, 0.25] as [CGFloat] {
            editor.scrollToFraction(fraction)
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let viewport = try XCTUnwrap(layoutManager.textViewportLayoutController.viewportRange)
            let start = content.offset(from: content.documentRange.location, to: viewport.location)
            let end = content.offset(from: content.documentRange.location, to: viewport.endLocation)
            let read = try XCTUnwrap(SplitAnchorScroll.topVisibleOffset(in: editor.editorView,
                                                                        scrollView: editor.editorScrollView))
            XCTAssertTrue((start...end).contains(read), "\(fraction): read \(read) outside viewport \(start)-\(end)")
        }
    }

    /// T11 — the carry maps through the heading anchors when they describe
    /// both texts, and proportionally by length when they do not.
    func test_T11_toggleCarry_mapsByAnchorsElseByLength() {
        let map = SplitAnchorMap(anchors: [.init(sourceOffset: 1_000, previewOffset: 400)],
                                 sourceLength: 2_000, previewLength: 1_000)
        let toPreview = ExclusiveToggleScroll.Anchor(offset: 1_000, length: 2_000, enteringSource: false)
        XCTAssertEqual(ExclusiveToggleScroll.target(for: toPreview, incomingLength: 1_000, anchors: map), 400)
        let toSource = ExclusiveToggleScroll.Anchor(offset: 400, length: 1_000, enteringSource: true)
        XCTAssertEqual(ExclusiveToggleScroll.target(for: toSource, incomingLength: 2_000, anchors: map), 1_000)
        // The preview text changed since the table was built: proportional.
        XCTAssertEqual(ExclusiveToggleScroll.target(for: toPreview, incomingLength: 1_200, anchors: map), 600)
        XCTAssertEqual(ExclusiveToggleScroll.target(for: toPreview, incomingLength: 1_000, anchors: nil), 500)
    }

    /// T12 — the large-file PREVIEW (an EditorTextView fed through
    /// `EditorTextView.loadAttributedContent`) places a character as exactly as the source editor:
    /// without its own geometry a character placed at 60 % of `8mb-mixed.md`
    /// showed the text at 73 % (headless, 2026-10-21).
    @MainActor
    func test_T12_previewSide_offsetRoundTrip_isStable() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let scrollView = EditorTextView.scrollableTextView()
        let textView = try XCTUnwrap(scrollView.documentView as? EditorTextView)
        textView.isHorizontallyResizable = false
        window.contentView = scrollView
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        var parts: [String] = []
        for i in 0..<600 {
            let para = String(repeating: "Lorem ipsum dolor sit amet, consectetur adipiscing elit. ",
                              count: 1 + (i * 7919) % 13)
            parts.append("Heading \(i)\n\n\(para)\n\nitem a\nitem b\n")
        }
        let content = NSAttributedString(string: parts.joined(separator: "\n"),
                                         attributes: [.font: NSFont.systemFont(ofSize: 14)])
        textView.loadAttributedContent(content)
        scrollView.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(5)
        while textView.stableGeometry?.documentHeight == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        XCTAssertNotNil(textView.stableGeometry?.documentHeight, "the preview must get a stable geometry")
        func read() -> Int { SplitAnchorScroll.topVisibleOffset(in: textView, scrollView: scrollView) ?? -1 }
        let length = content.length
        for fraction in [0.28, 0.5, 0.6, 0.75] {
            let target = Int(Double(length) * fraction)
            XCTAssertTrue(SplitAnchorScroll.scroll(scrollView, documentView: textView, toOffset: target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            let first = read()
            XCTAssertLessThan(abs(target - first), 1_200, "\(fraction): read \(first) for target \(target)")
            XCTAssertTrue(SplitAnchorScroll.scroll(scrollView, documentView: textView, toOffset: first))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertLessThanOrEqual(abs(read() - first), 120, "\(fraction): second round trip moved the reader")
        }
    }

    /// T13 — after a zoom, the rebuilt height model installs while the reader
    /// keeps scrolling (it waited for 150 ms of idle and starved: the frame kept
    /// the old wrap's height, 84 % of the text at 16.9 pt — "the bar ends at
    /// 75–80 %", 6.1 report), and the scroll stays continuous across it.
    @MainActor
    func test_T13_zoomDuringContinuousScroll_installsModelWithoutThrowingTheReader() throws {
        let (window, editor, length) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let geometry = try XCTUnwrap(editor.scrollGeometry)
        let columnsBefore = try XCTUnwrap(geometry.model?.columns)
        editor.scrollToFraction(0.5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        editor.setFont(NSFont.monospacedSystemFont(ofSize: 20, weight: .regular))
        var tops: [Int] = []
        for _ in 0..<90 {  // ~1.1 s of wheel, never idle for 150 ms
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                wheel1: -3, wheel2: 0, wheel3: 0)!
            editor.editorScrollView.scrollWheel(with: NSEvent(cgEvent: event)!)
            RunLoop.main.run(until: Date().addingTimeInterval(0.012))
            tops.append(topChar(editor))
        }
        // The zoom itself re-lays the text (a jump 6.1 already has, first ticks).
        // After that the reader must never end up displaced: a jump is allowed
        // only as a one-frame flash that is undone within two ticks.
        let limit = length / 50
        var worstJump = 0, i = 3
        while i < tops.count - 2 {
            defer { i += 1 }
            guard tops[i] >= 0, tops[i + 1] >= 0, tops[i + 2] >= 0,
                  abs(tops[i + 1] - tops[i]) >= limit else { continue }
            worstJump = max(worstJump, abs(tops[i + 2] - tops[i]))  // not undone → displaced
            i += 1  // the undo of a flash is not a second jump
        }
        let columnsAfter = try XCTUnwrap(geometry.model?.columns)
        XCTAssertLessThan(columnsAfter, columnsBefore, "the 20 pt model must be installed during the scroll")
        XCTAssertEqual(editor.editorView.frame.height, try XCTUnwrap(geometry.documentHeight), accuracy: 1,
                       "the frame must follow the installed model")
        XCTAssertLessThan(worstJump, limit, "the reader was displaced by \(worstJump) chars")
    }
}
