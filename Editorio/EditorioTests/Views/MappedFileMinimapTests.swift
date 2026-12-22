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
        XCTAssertTrue(wait { minimap.isScrollable && minimap.currentViewportFraction > 0 }, "precondition: the strip has the file")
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

    private func mouse(_ type: NSEvent.EventType, y: CGFloat, in minimap: EditorMinimapView) throws -> NSEvent {
        try XCTUnwrap(NSEvent.mouseEvent(with: type, location: minimap.convert(NSPoint(x: 50, y: y), to: nil), modifierFlags: [],
                                         timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                         clickCount: 1, pressure: 1))
    }

    func test_minimap_coversTheWholeFile() throws {
        let (minimap, _) = try openFile()
        // A slider for some tens of lines among 700 000: the placeholder's slider filled the strip.
        XCTAssertTrue(wait { minimap.currentViewportFraction > 0 && minimap.currentViewportFraction < 0.001 },
                      "the slider covers \(minimap.currentViewportFraction) of the file")
        XCTAssertEqual(minimap.lastRenderMode, .granular)
    }

    func test_drag_goesToEveryPartOfTheFile() throws {
        let (minimap, source) = try openFile()
        let height = minimap.bounds.height
        for part in [0.5, 0.9, 0.2, 0.52] {
            minimap.mouseDown(with: try mouse(.leftMouseDown, y: height * part, in: minimap))
            let wanted = minimap.currentScrollFraction
            minimap.mouseUp(with: try mouse(.leftMouseUp, y: height * part, in: minimap))
            let line = Double(wanted) * Double(Self.lineCount)
            XCTAssertTrue(wait { source.mappedScrollTarget == nil && abs(Double(topLine(source) ?? -1) - line) < 100 },
                          "at \(part) the top line is \(topLine(source) ?? -1), wanted \(Int(line))")
            XCTAssertEqual(minimap.currentScrollFraction, wanted, accuracy: 0.001, "the slider stays where the drag left it")
        }
    }

    func test_drag_toTheEnds() throws {
        let (minimap, source) = try openFile()
        minimap.mouseDown(with: try mouse(.leftMouseDown, y: minimap.bounds.height - 1, in: minimap))
        minimap.mouseUp(with: try mouse(.leftMouseUp, y: minimap.bounds.height - 1, in: minimap))
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && (topLine(source) ?? 0) > Self.lineCount - 200 },
                      "the end: \(topLine(source) ?? -1)")
        minimap.mouseDown(with: try mouse(.leftMouseDown, y: 1, in: minimap))
        minimap.mouseUp(with: try mouse(.leftMouseUp, y: 1, in: minimap))
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 0 }, "the top: \(topLine(source) ?? -1)")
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
        XCTAssertEqual(minimap.currentScrollFraction, CGFloat(line) / CGFloat(Self.lineCount), accuracy: 0.001)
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
    func test_loneCRs_keepThePlace() throws {
        let part = String(repeating: "x", count: 180) + "\r"
        try replaceFile(lines: 60_000) { _ in String(repeating: part, count: 5) }
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 30_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 30_000 }, "a drag: \(topLine(source) ?? -1)")
        source.loadWindow(around: 40_000, keeping: 30_000)
        XCTAssertTrue(wait { !source.isWindowSliding && source.mappedScrollTarget == nil })
        XCTAssertEqual(topLine(source), 30_000, "a load during a scroll")
        XCTAssertEqual(source.topMappedLine(atOffset: Int.max), try XCTUnwrap(source.windowedLoadedRange).upperBound - 1)
    }

    /// Long lines above the reader and short ones below: the scroll fraction is far from the line.
    func test_unevenLines_loadOnce() throws {
        let long = String(repeating: "word ", count: 420)
        try replaceFile(lines: 90_000) { $0 < 26_000 ? long : "short" }
        let (_, source) = try openFile()
        source.scrollMappedFile(toLine: 25_900)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 25_900 }, "\(topLine(source) ?? -1)")
        var loads = 0
        XCTAssertFalse(wait(4) { if source.isWindowSliding { loads += 1 }; return loads > 0 }, "loads with no input")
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

    func test_dragDuringGoToLine_wins() throws {
        let (_, source) = try openFile()
        source.jumpTo(line: 200_001)
        source.scrollMappedFile(toLine: 500_000)
        XCTAssertTrue(wait { source.mappedScrollTarget == nil && topLine(source) == 500_000 }, "\(topLine(source) ?? -1)")
        XCTAssertFalse(wait(1.5) { topLine(source) != 500_000 }, "pulled back to \(topLine(source) ?? -1)")
    }

    func test_classes_areThoseOfADocumentInMemory() {
        let text = "# Title\n\nbody **bold**\n```swift\n# not a heading\n- not a list\n```\n- item\n> quote\n  ~~~\ncode\n~~~\n[a](b)"
        let data = Data(text.utf8)
        var starts = [0]
        for (index, byte) in data.enumerated() where byte == 0x0A { starts.append(index + 1) }
        let mapped = MappedMinimapContent(data: data, lineStarts: starts)
        let whole = MinimapContentScan.scan(text).lineClasses
        XCTAssertEqual(mapped.lineClasses(in: 0..<starts.count), whole)
        for start in 1..<starts.count {
            XCTAssertEqual(mapped.lineClasses(in: start..<starts.count), Array(whole[start...]), "from line \(start)")
        }
    }
}
