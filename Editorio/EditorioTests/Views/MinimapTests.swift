//
//  MinimapTests.swift
//  EditorioTests
//
//  The minimap beside a real editor and a real preview: what it draws, where it goes, and that its
//  size stays the same while the text scrolls.
//

import XCTest
@testable import Editorio

@MainActor
final class MinimapTests: XCTestCase {
    private var savedSettings: EditorioSettings!
    private var workspace: WorkspaceController!
    private var container: ContentContainerViewController!
    private var window: NSWindow!

    override func setUp() async throws {
        savedSettings = SettingsStore.shared.current
        try SettingsStore.shared.update { $0.minimapVisible = true; $0.sideBySideEnabled = false }
        workspace = WorkspaceController()
        container = ContentContainerViewController()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
    }

    override func tearDown() async throws {
        window.contentView = nil
        (window, container, workspace) = (nil, nil, nil)
        try? SettingsStore.shared.update { $0 = savedSettings }
    }

    @discardableResult
    private func wait(_ timeout: TimeInterval = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        return condition()
    }

    private func open(_ text: String, _ mode: TabDisplayMode = .source) throws -> EditorMinimapView {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        doc.preferredDisplayMode = mode
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        container.view.layoutSubtreeIfNeeded()
        if mode == .preview {
            // The window controller hands the render on in the app.
            XCTAssertTrue(wait(60) { doc.renderedContent != nil }, "precondition: the preview is rendered")
            container.updatePreviewContent(try XCTUnwrap(doc.renderedContent), rawMarkdown: text)
        }
        let minimap = try XCTUnwrap(container.editorMinimap)
        XCTAssertTrue(wait { _ = minimap.canvas(); return minimap.geometry != nil }, "precondition: the strip has the text")
        wait(0.4) { false }
        _ = minimap.canvas()
        return minimap
    }

    /// About 2 MB: headings, lists, code, tables, and paragraphs from one row to many.
    private static let large = (0..<4_000).map { section in
        "## Section \(section)\n\n" + String(repeating: "Some words of a paragraph that wraps. ", count: 1 + section * 7 % 23)
            + "\n\n- item\n- item two\n\n```swift\nlet value = \(section)\n```\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n"
    }.joined()

    /// The preview renders a longer text for seconds in a debug build.
    private static let half = String(large.prefix(300_000))

    private func isBlank(_ canvas: MinimapCanvas, row: Int) -> Bool {
        let first = canvas.color(x: canvas.width - 1, y: row)
        return (0..<canvas.width).allSatisfy { canvas.color(x: $0, y: row) == first }
    }

    // MARK: - What it draws

    func test_eachRowIsTwoPixelsHigh_andStartsAtTheLeft() throws {
        let minimap = try open("MMMM\n\nMM\n")
        let canvas = minimap.canvas(), pixels = Int(2 * (window.backingScaleFactor))
        XCTAssertFalse(isBlank(canvas, row: 0))
        XCTAssertTrue((pixels..<(2 * pixels)).allSatisfy { isBlank(canvas, row: $0) }, "the empty line")
        XCTAssertFalse(isBlank(canvas, row: 2 * pixels))
        XCTAssertTrue((3 * pixels..<canvas.height).allSatisfy { isBlank(canvas, row: $0) }, "nothing below the text")
        XCTAssertNotEqual(canvas.color(x: 0, y: 0), canvas.color(x: canvas.width - 1, y: 0))
    }

    func test_background_isThatOfTheEditor() throws {
        let canvas = try open("text\n").canvas()
        XCTAssertEqual(canvas.color(x: canvas.width - 1, y: canvas.height - 1), MinimapColor(ThemeManager.shared.currentTheme.backgroundColor))
    }

    func test_selection_fillsItsRows() throws {
        let minimap = try open("one\ntwo\nthree\n")
        let before = minimap.canvas()
        container.sourceViewController!.textView.setSelectedRange(NSRange(location: 0, length: 6))
        let canvas = minimap.canvas(), pixels = Int(2 * window.backingScaleFactor), right = canvas.width - 1
        XCTAssertNotEqual(canvas.color(x: right, y: 0), before.color(x: right, y: 0), "the first row with its line end")
        XCTAssertEqual(canvas.color(x: right, y: pixels), before.color(x: right, y: pixels), "the second row in part")
        XCTAssertNotEqual(canvas.color(x: 0, y: pixels), before.color(x: 0, y: pixels))
    }

