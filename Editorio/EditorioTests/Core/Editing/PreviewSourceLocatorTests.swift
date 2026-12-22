//
//  PreviewSourceLocatorTests.swift
//  EditorioTests
//
//  From a place in the preview to the place in the source, a tick on a task, and heading names.
//

@testable import Editorio
import XCTest

final class PreviewSourceLocatorTests: XCTestCase {
    private func render(_ source: String) -> NSString {
        MarkdownRenderer.render(MarkdownParser.parse(source)!).string as NSString
    }

    /// `|` marks the place in the source; `text` + `after` name it in the preview.
    private func check(_ marked: String, before text: String, line: UInt = #line) {
        let place = (marked as NSString).range(of: "|").location
        let source = marked.replacingOccurrences(of: "|", with: "")
        let rendered = render(source)
        let position = rendered.range(of: text).location
        XCTAssertNotEqual(position, NSNotFound, "not in the preview: \(rendered)", line: line)
        let found = PreviewSourceLocator.offset(of: position, in: rendered, source: source as NSString, guess: 0)
        XCTAssertEqual(found, place, "in \(rendered)", line: line)
    }

    func test_findsThePlace() {
        check("# Title\n\nSome |words here.", before: "words")
        check("Some **bold |text** and more", before: "text")
        check("A [link |name](https://a.b/name) here", before: "name")
        check("- one\n- two\n- |three\n", before: "three")
        check("> quoted |line\n", before: "line")
        check("```\nlet a = 1\nlet |b = 2\n```", before: "b = 2")
        check("Emoji 👩‍👩‍👧 then |text", before: "text")
        check("\u{FEFF}č ć ž |đ š", before: "đ")
        check("line one\r\nline |two\r\n", before: "two")
    }


    func test_theSecondOfTwoEqualTexts() {
        let source = "same words\n\nsame words\n\nsame words\n"
        let rendered = render(source)
        let second = rendered.range(of: "same", options: [], range: NSRange(location: 5, length: rendered.length - 5)).location
        XCTAssertEqual(PreviewSourceLocator.offset(of: second + 5, in: rendered, source: source as NSString, guess: 0), 17)
    }

    func test_ends_emptyAndNothingAlike() {
        XCTAssertEqual(PreviewSourceLocator.offset(of: 0, in: "", source: "abc", guess: 0), 3)
        XCTAssertEqual(PreviewSourceLocator.offset(of: 99, in: "abc def", source: "abc def", guess: 0), 7)
        XCTAssertEqual(PreviewSourceLocator.offset(of: 3, in: "abc", source: "**abc**", guess: 0), 5)
        XCTAssertNil(PreviewSourceLocator.offset(of: 1, in: "────", source: "---", guess: 0))
        XCTAssertNil(PreviewSourceLocator.offset(of: 2, in: "shown", source: "other", guess: 0))
    }

    /// Whatever the document and the place: never out of bounds, never inside a character.
    func test_anyPlace_isInsideTheSource() {
        let source = "# Ünïcode 👩‍👩‍👧\n\n> [!NOTE]\n> **a** `b` [c](d)\n\n- [ ] x\n- [x] y\n\n<b>html</b> &amp; “quotes” 'plain'\n\n| a | b |\n|---|---|\n| 1 | 2 |\n"
        let rendered = render(source), text = source as NSString
        for position in 0...rendered.length {
            guard let offset = PreviewSourceLocator.offset(of: position, in: rendered, source: text, guess: 0) else { continue }
            XCTAssertTrue((0...text.length).contains(offset))
        }
    }

    // MARK: Tasks

    private func toggled(_ source: String, _ number: Int) -> String? {
        let states = TaskToggle.states(in: source)
        guard states.indices.contains(number),
              let change = TaskToggle.change(in: source, task: number, isChecked: states[number]) else { return nil }
        return (source as NSString).replacingCharacters(in: change.range, with: change.text)
    }

