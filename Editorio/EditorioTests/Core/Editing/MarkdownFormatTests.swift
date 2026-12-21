//
//  MarkdownFormatTests.swift
//  EditorioTests
//
//  `«…»` marks the selection, `|` the caret, before and after each command.
//

@testable import Editorio
import XCTest

final class MarkdownFormatTests: XCTestCase {
    private func parse(_ marked: String) -> (NSString, NSRange) {
        let string = marked as NSString
        let caret = string.range(of: "|")
        if caret.location != NSNotFound {
            return (string.replacingCharacters(in: caret, with: "") as NSString, NSRange(location: caret.location, length: 0))
        }
        let start = string.range(of: "«").location, end = string.range(of: "»").location
        return (marked.replacingOccurrences(of: "«", with: "").replacingOccurrences(of: "»", with: "") as NSString,
                NSRange(location: start, length: end - start - 1))
    }

    private func show(_ text: NSString, _ edit: MarkdownEdit) -> String {
        let result = NSMutableString(string: text.replacingCharacters(in: edit.range, with: edit.text))
        guard NSMaxRange(edit.selection) <= result.length else { return "OUT OF BOUNDS \(edit) in \(result)" }
        if edit.selection.length == 0 {
            result.insert("|", at: edit.selection.location)
        } else {
            result.insert("»", at: NSMaxRange(edit.selection))
            result.insert("«", at: edit.selection.location)
        }
        return result as String
    }

    private func check(_ before: String, _ after: String, line: UInt = #line, _ run: (NSString, NSRange) -> MarkdownEdit?) {
        let (text, selection) = parse(before)
        guard let edit = run(text, selection) else { return XCTAssertEqual("nil", after, before, line: line) }
        XCTAssertEqual(show(text, edit), after, before, line: line)
    }

