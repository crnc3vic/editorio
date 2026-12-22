//
//  WindowTestCase.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

/// One real window with one document at a time.
class WindowTestCase: XCTestCase {
    var folder: URL!
    var controller: DocumentWindowController!
    var document: MarkdownDocument!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        controller = DocumentWindowController()
    }

    override func tearDown() {
        for document in controller.workspace.documents { NSDocumentController.shared.removeDocument(document) }
        controller.window?.orderOut(nil)
        controller.close()
        controller = nil
        document = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func open(_ text: String, name: String = "a.md", preview: Bool = true) throws {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocument.markdownTypeName)
        document.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(document)
        controller.window?.setFrame(NSRect(x: 0, y: 0, width: 900, height: 700), display: false)
        if controller.document == nil { document.addWindowController(controller) }  // the window listens to renders from here on
        controller.workspace.open(document)
        pump(0.05)
        if preview { showPreview() }
    }

    func showPreview() {
        if container.isSplitView { container.setSplitView(false) }
        if container.isShowingSource { container.toggleSourceView() }
        wait("the preview") { !self.container.isAnimatingViewSwitch && !self.container.isShowingSource && !self.preview.string.isEmpty }
        container.view.layoutSubtreeIfNeeded()
    }

    var container: ContentContainerViewController { controller.contentContainer! }
    var preview: NSTextView { container.previewViewController!.visibleTextView }
    var editor: NSTextView { container.sourceViewController!.editableTextView()! }
    func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func wait(_ what: String, _ condition: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(8)
        while !condition(), Date() < end { pump(0.02) }
        XCTAssertTrue(condition(), what, line: line)
    }
}
