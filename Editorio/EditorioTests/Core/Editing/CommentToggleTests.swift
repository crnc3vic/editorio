//
//  CommentToggleTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//
//  Headless XCTest coverage for the pure-logic comment toggle engine.
//  No AppKit, no UI, deterministic.
//

import XCTest
@testable import Editorio

final class CommentToggleTests: XCTestCase {

    // MARK: - Helpers

    /// Apply a `CommentToggleResult` to `text` to produce the new buffer string.
    private func apply(_ result: CommentToggleResult, to text: String) -> String {
        let ns = NSMutableString(string: text)
        ns.replaceCharacters(in: result.replaceRange, with: result.replacement)
        return ns as String
    }

    // MARK: - toggleLine: nil syntax

    func test_toggleLine_returnsNilForLanguageWithoutLineComment() {
        // CSS has no line comment.
        let result = CommentToggle.toggleLine(
            in: ".x { color: red; }",
            selection: NSRange(location: 0, length: 0),
            syntax: .cssStyle
        )
        XCTAssertNil(result)
    }

    // MARK: - toggleLine: empty selection (caret on a line)

    func test_toggleLine_emptySelection_addsMarkerAtIndentOnSingleLine() {
        let text = "let x = 1"
        let caret = NSRange(location: 4, length: 0)  // after "let "
        let result = CommentToggle.toggleLine(in: text, selection: caret, syntax: .cFamily)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "// let x = 1")
        // Caret was past the insertion column (0), so it shifts by marker+space (3).
        XCTAssertEqual(result.newSelection, NSRange(location: 7, length: 0))
    }

    func test_toggleLine_emptySelection_caretBeforeIndent_doesNotShift() {
        let text = "    print(x)"  // indented with 4 spaces
        let caret = NSRange(location: 0, length: 0)  // caret at column 0
        let result = CommentToggle.toggleLine(in: text, selection: caret, syntax: .hashOnly)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "    # print(x)")
        // Caret was before the insertion column → stays at column 0.
        XCTAssertEqual(result.newSelection, NSRange(location: 0, length: 0))
    }

    func test_toggleLine_emptySelection_uncomments_singleLine() {
        let text = "// hello"
        let caret = NSRange(location: 4, length: 0)
        let result = CommentToggle.toggleLine(in: text, selection: caret, syntax: .cFamily)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "hello")
        // Caret column was 4, removed marker+space (3 chars) → caret at 1.
        XCTAssertEqual(result.newSelection, NSRange(location: 1, length: 0))
    }

    // MARK: - toggleLine: multi-line

    func test_toggleLine_multipleLines_commentsAtMinIndent() {
        // Lines: "    a()" (indent 4), "  b()" (indent 2), "      c()" (indent 6).
        // minIndent = 2 → marker inserted at column 2 on every non-blank line.
        let text = "    a()\n  b()\n      c()\n"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .cFamily)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "  //   a()\n  // b()\n  //     c()\n")
    }

    func test_toggleLine_multipleLines_uncommentsAll() {
        let text = "// a\n//   b\n// c\n"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .cFamily)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "a\n  b\nc\n")
    }

    func test_toggleLine_mixed_someCommented_commentsAll() {
        // When at least one non-blank line is uncommented, the toggle adds
        // markers to every line at the *global* min indent (Sublime semantics).
        // Lines: "// a()" (indent 0), "  b()" (indent 2). minIndent = 0.
        // → "// " inserted at col 0 of every line.
        let text = "// a()\n  b()\n"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .cFamily)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "// // a()\n//   b()\n")
    }

    func test_toggleLine_blankLinesArePreserved() {
        let text = "a\n\nb\n"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .hashOnly)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "# a\n\n# b\n")
    }

    func test_toggleLine_noTrailingNewlineLastLine() {
        let text = "x = 1\ny = 2"  // no trailing newline
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .hashOnly)!
        let updated = apply(result, to: text)
        XCTAssertEqual(updated, "# x = 1\n# y = 2")
    }

    // MARK: - toggleLine: indent preservation

    func test_toggleLine_preservesIndent_whenCommentingMixedIndents() {
        let text = "    if (x) {\n        return 1;\n    }\n"
        let selection = NSRange(location: 0, length: (text as NSString).length)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .cFamily)!
        let updated = apply(result, to: text)
        // Min indent is 4 spaces → marker inserted at col 4 on every line.
        XCTAssertEqual(updated, "    // if (x) {\n    //     return 1;\n    // }\n")
    }

    // MARK: - toggleLine: marker handling for already-commented variations

    func test_toggleLine_uncomments_withoutSpaceAfterMarker() {
        let text = "//hello\n"
        let result = CommentToggle.toggleLine(
            in: text,
            selection: NSRange(location: 0, length: 0),
            syntax: .cFamily
        )!
        XCTAssertEqual(apply(result, to: text), "hello\n")
    }

    func test_toggleLine_uncomments_withSpaceAfterMarker_removesOneSpaceOnly() {
        let text = "//  hello\n"  // two spaces — only one should be removed
        let result = CommentToggle.toggleLine(
            in: text,
            selection: NSRange(location: 0, length: 0),
            syntax: .cFamily
        )!
        XCTAssertEqual(apply(result, to: text), " hello\n")
    }

    // MARK: - toggleBlock: nil syntax

    func test_toggleBlock_returnsNilForLanguageWithoutBlock() {
        let result = CommentToggle.toggleBlock(
            in: "echo hi",
            selection: NSRange(location: 0, length: 7),
            syntax: .hashOnly
        )
        XCTAssertNil(result)
    }

    // MARK: - toggleBlock: wrap

    func test_toggleBlock_wrapsSelection() {
        let text = "let x = 1"
        let selection = NSRange(location: 4, length: 1)  // "x"
        let result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: .cFamily)!
        XCTAssertEqual(apply(result, to: text), "let /*x*/ = 1")
        // Selection should now cover only "x" inside the wrappers.
        XCTAssertEqual(result.newSelection, NSRange(location: 6, length: 1))
    }

    func test_toggleBlock_wrapsSelection_html() {
        let text = "<p>hi</p>"
        let selection = NSRange(location: 3, length: 2)  // "hi"
        let result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: .xmlStyle)!
        XCTAssertEqual(apply(result, to: text), "<p><!--hi--></p>")
    }

    func test_toggleBlock_wrapsEmptySelection_placesCaretInside() {
        let text = "abc"
        let selection = NSRange(location: 1, length: 0)
        let result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: .cFamily)!
        XCTAssertEqual(apply(result, to: text), "a/**/bc")
        // Caret between /* and */
        XCTAssertEqual(result.newSelection, NSRange(location: 3, length: 0))
    }

    // MARK: - toggleBlock: unwrap

    func test_toggleBlock_unwrapsExactlyBracketedSelection() {
        let text = "let /*x*/ = 1"
        // Select the whole "/*x*/" — 5 chars starting at 4.
        let selection = NSRange(location: 4, length: 5)
        let result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: .cFamily)!
        XCTAssertEqual(apply(result, to: text), "let x = 1")
        XCTAssertEqual(result.newSelection, NSRange(location: 4, length: 1))
    }

    func test_toggleBlock_unwrapsHtmlComment() {
        let text = "x<!--hi-->y"
        // Select "<!--hi-->" — 9 chars starting at 1.
        let selection = NSRange(location: 1, length: 9)
        let result = CommentToggle.toggleBlock(in: text, selection: selection, syntax: .xmlStyle)!
        XCTAssertEqual(apply(result, to: text), "xhiy")
        XCTAssertEqual(result.newSelection, NSRange(location: 1, length: 2))
    }

    // MARK: - Edge cases

    func test_toggleLine_emptyDocument_singleLineSelection_addsMarker() {
        let text = ""
        let result = CommentToggle.toggleLine(
            in: text,
            selection: NSRange(location: 0, length: 0),
            syntax: .cFamily
        )!
        // With an empty buffer, the affected range is empty and parts is empty.
        // We must not crash and should return a no-op patch.
        XCTAssertEqual(result.replacement, "")
        XCTAssertEqual(apply(result, to: text), "")
    }

    func test_toggleLine_singleEmptyLine_addsNothing() {
        // A buffer that is exactly "\n" has one blank line. Toggling on it
        // should not add a marker (it's blank).
        let text = "\n"
        let selection = NSRange(location: 0, length: 1)
        let result = CommentToggle.toggleLine(in: text, selection: selection, syntax: .cFamily)!
        XCTAssertEqual(apply(result, to: text), "\n")
    }

    func test_toggleLine_clampsOutOfBoundsSelection() {
        let text = "abc"
        let way_too_far = NSRange(location: 100, length: 50)
        let result = CommentToggle.toggleLine(in: text, selection: way_too_far, syntax: .cFamily)!
        // Should treat as caret at end of buffer; affected line is "abc".
        XCTAssertEqual(apply(result, to: text), "// abc")
    }

    func test_toggleLine_isIdempotentRoundTrip() {
        // Toggling twice on the same selection returns the original text.
        let original = "    a()\n  b()\n      c()\n"
        let selection = NSRange(location: 0, length: (original as NSString).length)
        guard let firstPatch = CommentToggle.toggleLine(in: original, selection: selection, syntax: .cFamily) else {
            return XCTFail("first toggle returned nil")
        }
        let commented = apply(firstPatch, to: original)
        // Use the new selection to drive the second toggle.
        guard let secondPatch = CommentToggle.toggleLine(in: commented, selection: firstPatch.newSelection, syntax: .cFamily) else {
            return XCTFail("second toggle returned nil")
        }
        let restored = apply(secondPatch, to: commented)
        XCTAssertEqual(restored, original)
    }

    // MARK: - Internal helpers

    func test_helper_isBlank() {
        XCTAssertTrue(CommentToggle.isBlank(""))
        XCTAssertTrue(CommentToggle.isBlank("    "))
        XCTAssertTrue(CommentToggle.isBlank("\t \t"))
        XCTAssertFalse(CommentToggle.isBlank("a"))
        XCTAssertFalse(CommentToggle.isBlank("  x"))
    }

    func test_helper_leadingWhitespaceCount() {
        XCTAssertEqual(CommentToggle.leadingWhitespaceCount(""), 0)
        XCTAssertEqual(CommentToggle.leadingWhitespaceCount("abc"), 0)
        XCTAssertEqual(CommentToggle.leadingWhitespaceCount("    abc"), 4)
        XCTAssertEqual(CommentToggle.leadingWhitespaceCount("\tabc"), 1)
    }

    func test_helper_startsWithMarker() {
        XCTAssertTrue(CommentToggle.startsWithMarker(line: "// foo", marker: "//"))
        XCTAssertTrue(CommentToggle.startsWithMarker(line: "    // foo", marker: "//"))
        XCTAssertFalse(CommentToggle.startsWithMarker(line: "foo // bar", marker: "//"))
        XCTAssertFalse(CommentToggle.startsWithMarker(line: "", marker: "//"))
    }
}
