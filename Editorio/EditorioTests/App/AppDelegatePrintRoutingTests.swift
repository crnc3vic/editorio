//
//  AppDelegatePrintRoutingTests.swift
//  EditorioTests
//
//  Created on 2026-10-21 (own file: AppDelegateTests.swift is over its size cap).
//

import XCTest
@testable import Editorio

final class AppDelegatePrintRoutingTests: XCTestCase {

    private var sut: AppDelegate!

    override func setUp() {
        super.setUp()
        sut = AppDelegate()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    private func findMenu(titled title: String) -> NSMenu? {
        NSApp.mainMenu?.items.first { $0.title == title }?.submenu
    }

    /// Blank-PDF report: Export/Print must target the delegate (which resolves
    /// the visible workspace tab), never the responder chain's `wc.document`,
    /// the window's first-bound and possibly empty untitled document.
    func test_fileMenu_exportPDFAndPrint_targetVisibleTabNotResponderChain() {
        sut.applicationWillFinishLaunching(Notification(name: NSApplication.willFinishLaunchingNotification))
        let fileMenu = findMenu(titled: "File")
        let export = fileMenu?.items.first { $0.title == "Export as PDF…" }
        let print = fileMenu?.items.first { $0.title == "Print…" }

        XCTAssertTrue(export?.target === sut)
        XCTAssertEqual(export?.action, #selector(AppDelegate.handleExportPDFMenuClick(_:)))
        XCTAssertEqual(export?.keyEquivalent, "e")
        XCTAssertEqual(export?.keyEquivalentModifierMask, [.command, .shift])
        XCTAssertTrue(print?.target === sut)
        XCTAssertEqual(print?.action, #selector(AppDelegate.handlePrintMenuClick(_:)))
        XCTAssertEqual(print?.keyEquivalentModifierMask, [.command, .option])
        for item in fileMenu?.items ?? [] {
            XCTAssertNotEqual(item.action, #selector(NSDocument.saveToPDF(_:)), "responder-chain PDF export is back")
            XCTAssertNotEqual(item.action, #selector(NSDocument.printDocument(_:)), "responder-chain print is back")
        }
    }

    /// The PDF panel's default file name comes from the job title; the
    /// windowless print view otherwise yields "Untitled" for every tab.
    func test_printOperation_jobTitleIsDocumentDisplayName() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("print-title-\(UUID().uuidString).md")
        try "# Title\n\nbody\n".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = try MarkdownDocument(contentsOf: url, ofType: "net.daringfireball.markdown")
        let operation = try doc.printOperation(withSettings: [:])
        XCTAssertEqual(operation.jobTitle, (doc.displayName as NSString).deletingPathExtension)
        XCTAssertTrue(operation.jobTitle?.hasPrefix("print-title-") ?? false)
        XCTAssertFalse(operation.jobTitle?.hasSuffix(".md") ?? true, "PDF panel would suggest name.md.pdf")
    }

    /// AppKit adds an Open Recent of its own while the app launches.
    func test_openRecent_isOnceInTheFileMenu() {
        let bar = NSMenu(), file = NSMenu(title: "File")
        bar.addItem(withTitle: "File", action: nil, keyEquivalent: "").submenu = file
        for delegate in [nil, RecentFilesMenu.shared] {
            let recent = NSMenu(title: "Open Recent")
            recent.addItem(withTitle: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
            recent.delegate = delegate
            file.addItem(withTitle: "Open Recent", action: nil, keyEquivalent: "").submenu = recent
        }
        RecentFilesMenu.shared.removeSystemMenu(from: bar)
        XCTAssertEqual(file.items.count, 1)
        XCTAssertTrue(file.items.first?.submenu?.delegate === RecentFilesMenu.shared)
        XCTAssertEqual(findMenu(titled: "File")?.items.filter { $0.title == "Open Recent" }.count, 1, "in the running app")
    }
}
