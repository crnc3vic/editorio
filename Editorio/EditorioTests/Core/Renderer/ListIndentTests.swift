//
//  ListIndentTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class ListIndentTests: XCTestCase {
    private func style(of text: String, in markdown: String) throws -> NSParagraphStyle {
        let shown = MarkdownRenderer.render(try XCTUnwrap(MarkdownParser.parse(markdown)))
        let place = (shown.string as NSString).range(of: text)
        XCTAssertNotEqual(place.location, NSNotFound, text)
        return try XCTUnwrap(shown.attribute(.paragraphStyle, at: place.location, effectiveRange: nil) as? NSParagraphStyle, text)
    }

    func test_eachLevel_standsFurtherIn() throws {
        for (markdown, words) in [
            ("- aa\n  - bb\n    - cc\n  - dd\n- ee\n", [("aa", 24), ("bb", 48), ("cc", 72), ("dd", 48), ("ee", 24)]),
            ("1. aa\n   1. bb\n2. cc\n", [("aa", 24), ("bb", 48), ("cc", 24)]),
            ("- [ ] aa\n  - [x] bb\n  - cc\n- [ ] dd\n", [("aa", 24), ("bb", 48), ("cc", 48), ("dd", 24)]),
            ("> - aa\n>   - bb\n", [("aa", 24), ("bb", 48)]),
            ("<ul><li>aa<ul><li>bb</li></ul></li></ul>", [("aa", 24), ("bb", 48)]),
        ] as [(String, [(String, CGFloat)])] {
            for (word, indent) in words {
                let style = try style(of: word, in: markdown)
                XCTAssertEqual(style.headIndent, indent, "\(word) in \(markdown)")
                XCTAssertEqual(style.firstLineHeadIndent, indent - 16, "\(word) in \(markdown)")
            }
        }
    }

    func test_moreParagraphs_startWhereTheTextStarts() throws {
        let markdown = "- one\n\n  two\n\n  - three\n\n    four\n\n  five\n"
        for (word, first, head) in [("one", 8, 24), ("two", 24, 24), ("three", 32, 48), ("four", 48, 48), ("five", 24, 24)] as [(String, CGFloat, CGFloat)] {
            let style = try style(of: word, in: markdown)
            XCTAssertEqual(style.firstLineHeadIndent, first, word)
            XCTAssertEqual(style.headIndent, head, word)
        }
    }

    func test_tabInCode_isFourLettersWide_atEveryIndentAndZoom() throws {
        let letter = { (font: NSFont) in ("0" as NSString).size(withAttributes: [.font: font]).width }
        for (text, indent) in [("```\n\tcode\n```\n", CGFloat(16)), ("- one\n\n  ```\n  \tcode\n  ```\n", 40)] {
            let rendered = MarkdownRenderer.render(try XCTUnwrap(MarkdownParser.parse(text)))
            for zoom in [CGFloat(1), 1.5] {
                let shown = PreviewZoom.scaled(rendered, by: zoom)
                let place = (shown.string as NSString).range(of: "code").location
                let style = try XCTUnwrap(shown.attribute(.paragraphStyle, at: place, effectiveRange: nil) as? NSParagraphStyle)
                let font = try XCTUnwrap(shown.attribute(.font, at: place, effectiveRange: nil) as? NSFont)
                XCTAssertEqual(try XCTUnwrap(style.tabStops.first).location, indent + 4 * letter(font), accuracy: 0.5)
                XCTAssertEqual(style.headIndent, indent)
            }
        }
    }

    func test_codeAndTables() throws {
        let code = "- one\n\n  ```\n  code1\n  code2\n  ```\n\n  - two\n\n    ```\n    code3\n    ```\n"
        XCTAssertEqual(try style(of: "code1", in: code).headIndent, 40)
        XCTAssertEqual(try style(of: "code2", in: code).firstLineHeadIndent, 40)
        XCTAssertEqual(try style(of: "code3", in: code).headIndent, 64)
        XCTAssertEqual(CodeSource.paragraphStyle.headIndent, 16, "the shared style stays")
        XCTAssertEqual(try style(of: "code", in: "```\ncode\n```\n").headIndent, 16)
        XCTAssertFalse(try style(of: "cell", in: "- one\n\n  | a |\n  | - |\n  | cell |\n").textBlocks.isEmpty)
    }

    func test_quoteInAnItem_movesIn_andOneOutsideStays() throws {
        func margin(_ markdown: String) throws -> CGFloat { try XCTUnwrap(try style(of: "quoted", in: markdown).textBlocks.first).width(for: .margin, edge: .minX) }
        XCTAssertEqual(try margin("> quoted\n"), 0)
        XCTAssertEqual(try margin("- a\n\n  > quoted\n"), 24)
        XCTAssertEqual(try margin("- a\n  - b\n\n    > quoted\n"), 48)
    }
}