    func test_searchHits_areMarked() throws {
        let minimap = try open("one\ntwo\nthree\n")
        let before = minimap.canvas(), pixels = Int(2 * window.backingScaleFactor)
        container.findMatches = [NSRange(location: 4, length: 3)]
        let canvas = minimap.canvas()
        XCTAssertNotEqual(canvas.color(x: 0, y: pixels), before.color(x: 0, y: pixels), "the row with the hit")
        XCTAssertEqual(canvas.color(x: 0, y: 0), before.color(x: 0, y: 0), "the row above")
        XCTAssertEqual(canvas.color(x: canvas.width - 1, y: pixels), before.color(x: canvas.width - 1, y: pixels), "right of the hit")
    }

    /// The strip has the colours of the text beside it, in both panes.
    func test_colors_areThoseOfTheText() throws {
        for mode in [TabDisplayMode.source, .preview] {
            let minimap = try open("text\n\n```swift\n// " + String(repeating: "comment ", count: 6) + "\n```\n\n[a link that is long enough to see](https://example.org)\n", mode)
            var colors: Set<UInt32> = []
            XCTAssertTrue(wait(5) {
                let canvas = minimap.canvas()
                for y in 0..<min(60, canvas.height) {
                    for x in 0..<canvas.width {
                        let color = canvas.color(x: x, y: y)
                        if max(color.red, color.green, color.blue) > min(color.red, color.green, color.blue) + 24 { colors.insert(color.red << 16 | color.green << 8 | color.blue) }
                    }
                }
                return !colors.isEmpty
            }, "\(mode): a colour of the text")
        }
    }

    func test_typing_showsAtOnce() throws {
        let minimap = try open("one\n")
        let row = Int(2 * window.backingScaleFactor)
        XCTAssertTrue(isBlank(minimap.canvas(), row: row))
        container.sourceViewController!.textView.insertText("new", replacementRange: NSRange(location: 4, length: 0))
        XCTAssertFalse(isBlank(minimap.canvas(), row: row))
    }

