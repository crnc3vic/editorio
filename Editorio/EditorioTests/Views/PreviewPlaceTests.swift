//
//  PreviewPlaceTests.swift
//  EditorioTests
//
//  The reader's place in the preview after a reload and a zoom, and where right-to-left text starts.
//

@testable import Editorio
import XCTest

final class PreviewPlaceTests: WindowTestCase {
    private var clip: NSClipView { preview.enclosingScrollView!.contentView }

    /// The first words near the top.
    private func topLine() -> String {
        let point = NSPoint(x: preview.textContainerOrigin.x + 8, y: clip.bounds.minY + 10)
        let text = preview.string as NSString
        let index = min(preview.characterIndexForInsertion(at: point), text.length - 1)
        let start = text.paragraphRange(for: NSRange(location: index, length: 0)).location
        return text.substring(from: start).split(separator: "\n", maxSplits: 1).first.map(String.init) ?? ""
    }

    private func number(_ line: String) -> Int { Int(line.split { !$0.isNumber }.first ?? "") ?? -1 }

    private func scroll(to y: CGFloat) {
        clip.scroll(to: NSPoint(x: 0, y: y))
        preview.enclosingScrollView!.reflectScrolledClipView(clip)
        preview.layoutSubtreeIfNeeded()
        pump(0.3)
    }

    private func show(_ text: String) {
        document.applyReplaceAll(text)
        document.flushPendingParseSync()
        container.updatePreviewContent(document.renderedContent!, rawMarkdown: text)
    }

    func test_newVersionOfTheFile_keepsThePlace() throws {
        for count in [200, 30_000] {
            let text = "# Log\n\n" + (0..<count).map { "entry \($0)\n\n" }.joined()
            try open(text)
            wait("the render") { self.preview.string.contains("entry \(count - 1)") }
            pump(1)
            scroll(to: 1500)
            let before = topLine()
            XCTAssertTrue(before.hasPrefix("entry") && before != "entry 0", before)
            show(text + "added at the end\n")
            pump(1)
            XCTAssertEqual(number(topLine()), number(before), accuracy: count > 1000 ? 1 : 0, "words at the end, \(count)")
            show("new words\n\n" + text)
            pump(1)
            XCTAssertEqual(number(topLine()), number(before), accuracy: count > 1000 ? 1 : 0, "words at the start, \(count)")
        }
    }

    func test_anotherDocument_startsAtTheTop() throws {
        try open("# A\n\n" + (0..<200).map { "entry \($0)\n\n" }.joined())
        scroll(to: 1500)
        try open("# B\n\n" + (0..<200).map { "entry \($0)\n\n" }.joined(), name: "b.md")
        wait("the render") { self.preview.string.hasPrefix("B") }
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 1)
        controller.workspace.activate(at: 0)
        wait("the first render") { self.preview.string.hasPrefix("A") }
        XCTAssertEqual(clip.bounds.minY, 1500, accuracy: 30, "and the first one is where it was")
    }

    func test_zoomOfALargePreview_keepsThePlace() throws {
        try open((0..<20_000).map { $0 % 10 == 0 ? "## Section \($0)\n\n" : "Some *text* and `code` in entry \($0), long enough for a line that wraps in a narrow window.\n\n" }.joined())
        wait("the render") { self.preview.string.contains("entry 19999") }
        pump(1)
        scroll(to: 90_000)
        let before = topLine()
        for _ in 0..<2 {
            container.zoomIn()
            pump(0.15)
        }
        pump(2)
        XCTAssertEqual(number(topLine()), number(before), accuracy: 2, "\(before) → \(topLine())")
        container.resetZoom()
        pump(1)
    }

    func test_movedOffset() {
        func moved(_ offset: Int, _ old: String, _ new: String) -> Int { PreviewPlace.moved(offset, from: old as NSString, to: new as NSString) }
        XCTAssertEqual(moved(2, "abcd", "abcdef"), 2)
        XCTAssertEqual(moved(2, "abcd", "xxabcd"), 4)
        XCTAssertEqual(moved(3, "abcd", "cd"), 1)
        XCTAssertEqual(moved(4, "abcd", "x"), 1)
        let words = String(repeating: "words ", count: 12)
        XCTAssertEqual(moved(3, "12 \(words)3", "0012 \(words)45"), 5, "two parts changed")
        XCTAssertEqual(moved(0, "x", "yx"), 1)
    }

    func test_rightToLeftParagraphs_startAtTheRight() throws {
        try open("left to right text\n\nمرحبا بالعالم\n\nשלום עולם\n\n- שלום\n\n```\nשלום\n```\n")
        func side(_ word: String, options: NSString.CompareOptions = []) -> CGFloat {
            let range = (preview.string as NSString).range(of: word, options: options)
            let screen = preview.firstRect(forCharacterRange: NSRange(location: range.location, length: 1), actualRange: nil)
            return preview.convert(controller.window!.convertFromScreen(screen), from: nil).midX / preview.bounds.width
        }
        XCTAssertLessThan(side("left"), 0.5)
        XCTAssertGreaterThan(side("مرحبا"), 0.5)
        XCTAssertGreaterThan(side("שלום"), 0.5)
        XCTAssertLessThan(side("שלום", options: .backwards), 0.5, "code stays at the left")
    }

    /// Without it AppKit gives each break its style alone, on the main thread: minutes for a million paragraphs.
    func test_lineBreaks_haveTheStyleOfTheirParagraph() throws {
        try open("one\n\ntwo\n\n# Three\n\n- four\n\n> five\n\nsix\n")
        let render = try XCTUnwrap(document.renderedContent)
        let text = render.string as NSString
        for word in ["one", "two", "Three", "five"] {
            let end = NSMaxRange(text.range(of: word))
            XCTAssertEqual(text.character(at: end), 0x0A)
            XCTAssertNotNil(render.attribute(.paragraphStyle, at: end, effectiveRange: nil), word)
        }
    }

    func test_boldWord_isReplacedWithoutItsMarks() throws {
        try open("alpha **beta** gamma\n")
        let word = (preview.string as NSString).range(of: "beta")
        let place = ContentContainerViewController.place(of: word, in: preview.string as NSString, source: "alpha **beta** gamma\n") { $0 }
        XCTAssertEqual(place.range, NSRange(location: 8, length: 4))
        XCTAssertTrue(place.isExact)
    }
}
