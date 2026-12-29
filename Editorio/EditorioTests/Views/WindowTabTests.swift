//
//  WindowTabTests.swift
//  EditorioTests
//
//  Closing several tabs, a tab in a window of its own, the place of a new window, drops, and what VoiceOver reads.
//

@testable import Editorio
import PDFKit
import XCTest

final class WindowTabTests: WindowTestCase {
    private func openTabs(_ names: [String]) throws -> [MarkdownDocument] {
        try names.map { try open("text of \($0)\n", name: $0, preview: false); return document }
    }

    private var names: [String] { controller.workspace.documents.map { $0.fileURL?.lastPathComponent ?? "-" } }

    func test_closeOtherTabs_andTabsToTheRight() throws {
        let tabs = try openTabs(["a.md", "b.md", "c.md", "d.md"])
        let bar = container.tabBarView!.viewModel
        bar.closeTabsToRight(id: bar.tabs[2].id)
        wait("d closed") { self.names == ["a.md", "b.md", "c.md"] }
        bar.closeOtherTabs(id: bar.tabs[1].id)
        wait("a and c closed") { self.names == ["b.md"] }
        XCTAssertTrue(controller.workspace.activeDocument === tabs[1])
        XCTAssertFalse(NSDocumentController.shared.documents.contains(tabs[0]))
        XCTAssertNotNil(controller.window?.contentView)
        XCTAssertTrue(controller.document === tabs[1], "the window belongs to a tab that is open")
    }

    func test_tabInAWindowOfItsOwn() throws {
        let tabs = try openTabs(["a.md", "b.md"])
        controller.workspace.moveToNewWindow(tabs[0], at: NSPoint(x: 300, y: 300))
        XCTAssertEqual(names, ["b.md"])
        let new = try XCTUnwrap(tabs[0].windowControllers.first as? DocumentWindowController)
        defer { new.close() }
        XCTAssertFalse(new === controller)
        XCTAssertEqual(new.workspace.documents.count, 1)
        XCTAssertTrue(new.workspace.activeDocument === tabs[0])
        XCTAssertEqual(new.window!.frame.size.width, controller.window!.frame.width, accuracy: 1)
        controller.workspace.moveToNewWindow(tabs[1], at: .zero)
        XCTAssertEqual(names, ["b.md"], "the only tab stays")
    }

    /// The other window stays, and an undo in the new one leaves its text alone.
    func test_movedTab_leavesTheOtherWindowAlone() throws {
        let tabs = try ["a.md", "b.md"].map { name -> MarkdownDocument in
            try open(String(repeating: "a line of \(name)\n", count: 10_000), name: name, preview: false)
            return document
        }
        controller.showWindow(nil)
        controller.workspace.open(tabs[0])
        pump(0.2)
        XCTAssertTrue(editor is EditorTextView)
        editor.insertText("typed ", replacementRange: NSRange(location: 0, length: 0))
        pump(0.2)
        let other = tabs[1].markdownContent
        controller.workspace.moveToNewWindow(tabs[0], at: NSPoint(x: 300, y: 300))
        let new = try XCTUnwrap(tabs[0].windowControllers.first as? DocumentWindowController)
        defer { new.close() }
        XCTAssertEqual(controller.window?.isVisible, true)
        XCTAssertEqual(new.window?.isVisible, true)
        tabs[0].undoManager?.undo()
        pump(0.2)
        XCTAssertEqual(editor.string, other)
        XCTAssertEqual(tabs[1].markdownContent, other)
        XCTAssertTrue(tabs[0].markdownContent.hasPrefix("typed "))
    }

    /// Answers the question about its changes at once.
    private final class AnsweringDocument: MarkdownDocument {
        var closes = true
        var questions = 0
        override func canClose(withDelegate delegate: Any, shouldClose selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
            questions += 1
            CloseQuestion.answer(closes, for: self, to: delegate, selector: selector, contextInfo: contextInfo)
        }
    }

    private func openEdited(_ closes: [Bool]) -> [AnsweringDocument] {
        closes.enumerated().map { number, closes in
            let document = AnsweringDocument()
            document.closes = closes
            document.suppressWindowCreation = true
            document.applyReplaceAll("text \(number)")
            document.updateChangeCount(.changeDone)
            NSDocumentController.shared.addDocument(document)
            if controller.document == nil { document.addWindowController(controller) }
            controller.workspace.open(document)
            return document
        }
    }

    func test_closingEditedTabs_cancelStopsTheRest() {
        let tabs = openEdited([true, false, true])
        var closed: Bool?
        controller.workspace.close(tabs) { closed = $0 }
        XCTAssertEqual(closed, false)
        XCTAssertEqual(tabs.map(\.questions), [1, 1, 0])
        XCTAssertEqual(controller.workspace.documents, [tabs[1], tabs[2]])
        XCTAssertTrue(controller.workspace.activeDocument === tabs[1], "the question is about the tab in front")
    }

    func test_closingAWindow_asksForEachEditedTab() throws {
        final class Delegate: NSObject {
            var answer: Bool?
            @objc func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) { answer = shouldClose }
        }
        let tabs = openEdited([true, false])
        let delegate = Delegate()
        let owner = try XCTUnwrap(controller.document as? MarkdownDocument)
        owner.shouldCloseWindowController(controller, delegate: delegate,
                                          shouldClose: #selector(Delegate.document(_:shouldClose:contextInfo:)), contextInfo: nil)
        XCTAssertEqual(delegate.answer, false, "Cancel keeps the window")
        XCTAssertTrue(controller.workspace.documents.contains(tabs[1]))
    }

