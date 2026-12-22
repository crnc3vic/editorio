//
//  RichCopyTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class RichCopyTests: WindowTestCase {
    private var pasteboard: NSPasteboard { .general }

    private func pasted() throws -> NSAttributedString {
        let data = try XCTUnwrap(pasteboard.data(forType: .rtf))
        return try NSAttributedString(data: data, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
    }

    private let text = "# Title\n\nSome **bold** and [site](https://x.y/z), [file](b.md) and `code`.\n\n- item\n\n| a | b |\n| - | - |\n| 1 | 2 |\n"

    func test_copy_keepsTheFormatting_withoutTheColours() throws {
        try open(text)
        preview.selectAll(nil)
        preview.copy(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), preview.string)
        let copy = try pasted()
        let string = copy.string as NSString
        func attribute(_ key: NSAttributedString.Key, on text: String) -> Any? {
            copy.attribute(key, at: string.range(of: text).location, effectiveRange: nil)
        }
        let title = try XCTUnwrap(attribute(.font, on: "Title") as? NSFont), body = try XCTUnwrap(attribute(.font, on: "Some") as? NSFont)
        XCTAssertGreaterThan(title.pointSize, body.pointSize)
        XCTAssertTrue((attribute(.font, on: "bold") as? NSFont)?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
        XCTAssertTrue((attribute(.font, on: "code") as? NSFont)?.isFixedPitch ?? false)
        XCTAssertFalse(body.fontName.hasPrefix("."), body.fontName)
        XCTAssertEqual((attribute(.link, on: "site") as? URL)?.absoluteString, "https://x.y/z")
        XCTAssertNil(attribute(.link, on: "file"), "a relative address leads nowhere in a mail")
        XCTAssertNil(attribute(.foregroundColor, on: "Some"))
        XCTAssertNil(attribute(.backgroundColor, on: "code"))
        XCTAssertFalse((attribute(.paragraphStyle, on: "1") as? NSParagraphStyle)?.textBlocks.isEmpty ?? true, "a table stays a table")
    }

    func test_copy_hasTheSameSize_atEveryZoom() throws {
        try open(text)
        container.previewViewController?.setZoom(2)
        preview.setSelectedRange((preview.string as NSString).range(of: "Some"))
        preview.copy(nil)
        let font = try XCTUnwrap(try pasted().attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
        XCTAssertEqual(font.pointSize, PreferencesManager.shared.fontSize, accuracy: 0.6)
    }

    func test_picturesAndLongText() {
        let picture = NSMutableAttributedString(string: "a\u{FFFC}b", attributes: [.font: NSFont.systemFont(ofSize: 12)])
        RichCopy.write(picture, to: pasteboard)
        XCTAssertEqual(pasteboard.string(forType: .string), "ab")
        XCTAssertNotNil(pasteboard.data(forType: .rtf))
        RichCopy.write(NSAttributedString(string: String(repeating: "x", count: RichCopy.maxLength + 1)), to: pasteboard)
        XCTAssertNil(pasteboard.data(forType: .rtf))
        XCTAssertEqual(pasteboard.string(forType: .string)?.count, RichCopy.maxLength + 1)
    }

    func test_longestFormattedCopy_isFast() throws {
        try PerfBudget.skipUnlessEnforced()
        let line = NSMutableAttributedString(string: "Some text with ", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        line.append(NSAttributedString(string: "bold\n", attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]))
        let text = NSMutableAttributedString()
        while text.length + line.length <= RichCopy.maxLength { text.append(line) }
        let start = Date()
        RichCopy.write(text, to: pasteboard)
        XCTAssertLessThan(Date().timeIntervalSince(start), 1)
    }

    func test_copyInTheEditor_staysPlain() throws {
        try open(text)
        container.toggleSourceView()
        wait("the editor") { !self.container.isAnimatingViewSwitch }
        editor.selectAll(nil)
        editor.copy(nil)
        XCTAssertNil(pasteboard.data(forType: .rtf))
        XCTAssertEqual(pasteboard.string(forType: .string), text)
    }

    func test_copyAsHTML_takesTheSelection_orTheWholeDocument() throws {
        try open("# A\n\nSome **bold** text\n\nEnd\n")
        func copied() -> String? {
            pasteboard.clearContents()
            container.copyAsHTML()
            wait("the clipboard") { self.pasteboard.string(forType: .string) != nil }
            return pasteboard.string(forType: .string)
        }
        preview.setSelectedRange(NSRange(location: 0, length: 0))
        XCTAssertEqual(copied(), "<h1 id=\"a\">A</h1>\n<p>Some <strong>bold</strong> text</p>\n<p>End</p>\n")
        // Half a word in bold: the whole line, so no mark is cut.
        preview.setSelectedRange((preview.string as NSString).range(of: "bol"))
        XCTAssertEqual(copied(), "<p>Some <strong>bold</strong> text</p>\n")
        container.toggleSourceView()
        wait("the editor") { !self.container.isAnimatingViewSwitch }
        editor.setSelectedRange((editor.string as NSString).range(of: "**bold**"))
        XCTAssertEqual(copied(), "<p><strong>bold</strong></p>\n")
    }

    func test_quotesAndAlerts_stayOutOfTheNextTable() throws {
        try open("> [!NOTE]\n> Mind this.\n\n> Quoted\n>> Deeper\n\n| A | B |\n|---|---|\n| one | two |\n")
        let rtf = try XCTUnwrap(RichCopy.rtf(of: try XCTUnwrap(preview.textStorage)))
        let read = try NSAttributedString(data: rtf, options: [.documentType: NSAttributedString.DocumentType.rtf], documentAttributes: nil)
        func style(_ word: String) throws -> NSParagraphStyle {
            let place = (read.string as NSString).range(of: word).location
            return try XCTUnwrap(read.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle, word)
        }
        for word in ["Mind this", "Quoted", "Deeper"] {
            XCTAssertEqual(try style(word).textBlocks, [], word)
            XCTAssertGreaterThan(try style(word).headIndent, 10, word)
        }
        XCTAssertGreaterThan(try style("Deeper").headIndent, try style("Quoted").headIndent)
        for word in ["A\n", "one", "two"] { XCTAssertEqual(try style(word).textBlocks.count, 1, word) }
    }
}