    /// AppKit's layout never ends when the bars of the quotes need more width than there is.
    func test_deepQuotes_haveRows() {
        for (width, margin): (CGFloat, CGFloat) in [(572, 0), (200, 0), (30, 0), (572, 24), (200, 24)] {
            let text = NSMutableAttributedString(string: "deep\n", attributes: [.font: NSFont.systemFont(ofSize: 13)])
            for _ in 0..<60 {
                let level = NSMutableAttributedString(string: "level\n", attributes: [.font: NSFont.systemFont(ofSize: 13)])
                level.append(text)
                text.setAttributedString(QuoteBar.applied(to: level, color: .gray))
                // A quote in a list has a margin.
                (text.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.first?
                    .setWidth(margin, type: .absoluteValueType, for: .margin, edge: .minX)
            }
            let done = expectation(description: "the rows at \(width), margin \(margin)")
            DispatchQueue.global().async {
                XCTAssertGreaterThan(PreviewRows.build(text, width: width, padding: 5, usesTextKit2: false).rows.count, 60)
                done.fulfill()
            }
            wait(for: [done], timeout: 20)
        }
    }

    /// Each step of a resize gives the text a new width; only the last one is laid out.
    func test_resize_laysThePreviewOutOnce() throws {
        let minimap = try open(String(Self.large.prefix(20_000)), .preview)
        let source = try XCTUnwrap(container.previewViewController?.minimapSource)
        let builds = source.buildCount, before = try XCTUnwrap(minimap.geometry).documentHeight
        for step in 1...20 {
            window.setContentSize(NSSize(width: 1000 - CGFloat(step) * 20, height: 700))
            container.view.layoutSubtreeIfNeeded()
            _ = minimap.canvas()
        }
        XCTAssertTrue(wait { _ = minimap.canvas(); return minimap.geometry.map { $0.documentHeight > before } == true }, "the rows of the new width")
        XCTAssertLessThanOrEqual(source.buildCount - builds, 2)
    }

    /// The editor keeps the text and the colours of a code file for the next time it is on show.
    func test_tabSwitch_showsTheRowsOfTheTabInFront() throws {
        let tabs = [2, 7].map { lines -> MarkdownDocument in
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.setDocumentKind(.code(language: "swift"))
            doc.applyReplaceAll(Array(repeating: "let a = 1", count: lines).joined(separator: "\n"))
            workspace.open(doc)
            return doc
        }
        for tab in [0, 1, 0, 1] {
            container.applyDocument(tabs[tab])
            container.view.layoutSubtreeIfNeeded()
            let minimap = try XCTUnwrap(container.editorMinimap)
            _ = minimap.canvas()
            let shown = try XCTUnwrap(minimap.geometry)
            XCTAssertEqual(shown.documentHeight / shown.lineHeight, [2, 7][tab], "tab \(tab)")
        }
    }

    // MARK: - The box

    func test_box_showsOnlyUnderThePointer() throws {
        let minimap = try open("text\n")
        let right = Int(minimap.bounds.width) / 2, plain = minimap.canvas().color(x: right, y: 20)
        minimap.setPointerInside(true)
        XCTAssertTrue(wait(1) { minimap.boxShare == 1 })
        XCTAssertNotEqual(minimap.canvas().color(x: right, y: 20), plain)
        minimap.setPointerInside(false)
        XCTAssertTrue(wait(1) { minimap.boxShare == 0 })
        XCTAssertEqual(minimap.canvas().color(x: right, y: 20), plain)
    }

    // MARK: - The size

    /// A reader's report: on files of about 2 MB the minimap changed its size at some point of a scroll.
    func test_size_staysTheSame_whileTheTextScrolls() throws {
        for mode in [TabDisplayMode.source, .preview] {
            let minimap = try open(mode == .source ? Self.large : Self.half, mode)
            XCTAssertTrue(wait { _ = minimap.canvas(); return (minimap.geometry?.contentHeight ?? 0) > 5_000 }, "\(mode)")
            let first = try XCTUnwrap(minimap.geometry), scroll = try XCTUnwrap(minimap.source?.scrollView)
            let text = try XCTUnwrap(scroll.documentView as? NSTextView), width = text.textContainer!.size.width
            var last: CGFloat = -1, lastLine = 0
            for step in 0..<150 {
                let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step < 100 ? (mode == .source ? -4_000 : -900) : -260, wheel2: 0, wheel3: 0)!
                scroll.scrollWheel(with: NSEvent(cgEvent: wheel)!)
                RunLoop.main.run(until: Date().addingTimeInterval(0.01))
                _ = minimap.canvas()
                let shown = try XCTUnwrap(minimap.geometry)
                XCTAssertEqual(shown.contentHeight, first.contentHeight, "\(mode), step \(step)")
                XCTAssertEqual(shown.boxHeight, first.boxHeight)
                XCTAssertEqual(text.textContainer!.size.width, width, "\(mode), step \(step): the text wraps anew")
                // TextKit may put the text itself back a little while it still guesses heights.
                let line = MinimapTopLine.read(text, clip: scroll.contentView.bounds)?.offset ?? lastLine
                if line >= lastLine {
                    XCTAssertGreaterThanOrEqual(shown.viewportTop, last - 1, "\(mode), step \(step): the text went down, the minimap up")
                }
                (last, lastLine) = (shown.viewportTop, line)
            }
            XCTAssertGreaterThan(last, 50_000, "\(mode): the text has scrolled")
        }
    }

    // MARK: - The mouse

    /// The clicked row comes to the middle of the pane, and the reader is where the minimap says.
    func test_press_showsTheRowInTheMiddle() throws {
        for mode in [TabDisplayMode.source, .preview] {
            let minimap = try open(mode == .source ? Self.large : Self.half, mode)
            XCTAssertTrue(wait { _ = minimap.canvas(); return (minimap.geometry?.contentHeight ?? 0) > 5_000 })
            for y: CGFloat in [300, 500, 620, 200] {
                let shown = try XCTUnwrap(minimap.geometry)
                let wanted = shown.top(centring: minimap.source!.rowMiddle(at: shown.documentY(atStripY: y)))
                minimap.press(at: y)
                minimap.release()
                XCTAssertTrue(wait(3) { _ = minimap.canvas(); return abs(minimap.geometry!.viewportTop - wanted) <= 2 * shown.lineHeight },
                              "\(mode) at \(y): \(minimap.geometry!.viewportTop), wanted \(wanted)")
            }
        }
    }

    /// Emoji make a row higher than the plain one. The strip still shows the exact place that the press asked for.
    func test_press_isExact_whereRowsAreHigher() throws {
        let minimap = try open(String(repeating: "Words and 😀 more words.\n", count: 8_000))
        for y: CGFloat in [300, 411] {
            let shown = try XCTUnwrap(minimap.geometry)
            let wanted = shown.top(centring: ((shown.documentY(atStripY: y) / shown.lineHeight).rounded(.down) + 0.5) * shown.lineHeight)
            minimap.press(at: y)
            minimap.release()
            wait(0.5) { false }
            _ = minimap.canvas()
            XCTAssertEqual(try XCTUnwrap(minimap.geometry).viewportTop, wanted, accuracy: 0.001, "at \(y)")
        }
    }

