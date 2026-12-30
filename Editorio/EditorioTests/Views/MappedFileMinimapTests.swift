//
//  MappedFileMinimapTests.swift
//  EditorioTests
//
//  A file over 50 MB shows its own lines in the minimap, and the minimap goes
//  to every line of it. Until 7.3 the strip was empty and moved inside the
//  loaded part only.
//

import XCTest
@testable import Editorio

final class MappedFileMinimapTests: XCTestCase {
    private static let lineCount = 700_000
    private var url: URL!
    private var savedSettings: EditorioSettings!
    private var workspace: WorkspaceController!
    private var container: ContentContainerViewController!
    private var window: NSWindow!

    override func setUpWithError() throws {
        try super.setUpWithError()
        savedSettings = SettingsStore.shared.current
        try SettingsStore.shared.update { $0.minimapVisible = true }
        // Line k (0-based) reads "M<k>…", 80 bytes: 53 MB.
        url = FileManager.default.temporaryDirectory.appendingPathComponent("mapped-minimap-\(UUID().uuidString).md")
        var bytes = Data(capacity: Self.lineCount * 80)
        let rest = String(repeating: "x", count: 70) + "\n"
        for line in 0..<Self.lineCount { bytes.append(contentsOf: String(format: "M%07d ", line).utf8); bytes.append(contentsOf: rest.utf8) }
        try bytes.write(to: url)
        workspace = WorkspaceController()
        container = ContentContainerViewController()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 700), styleMask: [.titled],
                          backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
    }

    override func tearDown() {
        window.contentView = nil
        (window, container, workspace) = (nil, nil, nil)
        try? SettingsStore.shared.update { $0 = savedSettings }
        try? FileManager.default.removeItem(at: url)
        super.tearDown()
    }

    @discardableResult
    private func wait(_ timeout: TimeInterval = 10, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        return condition()
    }

    /// Lines that start with "M<k>", with `rest(k)` after it.
    private func replaceFile(lines: Int, encoding: String.Encoding = .utf8, rest: (Int) -> String) throws {
        var text = encoding == .utf8 ? "" : "\u{FEFF}"
        for line in 0..<lines { text += String(format: "M%07d ", line) + rest(line) + "\n" }
        try XCTUnwrap(text.data(using: encoding)).write(to: url)
    }

    private func openFile() throws -> (minimap: EditorMinimapView, source: SourceViewController) {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        doc.preferredDisplayMode = .source
        XCTAssertTrue(doc.isMemoryMappedMode, "precondition: over 50 MB")
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertTrue(wait { source.windowedDocument === doc && source.largeFileEditor?.contentLineIndex != nil },
                      "precondition: the first part is loaded")
        let minimap = try XCTUnwrap(container.editorMinimap)
        XCTAssertTrue(wait(60) { _ = minimap.canvas(); return minimap.geometry?.isScrollable == true }, "precondition: the strip has the file")
        return (minimap, source)
    }

    /// The number in the line at the top of the view.
    private func topLine(_ source: SourceViewController) -> Int? {
        guard let editor = source.largeFileEditor,
              let offset = SplitAnchorScroll.topVisibleOffset(in: editor.editorView, scrollView: editor.editorScrollView, exact: true)
        else { return nil }
        let text = editor.editorView.string as NSString
        guard offset < text.length else { return nil }
        let feed = text.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: offset))
        let start = feed.location == NSNotFound ? 0 : NSMaxRange(feed)
        return Int(text.substring(with: NSRange(location: start, length: min(8, text.length - start))).drop { $0 != "M" }.dropFirst())
    }

    /// The row at the top, as the minimap has it. Each line of the file is one row.
    private func topRow(_ minimap: EditorMinimapView) -> Int {
        _ = minimap.canvas()
        return minimap.geometry.map { Int(($0.viewportTop / $0.lineHeight).rounded()) } ?? -1
    }

    func test_minimap_coversTheWholeFile() throws {
        let (minimap, _) = try openFile()
        let shown = try XCTUnwrap(minimap.geometry)
        XCTAssertEqual(shown.documentHeight / shown.lineHeight, CGFloat(Self.lineCount + 1), "a row for each line")
        XCTAssertEqual(shown.boxHeight, shown.viewportHeight * 2 / shown.lineHeight)
    }

    func test_drag_goesToEveryPartOfTheFile() throws {
        let (minimap, source) = try openFile()
        minimap.press(at: 5)
        for part in [0.5, 0.9, 0.2, 0.52] {
            minimap.drag(to: 5 + (minimap.bounds.height - minimap.geometry!.boxHeight) * part)
            let line = part * Double(Self.lineCount)
            XCTAssertTrue(wait { source.mappedScrollTarget == nil && abs(Double(topLine(source) ?? -1) - line) < 100 },
                          "at \(part) the top line is \(topLine(source) ?? -1), wanted \(Int(line))")
            XCTAssertEqual(topRow(minimap), topLine(source), "the minimap shows the place of the text")
            let shown = try XCTUnwrap(minimap.geometry)
            XCTAssertEqual(shown.viewportTop / shown.lineHeight, part * (shown.documentHeight - shown.viewportHeight) / shown.lineHeight, accuracy: 0.1,
                           "a drag stops inside a row too")
        }
        minimap.release()
    }

    func test_press_centresTheRow() throws {
        let (minimap, source) = try openFile()
        for y: CGFloat in [300, 303, 420] {
            let shown = try XCTUnwrap(minimap.geometry)
            let wanted = shown.top(centring: (shown.documentY(atStripY: y) / shown.lineHeight).rounded(.down) * shown.lineHeight + shown.lineHeight / 2)
            minimap.press(at: y)
            minimap.release()
            _ = minimap.canvas()
            XCTAssertEqual(try XCTUnwrap(minimap.geometry).viewportTop, wanted, accuracy: 0.01, "at \(y), before the text is there")
            XCTAssertTrue(wait { source.mappedScrollTarget == nil })
            wait(0.3) { false }
            _ = minimap.canvas()
            XCTAssertEqual(try XCTUnwrap(minimap.geometry).viewportTop, wanted, accuracy: 1, "at \(y)")
        }
    }

    /// For a moment after a jump the view can have no text at its top. The app then guessed the line from
    /// the scroll position, thousands of lines off, and loaded the part of the file around the guess.
    func test_viewWithoutTextAtItsTop_loadsNoOtherPart() throws {
        let (minimap, source) = try openFile()
        minimap.press(at: 300)
        minimap.release()
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) != nil }, "precondition")
        wait(1.2) { !source.windowJustLoaded }
        let line = topLine(source), part = source.windowedLoadedRange
        let editor = try XCTUnwrap(source.largeFileEditor), clip = editor.editorScrollView.contentView, place = clip.bounds.origin
        clip.setBoundsOrigin(NSPoint(x: place.x, y: place.y + 6_000))
        XCTAssertNil(source.topMappedLine, "precondition: nothing is laid out there")
        editor.onScrollChange?(0.95, 0.01)
        clip.setBoundsOrigin(place)
        wait(1.5) { source.windowedLoadedRange != part }
        XCTAssertEqual(source.windowedLoadedRange, part)
        XCTAssertEqual(topLine(source), line)
    }

    /// The same when nothing moves the view again: the text at its place is laid out and read.
    func test_viewWithoutTextAtItsTop_isLaidOut() throws {
        let (_, source) = try openFile()
        wait(1.2) { !source.windowJustLoaded }
        let part = source.windowedLoadedRange, editor = try XCTUnwrap(source.largeFileEditor)
        editor.editorScrollView.contentView.setBoundsOrigin(NSPoint(x: 0, y: 300_000))
        XCTAssertNil(source.topMappedLine, "precondition: nothing is laid out there")
        editor.onScrollChange?(0.95, 0.01)
        XCTAssertTrue(wait(1.5) { source.topMappedLine != nil })
        XCTAssertEqual(source.windowedLoadedRange, part)
        XCTAssertTrue(wait(1.5) { source.slideRetry == nil }, "it asks no more once it has the line")
    }

    /// The move to the start of the file has a second step a second later.
    func test_pressAfterAMoveToTheStart_stays() throws {
        let (minimap, source) = try openFile()
        source.scrollMappedFile(toLine: 600_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 600_000 }, "precondition")
        source.largeFileEditor?.editorView.moveToBeginningOfDocument(nil)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 0 }, "precondition: the start")
        _ = minimap.canvas()
        minimap.press(at: 500)
        minimap.release()
        XCTAssertTrue(wait { source.mappedScrollTarget == nil })
        let line = topLine(source)
        XCTAssertGreaterThan(line ?? 0, 100)
        wait(1.5) { false }
        XCTAssertEqual(topLine(source), line)
    }

    func test_wheelAfterAMoveToTheStart_stays() throws {
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 600_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 600_000 }, "precondition")
        let editor = try XCTUnwrap(source.largeFileEditor)
        editor.editorView.moveToBeginningOfDocument(nil)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 0 }, "precondition: the start")
        let turn = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -150, wheel2: 0, wheel3: 0)
        editor.editorScrollView.scrollWheel(with: try XCTUnwrap(turn.flatMap(NSEvent.init(cgEvent:))))
        XCTAssertTrue(wait(1) { (topLine(source) ?? 0) > 3 }, "precondition: the wheel moves the text")
        wait(1.5) { false }
        XCTAssertGreaterThan(topLine(source) ?? 0, 3)
    }

    func test_drag_toTheEnds() throws {
        let (minimap, source) = try openFile()
        minimap.press(at: 5)
        minimap.drag(to: 10_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && (topLine(source) ?? 0) > Self.lineCount - 200 },
                      "the end: \(topLine(source) ?? -1)")
        minimap.drag(to: 0)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 0 }, "the top: \(topLine(source) ?? -1)")
        minimap.release()
    }

    /// The next part loads while the reader scrolls past the end of this one: the text stays in view.
    func test_scrollPastTheLoadedPart_keepsTheText() throws {
        let (minimap, source) = try openFile()
        let editor = try XCTUnwrap(source.largeFileEditor)
        let index = try XCTUnwrap(editor.contentLineIndex)
        XCTAssertTrue(wait { MainActor.assumeIsolated { editor.scrollGeometry?.documentHeight != nil } && !source.windowJustLoaded })
        let before = try XCTUnwrap(source.windowedLoadedRange)
        let line = before.upperBound - 3_000
        SplitAnchorScroll.scroll(editor.editorScrollView, documentView: editor.editorView,
                                 toOffset: try XCTUnwrap(index.startOffset(forLine: line)))
        editor.republishScrollPosition()
        XCTAssertTrue(wait { source.windowedLoadedRange != before }, "the next part loads")
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && abs((topLine(source) ?? -1) - line) < 3 },
                      "the top line was \(line) and is \(topLine(source) ?? -1)")
        XCTAssertEqual(topRow(minimap), topLine(source))
    }

    /// A jump that waits for its part of the file ends with a switch to another file.
    func test_tabSwitchDuringAJump_leavesTheOtherFileAlone() throws {
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 600_000)
        XCTAssertNotNil(source.mappedScrollTarget, "precondition: the jump waits for its part")
        let (_, sameSource) = try openFile()
        XCTAssertTrue(sameSource === source)
        XCTAssertNil(source.mappedScrollTarget)
        XCTAssertFalse(wait(2) { source.windowedLoadedRange?.lowerBound != 0 }, "the jump of the first tab moved the second")
        XCTAssertEqual(topLine(source), 0)
        source.scrollMappedFile(toLine: 300_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 300_000 }, "\(topLine(source) ?? -1)")
    }

    /// A jump made while a scroll loads the next part wins.
    func test_jumpDuringAScrollLoad_wins() throws {
        let (_, source) = try openFile()
        source.loadWindow(around: 60_000, keeping: 47_000)
        source.jumpTo(line: 500_001)
        XCTAssertTrue(wait { source.windowedLoadedRange?.contains(500_000) == true })
        XCTAssertFalse(wait(1.5) { source.windowedLoadedRange?.contains(500_000) == false }, "pulled back to the scroll's line")
    }

    /// A log with progress output: a lone CR ends a line for the editor, not for the file.
    /// The place kept during a scroll was then past the end of the file, and the app stopped.
    @MainActor
    func test_loneCRs_keepThePlace() throws {
        let part = String(repeating: "x", count: 180) + "\r"
        try replaceFile(lines: 60_000) { _ in String(repeating: part, count: 5) }
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 30_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 30_000 }, "a drag: \(topLine(source) ?? -1)")
        // Once the document height is known, a jump takes another way. TextKit's estimate puts the line at a
        // fraction of a point here, and the view stops at the full point above it.
        XCTAssertTrue(wait(60) { source.largeFileEditor?.scrollGeometry?.documentHeight != nil })
        for line in [20_000, 30_000, 20_000, 30_000] {
            source.scrollMappedFile(toLine: line)
            XCTAssertTrue(wait { source.mappedScrollTarget == nil }, "a jump to \(line)")
            XCTAssertEqual(topLine(source), line, "a jump with a known height")
        }
        source.loadWindow(around: 40_000, keeping: 30_000)
        XCTAssertTrue(wait(60) { !source.isWindowSliding && source.mappedScrollTarget == nil })
        XCTAssertEqual(topLine(source), 30_000, "a load during a scroll")
        XCTAssertEqual(source.topMappedLine(atOffset: Int.max), try XCTUnwrap(source.windowedLoadedRange).upperBound - 1)
    }

    /// Long lines above the reader and short ones below: the scroll fraction is far from the line.
    @MainActor
    func test_unevenLines_loadOnce() throws {
        let long = String(repeating: "word ", count: 420)
        try replaceFile(lines: 90_000) { $0 < 26_000 ? long : "short" }
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 25_900)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 25_900 }, "\(topLine(source) ?? -1)")
        var loads = 0
        let countLoads = { if source.isWindowSliding { loads += 1 } }
        // On a slow machine the document height comes seconds after the jump.
        XCTAssertTrue(wait(60) { countLoads(); return source.largeFileEditor?.scrollGeometry?.documentHeight != nil })
        XCTAssertFalse(wait(4) { countLoads(); return loads > 0 }, "loads with no input")
        XCTAssertEqual(topLine(source), 25_900)
    }

    func test_utf16_dragShowsTheLine() throws {
        for encoding in [String.Encoding.utf16LittleEndian, .utf16BigEndian] {
            try replaceFile(lines: 160_000, encoding: encoding) { _ in String(repeating: "ਅ", count: 180) }  // U+0A05
            let (_, source) = try openFile()
            source.scrollMappedFile(toLine: 100_000)
            XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 100_000 },
                          "\(encoding): \(topLine(source) ?? -1), target \(source.mappedScrollTarget ?? -1)")
        }
    }

    func test_switchToASmallFile_showsItsRows() throws {
        let (minimap, source) = try openFile()
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.applyReplaceAll("one\ntwo\nthree")
        doc.preferredDisplayMode = .source
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        XCTAssertNil(source.largeFileEditor, "precondition: the small editor")
        _ = minimap.canvas()
        let shown = try XCTUnwrap(minimap.geometry)
        XCTAssertEqual(shown.documentHeight / shown.lineHeight, 3)
    }

    /// A part that loads for a file in the background never lands in the document in front.
    func test_switchToADocumentInMemoryDuringALoad_keepsItsText() throws {
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 600_000)
        let text = String(repeating: "in memory\n", count: 30_000)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.applyReplaceAll(text)
        doc.preferredDisplayMode = .source
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        XCTAssertTrue(wait { source.windowedDocument == nil }, "precondition: the switch")
        XCTAssertFalse(wait(2) { source.windowedLoadedRange != nil })
        XCTAssertEqual(source.largeFileEditor?.editorView.string, text)
    }

    /// Go to Line checks for a second that the caret's row is in view, and puts a row that is cut in the
    /// middle. The row stands at the top edge, at a fraction of a point.
    @MainActor
    func test_goToLine_leavesTheLineAtTheTop() throws {
        let part = String(repeating: "x", count: 180) + "\r"
        try replaceFile(lines: 60_000) { _ in String(repeating: part, count: 5) }
        let (_, source) = try openFile()
        XCTAssertTrue(wait(60) { source.largeFileEditor?.scrollGeometry?.documentHeight != nil })
        for line in [20_000, 30_000, 25_000] {
            source.jumpTo(line: line + 1)  // counts from 1
            XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == line }, "\(topLine(source) ?? -1)")
            XCTAssertFalse(wait(2.5) { topLine(source) != line }, "moved to \(topLine(source) ?? -1)")
        }
    }

    func test_dragDuringGoToLine_wins() throws {
        let (_, source) = try openFile()
        source.jumpTo(line: 200_001)
        source.scrollMappedFile(toLine: 500_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 500_000 }, "\(topLine(source) ?? -1)")
        XCTAssertFalse(wait(1.5) { topLine(source) != 500_000 }, "pulled back to \(topLine(source) ?? -1)")
    }
}
