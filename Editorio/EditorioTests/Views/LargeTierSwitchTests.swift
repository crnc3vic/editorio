//
//  LargeTierSwitchTests.swift
//  EditorioTests
//
//  RC sweep on c4aeaf1 (2026-09-30), three defects on the large tiers, all
//  pre-existing in shipped 5.7:
//
//  RC-1  A > 50 MB (memory-mapped) tab and a 100 K–10 MB tab in one window:
//        ⌘U into Source on the second showed the FIRST file's window, read-only
//        (2/2). The ⌘U activation asked "is a large editor up?" instead of "is
//        it holding THIS document?". The in-memory variant (two 100 K+ tabs)
//        showed the other tab's text, and every keystroke was dropped.
//  RC-2  Switching between two tabs whose previews are both on the EditorTextView
//        path hung the app (5/5): a populated→populated replace is quadratic in
//        attribute runs.
//  RC-3  Go To Line (⌃G) did nothing on either large tier: it drove the hidden
//        NSTextView.
//

@testable import Editorio
import XCTest

final class LargeTierSwitchTests: XCTestCase {
    private var container: ContentContainerViewController!
    private var workspace: WorkspaceController!
    private var savedSettings: EditorioSettings!
    /// One > 50 MB file for the whole class (writing it is the slow part).
    private static var mmapURL: URL?
    private static let layoutWindow = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                                               styleMask: [.titled], backing: .buffered, defer: false)

    override static func tearDown() {
        if let url = mmapURL { try? FileManager.default.removeItem(at: url) }
        mmapURL = nil
        super.tearDown()
    }

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.sideBySideEnabled = false
            s.tabBarDisplayModeByURL = nil
        }
        workspace = WorkspaceController()
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    private func pump(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    /// Pump until the large editor's viewport stops moving (the settle passes
    /// are async and the first jump into a fresh document runs a long layout
    /// pass, so a fixed sleep measured before they ran — review fbee54d F1).
    private func pumpUntilViewportSettles(_ source: SourceViewController, timeout: TimeInterval = 6) {
        let deadline = Date().addingTimeInterval(timeout)
        var last: CGFloat = -1, quiet = 0
        while Date() < deadline, quiet < 4 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.06))
            let y = source.largeFileEditor?.editorScrollView.contentView.bounds.origin.y ?? 0
            quiet = abs(y - last) < 0.5 ? quiet + 1 : 0
            last = y
        }
    }

    @discardableResult
    private func wait(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    /// ~150 K chars — above `largeFileHighlightThreshold`, far below the
    /// preview ceiling and the memory-mapped tier.
    private func inMemoryLargeDoc(_ tag: String, mode: TabDisplayMode?) -> MarkdownDocument {
        let text = (1...3000).map { "\(tag) row \($0) — padding padding padding padding" }
            .joined(separator: "\n")
        XCTAssertGreaterThan((text as NSString).length, SourceViewController.largeFileHighlightThreshold)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        doc.preferredDisplayMode = mode
        return doc
    }

    private func mmapDoc() throws -> MarkdownDocument {
        if Self.mmapURL == nil {
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("rc-mmap-\(UUID().uuidString).md")
            // 51 MB of numbered 80-byte lines: line k (1-based) reads "M<k-1>…".
            var chunk = Data()
            var line = 0
            FileManager.default.createFile(atPath: url.path, contents: nil)
            let handle = try FileHandle(forWritingTo: url)
            while line < 51 * 1024 * 1024 / 80 {
                chunk.append(String(format: "M%07d ", line).padding(toLength: 79, withPad: "x", startingAt: 0)
                    .appending("\n").data(using: .utf8)!)
                line += 1
                if chunk.count > 4_000_000 { handle.write(chunk); chunk.removeAll(keepingCapacity: true) }
            }
            handle.write(chunk)
            try handle.close()
            Self.mmapURL = url
        }
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: Self.mmapURL!, ofType: "Markdown Document")
        doc.fileURL = Self.mmapURL
        XCTAssertTrue(doc.isMemoryMappedMode, "precondition: > 50 MB takes the memory-mapped tier")
        return doc
    }

    private func open(_ doc: MarkdownDocument) {
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        pump()
    }

    // MARK: - RC-1

    func test_cmdU_afterMemoryMappedTab_loadsTheActiveDocument_editable() throws {
        let big = try mmapDoc()
        open(big)
        let source = try XCTUnwrap(container.sourceViewController)
        let editor = try XCTUnwrap(source.largeFileEditor, "precondition: windowed editor up")
        XCTAssertEqual(editor.currentDocumentID, ObjectIdentifier(big))
        XCTAssertNotNil(source.windowedMMapFile)

        let doc = inMemoryLargeDoc("B", mode: nil)  // preview default
        open(doc)
        XCTAssertFalse(container.isShowingSource, "precondition: opens in Preview")
        container.toggleSourceView()
        pump()

        let live = try XCTUnwrap(source.largeFileEditor)
        XCTAssertEqual(live.currentDocumentID, ObjectIdentifier(doc),
                       "RC-1: ⌘U must load THIS tab's document, not keep the other tab's window")
        XCTAssertEqual(live.text, doc.markdownContent)
        XCTAssertTrue(live.editorView.isEditable, "RC-1: an in-memory document is never read-only")
        XCTAssertNil(source.windowedMMapFile, "D-091: no windowed state survives")
    }

    func test_cmdU_afterAnotherLargeTab_showsThisTab_editable() throws {
        let first = inMemoryLargeDoc("A", mode: .source)
        open(first)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertEqual(source.largeFileEditor?.currentDocumentID, ObjectIdentifier(first), "precondition")

        let second = inMemoryLargeDoc("B", mode: nil)
        open(second)
        container.toggleSourceView()
        pump()

        let editor = try XCTUnwrap(source.largeFileEditor)
        XCTAssertEqual(editor.currentDocumentID, ObjectIdentifier(second),
                       "RC-1 (in-memory form): the editor showed tab A's text under tab B")
        XCTAssertTrue(editor.text.hasPrefix("B row 1 "))
        XCTAssertTrue(editor.editorView.isEditable)
    }

    // MARK: - RC-6

    func test_twoLargeTabs_eachKeepsItsOwnCaret() throws {
        let a = inMemoryLargeDoc("A", mode: .source)
        let b = inMemoryLargeDoc("B", mode: .source)
        open(a)
        let source = try XCTUnwrap(container.sourceViewController)
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView)
        let caretA = (a.markdownContent as NSString).range(of: "A row 33 ").location
        stv.textSelection = NSRange(location: caretA, length: 0)
        open(b)
        XCTAssertEqual(source.largeFileEditor?.currentDocumentID, ObjectIdentifier(b), "precondition")
        XCTAssertEqual(stv.selectedRange().location, 0, "RC-6: tab B arrived with tab A's caret")
        let caretB = (b.markdownContent as NSString).range(of: "B row 8 ").location
        stv.textSelection = NSRange(location: caretB, length: 0)

        workspace.activate(at: 0)
        container.applyDocument(workspace.activeDocument)
        pump()
        XCTAssertEqual(stv.selectedRange().location, caretA, "RC-6: tab A must come back on its own line 33")
        workspace.activate(at: 1)
        container.applyDocument(workspace.activeDocument)
        pump()
        XCTAssertEqual(stv.selectedRange().location, caretB, "RC-6: tab B must come back on its own line 8")
    }

    func test_largeTab_caretSurvivesASmallTabInBetween() throws {
        let a = inMemoryLargeDoc("A", mode: .source)
        open(a)
        let source = try XCTUnwrap(container.sourceViewController)
        let caretA = (a.markdownContent as NSString).range(of: "A row 1500 ").location
        try XCTUnwrap(source.largeFileEditor?.editorView).textSelection = NSRange(location: caretA, length: 5)
        let small = MarkdownDocument()
        small.suppressWindowCreation = true
        small.setDocumentKind(.markdown)
        small.applyReplaceAll("# small\n\nshort note\n")
        small.preferredDisplayMode = .source
        open(small)
        XCTAssertNil(source.largeFileEditor, "precondition: a small Source tab tears the large editor down")
        workspace.activate(at: 0)
        container.applyDocument(workspace.activeDocument)
        pump()
        XCTAssertEqual(source.largeFileEditor?.editorView.selectedRange(), NSRange(location: caretA, length: 5),
                       "review F3: the caret (and selection) must survive the editor being rebuilt")
    }

    /// Review 21801ae F1: restoring a ⌘A selection must not lay out the whole
    /// document (the reveal used to scroll to the entire selected range).
    func test_selectAll_roundTrip_restoresFast_asACaret() throws {
        let text = (1...40_000).map { "W row \($0) — padding padding padding padding" }.joined(separator: "\n")
        let big = MarkdownDocument()
        big.suppressWindowCreation = true
        big.setDocumentKind(.markdown)
        big.applyReplaceAll(text)
        big.preferredDisplayMode = .source
        let window = Self.layoutWindow
        window.contentView = container.view
        defer { window.contentView = nil }
        open(big)
        let source = try XCTUnwrap(container.sourceViewController)
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView)
        let all = NSRange(location: 0, length: (text as NSString).length)
        stv.textSelection = all
        open(inMemoryLargeDoc("O", mode: .source))
        workspace.activate(at: 0)
        let start = CFAbsoluteTimeGetCurrent()
        container.applyDocument(workspace.activeDocument)
        let applyMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        let settleStart = CFAbsoluteTimeGetCurrent()
        pump(0.3)
        let settleMs = (CFAbsoluteTimeGetCurrent() - settleStart) * 1000
        XCTAssertEqual(stv.selectedRange(), NSRange(location: 0, length: 0),
                       "a whole-document selection comes back as a caret at its start (highlight cost)")
        // Laying out 40 K rows took seconds; the anchor-only reveal is one viewport.
        // Generous bounds for a Debug build: apply (incl. setContent) and the
        // 300 ms settle window must not balloon.
        if PerfBudget.isEnforced {
            XCTAssertLessThan(applyMs, 1500, "tab return with ⌘A took \(Int(applyMs)) ms")
            XCTAssertLessThan(settleMs, 800, "settle passes over a ⌘A selection took \(Int(settleMs)) ms")
        }
    }

    /// Review fbee54d F2: at the cap the selection comes back intact and fast;
    /// a blank-line-heavy selection under the char cap but over the row cap
    /// comes back as a caret (the cost scales with line fragments).
    func test_selectionAtCap_restoresIntact_andRowHeavyOnesAsACaret() throws {
        let doc = inMemoryLargeDoc("C", mode: .source)
        let blank = String(repeating: "\n", count: 3_000)
        doc.applyReplaceAll(doc.markdownContent + "\n" + blank + "tail")
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView)
        let other = inMemoryLargeDoc("O", mode: .source)

        let atCap = NSRange(location: 1_000, length: LargeFileEditorView.maxRestoredSelection)
        stv.textSelection = atCap
        open(other)
        workspace.activate(at: 0)
        let start = CFAbsoluteTimeGetCurrent()
        container.applyDocument(workspace.activeDocument)
        pumpUntilViewportSettles(source)
        XCTAssertEqual(stv.selectedRange(), atCap, "a 16 K selection comes back intact")
        if PerfBudget.isEnforced {
            XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - start, 2.0, "restore + settle at the cap stays bounded")
        }

        let blankStart = (doc.markdownContent as NSString).length - 4 - blank.count
        stv.textSelection = NSRange(location: blankStart, length: 2_500)  // 2,500 rows, well under 16 K chars
        workspace.activate(at: 1)
        container.applyDocument(workspace.activeDocument)
        pump()
        workspace.activate(at: 0)
        container.applyDocument(workspace.activeDocument)
        pump()
        XCTAssertEqual(stv.selectedRange(), NSRange(location: blankStart, length: 0),
                       "a selection over the row cap comes back as a caret at its start")
    }

    // MARK: - RC-7

    func test_accessibilityQueries_withUnrepresentableRange_doNotTrap() {
        let tv = EditorTextView()
        tv.text = String(repeating: "accessibility line\n", count: 50)
        let bad = NSRange(location: NSNotFound, length: 40)  // what AXRangeForPosition hands out between lines
        XCTAssertNil(tv.accessibilityString(for: bad), "RC-7: Int.max + 40 trapped (arithmetic overflow)")
        XCTAssertNil(tv.accessibilityAttributedString(for: bad))
        XCTAssertEqual(tv.accessibilityFrame(for: bad), .zero)
        tv.setAccessibilitySelectedTextRange(bad)  // asserted in EditorTextView
        XCTAssertNil(tv.accessibilityString(for: NSRange(location: Int.max - 3, length: 10)))
        XCTAssertEqual(tv.accessibilityString(for: NSRange(location: 0, length: 13)), "accessibility",
                       "valid ranges still answer")
        XCTAssertFalse(EditorTextView.isRepresentable(NSRange(location: -1, length: 0)))
    }

    func test_bothLargeSurfaces_useTheGuardedTextView() throws {
        let doc = inMemoryLargeDoc("S", mode: .source)
        open(doc)
        XCTAssertTrue(container.sourceViewController?.largeFileEditor?.editorView is EditorTextView)
        let preview = PreviewViewController()
        _ = preview.view
        preview.displayContent(NSAttributedString(string: String(repeating: "p\n", count: 60_000)))
        XCTAssertTrue(preview.largePreviewTextView is EditorTextView)
    }

    // MARK: - RC-2

    /// Rendered-preview-shaped text: many short attribute runs in short
    /// paragraphs (one giant paragraph would measure layout, not the swap).
    private func manyRuns(_ runs: Int, tag: String) -> NSAttributedString {
        let s = NSMutableAttributedString()
        let a1: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.red]
        let a2: [NSAttributedString.Key: Any] = [.font: NSFont.boldSystemFont(ofSize: 13), .foregroundColor: NSColor.blue]
        s.beginEditing()
        for i in 0..<runs {
            s.append(NSAttributedString(string: "\(tag)\(i)" + (i % 12 == 11 ? "\n" : " "),
                                        attributes: i % 2 == 0 ? a1 : a2))
        }
        s.endEditing()
        return s
    }

    func test_stPreview_swapBetweenTwoLargeRenders_isLinear() {
        let preview = PreviewViewController()
        _ = preview.view
        preview.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        let first = manyRuns(160_000, tag: "a"), second = manyRuns(160_000, tag: "b")
        XCTAssertGreaterThan(first.length, 100_000, "precondition: EditorTextView preview path")
        preview.displayContent(first)
        XCTAssertNotNil(preview.largePreviewTextView, "precondition: EditorTextView preview active")

        let start = CFAbsoluteTimeGetCurrent()
        preview.displayContent(second)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(preview.largePreviewTextView?.attributedText?.string, second.string)
        // Measured 160 K → 160 K runs: raw populated swap 8,562 ms (40 K: 605,
        // 80 K: 2,196 — quadratic; a 10 MB render never finished); fixed 72 ms.
        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsed, 1.0, "RC-2: populated→populated preview swap took \(Int(elapsed * 1000)) ms")
        }
    }

    // MARK: - RC-3

    func test_goToLine_inMemoryLargeEditor_movesTheVisibleCaret() throws {
        let doc = inMemoryLargeDoc("G", mode: .source)
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertNotNil(source.largeFileEditor, "precondition: large-file editor")
        source.jumpTo(line: 2345, column: 3)
        XCTAssertEqual(source.caretLineColumn.line, 2345, "RC-3: Go To Line moved nothing on this tier")
        XCTAssertEqual(source.caretLineColumn.column, 3)
    }

    /// RC-4: the caret moved but stayed off-screen (6/6 in the VM) — the scroll
    /// ran on estimated fragment heights before TextKit 2's layout pass.
    func test_goToLine_inMemoryLargeEditor_caretEndsUpVisible() throws {
        // Offscreen and never ordered in (review F1: an on-screen window closing
        // made the test host quit and skip the next test). Held for the process.
        let window = Self.layoutWindow
        window.contentView = container.view
        let text = (1...40_000).map { "V row \($0) — padding padding padding padding" }.joined(separator: "\n")
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        doc.preferredDisplayMode = .source
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView, "precondition: large-file editor")
        for target in [30_000, 12_345, 39_990] {
            source.jumpTo(line: target)
            pumpUntilViewportSettles(source)
            stv.needsLayout = true  // offscreen window: run the layout pass a display cycle would
            stv.layoutSubtreeIfNeeded()
            let tlm = stv.textKit2LayoutManager
            let caret = try XCTUnwrap(tlm.location(tlm.documentRange.location, offsetBy: stv.selectedRange().location))
            tlm.ensureLayout(for: NSTextRange(location: caret))
            let seg = try XCTUnwrap(tlm.textSegmentFrame(in: NSTextRange(location: caret), type: .standard))
            let clip = try XCTUnwrap(source.largeFileEditor?.editorScrollView.contentView.bounds)
            XCTAssertTrue(seg.minY >= clip.minY && seg.maxY <= clip.maxY,
                          "RC-4: ⌃G \(target) — caret line at y \(Int(seg.minY)), viewport \(Int(clip.minY))–\(Int(clip.maxY))")
            // No horizontal shift: the text's first column sits right of the
            // line-number gutter. The ruler can tile over the clip, so the clip
            // then rests at x = -gutter, not 0; x = 0 hid ~47 pt of each line.
            let scrollView = try XCTUnwrap(source.largeFileEditor?.editorScrollView)
            let gutter = scrollView.rulersVisible ? (scrollView.verticalRulerView?.ruleThickness ?? 0) : 0
            let firstColumnX = stv.convert(NSPoint(x: 0, y: clip.minY), to: scrollView).x
            XCTAssertEqual(firstColumnX, gutter, accuracy: 0.5, "RC-4: no horizontal shift — first column under the gutter")
        }
        window.contentView = nil
    }

    func test_goToLine_crlfLine_overlongColumn_stopsBeforeTheLineBreak() throws {
        let body = (1...3000).map { "crlf row \($0) — padding padding padding padding" }.joined(separator: "\r\n")
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(body)
        doc.preferredDisplayMode = .source
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        let editor = try XCTUnwrap(source.largeFileEditor?.editorView, "precondition: large-file editor")
        source.jumpTo(line: 10, column: 999)
        let caret = editor.selectedRange().location
        let text = editor.text! as NSString
        XCTAssertEqual(text.character(at: caret), 0x0D, "caret sits before the CR, never between CR and LF")
    }

    /// N5 (RC sweep 44333c9, 5/5): ⌃G far → near → far landed 35–58 k lines
    /// short on the mmap tier. Window-attached so programmatic scrolls reach the
    /// scroll-driven window slide, as they do in the app.
    func test_goToLine_memoryMapped_farNearFar_landsOnEachTarget() throws {
        let window = Self.layoutWindow
        window.contentView = container.view
        defer { window.contentView = nil }
        let doc = try mmapDoc()
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertTrue(wait(20) { doc.memoryMappedFile?.isLineIndexReady == true }, "precondition: line scan")
        let last = try XCTUnwrap(doc.memoryMappedFile?.lineCount)
        for target in [500_000, 2_000, last, 2_000, 400_000] {
            source.jumpTo(line: target)
            XCTAssertTrue(wait(10) { source.caretLineColumn.line == target }, "precondition: caret reached \(target)")
            pumpUntilViewportSettles(source)
            pump(1.5)  // past the post-convergence re-checks
            XCTAssertEqual(source.caretLineColumn.line, target, "N5: ⌃G \(target) drifted after landing")
        }
    }

    /// N5r (final sweep 2802cea, 3/6): scroll-driven slides stand down right
    /// after a window load, so a stale fraction cannot slide a ⌃G landing away.
    func test_windowLoad_suppressesScrollSlides_briefly() throws {
        let doc = try mmapDoc()
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertTrue(wait(20) { doc.memoryMappedFile?.isLineIndexReady == true }, "precondition: line scan")
        source.jumpTo(line: 400_000)
        XCTAssertTrue(wait(10) { source.caretLineColumn.line == 400_000 }, "precondition: landed")
        XCTAssertTrue(source.windowJustLoaded, "a fresh window suppresses scroll slides")
        XCTAssertTrue(wait(3) { !source.windowJustLoaded }, "…for a bounded time only")
    }

    /// N5 mechanism: a window slide that lands right after the jump (in the app,
    /// scroll-driven from the previous jump's view position) replaced the window
    /// and left the caret on another line. The landing re-check jumps back.
    func test_goToLine_memoryMapped_slideRightAfterLanding_isCorrected() throws {
        let window = Self.layoutWindow  // real geometry: the recheck requires the caret on screen
        window.contentView = container.view
        defer { window.contentView = nil }
        let doc = try mmapDoc()
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertTrue(wait(20) { doc.memoryMappedFile?.isLineIndexReady == true }, "precondition: line scan")
        let target = 520_000
        source.jumpTo(line: target)
        XCTAssertTrue(wait(10) { source.caretLineColumn.line == target }, "precondition: landed")
        source.slideWindowForFind(toLine: target - 36_000) {}  // the stray slide
        XCTAssertTrue(wait(5) { source.windowedLoadedRange?.contains(target - 1) == false }, "precondition: target evicted")
        XCTAssertTrue(wait(5) { source.caretLineColumn.line == target },
                      "N5: after a stray slide the caret sat on line \(source.caretLineColumn.line)")
    }

    func test_goToLine_memoryMapped_slidesTheWindowAndLandsOnTheLine() throws {
        let doc = try mmapDoc()
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertNotNil(source.largeFileEditor, "precondition: windowed editor")
        XCTAssertTrue(wait(20) { doc.memoryMappedFile?.isLineIndexReady == true }, "precondition: line scan")
        let window = try XCTUnwrap(source.windowedLoadedRange)
        XCTAssertFalse(window.contains(400_000 - 1), "precondition: target is outside the resident window")

        source.jumpTo(line: 400_000)
        XCTAssertTrue(wait(10) { source.caretLineColumn.line == 400_000 },
                      "RC-3: caret line is \(source.caretLineColumn.line), expected 400000")
        let editor = try XCTUnwrap(source.largeFileEditor?.editorView)
        let text = editor.text! as NSString
        let lineText = text.substring(with: text.lineRange(for: NSRange(location: editor.selectedRange().location, length: 0)))
        XCTAssertTrue(lineText.hasPrefix("M0399999 "), "the caret sits on file line 400000, got \(lineText.prefix(12))")
    }
}