    func test_drag_movesTheTextWithTheBox_andNotOnAPress() throws {
        for (text, mode) in [(Self.large, TabDisplayMode.source), (Self.half, .preview), (String(Self.large.prefix(60_000)), .source)] {
            let minimap = try open(text, mode)
            XCTAssertTrue(wait { _ = minimap.canvas(); return (minimap.geometry?.contentHeight ?? 0) > 1_000 })
            minimap.press(at: 10)
            XCTAssertEqual(minimap.geometry?.viewportTop, 0)
            for y: CGFloat in [60, 250, 400, 330] {
                minimap.drag(to: y)
                XCTAssertTrue(wait(3) { _ = minimap.canvas(); return abs(minimap.geometry!.boxTop - (y - 10)) <= 2 },
                              "\(mode) at \(y): the box is at \(minimap.geometry!.boxTop)")
            }
            minimap.drag(to: 5_000)
            let shown = try XCTUnwrap(minimap.geometry), scroll = try XCTUnwrap(minimap.source?.scrollView)
            XCTAssertTrue(wait(3) { _ = minimap.canvas(); return minimap.geometry!.boxTop + shown.boxHeight >= minimap.bounds.height - 1 }, "the end")
            XCTAssertTrue(wait(3) { scroll.contentView.bounds.maxY >= scroll.documentView!.frame.height - 1 }, "\(mode): the text shows its end")
            minimap.drag(to: -100)
            minimap.release()
            XCTAssertTrue(wait(3) { _ = minimap.canvas(); return minimap.geometry!.viewportTop == 0 }, "the top")
        }
    }

    /// The text on screen follows, however fast the drag: a blank page is a lost reader.
    func test_fastDrag_alwaysEndsOnText() throws {
        for mode in [TabDisplayMode.source, .preview] {
            let minimap = try open(mode == .source ? Self.large : Self.half, mode)
            XCTAssertTrue(wait { _ = minimap.canvas(); return (minimap.geometry?.contentHeight ?? 0) > 5_000 })
            let scroll = try XCTUnwrap(minimap.source?.scrollView), text = try XCTUnwrap(scroll.documentView as? EditorTextView)
            let width = text.textContainer!.size.width
            for (round, goal) in [5_000, 300, 5_000, 40, 420, 5_000, 200, 610].enumerated() {
                let from = minimap.geometry!.boxTop + 5
                minimap.press(at: from)
                for step in 1...6 {
                    minimap.drag(to: from + (CGFloat(goal) - from) * CGFloat(step) / 6)
                    RunLoop.main.run(until: Date().addingTimeInterval(0.008))
                }
                minimap.release()
                let expected = min(CGFloat(goal) - 5, minimap.bounds.height - minimap.geometry!.boxHeight)
                wait(3) { _ = minimap.canvas(); return abs(minimap.geometry!.boxTop - expected) <= 2 && MinimapTopLine.read(text, clip: scroll.contentView.bounds) != nil }
                wait(0.2) { false }
                _ = minimap.canvas()
                XCTAssertEqual(text.textContainer!.size.width, width, "\(mode), drag \(round): the text wraps anew")
                XCTAssertNotNil(MinimapTopLine.read(text, clip: scroll.contentView.bounds), "\(mode), drag \(round) to \(goal): the page is blank")
                XCTAssertEqual(minimap.geometry!.boxTop, expected, accuracy: 2, "\(mode), drag \(round) to \(goal)")
            }
        }
    }

    // MARK: - The width

    func test_width_followsTheRule_inOnePaneAndInTwo() throws {
        let minimap = try open(Self.large)
        func check(_ minimap: EditorMinimapView, _ name: String) {
            container.view.layoutSubtreeIfNeeded()
            let source = minimap.source!
            XCTAssertGreaterThan(minimap.bounds.width, 20, name)
            XCTAssertEqual(minimap.bounds.width, MinimapGeometry.width(paneWidth: source.paneWidth + minimap.bounds.width, lineHeight: source.lineHeight), name)
        }
        check(minimap, "one pane")
        container.setSplitView(true)
        wait(0.3) { false }
        check(minimap, "the preview")
        check(try XCTUnwrap(container.splitSourceMinimapForVisibility), "the source")
        XCTAssertTrue(minimap.source === container.previewViewController?.minimapSource)
        container.setSplitView(false)
    }
}
