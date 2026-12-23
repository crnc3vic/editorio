//
//  LineEditingTests.swift
//  EditorioTests
//
//  Tab, Return, paste and typing over several selections, as a person does it in the window.
//

@testable import Editorio
import XCTest

final class LineEditingTests: WindowTestCase {
    private var text: String { document.markdownContent }

    private func openSource(_ text: String, selecting range: NSRange = NSRange(), name: String = "a.txt") throws {
        try open(text, name: name, preview: false)
        editor.setSelectedRange(range)
        document.undoManager?.groupsByEvent = false
    }

    /// One key or click. AppKit closes the undo group of an event at the next one.
    private func event(_ action: () -> Void) {
        document.undoManager?.beginUndoGrouping()
        action()
        document.undoManager?.endUndoGrouping()
    }

    private func undo() { document.undoManager?.undo() }

    private func type(_ key: String) { event { editor.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0)) } }

    private func paste(_ words: String) {
        NSPasteboard.general.setPlainText(words)
        event { editor.paste(nil) }
    }

    func test_tab_movesTheSelectedLines_andBacktabTakesItBack() throws {
        for size in [1, 20_000] {  // the small and the large editor
            let rest = String(repeating: "filler\n", count: size)
            try openSource("one\ntwo\n\n" + rest, selecting: NSRange(location: 0, length: 9))
            event { editor.insertTab(nil) }
            XCTAssertTrue(text.hasPrefix("\tone\n\ttwo\n\nfiller"), String(text.prefix(30)))
            event { editor.insertTab(nil) }
            event { editor.insertBacktab(nil) }
            XCTAssertTrue(text.hasPrefix("\tone\n\ttwo\n\nfiller"), String(text.prefix(30)))
            undo()
            XCTAssertTrue(text.hasPrefix("\t\tone\n"), "one undo, one step")
            undo()
            undo()
            XCTAssertTrue(text.hasPrefix("one\ntwo\n\nfiller"), String(text.prefix(30)))
            XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 9))
        }
    }

    func test_tab_usesTheIndentOfTheFile_andLeavesTheNextLineAlone() throws {
        try openSource("a:\n  b\n  c\nd\n", selecting: NSRange(location: 0, length: 3))
        event { editor.insertTab(nil) }
        XCTAssertEqual(text, "  a:\n  b\n  c\nd\n")
    }

    func test_tab_overAPartOfALine_writesATab() throws {
        try openSource("one two\n", selecting: NSRange(location: 4, length: 3))
        event { editor.insertTab(nil) }
        XCTAssertEqual(text, "one \t\n")
    }

    func test_backtab_atTheCaret_movesTheLine() throws {
        try openSource("a\n\tbc\n", selecting: NSRange(location: 4, length: 0))
        event { editor.insertBacktab(nil) }
        XCTAssertEqual(text, "a\nbc\n")
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 3, length: 0))
    }

    func test_return_keepsTheLineEndingOfTheFile() throws {
        for (ending, size) in [("\r\n", 1), ("\r", 1), ("\r\n", 20_000)] {
            let rest = String(repeating: "filler" + ending, count: size)
            try openSource("ab" + ending + rest, selecting: NSRange(location: 1, length: 0))
            event { editor.insertNewline(nil) }
            XCTAssertTrue(text.hasPrefix("a" + ending + "b" + ending + "f"), String(text.prefix(12)).debugDescription)
        }
    }

    func test_return_inAList_keepsTheLineEndingOfTheFile() throws {
        try openSource("- a\r\n- b\r\n", selecting: NSRange(location: 3, length: 0), name: "a.md")
        event { editor.insertNewline(nil) }
        XCTAssertEqual(text, "- a\r\n- \r\n- b\r\n")
        event { editor.insertNewline(nil) }
        XCTAssertEqual(text, "- a\r\n\r\n\r\n- b\r\n")
    }

    func test_eachPasteIsItsOwnUndoStep() throws {
        for size in [0, 20_000] {
            try openSource("x" + String(repeating: "filler\n", count: size), selecting: NSRange(location: 1, length: 0))
            paste("AA")
            paste("BB")
            XCTAssertTrue(text.hasPrefix("xAABB"))
            undo()
            XCTAssertTrue(text.hasPrefix("xAA") && !text.contains("BB"), String(text.prefix(12)))
            undo()
            XCTAssertFalse(text.contains("AA"))
        }
    }

    func test_typingAfterCommandD_changesEachSelection() throws {
        try openSource("one two\none three\n", selecting: NSRange(location: 0, length: 3))
        let source = container.sourceViewController!
        source.editorioSelectNextOccurrence(nil)
        XCTAssertEqual(editor.selectedRanges.count, 2)
        ["X", "Y"].forEach(type)
        XCTAssertEqual(text, "XY two\nXY three\n")
        event { editor.deleteBackward(nil) }
        XCTAssertEqual(text, "X two\nX three\n")
        for _ in 0..<3 { undo() }
        XCTAssertEqual(text, "one two\none three\n")
        XCTAssertEqual(editor.selectedRanges.count, 2, "undo brings the selections back")
    }

    func test_afterTheCaretMoves_typingIsForOnePlace() throws {
        try openSource("one two\none three\n", selecting: NSRange(location: 0, length: 3))
        container.sourceViewController!.editorioSelectNextOccurrence(nil)
        type("X")
        editor.setSelectedRange(NSRange(location: 0, length: 0))
        editor.setSelectedRange(NSRange(location: 7, length: 0))
        type("Z")
        XCTAssertEqual(text, "X two\nXZ three\n")
    }

    func test_replaceAll_isOneStep() throws {
        try openSource("a b a b a", name: "a.txt")
        let bar = container.showFindBar()
        bar.setQuerySilently("a")
        container.applyFindQuery("a", options: bar.options)
        event { container.findBar(bar, didRequestReplaceAllWith: "cc") }
        XCTAssertEqual(text, "cc b cc b cc")
        undo()
        XCTAssertEqual(text, "a b a b a")
    }

    func test_replaceAll_inALargeFile_isOneStep() throws {
        let line = "a line of the large file\n"
        try openSource(String(repeating: line, count: 6_000))
        XCTAssertTrue(editor is EditorTextView)
        let before = text
        let bar = container.showFindBar()
        bar.setQuerySilently("line")
        container.applyFindQuery("line", options: bar.options)
        event { container.findBar(bar, didRequestReplaceAllWith: "row") }
        XCTAssertEqual(text, before.replacingOccurrences(of: "line", with: "row"))
        undo()
        XCTAssertEqual(text, before)
    }

    func test_caretOfAFileJustOpened_isAtTheStart() throws {
        try open("# One\n\n" + String(repeating: "text\n\n", count: 300))
        container.toggleSourceView()
        wait("the source") { self.container.isShowingSource && !self.container.isAnimatingViewSwitch }
        XCTAssertEqual(editor.selectedRange().location, 0)
        container.sourceViewController!.displayContent(text + "more\n")
        XCTAssertEqual(editor.selectedRange().location, 0, "a text shown for the first time")
    }
}
