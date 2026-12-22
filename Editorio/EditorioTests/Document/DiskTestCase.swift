//
//  DiskTestCase.swift
//  EditorioTests
//
//  Another program writes the file. Real files, real windows, no waiting for a person.
//

@testable import Editorio
import XCTest

class DiskTestCase: XCTestCase {
    var folder: URL!
    var controller: DocumentWindowController!
    var asked = 0
    var answer: Bool?
    let present = DiskConflict.ask
    let read = DiskConflict.read

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        controller = DocumentWindowController()
        asked = 0
        DiskConflict.ask = { [unowned self] _, _, reply in
            asked += 1
            if let answer { reply(answer) }
        }
    }

    override func tearDown() {
        DiskConflict.ask = present
        DiskConflict.read = read
        for document in controller.workspace.documents { NSDocumentController.shared.removeDocument(document) }
        controller.window?.orderOut(nil)
        controller.close()
        controller = nil
        try? FileManager.default.removeItem(at: folder)
    }

    func open(_ text: String, name: String = "a.md",
              as make: (URL, String) throws -> MarkdownDocument = MarkdownDocument.init(contentsOf:ofType:)) throws -> (MarkdownDocument, URL) {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        let document = try make(url, MarkdownDocument.markdownTypeName)
        document.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(document)
        controller.workspace.open(document)
        pump(0.05)
        return (document, url)
    }

    func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    func wait(_ what: String, _ condition: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(6)
        while !condition(), Date() < end { pump(0.02) }
        XCTAssertTrue(condition(), what, line: line)
    }

    var editor: NSTextView { controller.contentContainer!.sourceViewController!.editableTextView()! }

    func writeInPlace(_ text: String, _ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func type(_ text: String) { editor.insertText(text, replacementRange: NSRange(location: 0, length: 0)) }
}
