//
//  PreviewInteractionTests.swift
//  EditorioTests
//
//  Clicks and keys in the preview, in a real window, for the small and the large text view.
//

@testable import Editorio
import XCTest

final class PreviewInteractionTests: XCTestCase {
    private var folder: URL!
    private var controller: DocumentWindowController!
    private var document: MarkdownDocument!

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

    private func open(_ text: String, name: String = "a.md", preview: Bool = true) throws {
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

    private func showPreview() {
        if container.isSplitView { container.setSplitView(false) }
        if container.isShowingSource { container.toggleSourceView() }
        wait("the preview") { !self.container.isAnimatingViewSwitch && !self.container.isShowingSource && !self.preview.string.isEmpty }
        container.view.layoutSubtreeIfNeeded()
    }

    private var container: ContentContainerViewController { controller.contentContainer! }
    private var preview: NSTextView { container.previewViewController!.visibleTextView }
    private var editor: NSTextView { container.sourceViewController!.editableTextView()! }
    private func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(_ what: String, _ condition: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(8)
        while !condition(), Date() < end { pump(0.02) }
        XCTAssertTrue(condition(), what, line: line)
    }

    private func point(_ index: Int, dx: CGFloat = 0.5) -> NSPoint {
        let screen = preview.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
        let rect = preview.convert(controller.window!.convertFromScreen(screen), from: nil)
        return NSPoint(x: rect.minX + rect.width * dx, y: rect.midY)
    }

    private func place(of text: String) -> Int { (preview.string as NSString).range(of: text).location }

    private func click(_ text: String) {
        let index = place(of: text)
        XCTAssertNotEqual(index, NSNotFound, text)
        preview.setSelectedRange(NSRange(location: index, length: 0))
        container.previewViewController!.previewClicked(at: point(index), in: preview)
    }

    private func key(_ characters: String, code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: controller.window!.windowNumber,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }

    // MARK: Which keys

    func test_whichKeysStartEditing() {
        for text in ["a", "Z", "ž", "1", "#", "-", "@", ""] { XCTAssertTrue(PreviewViewController.startsEditing(key(text)), text) }
        XCTAssertTrue(PreviewViewController.startsEditing(key("@", .option)))
        XCTAssertTrue(PreviewViewController.startsEditing(key("\r", code: 36)))
        for text in [" ", "\u{A0}", "\t", "\u{1B}", "\u{7F}", "\u{F700}", "\u{F704}", "\u{F72D}"] {
            XCTAssertFalse(PreviewViewController.startsEditing(key(text)), text.debugDescription)
        }
        XCTAssertFalse(PreviewViewController.startsEditing(key("c", .command)))
        XCTAssertFalse(PreviewViewController.startsEditing(key("c", .control)))
    }

    // MARK: Typing

    func test_typing_afterAClick_writesThere_andUndoTakesItBack() throws {
        try open("# Title\n\nSome **bold** words here.\n")
        click("words")
        XCTAssertTrue(container.previewViewController!.previewTyped(key("X")))
        XCTAssertEqual(document.markdownContent, "# Title\n\nSome **bold** Xwords here.\n")
        XCTAssertTrue(container.isShowingSource)
        wait("the switch ends") { !self.container.isAnimatingViewSwitch }
        XCTAssertTrue(controller.window!.firstResponder === editor)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 24, length: 0))
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "# Title\n\nSome **bold** words here.\n")
    }

    func test_typing_withoutAPlace_writesNothing() throws {
        try open("one\n\ntwo\n")
        preview.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertTrue(container.previewViewController!.previewTyped(key("j")))
        XCTAssertEqual(document.markdownContent, "one\n\ntwo\n")
        XCTAssertFalse(container.isShowingSource)
        XCTAssertFalse(document.isDocumentEdited)
    }

    func test_return_onlySwitches() throws {
        try open("one\n\ntwo\n")
        click("two")
        XCTAssertTrue(container.previewViewController!.previewTyped(key("\r", code: 36)))
        XCTAssertTrue(container.isShowingSource)
        XCTAssertEqual(document.markdownContent, "one\n\ntwo\n")
        XCTAssertEqual(editor.selectedRange().location, 5)
    }

    func test_typing_overASelection() throws {
        try open("Some plain words, some **strong** ones.\n")
        preview.setSelectedRange((preview.string as NSString).range(of: "plain"))
        _ = container.previewViewController!.previewTyped(key("X"))
        XCTAssertEqual(document.markdownContent, "Some X words, some **strong** ones.\n")
    }

    func test_typing_overASelectionWithMarkup_takesNothingAway() throws {
        try open("Some **strong** ones.\n")
        preview.setSelectedRange((preview.string as NSString).range(of: "me strong on"))
        _ = container.previewViewController!.previewTyped(key("X"))
        XCTAssertEqual(document.markdownContent, "SoXme **strong** ones.\n")
    }

    func test_typing_inSplitView_goesToTheEditorBeside() throws {
        try open("one\n\ntwo\n")
        container.setSplitView(true)
        wait("split") { self.container.isSplitView && !self.preview.string.isEmpty }
        pump(0.3)
        click("two")
        _ = container.previewViewController!.previewTyped(key("X"))
        XCTAssertTrue(container.isSplitView)
        XCTAssertEqual(document.markdownContent, "one\n\nXtwo\n")
    }

    func test_typing_inALargeDocument() throws {
        let filler = (0..<6000).map { "Paragraph number \($0) with some text.\n\n" }.joined()
        try open("# Big\n\n" + filler)
        XCTAssertTrue(preview is EditorTextView)
        click("number 3 with")
        _ = container.previewViewController!.previewTyped(key("X"))
        XCTAssertTrue(document.markdownContent.contains("Paragraph Xnumber 3 with"))
        XCTAssertEqual(document.markdownContent.utf16.count, filler.utf16.count + 8)
    }

    func test_anEmptyFile_opensInTheEditor_andAFullOneInThePreview() throws {
        try open("", preview: false)
        XCTAssertEqual(document.preferredDisplayMode, .source)
        try open("text", name: "b.md", preview: false)
        XCTAssertNil(document.preferredDisplayMode)
    }

    func test_anOpenedPreview_hasTheFocus() throws {
        try open("one\n\ntwo\n")
        wait("the preview has the focus") { self.controller.window!.firstResponder === self.preview }
        try open("three\n", name: "b.md")
        wait("and in the next tab") { self.controller.window!.firstResponder === self.preview }
    }

    // MARK: Tasks

    func test_clickOnABox_ticksIt_andOnlyIt() throws {
        try open("- [ ] first\n- [x] second\n- [ ] third\n")
        // AppKit makes one undo step of each click. A test sends no events, so it does that itself.
        document.undoManager?.groupsByEvent = false
        func click(_ text: String) {
            document.undoManager?.beginUndoGrouping()
            self.click(text)
            document.undoManager?.endUndoGrouping()
        }
        click("☑")
        XCTAssertEqual(document.markdownContent, "- [ ] first\n- [ ] second\n- [ ] third\n")
        XCTAssertFalse(container.isShowingSource)
        wait("the preview follows") { !self.preview.string.contains("☑") }
        click("☐")
        XCTAssertEqual(document.markdownContent, "- [x] first\n- [ ] second\n- [ ] third\n")
        controller.window?.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "- [ ] first\n- [ ] second\n- [ ] third\n")
    }

    func test_clickBesideABox_changesNothing() throws {
        try open("- [ ] first\n")
        click("first")
        XCTAssertEqual(document.markdownContent, "- [ ] first\n")
    }

    func test_task_inALargeDocument() throws {
        try open("- [ ] first\n\n" + String(repeating: "Some more text in here.\n\n", count: 6000))
        XCTAssertTrue(preview is EditorTextView)
        click("☐")
        XCTAssertTrue(document.markdownContent.hasPrefix("- [x] first\n"))
    }

    // MARK: Places

    func test_target_isOnlyWhatLiesUnderThePointer() throws {
        try open("A [link](https://a.b)\n\nplain\n")
        let controller = container.previewViewController!
        XCTAssertEqual(controller.target(at: point(place(of: "link")), in: preview), .link("https://a.b", text: "link"))
        XCTAssertNil(controller.target(at: point(place(of: "plain")), in: preview))
        var right = point(place(of: "link") + 3)
        right.x += 60
        XCTAssertNil(controller.target(at: right, in: preview), "the empty space after a link is no link")
    }

    func test_headings_scroll() throws {
        let filler = String(repeating: "Some text.\n\n", count: 80)
        try open("# Top\n\n\(filler)<h2>In HTML</h2>\n\n\(filler)> ## In a quote\n\n\(filler)## Usage\n\n\(filler)## Usage\n\n\(filler)")
        let view = container.previewViewController!
        func top() -> CGFloat { view.scrollView.contentView.bounds.origin.y }
        var last: CGFloat = 0
        for anchor in ["in-html", "in-a-quote", "usage", "usage-1"] {
            XCTAssertTrue(view.scrollToHeading(anchor), anchor)
            XCTAssertGreaterThan(top(), last + 100, anchor)
            last = top()
        }
        XCTAssertFalse(view.scrollToHeading("nothing"))
        XCTAssertEqual(top(), last)
        XCTAssertTrue(view.scrollToHeading("top"))
        XCTAssertLessThan(top(), 30)
    }

    func test_linkToAnotherFile_opensItAtItsHeading() throws {
        let filler = String(repeating: "Some text.\n\n", count: 80)
        try Data("# Other\n\n\(filler)## Far down\n\n\(filler)".utf8).write(to: folder.appendingPathComponent("other page.md"))
        try open("[go](other%20page.md#far-down) [wiki](<other page>) [gone](missing.md)\n")
        let count = NSDocumentController.shared.documents.count
        click("gone")
        XCTAssertEqual(NSDocumentController.shared.documents.count, count)
        click("go")
        wait("the other file") { NSDocumentController.shared.documents.contains { $0.fileURL?.lastPathComponent == "other page.md" } }
        let other = NSDocumentController.shared.documents.first { $0.fileURL?.lastPathComponent == "other page.md" }
        other?.close()
    }

    // MARK: Code

    func test_copyButton() throws {
        try open("Text\n\n```swift\nlet a = 1\nlet b = 2\n```\n\nMore\n\n```\nsecond\n```\n")
        let hover = container.previewViewController!.hover
        hover.showButton(at: point(place(of: "let b")), in: preview)
        XCTAssertFalse(hover.button.isHidden)
        hover.copyCode()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "let a = 1\nlet b = 2")
        XCTAssertEqual(hover.button.title, "Copied")
        hover.showButton(at: point(place(of: "second")), in: preview)
        XCTAssertEqual(hover.button.title, "Copy")
        hover.copyCode()
        XCTAssertEqual(NSPasteboard.general.string(forType: .string), "second")
        hover.showButton(at: point(place(of: "More")), in: preview)
        XCTAssertTrue(hover.button.isHidden)
    }

    func test_menu_offersWhatIsThere() throws {
        try open("A [link](https://a.b)\n\n```\ncode\n```\n")
        func titles(_ text: String) -> [String] {
            let place = preview.convert(point(place(of: text)), to: nil)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: place, modifierFlags: [], timestamp: 0,
                                           windowNumber: controller.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            return preview.menu(for: event)!.items.filter { !$0.isSeparatorItem }.map(\.title)
        }
        XCTAssertEqual(titles("link"), ["Open Link", "Copy Link", "Copy", "Select All", "Edit Here"])
        XCTAssertEqual(titles("code"), ["Copy Code Block", "Copy", "Select All", "Edit Here"])
        XCTAssertEqual(titles("A "), ["Copy", "Select All", "Edit Here"])
    }
}