    func test_newWindow_comesBackAtTheSavedPlace() {
        let saved = WindowStateManager.shared.restoreWindowFrame()
        defer { if let saved { WindowStateManager.shared.saveWindowFrame(saved) } }
        let screen = NSScreen.main!.visibleFrame
        let frame = NSRect(x: screen.minX + 40, y: screen.minY + 50, width: 700, height: 620)
        WindowStateManager.shared.saveWindowFrame(frame)
        let other = DocumentWindowController()
        defer { other.close() }
        XCTAssertEqual(other.window?.frame, frame)
    }

    func test_voiceOver_readsTabsAndFields() throws {
        _ = try openTabs(["a.md", "b.md"])
        func pills(_ view: NSView) -> [TabPillView] { (view as? TabPillView).map { [$0] } ?? view.subviews.flatMap(pills) }
        let all = pills(container.tabBarView!)
        XCTAssertGreaterThanOrEqual(all.count, 4)
        for pill in all {
            XCTAssertTrue(pill.isAccessibilityElement())
            XCTAssertEqual(pill.accessibilityRole(), .radioButton)
        }
        let first = try XCTUnwrap(all.first { $0.accessibilityLabel()?.contains("a.md") == true })
        XCTAssertTrue(first.accessibilityPerformPress())
        XCTAssertEqual(controller.workspace.activeDocument?.fileURL?.lastPathComponent, "a.md")
        let bar = container.showFindBar()
        XCTAssertEqual(bar.subviews.compactMap { ($0 as? NSTextField)?.isEditable == true ? $0.accessibilityLabel() : nil }, ["Find", "Replace with"])
        XCTAssertEqual(container.previewViewController?.textView.accessibilityLabel(), "Preview")
    }

    func test_closedSidebar_isHidden() throws {
        _ = try openTabs(["a.md"])
        XCTAssertEqual(container.sidebarHostView?.isHidden, true)
        container.toggleSidebar()
        XCTAssertEqual(container.sidebarHostView?.isHidden, false)
        pump(0.4)
        container.toggleSidebar()
        wait("hidden") { self.container.sidebarHostView?.isHidden == true }
    }

    func test_plainText_isSavedAsTxt() {
        func first(_ name: String) -> String? { FileTypeDescriptor.supportedLanguages.first { $0.name == name }?.extensions.first }
        XCTAssertEqual(first("Plain Text"), "txt")
        XCTAssertEqual(first("HTML"), "html")
        XCTAssertEqual(first("XML"), "xml")
        XCTAssertEqual(first("Markdown"), "md")
        for language in FileTypeDescriptor.supportedLanguages { XCTAssertFalse(language.extensions.isEmpty) }
    }

    func test_pdf_isWritten() throws {
        try open("# Title\n\n" + (0..<400).map { "paragraph \($0)\n\n" }.joined())
        let url = folder.appendingPathComponent("a.pdf")
        let info = NSPrintInfo()
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = url
        var isWritten: Bool?
        PDFExport(document, in: controller.window!).write(info) { isWritten = $0 }
        wait("the PDF") { isWritten != nil }
        XCTAssertEqual(isWritten, true)
        XCTAssertGreaterThan((try? Data(contentsOf: url))?.count ?? 0, 5_000)
    }

    /// The export cuts its pages from the print thread: the same pages as a print on the main thread.
    func test_pdf_hasThePagesOfAPrint() throws {
        let rows = (0..<60).map { "| row \($0) | " + String(repeating: "words in a cell ", count: $0 % 7 + 1) + "|\n" }.joined()
        let part = (0..<30).map { "## Heading \($0)\n\n" + String(repeating: "Words that fill a line. ", count: $0 % 9 * 4 + 1) + "\n\n> a quote\n\n" }.joined()
        try open("# Title\n\n" + part + "| a | b |\n|---|---|\n" + rows + "\n" + part)
        func info(_ name: String) -> NSPrintInfo {
            let info = NSPrintInfo()
            info.jobDisposition = .save
            info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = folder.appendingPathComponent(name)
            return info
        }
        func pages(_ name: String) -> [String] {
            let pdf = PDFDocument(url: folder.appendingPathComponent(name))
            return (0..<(pdf?.pageCount ?? 0)).map { pdf?.page(at: $0)?.string ?? "" }
        }
        var isWritten: Bool?
        PDFExport(document, in: controller.window!).write(info("export.pdf")) { isWritten = $0 }
        wait("the PDF") { isWritten != nil }
        let view = document.makePrintView(for: info("print.pdf"))
        view.layOutAll()
        let operation = document.printOperation(of: view, info: info("print.pdf"))
        (operation.showsPrintPanel, operation.showsProgressPanel) = (false, false)
        XCTAssertTrue(operation.run())
        XCTAssertGreaterThan(pages("print.pdf").count, 4, "precondition: several pages")
        XCTAssertEqual(pages("export.pdf"), pages("print.pdf"))
    }

    func test_guideNobodyWroteIn_leavesNoRecovery() throws {
        let recovery = CrashRecoveryManager.shared
        recovery.recoveryDirectoryOverride = folder.appendingPathComponent("recovery")
        defer { recovery.recoveryDirectoryOverride = nil }
        let guide = try GuideDocument.shortcuts.makeDocument()
        NSDocumentController.shared.addDocument(guide)
        defer { NSDocumentController.shared.removeDocument(guide) }
        recovery.tickForTesting()
        XCTAssertTrue(recovery.checkForRecoveries().isEmpty)
        guide.applyReplaceAll("my own words")
        guide.updateChangeCount(.changeDone)
        recovery.tickForTesting()
        XCTAssertEqual(recovery.checkForRecoveries().map(\.content), ["my own words"])
    }
}