    func test_tick_changesOnlyThatBox() {
        XCTAssertEqual(toggled("- [ ] a\n- [ ] b\n", 1), "- [ ] a\n- [x] b\n")
        XCTAssertEqual(toggled("- [X] a\n", 0), "- [ ] a\n")
        XCTAssertEqual(toggled("1. [ ] a\n2) [ ] b\n", 0), "1. [x] a\n2) [ ] b\n")
        XCTAssertEqual(toggled("> - [ ] quoted\n", 0), "> - [x] quoted\n")
        XCTAssertEqual(toggled("- a\n  - [ ] nested\n", 0), "- a\n  - [x] nested\n")
        XCTAssertEqual(toggled("* [ ] a\r\n* [ ] b\r\n", 1), "* [ ] a\r\n* [x] b\r\n")
        XCTAssertEqual(toggled("---\na: b\n---\n- [ ] a\n", 0), "---\na: b\n---\n- [x] a\n")
    }

    func test_tick_isNotFooledByCode() {
        XCTAssertEqual(toggled("```\n- [ ] code\n```\n\n- [ ] real\n", 0), "```\n- [ ] code\n```\n\n- [x] real\n")
        XCTAssertEqual(toggled("    - [ ] code\n\n- [ ] real\n", 0), "    - [ ] code\n\n- [x] real\n")
        XCTAssertEqual(toggled("<!--\n- [ ] hidden\n-->\n\n- [ ] real\n", 0), "<!--\n- [ ] hidden\n-->\n\n- [x] real\n")
    }

    func test_tick_refusesAStateThatIsNotThere() {
        XCTAssertNil(TaskToggle.change(in: "- [x] a\n", task: 0, isChecked: false))
        XCTAssertNil(TaskToggle.change(in: "- [ ] a\n", task: 1, isChecked: false))
        XCTAssertNil(TaskToggle.change(in: "", task: 0, isChecked: false))
    }

    /// Documents put together by chance: a tick changes one character and one state, or nothing.
    func test_tick_onAnyDocument() {
        let parts = ["- [ ] a\n", "- [x] b\n", "\n", "```\n", "  - [ ] c\n", "> - [X] d\n", "    - [ ] e\n", "1. [ ] f\n", "text [ ] g\n",
                     "<div>\n", "</div>\n", "- [ ]\n", "- [ ] [ ] h\n", "\t- [x] i\n", "---\n", "~~~\n", "* * [ ] j\n", "# [ ] k\n"]
        var random = SystemRandomNumberGenerator()
        for _ in 0..<400 {
            let source = (0..<Int.random(in: 1...9, using: &random)).map { _ in parts.randomElement(using: &random)! }.joined()
            let before = TaskToggle.states(in: source)
            for number in before.indices {
                guard let after = toggled(source, number) else { continue }
                var wanted = before
                wanted[number].toggle()
                XCTAssertEqual(TaskToggle.states(in: after), wanted, source)
                XCTAssertEqual(zip(source.utf16, after.utf16).filter { $0 != $1 }.count, 1, source)
                XCTAssertEqual(source.utf16.count, after.utf16.count, source)
            }
        }
    }

    // MARK: Heading names

    func test_slugs() {
        XCTAssertEqual(HeadingSlug.slug(for: "Installation Guide"), "installation-guide")
        XCTAssertEqual(HeadingSlug.slug(for: "What's new? (v2.0)"), "whats-new-v20")
        XCTAssertEqual(HeadingSlug.slug(for: "Čišćenje & Öl"), "čišćenje--öl")
        let titles = ["Intro", "Usage", "Usage", "Getting Started", "日本語"]
        XCTAssertEqual(HeadingSlug.index(of: "usage", in: titles), 1)
        XCTAssertEqual(HeadingSlug.index(of: "usage-1", in: titles), 2)
        XCTAssertEqual(HeadingSlug.index(of: "Getting_Started", in: titles), 3)
        XCTAssertEqual(HeadingSlug.index(of: "%E6%97%A5%E6%9C%AC%E8%AA%9E", in: titles), 4)
        XCTAssertNil(HeadingSlug.index(of: "nothing", in: titles))
        XCTAssertNil(HeadingSlug.index(of: "", in: titles))
        XCTAssertNil(HeadingSlug.index(of: "-", in: titles))
    }
}
