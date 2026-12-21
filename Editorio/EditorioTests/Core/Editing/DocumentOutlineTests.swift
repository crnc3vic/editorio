//
//  DocumentOutlineTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class DocumentOutlineTests: XCTestCase {
    private func outline(_ text: String, _ language: String = "markdown") -> [String] {
        DocumentOutline.entries(in: text, language: language).map { String(repeating: ">", count: $0.level) + $0.title }
    }

    func test_headings_withLevelsWithoutGaps() {
        XCTAssertEqual(outline("## A\n#### B\n### C\n## D\n# E\n## F"), ["A", ">B", ">C", "D", "E", ">F"])
    }

    func test_underlinedTitles() {
        XCTAssertEqual(outline("Title\n=====\n\ntext\n\nPart\n---\n\n- item\n---\n\n---\n\n> q\n---\n| a |\n---\n"), ["Title", ">Part"])
        XCTAssertEqual(outline("Title\r\n=====\r\n\r\n## B\r\n"), ["Title", ">B"])
    }

    func test_codeAndFrontMatter_areNoHeadings() {
        XCTAssertEqual(outline("---\ntitle: x\n---\n\n# A\n\n```sh\n# no\nno\n---\n```\n\n    # no\n\n#no\n\n# B\n"), ["A", "B"])
    }

    func test_titles_withoutMarks() {
        XCTAssertEqual(outline("# **Bold** `code` [link](https://a.b) ~~x~~ snake_case _it_ #\n"), ["Bold code link x snake_case it"])
    }

    func test_locations_areLineStarts() {
        let text = "é👩‍👩‍👧\n# A\n\nB\n=\n"
        XCTAssertEqual(DocumentOutline.entries(in: text, language: "markdown").map(\.location),
                       ["# A", "B\n="].map { (text as NSString).range(of: $0).location })
    }

    func test_code_nestsByIndent() {
        XCTAssertEqual(outline("struct A {\n    func b() {}\n    struct C {\n        func d() {}\n    }\n}\nfunc e() {}\n", "swift"),
                       ["A", ">b", ">C", ">>d", "e"])
        XCTAssertEqual(outline("class A:\n\tdef b(self):\n\t\tpass\ndef c():\n", "python"), ["A", ">b", "c"])
    }

    func test_emptyTexts() {
        for text in ["", "\n", "#", "=", "===\n", "text"] { XCTAssertEqual(outline(text), [], text) }
    }

    func test_currentSection() {
        let text = "intro\n\n# A\n\ntext\n\n\n## B\n\ntext" as NSString
        let entries = DocumentOutline.entries(in: text as String, language: "markdown")
        func title(_ part: String) -> String? {
            DocumentOutline.index(at: text.range(of: part).location, in: entries, text: text).map { entries[$0].title }
        }
        XCTAssertNil(title("intro"))
        XCTAssertEqual(title("\n# A"), "A", "blank line above a heading")
        XCTAssertEqual(title("text"), "A")
        XCTAssertEqual(title("## B"), "B")
        XCTAssertEqual(DocumentOutline.index(at: text.length, in: entries, text: text), 1)
        XCTAssertNil(DocumentOutline.index(at: 0, in: [], text: text))
    }
}
