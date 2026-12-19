//
//  LargeTierUndoFlushTests.swift
//  EditorioTests
//
//  D-UK residual (RC sweep 9386380, 0/7 on > 100 K chars, 5.7 identical): the
//  large-file (EditorTextView) editor's ⌘Z arrives as an ordinary edit, so the
//  document stays "edited" and the small-tier "went clean" flush never ran —
//  a crash within the autosave interval kept the undone text on disk.
//

@testable import Editorio
import XCTest

final class LargeTierUndoFlushTests: XCTestCase {
    private var container: ContentContainerViewController!
    private var workspace: WorkspaceController!
    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.sideBySideEnabled = false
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

    private func pump(_ seconds: TimeInterval = 0.5) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func wait(_ timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !condition() { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) }
        return condition()
    }

    private func open(_ doc: MarkdownDocument) {
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)
        pump()
    }

    /// An undo/redo in the EditorTextView flushes within ~1 s, like the small tier.
    func test_undoInLargeFileEditor_afterAutosave_reachesDiskPromptly() throws {
        guard AutosaveManager.shared.isEnabled else { throw XCTSkip("autosave disabled in this environment") }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("uk-large-\(UUID().uuidString).md")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = (1...3000).map { "U row \($0) — padding padding padding padding" }.joined(separator: "\n")
        try original.write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        doc.fileURL = url
        doc.fileType = MarkdownDocument.markdownTypeName
        doc.preferredDisplayMode = .source
        NSDocumentController.shared.addDocument(doc)
        defer { NSDocumentController.shared.removeDocument(doc) }
        let funnel = EditFunnel(document: doc)  // what DocumentWindowController does in the app
        container.delegate = funnel
        open(doc)
        let source = try XCTUnwrap(container.sourceViewController)
        let stv = try XCTUnwrap(source.largeFileEditor?.editorView, "precondition: large-file editor")
        stv.textSelection = NSRange(location: 10, length: 0)
        stv.insertText("QQ", replacementRange: NSRange(location: 10, length: 0))  // the editor's own typed-edit path
        pump(0.3)
        XCTAssertTrue(doc.markdownContent.contains("QQ"), "precondition: typed into the document")
        try doc.writeSafely(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation)  // the autosave wrote it…
        AutosaveManager.shared.recordSavedState(doc)
        stv.undoManager?.undo()                                                       // …then ⌘Z
        XCTAssertFalse(doc.markdownContent.contains("QQ"), "precondition: undone in memory")
        XCTAssertTrue(wait(5) { (try? String(contentsOf: url, encoding: .utf8)) == original },
                      "D-UK: the large-tier undo must reach disk within seconds")
    }
}

/// Minimal stand-in for `DocumentWindowController`'s edit funnel.
private final class EditFunnel: ContentContainerDelegate {
    let document: MarkdownDocument
    init(document: MarkdownDocument) { self.document = document }
    func contentContainer(_ container: ContentContainerViewController, didChangeContent content: String) {}
    func contentContainer(_ container: ContentContainerViewController, didApplyEdit edit: TextEdit, fullText: () -> String) {
        document.applyIncrementalEdit(edit)  // DocumentWindowController.swift:1447
    }
}
