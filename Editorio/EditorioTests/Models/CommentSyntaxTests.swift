//
//  CommentSyntaxTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

final class CommentSyntaxTests: XCTestCase {

    // MARK: - C-family languages

    func test_forLanguage_swift_returnsCFamily() {
        let s = CommentSyntax.forLanguage("swift")
        XCTAssertEqual(s, .cFamily)
        XCTAssertEqual(s?.line, "//")
        XCTAssertEqual(s?.blockOpen, "/*")
        XCTAssertEqual(s?.blockClose, "*/")
    }

    func test_forLanguage_javascript_returnsCFamily() {
        XCTAssertEqual(CommentSyntax.forLanguage("javascript"), .cFamily)
    }

    func test_forLanguage_typescript_returnsCFamily() {
        XCTAssertEqual(CommentSyntax.forLanguage("typescript"), .cFamily)
    }

    func test_forLanguage_rust_returnsCFamily() {
        XCTAssertEqual(CommentSyntax.forLanguage("rust"), .cFamily)
    }

    func test_forLanguage_cpp_returnsCFamily() {
        XCTAssertEqual(CommentSyntax.forLanguage("cpp"), .cFamily)
    }

    // MARK: - Hash-only languages

    func test_forLanguage_python_returnsHashOnly() {
        let s = CommentSyntax.forLanguage("python")
        XCTAssertEqual(s, .hashOnly)
        XCTAssertEqual(s?.line, "#")
        XCTAssertNil(s?.blockOpen)
        XCTAssertNil(s?.blockClose)
        XCTAssertFalse(s?.hasBlockComment ?? true)
    }

    func test_forLanguage_yaml_returnsHashOnly() {
        XCTAssertEqual(CommentSyntax.forLanguage("yaml"), .hashOnly)
    }

    func test_forLanguage_bash_returnsHashOnly() {
        XCTAssertEqual(CommentSyntax.forLanguage("bash"), .hashOnly)
    }

    func test_forLanguage_makefile_returnsHashOnly() {
        XCTAssertEqual(CommentSyntax.forLanguage("makefile"), .hashOnly)
    }

    // MARK: - XML-style languages (block-only)

    func test_forLanguage_html_returnsXmlStyle() {
        let s = CommentSyntax.forLanguage("html")
        XCTAssertEqual(s, .xmlStyle)
        XCTAssertNil(s?.line)
        XCTAssertEqual(s?.blockOpen, "<!--")
        XCTAssertEqual(s?.blockClose, "-->")
    }

    func test_forLanguage_xml_returnsXmlStyle() {
        XCTAssertEqual(CommentSyntax.forLanguage("xml"), .xmlStyle)
    }

    func test_forLanguage_markdown_returnsXmlStyle() {
        XCTAssertEqual(CommentSyntax.forLanguage("markdown"), .xmlStyle)
    }

    // MARK: - CSS — block-only `/* */`

    func test_forLanguage_css_returnsCssStyle() {
        let s = CommentSyntax.forLanguage("css")
        XCTAssertEqual(s, .cssStyle)
        XCTAssertNil(s?.line)
        XCTAssertEqual(s?.blockOpen, "/*")
        XCTAssertEqual(s?.blockClose, "*/")
    }

    // MARK: - SQL — `--` line + `/* */` block

    func test_forLanguage_sql_returnsSqlStyle() {
        let s = CommentSyntax.forLanguage("sql")
        XCTAssertEqual(s?.line, "--")
        XCTAssertEqual(s?.blockOpen, "/*")
        XCTAssertEqual(s?.blockClose, "*/")
    }

    // MARK: - Lua — `--` line + `--[[ ]]` block

    func test_forLanguage_lua_returnsLuaStyle() {
        let s = CommentSyntax.forLanguage("lua")
        XCTAssertEqual(s?.line, "--")
        XCTAssertEqual(s?.blockOpen, "--[[")
        XCTAssertEqual(s?.blockClose, "]]")
    }

    // MARK: - Languages without comment syntax

    func test_forLanguage_json_returnsNil() {
        XCTAssertNil(CommentSyntax.forLanguage("json"))
    }

    func test_forLanguage_plaintext_returnsNil() {
        XCTAssertNil(CommentSyntax.forLanguage("plaintext"))
    }

    func test_forLanguage_unknown_returnsNil() {
        XCTAssertNil(CommentSyntax.forLanguage("klingon"))
        XCTAssertNil(CommentSyntax.forLanguage(""))
    }

    // MARK: - Case insensitivity

    func test_forLanguage_isCaseInsensitive() {
        XCTAssertEqual(CommentSyntax.forLanguage("Swift"),      .cFamily)
        XCTAssertEqual(CommentSyntax.forLanguage("SWIFT"),      .cFamily)
        XCTAssertEqual(CommentSyntax.forLanguage("JavaScript"), .cFamily)
    }

    // MARK: - hasAnyComment / hasBlockComment

    func test_hasAnyComment_trueForCFamily() {
        XCTAssertTrue(CommentSyntax.cFamily.hasAnyComment)
    }

    func test_hasAnyComment_trueForHashOnly() {
        XCTAssertTrue(CommentSyntax.hashOnly.hasAnyComment)
    }

    func test_hasAnyComment_trueForXmlStyle() {
        XCTAssertTrue(CommentSyntax.xmlStyle.hasAnyComment)
    }

    func test_hasAnyComment_falseForNone() {
        XCTAssertFalse(CommentSyntax.none.hasAnyComment)
    }

    func test_hasBlockComment_trueForCFamily() {
        XCTAssertTrue(CommentSyntax.cFamily.hasBlockComment)
    }

    func test_hasBlockComment_falseForHashOnly() {
        XCTAssertFalse(CommentSyntax.hashOnly.hasBlockComment)
    }
}
