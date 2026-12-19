//
//  LargeFileStatusBarLineTests.swift
//  EditorioTests
//
//  D-087 (2026-09-29): in the large-file Source editor (> 100 K chars, the
//  EditorTextView path) the status bar sat at `Ln 1, Col 1` whatever the caret
//  did, while the gutter showed the real line (2/2 in the VM). The editor's
//  `textViewDidChangeSelection` was an empty body. It now forwards to the same
//  delegate call the small-file path uses; the line resolves through the
//  document's canonical `LineIndex`.
//

@testable import Editorio
import XCTest

final class LargeFileStatusBarLineTests: XCTestCase {
    private var container: ContentContainerViewController!
    private var workspace: WorkspaceController!
    private var doc: MarkdownDocument!
    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.sideBySideEnabled = false
        }
        // ~150 K chars: above `largeFileHighlightThreshold` (100 K), far below the
        // 10 MB preview ceiling and the memory-mapped tier.
        let text = (1...3000).map { "row \($0) of three thousand — padding padding padding" }
            .joined(separator: "\n")
        XCTAssertGreaterThan((text as NSString).length, SourceViewController.largeFileHighlightThreshold)
        doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        workspace = WorkspaceController()
        workspace.open(doc)
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
        container.applyDocument(workspace.activeDocument)
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    private func lineLabel() -> String? {
        func labels(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { sub in ((sub as? NSTextField).map { [$0] } ?? []) + labels(in: sub) }
        }
        return labels(in: container.statusBar!).first { $0.stringValue.hasPrefix("Ln ") }?.stringValue
    }

    func test_caretMoveInLargeFileEditor_updatesStatusBarLine() throws {
        let source = container.sourceViewController!
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView, "precondition: large-file editor active")
        let offset = (doc.markdownContent as NSString).range(of: "row 1234 of").location
        stv.textSelection = NSRange(location: offset, length: 0)
        source.largeFileEditorDidChangeSelection(source.largeFileEditor!)  // what the EditorTextView delegate fires
        XCTAssertEqual(source.caretLineColumn.line, 1234, "caret line resolves through the document index")
        XCTAssertTrue(lineLabel()?.hasPrefix("Ln 1234") ?? false,
                      "D-087: status bar must follow the large-file caret, got \(lineLabel() ?? "nil")")
    }

    /// D-087 review (HIGH): the memory-mapped window branch used to copy and
    /// scan up to the whole window (~MBs, 75 ms measured) on EVERY caret move.
    /// The editor now resolves through a line index built OFF the main thread
    /// once per `setContent`; until it lands, the query returns nil (no scan).
    func test_editorLineColumn_isIndexedOffMain_andResetsOnSetContent() {
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        let text = (1...5000).map { "window line \($0)" }.joined(separator: "\n")
        editor.setContent(text, document: nil as AnyObject?)
        XCTAssertNil(editor.lineColumn(forOffset: 0), "no index yet — the caret query must not scan")

        let ready = expectation(description: "index built")
        editor.prepareLineIndex { ready.fulfill() }
        wait(for: [ready], timeout: 5)
        let offset = (text as NSString).range(of: "window line 4321").location
        XCTAssertEqual(editor.lineColumn(forOffset: offset)?.line, 4321)
        XCTAssertEqual(editor.lineColumn(forOffset: offset + 3)?.column, 4)

        editor.setContent("a\nb\nc", document: nil as AnyObject?)
        XCTAssertNil(editor.lineColumn(forOffset: 4), "new content drops the old index")
        let again = expectation(description: "rebuilt")
        editor.prepareLineIndex { again.fulfill() }
        wait(for: [again], timeout: 5)
        XCTAssertEqual(editor.lineColumn(forOffset: 4)?.line, 3)
        XCTAssertEqual(editor.lineColumn(forOffset: 999)?.line, 3, "out-of-range offsets clamp")
    }

    /// Review F2: a window slide while an index build is in flight must drop
    /// the stale build — its completion never fires, the index is the new one.
    func test_prepareLineIndex_discardsABuildSupersededBySetContent() {
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
        editor.setContent((1...20_000).map { "old \($0)" }.joined(separator: "\n"), document: nil as AnyObject?)
        var staleFired = false
        editor.prepareLineIndex { staleFired = true }
        editor.setContent("x\ny", document: nil as AnyObject?)  // slide before the build lands
        let ready = expectation(description: "fresh index")
        editor.prepareLineIndex { ready.fulfill() }
        wait(for: [ready], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertFalse(staleFired, "the superseded build's completion must not fire")
        XCTAssertEqual(editor.lineColumn(forOffset: 2)?.line, 2, "the index is the NEW content's")
    }
}