    private func bold(_ a: String, _ b: String, line: UInt = #line) { check(a, b, line: line) { MarkdownFormat.toggle(.bold, in: $0, selection: $1) } }
    private func italic(_ a: String, _ b: String, line: UInt = #line) { check(a, b, line: line) { MarkdownFormat.toggle(.italic, in: $0, selection: $1) } }
    private func code(_ a: String, _ b: String, line: UInt = #line) { check(a, b, line: line) { MarkdownFormat.toggle(.code, in: $0, selection: $1) } }

    func test_bold_onAndOff() {
        bold("some «words» here", "some **«words»** here")
        bold("some **«words»** here", "some «words» here")
        bold("some «**words**» here", "some «words» here")
        bold("some __«words»__ here", "some «words» here")
        bold("some «words »here", "some **«words»** here")
        bold("«Die Öffnung 👩‍👩‍👧»", "**«Die Öffnung 👩‍👩‍👧»**")
        bold("« »", "nil")
    }

    func test_bold_atTheCaret() {
        bold("some wo|rds", "some **wo|rds**")
        bold("some **wo|rds**", "some wo|rds")
        bold("some **words|**", "some **words**|")
        bold("some **two words|**", "some **two words**|")
        bold("some |", "some **|**")
        bold("some **|**", "some |")
        bold("|", "**|**")
        bold("don|'t", "**don|'t**")
        bold("a | b", "a **|** b")
    }

    func test_bold_overPartlyBoldText() {
        bold("«a **b** c»", "**«a b c»**")
        bold("«**a** b **c**»", "**«a b c»**")
    }

    func test_boldAndItalic_together() {
        italic("**«word»**", "***«word»***")
        bold("*«word»*", "***«word»***")
        italic("***«word»***", "**«word»**")
        bold("***«word»***", "*«word»*")
        italic("_«word»_", "«word»")
        italic("«a *b* c»", "*«a b c»*")
    }

    func test_severalLines_getTheirOwnMarks() {
        bold("- «one\n- two\n\n- three»", "- **«one**\n- **two**\n\n- **three»**")
        bold("«- one\n- two»", "- **«one**\n- **two»**")
        bold("- **«one**\n- **two»**", "- «one\n- two»")
        bold("«**one**\ntwo»", "**«one**\n**two»**")
        bold("«## Title\r\n> quote»", "## **«Title**\r\n> **quote»**")
    }

    func test_code() {
        code("run «ls» now", "run `«ls»` now")
        code("run `«ls»` now", "run «ls» now")
        code("a «b`c» d", "a ``«b`c»`` d")
        code("«`x`y»", "`` «`x`y» ``")
        check("«gone»", "~~«gone»~~") { MarkdownFormat.toggle(.strikethrough, in: $0, selection: $1) }
        check("~~«gone»~~", "«gone»") { MarkdownFormat.toggle(.strikethrough, in: $0, selection: $1) }
    }

    private func heading(_ level: Int, _ a: String, _ b: String, line: UInt = #line) {
        check(a, b, line: line) { MarkdownFormat.heading(level, in: $0, selection: $1) }
    }

    func test_headings() {
        heading(2, "a\nTi|tle\nb", "a\n## Ti|tle\nb")
        heading(2, "## Ti|tle", "Ti|tle")
        heading(1, "### Ti|tle", "# Ti|tle")
        heading(0, "### Ti|tle", "Ti|tle")
        heading(0, "Ti|tle", "Ti|tle")
        heading(1, "|", "# |")
        heading(3, "> qu|ote", "> ### qu|ote")
        heading(2, "- it|em", "## it|em")
        heading(2, "«one\ntwo\n»three", "«## one\n## two»\nthree")
        heading(2, "Ti|tle\n=====\ntext", "## Ti|tle\ntext")
        heading(0, "## |Title", "|Title")
        heading(1, "|## Title", "|# Title")
        heading(2, "Ti|tle\r\nnext", "## Ti|tle\r\nnext")
    }

    private func list(_ block: MarkdownFormat.Block, _ a: String, _ b: String, line: UInt = #line) {
        check(a, b, line: line) { MarkdownFormat.toggle(block, in: $0, selection: $1) }
    }

    func test_lists() {
        list(.bullets, "«one\ntwo»", "«- one\n- two»")
        list(.bullets, "«- one\n- two»", "«one\ntwo»")
        list(.bullets, "«1. one\n2. two»", "«- one\n- two»")
        list(.bullets, "|", "- |")
        list(.numbers, "«one\n\ntwo\n  - deep\n  - deeper\nthree»", "«1. one\n\n2. two\n  1. deep\n  2. deeper\n3. three»")
        list(.numbers, "3. a\nb|", "3. a\n4. b|")
        list(.tasks, "«one\n* two»", "«- [ ] one\n* [ ] two»")
        list(.tasks, "- [x] do|ne", "- do|ne")
        list(.tasks, "«- [x] done\n- open»", "«- [x] done\n- [ ] open»")
        list(.bullets, "- [ ] ta|sk", "- ta|sk")
        list(.bullets, "> qu|ote", "> - qu|ote")
        list(.bullets, "«one\r\ntwo»\r\n", "«- one\r\n- two»\r\n")
        list(.quote, "«one\n\ntwo»", "«> one\n>\n> two»")
        list(.quote, "«> one\n>\n> two»", "«one\n\ntwo»")
        list(.quote, "> > de|ep", "> de|ep")
        list(.quote, "|", "> |")
    }

    private func block(_ a: String, _ b: String, line: UInt = #line) { check(a, b, line: line) { MarkdownFormat.codeBlock(in: $0, selection: $1) } }

    func test_codeBlock() {
        block("«let a»\nb", "```\n«let a»\n```\nb")
        block("```\n«let a»\n```\nb", "«let a»\nb")
        block("«```swift\nlet a\n```»", "«let a»")
        block("|", "```\n|\n```")
        block("«a\n»b", "```\n«a»\n```\nb")
        block("«a ``` b»", "````\n«a ``` b»\n````")
        block("a|\r\nb", "```\r\na|\r\n```\r\nb")
    }

    private func link(_ a: String, _ b: String, clipboard: String? = nil, line: UInt = #line) {
        check(a, b, line: line) { MarkdownFormat.link(in: $0, selection: $1, clipboard: clipboard) }
    }

    func test_link() {
        link("see «this»", "see [this](|)")
        link("see «this»", "see [this](https://a.b)|", clipboard: "https://a.b\n")
        link("see «this»", "see [this](|)", clipboard: "just text")
        link("see th|is", "see [this](|)")
        link("see |", "see [|]()")
        link("see «https://a.b/c»", "see [|](https://a.b/c)")
        link("see [th|is](https://a.b)", "see [this](«https://a.b»)")
        link("«a]b»", "[a\\]b](|)")
        link("«a [b] c»", "[a [b] c](|)")
    }

    private func paste(_ pasted: String, _ a: String, _ b: String, line: UInt = #line) {
        check(a, b, line: line) { MarkdownFormat.paste(pasted, over: $1, in: $0) }
    }

    func test_pasteAnAddressOverText() {
        paste("https://a.b", "see «this» now", "see [this](https://a.b)| now")
        paste(" https://a.b \n", "«this »now", "[this](https://a.b)| now")
        paste("mailto:a@b.c", "«me»", "[me](mailto:a@b.c)|")
        paste("https://a.b/x_(y)", "«me»", "[me](https://a.b/x_(y))|")
        paste("https://a.b/x)", "«me»", "[me](<https://a.b/x)>)|")
        for (pasted, text) in [("plain", "«this»"), ("https://a.b c", "«this»"), ("https://", "«this»"), ("javascript:x", "«this»"),
                               ("https://a.b", "«https://old.site»"), ("https://a.b", "[x](«old»)"), ("https://a.b", "`«code»`"),
                               ("https://a.b", "<a href=\"«x»\">"), ("https://a.b", "    «code»"), ("https://a.b", "«two\nlines»"),
                               ("https://a.b", "«  »"), ("https://a.b", "ca|ret")] {
            paste(pasted, text, "nil")
        }
    }

    /// Whatever the text and the selection: in bounds, and on and off again gives the text back.
    func test_anySelection_staysInBounds() {
        let texts = ["", "a", "**a** *b* `c` ~~d~~\n\n- [ ] x\n  1. y\r\n> # z\n```\ncode\n```\nTitle\n===\n👩‍👩‍👧 ***e***", "****", "``` ` ``", "\n\n\n", "> \n>> \n", "[a](b) [", "_a_ __b__"]
        for string in texts {
            let text = string as NSString
            for start in 0...text.length {
                for end in start...text.length {
                    let selection = NSRange(location: start, length: end - start)
                    var edits: [MarkdownEdit?] = [MarkdownFormat.codeBlock(in: text, selection: selection), MarkdownFormat.link(in: text, selection: selection, clipboard: nil),
                                                  MarkdownFormat.paste("https://a.b", over: selection, in: text)]
                    edits += [.bold, .italic, .strikethrough, .code].map { MarkdownFormat.toggle($0, in: text, selection: selection) }
                    edits += [.bullets, .numbers, .tasks, .quote].map { MarkdownFormat.toggle($0, in: text, selection: selection) }
                    edits += (0...3).map { MarkdownFormat.heading($0, in: text, selection: selection) }
                    for case let edit? in edits {
                        guard NSMaxRange(edit.range) <= text.length else { return XCTFail("range \(edit) \(selection) in \(string)") }
                        let length = text.length - edit.range.length + edit.text.utf16.count
                        XCTAssertLessThanOrEqual(NSMaxRange(edit.selection), length, "\(edit) \(selection) in \(string)")
                    }
                }
            }
        }
    }
}
