//
//  SidebarTests.swift
//  EditorioTests
//
//  The files and the outline in a real window.
//

@testable import Editorio
import XCTest

final class SidebarTests: WindowTestCase {
    private var project: URL!
    private var sidebar: SidebarViewController { container.sidebarViewController! }
    private var tree: SidebarTreeView { sidebar.outlineView }

    override func setUpWithError() throws {
        try super.setUpWithError()
        project = FileManager.default.temporaryDirectory.appendingPathComponent("editorio-side-\(UUID().uuidString)")
        for path in ["a/deep/x.md", "a/y.swift", "b.md", "c.txt", "image.png"] {
            let url = project.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("# \(path)\n".utf8).write(to: url)
        }
    }

    override func tearDownWithError() throws {
        UserDefaults.standard.removeObject(forKey: "SidebarShowsOutline")
        try? FileManager.default.removeItem(at: project)
        try super.tearDownWithError()
    }

    private var rows: [String] {
        (0..<tree.numberOfRows).map { String(repeating: " ", count: tree.level(forRow: $0)) + (tree.item(atRow: $0) as! SidebarNode).name }
    }

    private func node(_ name: String) throws -> SidebarNode {
        try XCTUnwrap((0..<tree.numberOfRows).compactMap { tree.item(atRow: $0) as? SidebarNode }.first { $0.name == name }, name)
    }

    // MARK: Files

    func test_openFolder_showsTheSidebar_andStaysWhenTheDocumentChanges() throws {
        try open("x\n")
        XCTAssertFalse(container.isShowingSidebar)
        container.openFolder(project)
        XCTAssertTrue(container.isShowingSidebar)
        XCTAssertEqual(rows, ["a", "b.md", "c.txt"])
        container.sidebarFollowsDocument(FileManager.default.temporaryDirectory.appendingPathComponent("other.md"))
        XCTAssertEqual(sidebar.rootURL, project)
        XCTAssertEqual(tree.selectedRow, -1)
    }

    func test_reveal_opensTheFoldersAbove() throws {
        try open("x\n")
        container.openFolder(project)
        sidebar.revealFile(at: project.appendingPathComponent("a/deep/x.md"))
        XCTAssertEqual(rows, ["a", " deep", "  x.md", " y.swift", "b.md", "c.txt"])
        XCTAssertEqual(tree.selectedRow, 2)
        sidebar.revealFile(at: project.appendingPathComponent("a/deep/none.md"))
        XCTAssertEqual(tree.selectedRow, -1)
    }

    func test_openingFromTheTree_keepsTheTree() throws {
        try open("x\n")
        container.sidebarFollowsDocument(project.appendingPathComponent("b.md"))
        XCTAssertEqual(sidebar.rootURL?.path, project.path)
        sidebar.delegate?.sidebar(sidebar, didOpenFileAt: project.appendingPathComponent("a/deep/x.md"), keeps: true)
        wait("x.md") { self.tree.selectedRow == 2 }
        XCTAssertEqual(rows, ["a", " deep", "  x.md", " y.swift", "b.md", "c.txt"])
        XCTAssertEqual(container.workFolder?.path, project.path)
        // A file from somewhere else brings its own folder.
        container.sidebarFollowsDocument(folder.appendingPathComponent("a.md"))
        XCTAssertEqual(sidebar.rootURL?.path, folder.path)
    }

    func test_refresh_keepsWhatIsOpen() throws {
        try open("x\n")
        container.openFolder(project)
        sidebar.revealFile(at: project.appendingPathComponent("a/deep/x.md"))
        try Data().write(to: project.appendingPathComponent("a/deep/new.md"))
        try FileManager.default.removeItem(at: project.appendingPathComponent("c.txt"))
        sidebar.refresh()
        XCTAssertEqual(rows, ["a", " deep", "  new.md", "  x.md", " y.swift", "b.md"])
        XCTAssertEqual((tree.item(atRow: tree.selectedRow) as? SidebarNode)?.name, "x.md")
    }

    func test_changesOnTheDisk_showUp() throws {
        try open("x\n")
        container.openFolder(project)
        RunLoop.main.run(until: Date() + 1)
        try Data().write(to: project.appendingPathComponent("made.md"))
        wait("the new file") { self.rows.contains("made.md") }
    }

