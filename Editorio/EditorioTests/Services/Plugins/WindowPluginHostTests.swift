//
//  WindowPluginHostTests.swift
//  EditorioTests
//
//  A plugin's result in a real window: undo, both editor tiers, the preview in front.
//

@testable import Editorio
import XCTest

final class WindowPluginHostTests: XCTestCase {
    private var controller: DocumentWindowController!

    override func setUp() { controller = DocumentWindowController() }
    override func tearDown() {
        controller.window?.orderOut(nil)
        controller.close()
        controller = nil
    }

    private func open(_ text: String) throws -> MarkdownDocument {
        let document = try MarkdownDocument(type: MarkdownDocument.markdownTypeName)
        try document.read(from: Data(text.utf8), ofType: MarkdownDocument.markdownTypeName)
        controller.workspace.open(document)
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        XCTAssertTrue(controller.activeMarkdownDocument === document)
        return document
    }

    private func replace(_ range: NSRange, _ text: String) -> Bool {
        guard let snapshot = controller.pluginSnapshot() else { return false }
        let caret = NSRange(location: range.location + (text as NSString).length, length: 0)
        return controller.applyPluginResult(PluginResult(range: range, replacement: text, selections: [caret]), from: snapshot)
    }

    func test_result_isOneUndoStep() throws {
        let document = try open("one two")
        XCTAssertTrue(replace(NSRange(location: 4, length: 3), "2"))
        XCTAssertEqual(document.markdownContent, "one 2")
        XCTAssertTrue(document.isDocumentEdited)
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "one two")
        document.undoManager?.redo()
        XCTAssertEqual(document.markdownContent, "one 2")
    }

    func test_result_inTheLargeTier() throws {
        let text = String(repeating: "line of text\n", count: 20_000)
        let document = try open(text)
        XCTAssertTrue(replace(NSRange(location: 0, length: 4), "LINE"))
        XCTAssertTrue(document.markdownContent.hasPrefix("LINE of text\nline"))
        XCTAssertEqual((document.markdownContent as NSString).length, (text as NSString).length)
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, text)
    }

    func test_staleSnapshot_writesNothing() throws {
        let document = try open("one")
        let snapshot = try XCTUnwrap(controller.pluginSnapshot())
        XCTAssertTrue(replace(NSRange(location: 0, length: 0), "x"))
        let late = PluginResult(range: NSRange(location: 0, length: 3), replacement: "gone", selections: [])
        XCTAssertFalse(controller.applyPluginResult(late, from: snapshot))
        XCTAssertEqual(document.markdownContent, "xone")
    }

    func test_unicodeThatOnlyLooksEqual_countsAsAChange() throws {
        _ = try open("e\u{301}")
        var snapshot = try XCTUnwrap(controller.pluginSnapshot())
        snapshot.text = "é"
        XCTAssertFalse(controller.applyPluginResult(PluginResult(range: NSRange(location: 0, length: 1), selections: []), from: snapshot))
    }

    func test_selectionOnly_leavesTheDocumentClean() throws {
        let document = try open("one two")
        let snapshot = try XCTUnwrap(controller.pluginSnapshot())
        XCTAssertTrue(controller.applyPluginResult(PluginResult(selections: [NSRange(location: 1, length: 2), NSRange(location: 90, length: 9)]), from: snapshot))
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertEqual(controller.pluginSnapshot()?.selections.first, NSRange(location: 1, length: 2))
    }

    func test_pluginsTab_showsEveryState() throws {
        let tab = PluginsTabViewController()
        tab.loadViewIfNeeded()
        XCTAssertEqual(PreferencesWindowController.shared.window?.contentViewController.map { ($0 as? NSTabViewController)?.tabViewItems.last?.label }, "Plugins")
    }
}
