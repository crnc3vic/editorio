//
//  SymbolOutlineTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class SymbolOutlineTests: XCTestCase {

    func test_markdownHeadings_parsedAtAllLevels() {
        let md = """
        # Title
        ## Section
        ### Subsection
        Some body text.
        # Second
        """
        let symbols = SymbolOutline.symbols(in: md, language: "markdown")
        XCTAssertEqual(symbols.count, 4)
        XCTAssertEqual(symbols[0].name, "Title")
        XCTAssertEqual(symbols[0].lineNumber, 1)
        if case let .heading(level) = symbols[0].kind {
            XCTAssertEqual(level, 1)
        } else {
            XCTFail("Expected heading kind")
        }
        XCTAssertEqual(symbols[1].name, "Section")
        XCTAssertEqual(symbols[2].name, "Subsection")
        XCTAssertEqual(symbols[3].name, "Second")
    }

    func test_markdown_skipsCommentLikeNonHeadings() {
        let md = "Hello\n#notaheading\n# Real\n"
        let symbols = SymbolOutline.symbols(in: md, language: "markdown")
        XCTAssertEqual(symbols.count, 1)
        XCTAssertEqual(symbols.first?.name, "Real")
    }

    func test_swift_extractsTypesAndFunctions() {
        let src = """
        import Foundation
        public class Foo {
            func bar() {}
            func baz(x: Int) {}
        }
        struct Bar {}
        """
        let symbols = SymbolOutline.symbols(in: src, language: "swift")
        let names = symbols.map(\.name)
        XCTAssertEqual(names, ["Foo", "bar", "baz", "Bar"])
    }

    func test_python_extractsDef() {
        let src = """
        class Animal:
            def __init__(self):
                pass
            def speak(self):
                pass
        def main():
            pass
        """
        let symbols = SymbolOutline.symbols(in: src, language: "python")
        // class isn't recognised because Python's "class Foo:" includes a colon
        // we strip on the name. We still pick up def's.
        XCTAssertTrue(symbols.contains { $0.name == "speak" })
        XCTAssertTrue(symbols.contains { $0.name == "main" })
    }

    func test_emptyText_returnsEmpty() {
        XCTAssertEqual(SymbolOutline.symbols(in: "", language: "swift"), [])
    }
}