    func test_folderThatIsNotReadable_asksForPermission() throws {
        try open("x\n")
        let closed = project.appendingPathComponent("a")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: closed.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: closed.path) }
        sidebar.setRoot(closed)
        XCTAssertTrue(sidebar.isBlocked)
        XCTAssertTrue(rows.isEmpty)
        sidebar.setRoot(project)
        XCTAssertFalse(sidebar.isBlocked)
    }

    func test_oneClickAfterTheOther_keepsOneTab() throws {
        try open("x\n")
        let before = controller.workspace.documents.count
        func click(_ path: String, keeps: Bool = false) {
            sidebar.delegate?.sidebar(sidebar, didOpenFileAt: project.appendingPathComponent(path), keeps: keeps)
            wait(path) { self.controller.activeMarkdownDocument?.fileURL?.lastPathComponent == (path as NSString).lastPathComponent
                && (keeps || self.sidebar.peekedDocument === self.controller.activeMarkdownDocument) }
            RunLoop.main.run(until: Date() + 0.1)
        }
        click("b.md")
        XCTAssertEqual(controller.workspace.documents.count, before + 1)
        click("c.txt")
        XCTAssertEqual(controller.workspace.documents.count, before + 1, "the look at b.md is over")
        click("c.txt", keeps: true)
        XCTAssertNil(sidebar.peekedDocument)
        click("b.md")
        XCTAssertEqual(controller.workspace.documents.count, before + 2)
        // A changed file keeps its tab.
        controller.activeMarkdownDocument?.updateChangeCount(.changeDone)
        click("a/y.swift")
        XCTAssertEqual(controller.workspace.documents.count, before + 3)
        XCTAssertNotNil(controller.window)
        for document in controller.workspace.documents { document.updateChangeCount(.changeCleared) }
    }

    func test_newFile_getsAFreeName() throws {
        try open("x\n")
        container.openFolder(project)
        sidebar.newFile(in: nil)
        sidebar.newFile(in: nil)
        sidebar.newFile(in: try node("a"))
        let manager = FileManager.default
        for name in ["Untitled.md", "Untitled 2.md", "a/Untitled.md"] {
            XCTAssertTrue(manager.fileExists(atPath: project.appendingPathComponent(name).path), name)
        }
        // The name first, then the file opens under that name.
        XCTAssertTrue(tree.isRenaming)
        let field = try XCTUnwrap((tree.view(atColumn: 0, row: tree.selectedRow, makeIfNecessary: true) as? SidebarCellView)?.title)
        field.stringValue = "notes.md"
        controller.window?.makeFirstResponder(nil)
        wait("notes.md") { self.controller.activeMarkdownDocument?.fileURL?.lastPathComponent == "notes.md" }
        XCTAssertFalse(tree.isRenaming)
    }

    func test_rename_neverReplacesAFile() throws {
        try open("x\n")
        container.openFolder(project)
        sidebar.rename(try node("b.md"), to: "c.txt")
        XCTAssertEqual(try String(contentsOf: project.appendingPathComponent("c.txt"), encoding: .utf8), "# c.txt\n")
        for name in ["", "  ", ".", "..", "b.md"] { sidebar.rename(try node("b.md"), to: name) }
        XCTAssertEqual(rows, ["a", "b.md", "c.txt"])
        sidebar.rename(try node("b.md"), to: "x/y.md")
        let slash = project.appendingPathComponent("x:y.md").path
        wait("a slash does not move the file") { FileManager.default.fileExists(atPath: slash) }
        wait("the tree") { self.rows.count == 3 && !self.rows.contains("b.md") }
        sidebar.rename(try node("c.txt"), to: "C.txt")
        wait("capitals") { self.rows.contains("C.txt") }
    }

    func test_rename_takesOpenDocumentsAlong() throws {
        try open("x\n")
        container.openFolder(project)
        sidebar.delegate?.sidebar(sidebar, didOpenFileAt: project.appendingPathComponent("b.md"), keeps: true)
        wait("b.md") { self.controller.activeMarkdownDocument?.fileURL?.lastPathComponent == "b.md" }
        let document = try XCTUnwrap(controller.activeMarkdownDocument)
        sidebar.rename(try node("b.md"), to: "new.md")
        wait("the new name") { document.fileURL?.lastPathComponent == "new.md" && self.rows.contains("new.md") }
        sidebar.delegate?.sidebar(sidebar, didOpenFileAt: project.appendingPathComponent("a/y.swift"), keeps: true)
        wait("y.swift") { self.controller.activeMarkdownDocument?.fileURL?.lastPathComponent == "y.swift" }
        let inside = try XCTUnwrap(controller.activeMarkdownDocument)
        sidebar.rename(try node("a"), to: "z")
        wait("the folder's new name") { inside.fileURL?.path.hasSuffix("/z/y.swift") == true }
    }

    // MARK: Outline

    private let text = "# One\n\n" + String(repeating: "text\n\n", count: 80) + "Two\n---\n\n" + String(repeating: "text\n\n", count: 80) + "### Three\n\n" + String(repeating: "text\n\n", count: 80)

    func test_outline_isTheSameInPreviewAndSource_andJumps() throws {
        try open(text)
        XCTAssertEqual(container.outlineEntries().map(\.title), ["One", "Two", "Three"])
        XCTAssertEqual(container.outlineEntries().map(\.level), [0, 1, 2])
        for isSource in [false, true] {
            if isSource {
                container.toggleSourceView()
                wait("the editor") { !self.container.isAnimatingViewSwitch }
            }
            let entries = container.outlineEntries()
            XCTAssertEqual(entries.map(\.title), ["One", "Two", "Three"])
            for index in [2, 1, 0] {
                container.show(entries[index])
                XCTAssertEqual(container.sidebarOutlineIndex(sidebar, in: entries), index, "source: \(isSource)")
            }
        }
        XCTAssertEqual(editor.selectedRange().location, 0)
    }

    func test_outlineList_followsTheText() throws {
        try open(text)
        container.toggleSidebar()
        sidebar.mode = .outline
        let list = try XCTUnwrap(sidebar.view.subviews.compactMap { $0 as? OutlineListView }.first)
        wait("the headings") { list.entries.count == 3 && list.markedIndex == 0 }
        container.show(list.entries[1])
        wait("the mark") { list.markedIndex == 1 }
        container.toggleSourceView()
        wait("the source") { list.entries.last?.location == (self.text as NSString).range(of: "### Three").location }
        editor.insertText("## Zero\n", replacementRange: NSRange(location: 0, length: 0))
        wait("the new heading") { list.entries.first?.title == "Zero" }
        try open("let a = 1\n", name: "a.swift", preview: false)
        wait("no headings") { list.entries.isEmpty }
    }

    func test_revealLine_selectsTheMatch() throws {
        try open("one\ntwo needle\nthree\n")
        container.reveal(line: 2, column: 5, length: 6)
        wait("the editor") { self.container.isShowingSource && !self.container.isAnimatingViewSwitch }
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "needle")
        container.reveal(line: 2, column: 5, length: 600)
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "needle", "not over the end of the line")
        container.reveal(line: 99)
        XCTAssertEqual(editor.selectedRange().length, 0)
    }

    func test_sidebar_doesNotCutTheTopMargin() throws {
        try open(text)
        let clip = try XCTUnwrap(preview.enclosingScrollView?.contentView)
        XCTAssertEqual(clip.bounds.minY, 0)
        container.toggleSidebar()
        RunLoop.main.run(until: Date() + 0.5)
        XCTAssertEqual(clip.bounds.minY, 0)
    }

    func test_everyHeading_comesToTheTopOfThePreview() throws {
        let text = (1...10).map { part in
            "# Heading \(part)\n\n" + (0..<12).map { "Filler line \(part).\($0) text text.\n\n" }.joined()
        }.joined()
        // The first jump after opening is the hard one: most of the text has no place yet.
        for (height, order) in [(500, [7, 2, 6, 0, 8]), (700, [8, 1]), (1_000, [7, 0]), (1_000, [6, 7])] {
            try open(text, name: "\(height)-\(order[0]).md")
            controller.window?.setContentSize(NSSize(width: 1_100, height: height))
            if !container.isShowingSidebar { container.toggleSidebar() }
            pump(0.5)
            let scroll = try XCTUnwrap(preview.enclosingScrollView)
            for index in order {
                let entry = container.outlineEntries()[index]
                container.show(entry)
                pump(0.1)
                let top = try XCTUnwrap(SplitAnchorScroll.topVisibleOffset(in: preview, scrollView: scroll))
                XCTAssertEqual(Double(top), Double(entry.location), accuracy: 12, "\(entry.title), \(height)")
            }
        }
    }
}