final class PreviewLinkTests: XCTestCase {
    private let document = URL(fileURLWithPath: "/notes/project/readme.md")

    private func link(_ target: String, _ text: String = "text") -> PreviewLink { PreviewLink(target: target, text: text, document: document) }
    private func file(_ path: String, _ heading: String? = nil) -> PreviewLink { .file(URL(fileURLWithPath: path), heading: heading) }

    func test_kinds() {
        XCTAssertEqual(link("https://a.b/c?d#e"), .web(URL(string: "https://a.b/c?d#e")!, isDisguised: false))
        XCTAssertEqual(link("HTTPS://a.b"), .web(URL(string: "HTTPS://a.b")!, isDisguised: false))
        XCTAssertEqual(link("mailto:a@b.c", "a@b.c"), .web(URL(string: "mailto:a@b.c")!, isDisguised: false))
        XCTAssertEqual(link("#usage"), .heading("usage"))
        XCTAssertEqual(link("#"), .heading(""))
        XCTAssertEqual(link("setup.md"), file("/notes/project/setup.md"))
        XCTAssertEqual(link("./docs/a%20b.md#Part-1"), file("/notes/project/docs/a b.md", "Part-1"))
        XCTAssertEqual(link("../other.md"), file("/notes/other.md"))
        XCTAssertEqual(link("/abs/x.md"), file("/abs/x.md"))
        XCTAssertEqual(link("file:///abs/x%20y.md#z"), file("/abs/x y.md", "z"))
        XCTAssertEqual(link("100%.md"), file("/notes/project/100%.md"))
        XCTAssertEqual(link("setup.md?raw=1"), file("/notes/project/setup.md"))
    }

