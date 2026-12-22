//
//  MarkdownDepthTests.swift
//  EditorioTests
//
//  A file with thousands of nested marks opens, and shows its text.
//

@testable import Editorio
import XCTest

final class MarkdownDepthTests: XCTestCase {
    override func tearDown() {
        MarkdownParser.resetRustParserFlagForTesting()
        MarkdownParser.clearCache()
        super.tearDown()
    }

    private static let sources: [(name: String, text: String, words: [String])] = [
        ("quotes", String(repeating: "> ", count: 5000) + "inner\n\nend", ["inner", "end"]),
        ("list", (0..<300).map { String(repeating: "  ", count: $0) + "- item\($0)\n" }.joined(), ["item0", "item59", "item150", "item299"]),
        ("bold", String(repeating: "*a **b ", count: 1500) + "core" + String(repeating: "** *", count: 1500), ["core"]),
        ("tasks", (0..<200).map { String(repeating: "  ", count: $0) + "- [ ] task\($0)\n" }.joined(), ["task0", "task199"]),
        ("code in quotes", String(repeating: "> ", count: 500) + "```\n" + String(repeating: "> ", count: 500) + "code", ["code"]),
        ("links", String(repeating: "[", count: 3000) + "x" + String(repeating: "](y)", count: 3000), ["x"]),
        ("divs", String(repeating: "<div>", count: 3000) + "x", ["x"]),
        ("tags", "a " + String(repeating: "<b>", count: 3000) + "x", ["x"]),
    ]

    /// On a background thread, which has a small stack: that is where the app parses a file it opens.
    func test_everyNesting_endsWithItsText() throws {
        for isRust in [true, false] {
            MarkdownParser.setRustParserEnabledForTesting(isRust)
            for (name, text, words) in Self.sources {
                MarkdownParser.clearCache()
                let done = expectation(description: name)
                let start = Date()
                var shown = ""
                DispatchQueue.global(qos: .userInitiated).async {
                    let tree = MarkdownParser.parse(text) ?? MarkdownAST(type: .document)
                    shown = MarkdownRenderer.render(tree).string
                    _ = HTMLPage.fragment(for: text)
                    _ = WordCount.of(markdown: text)
                    done.fulfill()
                }
                wait(for: [done], timeout: 30)
                XCTAssertLessThan(Date().timeIntervalSince(start), 5, name)
                for word in words { XCTAssertTrue(shown.contains(word), "\(name) \(word), Rust: \(isRust)") }
            }
        }
    }

    func test_bothParsers_cutAtTheSameDepth() throws {
        for count in [10, 58, 59, 60, 61, 62, 100] {
            let trees = [true, false].map { isRust -> MarkdownAST? in
                MarkdownParser.setRustParserEnabledForTesting(isRust)
                MarkdownParser.clearCache()
                return MarkdownParser.parse(String(repeating: "> ", count: count) + "x")
            }
            func depth(_ node: MarkdownAST) -> Int { 1 + (node.children.map(depth).max() ?? 0) }
            XCTAssertEqual(depth(try XCTUnwrap(trees[0])), min(count, 60) + 3)
            XCTAssertEqual(depth(try XCTUnwrap(trees[1])), min(count, 60) + 3)
        }
    }
}
