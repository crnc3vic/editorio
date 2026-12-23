//
//  FormatCommandTests.swift
//  EditorioTests
//
//  The Format menu, the paste of an address and Open Recent in a real window.
//

@testable import Editorio
import XCTest

final class FormatCommandTests: WindowTestCase {
    private func showEditor() {
        if !container.isShowingSource { container.toggleSourceView() }
        wait("the editor") { !self.container.isAnimatingViewSwitch && self.container.isShowingSource }
    }

    private func select(_ text: String) { editor.setSelectedRange((editor.string as NSString).range(of: text)) }

    func test_bold_inTheEditor_isOneUndoStep() throws {
        try open("some words here\n")
        showEditor()
        select("words")
        XCTAssertTrue(container.format(.bold))
        XCTAssertEqual(document.markdownContent, "some **words** here\n")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 7, length: 5))
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "some words here\n")
        document.undoManager?.redo()
        XCTAssertEqual(document.markdownContent, "some **words** here\n")
    }

    func test_everyCommand_inBothEditors() throws {
        for (name, text) in [("small.md", "one two\n"), ("large.md", "one two\n" + String(repeating: "Filler text in a line.\n", count: 6000))] {
            try open(text, name: name)
            showEditor()
            for command in FormatCommand.allCases where command != .body {
                wait("the text") { (self.editor.string as NSString).hasPrefix("one two\n") }
                select("two")
                document.undoManager?.groupsByEvent = false
                document.undoManager?.beginUndoGrouping()
                XCTAssertTrue(container.format(command), "\(command)")
                document.undoManager?.endUndoGrouping()
                XCTAssertNotEqual(document.markdownContent, text, "\(name) \(command)")
                XCTAssertEqual(document.markdownContent, editor.string, "\(name) \(command)")
                document.undoManager?.undo()
                XCTAssertEqual(document.markdownContent, text, "\(name) \(command)")
            }
            document.undoManager?.groupsByEvent = true
        }
    }

    func test_fromThePreview_formatsTheSamePlace() throws {
        try open("# Title\n\nsome words here\n")
        preview.setSelectedRange((preview.string as NSString).range(of: "words"))
        XCTAssertTrue(container.format(.bold))
        XCTAssertEqual(document.markdownContent, "# Title\n\nsome **words** here\n")
        XCTAssertTrue(container.isShowingSource)
    }

    func test_fromThePreview_withoutASelection_changesNothing() throws {
        try open("some words here\n")
        preview.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(container.format(.bold))
        XCTAssertEqual(document.markdownContent, "some words here\n")
        XCTAssertFalse(container.isShowingSource)
    }

    private func paste(_ text: String) {
        NSPasteboard.general.setPlainText(text)
        editor.paste(nil)
    }

    func test_pasteAnAddress_overText_makesALink() throws {
        try open("some words here\n\n```\nsome code\n```\n")
        showEditor()
        select("words")
        paste("https://a.b/c")
        XCTAssertEqual(document.markdownContent, "some [words](https://a.b/c) here\n\n```\nsome code\n```\n")
        select("some code")
        paste("https://a.b/c")
        XCTAssertTrue(document.markdownContent.contains("```\nhttps://a.b/c\n```"), "code stays code")
        select("here")
        paste("plain")
        XCTAssertTrue(document.markdownContent.contains("(https://a.b/c) plain\n"))
    }

    func test_pasteAnAddress_inALargeDocument_andInCode() throws {
        let filler = String(repeating: "Filler text in a line.\n", count: 6000)
        try open("some words\n" + filler)
        showEditor()
        wait("the large editor") { self.editor is EditorTextView }
        select("words")
        paste("https://a.b")
        XCTAssertTrue(document.markdownContent.hasPrefix("some [words](https://a.b)\nFiller"))
        try open("let words = 1\n", name: "a.swift", preview: false)
        select("words")
        paste("https://a.b")
        XCTAssertEqual(document.markdownContent, "let https://a.b = 1\n")
    }

    // MARK: Menus

    func test_shortcuts_areUsedOnce() throws {
        let menu = NSMenu()
        FormatMenuController().install(in: menu)
        let items = try XCTUnwrap(menu.item(withTitle: "Format")?.submenu?.items.filter { !$0.isSeparatorItem })
        XCTAssertEqual(items.map(\.title).last, "Copy as HTML")
        XCTAssertEqual(items.count, FormatCommand.allCases.count + 1)
        XCTAssertEqual(Set(items.map(\.tag)), Set(FormatCommand.allCases.map(\.rawValue)))
        let keys = items.map { "\($0.keyEquivalent) \($0.keyEquivalentModifierMask.rawValue)" }
        XCTAssertEqual(Set(keys).count, keys.count)
    }

    func test_controlCommandS_isNotSave() throws {
        func shortcut(_ flags: NSEvent.ModifierFlags, _ key: String = "s") throws -> FormatMenuController.SaveShortcut? {
            FormatMenuController.saveShortcut(try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
                characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: 1)))
        }
        XCTAssertEqual(try shortcut(.command), .save)
        XCTAssertEqual(try shortcut([.command, .capsLock], "S"), .save)
        XCTAssertEqual(try shortcut([.command, .shift], "S"), .saveAs)
        XCTAssertNil(try shortcut([.command, .control]))
        XCTAssertNil(try shortcut([.command, .option]))
        XCTAssertNil(try shortcut([]))
        XCTAssertNil(try shortcut(.command, "a"))
    }

    func test_recentFiles() {
        let menu = NSMenu()
        let urls = ["/tmp/a/readme.md", "/tmp/b/readme.md", "/tmp/c/other.md"].map { URL(fileURLWithPath: $0) }
        RecentFilesMenu.shared.fill(menu, with: urls)
        XCTAssertEqual(menu.items.map(\.title), ["readme.md — a", "readme.md — b", "other.md", "", "Clear Menu"])
        RecentFilesMenu.shared.fill(menu, with: [])
        XCTAssertEqual(menu.items.map(\.title), ["Clear Menu"])
    }

    /// The search for a shortcut must not ask macOS for the recent files: that can block for minutes.
    func test_recentFiles_areNotLoadedForAShortcut() throws {
        // A delegate that does not answer this gets its menu filled at each ⌘ key, though not without a screen.
        XCTAssertTrue(RecentFilesMenu.shared.responds(to: #selector(NSMenuDelegate.menuHasKeyEquivalent(_:for:target:action:))))
        let bar = NSMenu(), recent = NSMenu()
        recent.delegate = RecentFilesMenu.shared
        bar.addItem(withTitle: "Recent", action: nil, keyEquivalent: "").submenu = recent
        _ = bar.performKeyEquivalent(with: try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0, context: nil,
            characters: "w", charactersIgnoringModifiers: "w", isARepeat: false, keyCode: 13)))
        XCTAssertTrue(recent.items.isEmpty)
        RecentFilesMenu.shared.menuNeedsUpdate(recent)
        XCTAssertEqual(recent.items.last?.title, "Clear Menu", "opening the menu fills it")
    }
}