    func test_neverOpened() {
        for target in ["javascript:alert(1)", "data:text/html,x", "vbscript:x", "ssh://host", "x-apple.systempreferences:", "tel:123",
                       "file://server/share/x.md", "//server/x", "", "  "] {
            XCTAssertEqual(link(target), .blocked, target)
        }
        XCTAssertEqual(PreviewLink(target: "a.md", text: "", document: nil), .blocked)
    }

    func test_aTextThatNamesAnotherSite() {
        func isDisguised(_ text: String, _ target: String) -> Bool {
            if case .web(_, let result) = link(target, text) { return result }
            return false
        }
        XCTAssertTrue(isDisguised("https://bank.com", "https://evil.com"))
        XCTAssertTrue(isDisguised("www.bank.com/login", "https://evil.com/bank.com"))
        XCTAssertTrue(isDisguised("bank.com", "https://bank.com.evil.com"))
        XCTAssertFalse(isDisguised("bank.com", "https://www.bank.com/login"))
        XCTAssertFalse(isDisguised("the bank", "https://evil.com"))
        XCTAssertFalse(isDisguised("README.md", "https://github.com/a/README.md"))
        XCTAssertFalse(isDisguised("v2.0", "https://a.b"))
        XCTAssertFalse(isDisguised("Node.js", "https://nodejs.org"))
    }
}
