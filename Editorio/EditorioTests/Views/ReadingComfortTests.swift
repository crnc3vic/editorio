//
//  ReadingComfortTests.swift
//  EditorioTests
//
//  The column of the preview, the word count, and the pages in the Help menu.
//

@testable import Editorio
import XCTest

final class ReadingComfortTests: WindowTestCase {
    override func tearDown() {
        try? SettingsStore.shared.update { $0.readableLineWidth = nil }
        super.tearDown()
    }

    // MARK: Reading width

    func test_inset() {
        XCTAssertEqual(ReadingWidth.inset(for: 500, fontSize: 14, isOn: true).width, 16, "a narrow pane keeps the small margin")
        XCTAssertEqual(ReadingWidth.inset(for: 0, fontSize: 14, isOn: true).width, 16)
        XCTAssertEqual(ReadingWidth.inset(for: 2000, fontSize: 14, isOn: false).width, 16)
        let wide = ReadingWidth.inset(for: 2000, fontSize: 14, isOn: true)
        XCTAssertEqual(2000 - 2 * (wide.width + 5), 44 * 14, accuracy: 2)
        XCTAssertEqual(wide.height, 20)
    }

    func test_previewFollowsTheWindow_theZoom_andTheSetting() throws {
        try open("Some text\n")
        controller.window?.setContentSize(NSSize(width: 1500, height: 600))
        container.view.layoutSubtreeIfNeeded()
        let column = try XCTUnwrap(preview.textContainer).size.width
        XCTAssertLessThan(column, 44 * PreferencesManager.shared.fontSize + 20)
        container.previewViewController?.setZoom(1.5)
        XCTAssertGreaterThan(try XCTUnwrap(preview.textContainer).size.width, column * 1.3)
        container.previewViewController?.setZoom(1)
        ReadingWidthMenu.shared.toggle()
        XCTAssertEqual(preview.textContainerInset.width, 16)
        ReadingWidthMenu.shared.toggle()
        XCTAssertGreaterThan(preview.textContainerInset.width, 100)
        controller.window?.setContentSize(NSSize(width: 600, height: 600))
        container.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(preview.textContainerInset.width, 16)
    }

    func test_theTextAlwaysFitsThePane() throws {
        try open(String(repeating: "Some words in a line of text that is long enough to wrap around.\n\n", count: 120))
        func check(_ step: String) throws {
            let clip = try XCTUnwrap(preview.enclosingScrollView?.contentView)
            RunLoop.main.run(until: Date() + 0.05)
            wait(step) { self.preview.frame.width == clip.bounds.width }
            XCTAssertEqual(preview.frame.width, clip.bounds.width, step)
            XCTAssertGreaterThan(preview.frame.height, clip.bounds.height, step)
            XCTAssertEqual(try XCTUnwrap(preview.textContainer).size.width, clip.bounds.width - 2 * preview.textContainerInset.width, accuracy: 1, step)
        }
        for width in [1500, 800, 640, 1100, 900, 700, 1600, 660] {
            controller.window?.setContentSize(NSSize(width: width, height: 600))
            try check("window \(width)")
            container.toggleSidebar()
            try check("sidebar \(width)")
            container.toggleSidebar()
            try check("no sidebar \(width)")
            ReadingWidthMenu.shared.toggle()
            try check("setting \(width)")
        }
    }

    /// While the sidebar slides in, AppKit asks for the old width in the new, narrower pane.
    func test_theCodeAlwaysFitsThePane() throws {
        try open("let value = 1\nlet other = 2\n", name: "a.swift", preview: false)
        let source = try XCTUnwrap(container.sourceViewController)
        let clip = try XCTUnwrap(editor.enclosingScrollView?.contentView)
        editor.selectAll(nil)
        editor.setFrameSize(NSSize(width: clip.bounds.width + 220, height: 600))
        XCTAssertEqual(editor.frame.width, clip.bounds.width)
        XCTAssertEqual(clip.bounds.minX, 0)
        source.setSoftWrap(false)
        editor.setFrameSize(NSSize(width: clip.bounds.width + 220, height: 600))
        XCTAssertGreaterThan(editor.frame.width, clip.bounds.width, "long lines scroll when they do not wrap")
        source.setSoftWrap(true)
        editor.setFrameSize(NSSize(width: 9_000, height: 600))
        XCTAssertEqual(editor.frame.width, clip.bounds.width)
    }

    func test_longDocument_hasTheColumnToo() throws {
        try open(String(repeating: "Some words in a line of text.\n\n", count: 30_000))
        controller.window?.setContentSize(NSSize(width: 1500, height: 600))
        container.view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(container.previewViewController?.largePreviewTextView)
        XCTAssertGreaterThan(preview.textContainerInset.width, 100)
    }

    // MARK: Word count

    func test_words() {
        XCTAssertEqual(WordCount.of(text: "One two, three-four don’t 5.").words, 6)
        XCTAssertEqual(WordCount.of(text: "").words, 0)
        XCTAssertEqual(WordCount.of(text: "...\n - \n").words, 0)
        XCTAssertGreaterThan(WordCount.of(text: "我喜欢看书").words, 1)
        XCTAssertEqual(WordCount.of(text: "a👨‍👩‍👧b\n").characters, 3)
        XCTAssertEqual(WordCount.of(markdown: "# Title\n\nSome **bold** [link](https://a.b/c)\n\n- x\n- y\n")?.words, 6)
        XCTAssertEqual(WordCount.of(markdown: "---\ntitle: many words here\n---\nJust three words\n")?.words, 3, "settings are not read")
        XCTAssertEqual(WordCount.of(markdown: "| a | b |\n| - | - |\n| c | d |\n")?.words, 4, "cells do not run together")
        XCTAssertNil(WordCount.of(markdown: String(repeating: "x", count: WordCount.maxBytes + 1)))
    }

