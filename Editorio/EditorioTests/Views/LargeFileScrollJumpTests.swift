//
//  LargeFileScrollJumpTests.swift
//  EditorioTests
//
//  Jumps into the large-file source editor that do not come from the minimap
//  (6.2 sweep, 2026-10-27, on Lovre's `test.md`, 15 MB):
//
//  1. The native scroller's knob (shown when the minimap is hidden). AppKit
//     writes the clip directly, TextKit 2 shows its ESTIMATE of the text at
//     that y, and the next wheel-up ticks "corrected" it by throwing the text
//     down by up to 1 M characters.
//  2. ⌘↓. EditorTextView relocates its viewport to TextKit's estimated end (4.9 %
//     below the model's end on `test.md`); the frame then took that end while
//     the reader stayed at the old bottom: ⌘↓ showed 95 % of the document.
//
//  Contract: the knob places exactly, as the minimap does; ⌘↓ shows the last
//  line; wheeling up from either never moves the text down.
//

import XCTest
import AppKit
@testable import Editorio

final class LargeFileScrollJumpTests: XCTestCase {

    private var window: NSWindow!
    private var editor: LargeFileEditorView!
    private var length = 0

    /// Prose paragraphs of varied length with headings — the shape of
    /// `test.md`, deterministic, about 6 MB.
    private static let document: String = {
        let words = ["the", "river", "Virginia", "evening", "gentleman", "and", "shadow", "of",
                     "Weyanoke", "minister", "said", "with", "a", "letter", "cavalier", "upon"]
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        var out = ""
        out.reserveCapacity(6_200_000)
        var chapter = 0
        while out.utf16.count < 6_000_000 {
            if next() % 40 == 0 { chapter += 1; out += "## CHAPTER \(chapter)\n\n" }
            let count = 8 + next() % 180
            out += (0..<count).map { _ in words[next() % words.count] }.joined(separator: " ")
            out += ".\n\n"
        }
        return out
    }()

