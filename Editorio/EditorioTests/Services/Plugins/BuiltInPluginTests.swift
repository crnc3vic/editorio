//
//  BuiltInPluginTests.swift
//  EditorioTests
//
//  The plugins in the app bundle, run through the real engine.
//

@testable import Editorio
import EditorioCoreFFI
import XCTest

final class BuiltInPluginTests: XCTestCase {

    private func engine(_ name: String, storage: String = "") throws -> (PluginEngine, PluginReply) {
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "Plugins", withExtension: nil)).appendingPathComponent(name)
        XCTAssertNoThrow(try PluginManifest.read(from: folder))
        let script = try String(contentsOf: folder.appendingPathComponent("main.lua"), encoding: .utf8)
        return try PluginEngine.start(script: script, storage: storage, timeLimit: 5)
    }

    private func run(_ plugin: String, _ title: String, _ text: String, _ selections: [[Int]] = [[0, 0]],
                     answer: PluginAnswer? = nil) throws -> (text: String, reply: PluginReply) {
        let (engine, first) = try engine(plugin)
        let index = try XCTUnwrap(first.commands.firstIndex { $0.title == title }, title)
        let document = PluginDocument(selections: selections, fileName: "a.md", language: "markdown")
        var reply = try engine.run(command: index, text: text, document: document)
        if let answer {
            XCTAssertNotNil(reply.question)
            reply = try engine.answer(answer, call: reply.call)
        }
        XCTAssertNil(reply.error)
        guard let edit = reply.edit else { return (text, reply) }
        return ((text as NSString).replacingCharacters(in: NSRange(location: edit.start, length: edit.length), with: edit.text), reply)
    }

    private func check(_ plugin: String, _ title: String, _ text: String, _ expected: String,
                       selecting selections: [[Int]] = [[0, 0]], answer: PluginAnswer? = nil, line: UInt = #line) throws {
        XCTAssertEqual(try run(plugin, title, text, selections, answer: answer).text, expected, title, line: line)
    }

    func test_everyBuiltInPlugin_starts() throws {
        let folder = try XCTUnwrap(Bundle.main.url(forResource: "Plugins", withExtension: nil))
        let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertEqual(names, ["markdown-tools", "text-tools", "writing-goal"])
        for name in names { XCTAssertFalse(try engine(name).1.commands.isEmpty, name) }
    }

    func test_lineCommands() throws {
        let tool = "text-tools"
        try check(tool, "Sort Lines", "b10\nB9\na\n", "a\nB9\nb10\n")
        try check(tool, "Sort Lines in Reverse", "a\nc\nb", "c\nb\na")
        try check(tool, "Reverse Lines", "1\r\n2\r\n3\r\n", "3\r\n2\r\n1\r\n")
        try check(tool, "Remove Duplicate Lines", "a\nb\na\n\n\nb", "a\nb\n")
        try check(tool, "Remove Empty Lines", "a\n \n\t\nb\n", "a\nb\n")
        try check(tool, "Trim Trailing Spaces", "a \t\n  b  \n", "a\n  b\n")
        try check(tool, "Number Lines", "a\nb\n", "1. a\n2. b\n")
        try check(tool, "Join Lines", "a\n  b\n\nc\n", "a b c\n")
        try check(tool, "Sort Lines", "z\nb\na\ny", "z\na\nb\ny", selecting: [[2, 3]])
        for title in ["Sort Lines", "Remove Duplicate Lines", "Join Lines", "Number Lines"] {
            _ = try run(tool, title, "")
        }
        let shuffled = try run(tool, "Shuffle Lines", "1\n2\n3\n4\n5").text
        XCTAssertEqual(shuffled.components(separatedBy: .newlines).sorted(), ["1", "2", "3", "4", "5"])
    }

    func test_caseCommands() throws {
        let tool = "text-tools"
        try check(tool, "Change to Upper Case", "straße", "STRASSE", selecting: [[0, 6]])
        try check(tool, "Change to Title Case", "don't stop", "Don't Stop", selecting: [[0, 10]])
        try check(tool, "Change to camelCase", "some_text here", "someTextHere", selecting: [[0, 14]])
        try check(tool, "Change to snake_case", "someText-Here 2", "some_text_here_2", selecting: [[0, 15]])
        try check(tool, "Change to kebab-case", "SomeÄpfel x", "some-äpfel-x", selecting: [[0, 11]])
        try check(tool, "Change to Upper Case", "ab cd", "Ab Cd", selecting: [[0, 1], [3, 1]])
        let nothing = try run(tool, "Change to Upper Case", "abc", [[1, 0]])
        XCTAssertNil(nothing.reply.edit)
        XCTAssertEqual(nothing.reply.messages, ["Select some text first."])
    }

    func test_tableOfContents() throws {
        let text = "\n## A b\n```\n# no\n```\n### A b ##\n~~~\n# no\n```\n~~~\n## [Link](x) & C!\n#none\n"
        let list = "- [A b](#a-b)\n  - [A b](#a-b-1)\n- [Link & C!](#link--c)\n"
        try check("markdown-tools", "Insert Table of Contents", text, list + text)
        let none = try run("markdown-tools", "Insert Table of Contents", "text")
        XCTAssertEqual(none.reply.messages, ["This document has no headings."])
    }

    func test_insertTable() throws {
        let tool = "markdown-tools"
        try check(tool, "Insert Table", "", "| Column 1 | Column 2 |\n| --- | --- |\n|  |  |\n", answer: .text("2x1"))
        try check(tool, "Insert Table", "a", "a", answer: .cancel)
        try check(tool, "Insert Table", "a", "a", answer: .text("many"))
        XCTAssertLessThan(try run(tool, "Insert Table", "", answer: .text("99999999 x 99999999")).text.count, 200_000)
    }

    func test_lineUpTable() throws {
        let tool = "markdown-tools", title = "Line Up Table Columns"
        try check(tool, title, "a|b\n:-:|--\n日本|long cell\nx\n\ntext | no table\n",
                  "| a    | b         |\n| :--: | --------- |\n| 日本 | long cell |\nx\n\ntext | no table\n")
        try check(tool, title, "| a \\| b | c |\n|---|---|\n| 1 | 2 |", "| a \\| b | c   |\n| ------ | --- |\n| 1      | 2   |")
        let code = "```\na|b\n-|-\n```\n"
        try check(tool, title, code, code)
        let once = try run(tool, title, "|a|b|\n|-|-:|\n||2|\n").text
        XCTAssertEqual(try run(tool, title, once).text, once, "a second run changes nothing")
    }

    func test_writingGoal() throws {
        let document = PluginDocument(selections: [[0, 0]], fileName: "a", language: "markdown")
        let (engine, first) = try engine("writing-goal")
        XCTAssertEqual(first.events, ["change", "open"])
        XCTAssertEqual(try engine.send(event: "open", text: "a b", document: document).status, "")
        let question = try engine.run(command: 0, text: "a b", document: document)
        XCTAssertEqual(question.question?.initial, "500")
        let set = try engine.answer(.text(" 3 "), call: question.call)
        XCTAssertEqual(set.status, "2 of 3 words")
        XCTAssertEqual(set.storage, #"{"goal":3}"#)
        XCTAssertEqual(try engine.send(event: "change", text: "a b c", document: document).status, "Goal reached: 3 words")
        for wrong in ["", "x", "-1", "nan", "1e99"] {
            let ask = try engine.run(command: 0, text: "", document: document)
            let reply = try engine.answer(.text(wrong), call: ask.call)
            XCTAssertNil(reply.storage, wrong)
            XCTAssertNil(reply.error, wrong)
        }
    }

    /// The guide's code must work: people copy it.
    func test_everyLuaExampleInTheGuide_runs() throws {
        let guide = try XCTUnwrap(GuideDocument.plugins.text)
        let blocks = guide.components(separatedBy: "```lua\n").dropFirst().compactMap { $0.components(separatedBy: "```").first }
        XCTAssertGreaterThanOrEqual(blocks.count, 4)
        for block in blocks {
            let isScript = block.contains("editorio.command(") || block.contains("editorio.on(")
            let script = isScript ? block : "editorio.command({ title = 'T', run = function(editor)\n\(block)\nend })"
            let (engine, first) = try PluginEngine.start(script: script, storage: "", timeLimit: 2)
            let document = PluginDocument(selections: [[0, 1]], fileName: "a", language: "markdown")
            if first.commands.isEmpty {
                XCTAssertEqual(try engine.send(event: "change", text: "- [ ] a\n", document: document).status, "1 open tasks")
            } else {
                var reply = try engine.run(command: 0, text: "a", document: document)
                while reply.question != nil { reply = try engine.answer(.cancel, call: reply.call) }
                XCTAssertNil(reply.error, block)
            }
        }
    }
}