    func test_label() {
        XCTAssertEqual(WordCount(words: 0).label(selected: nil), "")
        XCTAssertEqual(WordCount(words: 1).label(selected: nil), "1 word · 1 min")
        XCTAssertEqual(WordCount(words: 480).label(selected: nil), "480 words · 2 min")
        XCTAssertEqual(WordCount(words: 480).label(selected: WordCount(words: 3)), "3 of 480 words")
    }

    private var label: String? {
        func texts(_ view: NSView) -> [String] { ((view as? NSTextField).map { [$0.stringValue] } ?? []) + view.subviews.flatMap(texts) }
        return container.statusBar.flatMap { texts($0) }?.first { $0.contains("word") }
    }

    func test_statusBar_followsTheText_theSelection_andTheDocument() throws {
        try open("one two three\n")
        wait("three words") { self.label == "3 words · 1 min" }
        preview.setSelectedRange(NSRange(location: 0, length: 7))
        wait("the selection in the preview") { self.label == "2 of 3 words" }
        preview.setSelectedRange(NSRange(location: 0, length: 0))
        wait("no selection in the preview") { self.label == "3 words · 1 min" }
        container.toggleSourceView()
        wait("the editor") { !self.container.isAnimatingViewSwitch }
        editor.insertText("zero ", replacementRange: NSRange(location: 0, length: 0))
        wait("four words") { self.label == "4 words · 1 min" }
        editor.setSelectedRange(NSRange(location: 0, length: 8))
        wait("the selection") { self.label == "2 of 4 words" }
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        wait("no selection") { self.label == "4 words · 1 min" }
        try open("let a = 1\n", name: "a.swift", preview: false)
        wait("no count for code") { self.label == nil }
    }

    // MARK: Guides

    func test_guides_openAndLeadToEachOther() throws {
        for guide in [GuideDocument.welcome, .plugins, .shortcuts] {
            let text = try XCTUnwrap(guide.text)
            XCTAssertTrue(text.hasPrefix("# "), guide.rawValue)
            let document = try guide.makeDocument()
            XCTAssertTrue(GuideDocument.isGuide(document))
            XCTAssertFalse(document.isDocumentEdited)
            var links: [String] = []
            func collect(_ node: MarkdownAST) {
                if node.type == .link { links.append(node.content.url ?? "") }
                node.children.forEach(collect)
            }
            collect(try XCTUnwrap(MarkdownParser.parse(text)))
            for link in links where link.hasPrefix("editorio:") { XCTAssertNotNil(GuideDocument(link: link), link) }
        }
        XCTAssertNil(GuideDocument(link: "editorio:other"))
    }

    /// The page must not name a shortcut that the menus do not have.
    func test_shortcutsPage_agreesWithTheMenus() throws {
        let old = NSApp.mainMenu
        defer { NSApp.mainMenu = old }
        let delegate = AppDelegate()
        delegate.setupMainMenu()
        delegate.setupViewMenu()
        var items: [String: Set<String>] = [:]
        func collect(_ menu: NSMenu) {
            for item in menu.items {
                if !item.keyEquivalent.isEmpty { items[item.title, default: []].insert(Self.name(of: item)) }
                if let submenu = item.submenu { collect(submenu) }
            }
        }
        collect(try XCTUnwrap(NSApp.mainMenu))
        var checked = 0
        let guide = try XCTUnwrap(MarkdownParser.parse(try XCTUnwrap(GuideDocument.shortcuts.text)))
        for table in guide.children where table.type == .table {
            for row in table.children where row.type == .tableRow {
                let cells = row.children.map(\.plainText)
                XCTAssertTrue(items[cells[0]]?.contains(cells[1]) ?? false, "\(cells) — the menu has \(items[cells[0]] ?? [])")
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 40)
    }

    private static func name(of item: NSMenuItem) -> String {
        let key = item.keyEquivalent
        var flags = item.keyEquivalentModifierMask
        if key.count == 1, key != key.lowercased() { flags.insert(.shift) }
        let names: [(NSEvent.ModifierFlags, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        return names.filter { flags.contains($0.0) }.map(\.1).joined() + key.uppercased()
    }

    func test_welcome_isShownOnce() {
        let name = "editorio-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defer { defaults.removePersistentDomain(forName: name) }
        var opened = 0
        XCTAssertTrue(GuideDocument.welcomeOnce(defaults) { opened += 1 })
        XCTAssertFalse(GuideDocument.welcomeOnce(defaults) { opened += 1 })
        wait("the page") { opened == 1 }
        XCTAssertEqual(opened, 1)
    }

    func test_tickOnTheWelcomePage_isNothingToSave() throws {
        try open("x\n")
        let guide = try GuideDocument.welcome.makeDocument()
        guide.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(guide)
        controller.workspace.open(guide)
        showPreview()
        wait("the page") { self.preview.string.contains("Welcome") }
        container.toggleTask(0, isChecked: false)
        XCTAssertTrue(guide.markdownContent.contains("- [x] Click"))
        XCTAssertFalse(guide.isDocumentEdited)
        XCTAssertEqual(guide.undoManager?.groupingLevel, 0, "a step that closes later counts as a change")
        // Real writing is something to save.
        container.toggleSourceView()
        wait("the editor") { !self.container.isAnimatingViewSwitch }
        editor.insertText("Mine", replacementRange: NSRange(location: 0, length: 0))
        XCTAssertTrue(guide.isDocumentEdited)
        guide.updateChangeCount(.changeCleared)
    }
}