    /// Built per test on the main actor, synchronously (an `async setUp`
    /// starves the geometry's main-queue install).
    @MainActor
    private func makeEditor(text: String = LargeFileScrollJumpTests.document) {
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 900),
                          styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 1100, height: 900))
        window.contentView = editor
        window.orderFront(nil)
        editor.syntaxHighlighter = SyntaxHighlighter()
        editor.highlightLanguage = "markdown"
        editor.setFont(EditorFontProvider.editorFont(size: 16.9))
        editor.setScrollBarHidden(false)  // the native scroller (minimap hidden)
        editor.editorScrollView.scrollerStyle = .legacy  // a knob that is always there to grab
        editor.setContent(text, document: nil as AnyObject?)
        length = (text as NSString).length
        editor.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(20)
        while editor.scrollGeometry?.documentHeight == nil, Date() < deadline { settle(0.05) }
        settle(1.5)
    }

    override func tearDown() {
        MainActor.assumeIsolated {
            window?.orderOut(nil)
            editor = nil
            window = nil
        }
        super.tearDown()
    }

    @MainActor
    private func settle(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    @MainActor
    private var clip: NSClipView { editor.editorScrollView.contentView }

    /// Modelled y of the first visible line minus the model y the knob's
    /// `fraction` stands for: 0 when the text shown is the text the knob
    /// position stands for.
    @MainActor
    private func landingError(fraction: CGFloat) -> CGFloat {
        guard let geometry = editor.scrollGeometry, let model = geometry.model,
              let top = SplitAnchorScroll.topVisibleOffset(in: editor.editorView, scrollView: editor.editorScrollView),
              let modelY = geometry.y(forOffset: top) else { return .greatestFiniteMagnitude }
        let maxScroll = CGFloat(model.totalRows) * geometry.rowHeight - clip.bounds.height
        return modelY - fraction * maxScroll
    }

    @MainActor
    private func topOffset() -> Int {
        SplitAnchorScroll.topVisibleOffset(in: editor.editorView, scrollView: editor.editorScrollView) ?? -1
    }

    /// A real knob drag: the mouse-down goes to the scroller, the drags and the
    /// mouse-up wait in the window's queue for the scroller's tracking loop —
    /// AppKit's own loop or ours, whichever the pane has.
    @MainActor
    private func dragKnob(to fraction: CGFloat) throws {
        let scroller = try XCTUnwrap(editor.editorScrollView.verticalScroller)
        let knob = scroller.rect(for: .knob), slot = scroller.rect(for: .knobSlot)
        XCTAssertGreaterThan(knob.height, 0, "the scroller must show a knob")
        let travel = slot.height - knob.height
        func point(_ y: CGFloat) -> NSPoint { scroller.convert(NSPoint(x: knob.midX, y: y), to: nil) }
        func event(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: point(y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                               pressure: type == .leftMouseUp ? 0 : 1)!
        }
        let startY = knob.midY
        // Flipped scroller: y grows downward, so the knob's top runs slot.minY…slot.minY+travel.
        let endTop = scroller.isFlipped ? slot.minY + fraction * travel : slot.maxY - knob.height - fraction * travel
        let endY = endTop + knob.height / 2
        for step in 1...30 {
            window.postEvent(event(.leftMouseDragged, startY + (endY - startY) * CGFloat(step) / 30), atStart: false)
        }
        window.postEvent(event(.leftMouseUp, endY), atStart: false)
        scroller.mouseDown(with: event(.leftMouseDown, startY))
        settle(0.5)
    }

    /// One mouse-wheel notch through NSScrollView's own handler.
    @MainActor
    private func wheel(up: Bool) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                            wheel1: up ? 3 : -3, wheel2: 0, wheel3: 0)!
        editor.editorScrollView.scrollWheel(with: NSEvent(cgEvent: event)!)
        settle(0.015)
    }

    /// Wheel up `ticks` times; the worst single tick that moved the text DOWN, in characters.
    @MainActor
    private func worstDownwardThrow(ticks: Int) -> (start: Int, end: Int, worst: Int) {
        let start = topOffset()
        var previous = start, worst = 0
        for _ in 0..<ticks {
            wheel(up: true)
            let now = topOffset()
            worst = max(worst, now - previous)
            previous = now
        }
        return (start, previous, worst)
    }

    @MainActor
    private func endState() -> String {
        let layoutManager = editor.editorView.textKit2LayoutManager
        let end = layoutManager.textContentManager.flatMap {
            layoutManager.textSegmentFrame(in: NSTextRange(location: $0.documentRange.endLocation), type: .standard) }
        let vp = layoutManager.textViewportLayoutController.viewportBounds
        return "clip \(Int(clip.bounds.minY))…\(Int(clip.bounds.maxY)) frame \(Int(editor.editorView.frame.height)) model \(Int(editor.scrollGeometry?.documentHeight ?? -1)) endRect \(end.map { "\(Int($0.minY))…\(Int($0.maxY))" } ?? "nil") viewportBounds \(Int(vp.minY))…\(Int(vp.maxY))"
    }

    /// Is the document's last line inside the visible clip?
    @MainActor
    private func lastLineVisible() -> Bool {
        let layoutManager = editor.editorView.textKit2LayoutManager
        guard let end = layoutManager.textContentManager?.documentRange.endLocation,
              let rect = layoutManager.textSegmentFrame(in: NSTextRange(location: end), type: .standard)
        else { return false }
        return clip.bounds.intersects(rect.insetBy(dx: 0, dy: 0.5)) && clip.bounds.maxY >= editor.editorView.frame.height - 0.5
    }

    /// T1 — after a knob drag the text shown is the text the knob stands for
    /// (within a screen), and wheeling up moves it up, never down.
    @MainActor
    func test_T1_knobDragThenWheelUp_landsAndMovesUpOnly() throws {
        makeEditor()
        for target in [0.5, 0.8] as [CGFloat] {
            try dragKnob(to: target)
            XCTAssertLessThanOrEqual(abs(landingError(fraction: target)), clip.bounds.height,
                                     "knob \(target): the text shown is \(Int(landingError(fraction: target))) pt from the knob's position")
            let run = worstDownwardThrow(ticks: 150)
            XCTAssertLessThan(run.end, run.start, "knob \(target): wheel up must move up")
            XCTAssertLessThan(run.worst, 400, "knob \(target): a wheel-up tick threw the text down by \(run.worst) chars")
        }
    }

    /// T5 — the placing scroller survives hiding the bar and both scroller styles.
    @MainActor
    func test_T5_placingScroller_survivesToggles() {
        makeEditor()
        for (hidden, style) in [(true, NSScroller.Style.overlay), (false, .overlay), (false, .legacy)] {
            editor.setScrollBarHidden(hidden)
            editor.editorScrollView.scrollerStyle = style
            XCTAssertTrue(editor.editorScrollView.verticalScroller is PlacingScroller,
                          "hidden \(hidden), style \(style.rawValue): the pane must keep the placing scroller")
        }
    }

    /// T2 — the knob at the bottom shows the last line, and wheeling up leaves it.
    @MainActor
    func test_T2_knobToBottom_showsTheEnd() throws {
        makeEditor()
        try dragKnob(to: 1.0)
        settle(0.5)
        XCTAssertTrue(lastLineVisible(), "knob at the bottom must show the last line (top at \(Double(topOffset()) / Double(length))) \(endState())")
        let run = worstDownwardThrow(ticks: 60)
        XCTAssertLessThan(run.end, run.start, "wheel up from the end must move up")
    }

    /// T3 — ⌘↓ shows the last line, ⌘↑ the first, and wheeling up from the end moves up only.
    @MainActor
    func test_T3_commandDownShowsTheEnd() {
        makeEditor()
        editor.editorView.moveToEndOfDocument(nil)
        settle(1.0)
        XCTAssertTrue(lastLineVisible(), "⌘↓ must show the last line (top at \(Double(topOffset()) / Double(length))) \(endState())")
        let run = worstDownwardThrow(ticks: 60)
        XCTAssertLessThan(run.end, run.start, "wheel up from the end must move up")
        XCTAssertLessThan(run.worst, 400, "a wheel-up tick threw the text down by \(run.worst) chars; start \(run.start) end \(run.end) of \(length)")
        editor.editorView.moveToBeginningOfDocument(nil)
        settle(1.0)
        XCTAssertEqual(topOffset(), 0, "⌘↑ must show the first line")
        editor.editorView.scrollToEndOfDocument(nil)  // the End key
        settle(1.0)
        XCTAssertTrue(lastLineVisible(), "End after ⌘↑ must show the last line \(endState())")
    }

    /// T6 — End and ⌘↑ alternated: every End shows the last line. (The second
    /// End once left nothing laid out: TextKit re-laid the end at its estimate
    /// and the recovery was skipped as a repeat.)
    @MainActor
    func test_T6_endAndTopAlternated_alwaysShowTheEnd() {
        makeEditor()
        for round in 1...3 {
            editor.editorView.scrollToEndOfDocument(nil)
            settle(1.0)
            XCTAssertTrue(lastLineVisible(), "End, round \(round), must show the last line \(endState())")
            editor.editorView.moveToBeginningOfDocument(nil)
            settle(0.6)
            XCTAssertEqual(topOffset(), 0, "⌘↑, round \(round), must show the first line")
        }
    }

    /// T7 — a large file opened with the minimap hidden (the setting off at
    /// launch) has a scroller, and one opened with it shown has none (the
    /// minimap is the scroller); toggling the minimap swaps them. (The editor
    /// hid its scroller on creation, so a file opened with it hidden had none.)
    @MainActor
    func test_T7_minimapStateAtOpen_decidesTheScroller() throws {
        let saved = SettingsStore.shared.current
        defer { try? SettingsStore.shared.update { $0 = saved } }
        for minimap in [false, true] {
            try SettingsStore.shared.update { s in
                s.minimapVisible = minimap
                s.defaultDisplayMode = "source"
                s.sideBySideEnabled = false
            }
            let workspace = WorkspaceController()
            let container = ContentContainerViewController()
            container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
            container.view.layoutSubtreeIfNeeded()
            container.tabBarView?.attach(to: workspace)
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.setDocumentKind(.markdown)
            doc.applyReplaceAll(String(Self.document.prefix(400_000)))
            workspace.open(doc)
            container.applyDocument(workspace.activeDocument)
            settle(1.0)
            let source = try XCTUnwrap(container.sourceViewController)
            if source.largeFileEditor == nil { container.toggleSourceView(); settle(1.0) }
            let editor = try XCTUnwrap(source.largeFileEditor, "precondition: the large-file editor is up")
            XCTAssertEqual(editor.editorScrollView.hasVerticalScroller, !minimap,
                           "minimap \(minimap ? "shown" : "hidden") at open: scroller must be \(minimap ? "hidden" : "shown")")
            container.setMinimapVisible(!minimap, persist: false, broadcast: false)
            XCTAssertEqual(editor.editorScrollView.hasVerticalScroller, minimap, "after toggling the minimap")
        }
    }

    /// T8 — right after opening, before any scroll, a click on the minimap of
    /// a window that is not key scrolls the large file. Two causes: the
    /// minimap's viewport share was sent before the height model existed (≈ 1,
    /// so it took the document as fitting and ignored clicks), and it did not
    /// accept the first mouse in a background window.
    @MainActor
    func test_T8_minimapClick_inBackgroundWindow_scrolls() throws {
        let saved = SettingsStore.shared.current
        defer { try? SettingsStore.shared.update { $0 = saved } }
        try SettingsStore.shared.update { s in s.minimapVisible = true; s.defaultDisplayMode = "source"; s.sideBySideEnabled = false }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("mm-\(UUID().uuidString).md")
        try Self.document.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let workspace = WorkspaceController()
        let container = ContentContainerViewController()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        defer { win.orderOut(nil) }
        win.contentViewController = container
        win.setContentSize(NSSize(width: 1100, height: 900))
        container.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 900)
        win.orderFront(nil)
        container.tabBarView?.attach(to: workspace)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        settle(3.0)
        if container.sourceViewController?.largeFileEditor == nil { container.toggleSourceView(); settle(1.5) }
        let editor = try XCTUnwrap(container.sourceViewController?.largeFileEditor, "precondition: large-file editor")
        let minimap = try XCTUnwrap(container.editorMinimap)
        container.view.layoutSubtreeIfNeeded()
        XCTAssertFalse(win.isKeyWindow, "precondition: the window is not key")
        let mid = minimap.convert(NSPoint(x: minimap.bounds.midX, y: minimap.bounds.midY), to: nil)
        func event(_ type: NSEvent.EventType) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: mid, modifierFlags: [], timestamp: 0, windowNumber: win.windowNumber,
                               context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        win.sendEvent(event(.leftMouseDown))
        win.sendEvent(event(.leftMouseUp))
        settle(0.5)
        let fraction = editor.editorScrollView.contentView.bounds.minY / max(1, editor.editorView.frame.height)
        XCTAssertEqual(fraction, 0.5, accuracy: 0.05, "a click mid-minimap must scroll to the middle")
    }

    /// T9 — ⌘↓ and End in a large Preview (EditorTextView, read-only) show the
    /// last line; ⌘↑ the first (VM: ⌘↓/End did nothing in a 300 MB Preview).
    @MainActor
    func test_T9_largePreview_commandDownAndEnd_showTheEnd() throws {
        let saved = SettingsStore.shared.current
        defer { try? SettingsStore.shared.update { $0 = saved } }
        try SettingsStore.shared.update { s in s.minimapVisible = true; s.defaultDisplayMode = "preview"; s.sideBySideEnabled = false }
        let workspace = WorkspaceController()
        let container = ContentContainerViewController()
        let win = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        defer { win.orderOut(nil) }
        win.contentViewController = container
        win.setContentSize(NSSize(width: 1100, height: 900))
        container.view.frame = NSRect(x: 0, y: 0, width: 1100, height: 900)
        win.orderFront(nil)
        container.tabBarView?.attach(to: workspace)
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/large-preview-keys.md")
        doc.preferredDisplayMode = nil
        doc.setDocumentKind(.markdown)
        doc.updateContent(String(Self.document.prefix(600_000)), immediately: false)
        // As DocumentWindowController does: re-apply when the async render lands.
        let token = NotificationCenter.default.addObserver(forName: .documentContentDidChange, object: doc, queue: .main) { _ in
            MainActor.assumeIsolated { container.applyDocument(doc) }
        }
        defer { NotificationCenter.default.removeObserver(token) }
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        let preview = try XCTUnwrap(container.previewViewController)
        let deadline = Date().addingTimeInterval(60)
        while (preview.largePreviewTextView?.attributedText?.length ?? 0) == 0, Date() < deadline { settle(0.25) }
        let st = try XCTUnwrap(preview.largePreviewTextView, "precondition: the EditorTextView preview is up")
        let scroll = try XCTUnwrap(st.enclosingScrollView)
        settle(1.5)
        win.makeFirstResponder(st)
        func key(_ code: UInt16, _ chars: String, _ flags: NSEvent.ModifierFlags) -> NSEvent {
            NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: win.windowNumber,
                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
        }
        let down = String(UnicodeScalar(NSDownArrowFunctionKey)!), up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        let end = String(UnicodeScalar(NSEndFunctionKey)!)
        func atEnd() -> Bool { scroll.contentView.bounds.maxY >= st.frame.height - 1 && scroll.contentView.bounds.minY > 0 }
        st.keyDown(with: key(125, down, [.command, .numericPad, .function]))
        settle(1.0)
        XCTAssertTrue(atEnd(), "⌘↓ in the large Preview must show the end (clip \(scroll.contentView.bounds.minY) of \(st.frame.height))")
        st.keyDown(with: key(126, up, [.command, .numericPad, .function]))
        settle(1.0)
        XCTAssertEqual(scroll.contentView.bounds.minY, 0, accuracy: 0.5, "⌘↑ in the large Preview must show the start")
        st.keyDown(with: key(119, end, [.function]))
        settle(1.0)
        XCTAssertTrue(atEnd(), "End in the large Preview must show the end (clip \(scroll.contentView.bounds.minY) of \(st.frame.height))")
        st.keyDown(with: key(126, up, [.command, .numericPad, .function]))
        settle(1.0)
        st.keyDown(with: key(119, "", []))  // End as a synthesized event may carry no character
        settle(1.0)
        XCTAssertTrue(atEnd(), "End without its character must still show the end (clip \(scroll.contentView.bounds.minY))")
    }

    /// T4 — the same on Lovre's own file, when it is on this machine.
    @MainActor
    func test_T4_commandDownShowsTheEnd_onUserFile() throws {
        let path = NSHomeDirectory() + "/Downloads/test.md"
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else {
            throw XCTSkip("~/Downloads/test.md not present")
        }
        makeEditor(text: text)
        editor.editorView.moveToEndOfDocument(nil)
        settle(1.5)
        XCTAssertTrue(lastLineVisible(), "⌘↓ on test.md must show the last line (top at \(Double(topOffset()) / Double(length))) \(endState())")
        try dragKnob(to: 0.8)
        XCTAssertLessThanOrEqual(abs(landingError(fraction: 0.8)), clip.bounds.height,
                                 "knob 0.8 on test.md: the text shown is \(Int(landingError(fraction: 0.8))) pt from the knob's position")
        let run = worstDownwardThrow(ticks: 150)
        XCTAssertLessThan(run.worst, 400, "test.md: a wheel-up tick after the knob threw the text down by \(run.worst) chars")
    }
}
