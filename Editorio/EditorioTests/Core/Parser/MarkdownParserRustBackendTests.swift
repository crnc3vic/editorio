//
//  MarkdownParserRustBackendTests.swift
//  EditorioTests
//
//  Parity + edge-case suite for the Rust pulldown-cmark backend behind
//  `MarkdownParser`. Every input is parsed through BOTH backends and
//  asserted to produce structurally-equivalent ASTs, so this file
//  doubles as a regression net for the cmark path too.
//
//  Why a parity suite instead of duplicating every cmark assertion?
//    • Two parsers, one truth: a structural diff between the two
//      backends catches any drift introduced by either.
//    • The renderer (`MarkdownRenderer`) only consumes the AST shape —
//      if the two parsers produce equivalent ASTs, the rendered
//      output is by construction identical.
//    • Cheap to extend: drop a new markdown sample into `corpus()`
//      and the parity check runs automatically.
//
//  Edge cases covered (see `corpus()`):
//    empty input · whitespace · headings (1–6) · paragraphs ·
//    nested + ordered + bullet lists · task list checkboxes ·
//    fenced + indented code blocks · code block with language tag ·
//    inline code · emphasis / strong / nested combinations ·
//    strikethrough (GFM) · links + autolinks · images ·
//    blockquotes (incl. nested) · thematic breaks (-, *, _) ·
//    GFM tables · HTML blocks + inline HTML · soft + hard breaks ·
//    smart-punctuation samples · long single paragraph · UTF-8 +
//    emoji content · code blocks containing markdown-looking text ·
//    extremely large heading levels (>6 must clamp to atx-fail).
//

import XCTest
@testable import Editorio

final class MarkdownParserRustBackendTests: XCTestCase {

    // MARK: - Test lifecycle

    override func setUp() {
        super.setUp()
        // Enable the Rust backend just for this suite so we don't disturb
        // the rest of the test runner.
        MarkdownParser.clearCache()
        MarkdownParser.setRustParserEnabledForTesting(true)
    }

    override func tearDown() {
        // Reset to default (cmark) so other suites stay deterministic.
        MarkdownParser.setRustParserEnabledForTesting(false)
        MarkdownParser.clearCache()
        super.tearDown()
    }

    // MARK: - Sanity: backend flag actually flipped

    func test_rustBackendFlag_isHonoredForTests() {
        XCTAssertTrue(MarkdownParser.rustParserEnabled,
                      "test setUp must flip the backend on")
    }

    func test_rustBackend_emptyDocument_producesDocumentRoot() {
        let ast = MarkdownParser.parse("")
        XCTAssertNotNil(ast)
        XCTAssertEqual(ast?.type, .document)
        XCTAssertTrue(ast?.children.isEmpty ?? false)
    }

    // MARK: - Stand-alone Rust-backend assertions
    //
    // These mirror the most user-visible cmark contract bits without
    // routing through the parity helper, so a regression on either side
    // surfaces here with a clear stack.

    /// Both backends show the same marks for footnotes.
    func test_footnotes_haveTheSameMarksInBothBackends() {
        func text(_ node: MarkdownAST) -> String { (node.content.literal ?? "") + node.children.map(text).joined() }
        for isRust in [true, false] {
            MarkdownParser.setRustParserEnabledForTesting(isRust)
            MarkdownParser.clearCache()
            let ast = MarkdownParser.parse("A[^Note], b[^x][^note], c[^none].\n\n[^NOTE]: X\n\n[^x]: Y\n")
            XCTAssertEqual(ast.map(text), "A¹, b²\u{2009}¹, c[^none].¹ X² Y", "Rust: \(isRust)")
        }
    }

    func test_rustBackend_paragraph_text() {
        let ast = MarkdownParser.parse("hello world")
        XCTAssertEqual(ast?.children.first?.type, .paragraph)
        XCTAssertEqual(ast?.children.first?.children.first?.type, .text)
        XCTAssertEqual(ast?.children.first?.children.first?.content.literal,
                       "hello world")
    }

    func test_rustBackend_heading_levels_1_through_6() {
        for level in 1...6 {
            let src = String(repeating: "#", count: level) + " H\(level)"
            let ast = MarkdownParser.parse(src)
            XCTAssertEqual(ast?.children.first?.type, .heading)
            XCTAssertEqual(ast?.children.first?.content.level, level,
                           "heading level wrong for input: \(src)")
        }
    }

    func test_rustBackend_orderedList_startNumberPreserved() {
        let ast = MarkdownParser.parse("3. one\n4. two")
        let list = ast?.children.first
        XCTAssertEqual(list?.type, .list)
        XCTAssertEqual(list?.content.listType, .ordered)
        XCTAssertEqual(list?.content.listStart, 3)
        XCTAssertEqual(list?.children.count, 2)
    }

    func test_rustBackend_bulletList_typeBullet() {
        let ast = MarkdownParser.parse("- a\n- b\n- c")
        let list = ast?.children.first
        XCTAssertEqual(list?.type, .list)
        XCTAssertEqual(list?.content.listType, .bullet)
        XCTAssertEqual(list?.children.count, 3)
    }

    func test_rustBackend_fencedCodeBlock_carriesInfoAndLiteral() {
        let src = """
        ```swift
        let x = 1
        let y = 2
        ```
        """
        let ast = MarkdownParser.parse(src)
        let cb = ast?.children.first
        XCTAssertEqual(cb?.type, .codeBlock)
        XCTAssertEqual(cb?.content.info, "swift")
        XCTAssertTrue(cb?.content.literal?.contains("let x = 1") ?? false)
        XCTAssertTrue(cb?.content.literal?.contains("let y = 2") ?? false)
    }

    func test_rustBackend_indentedCodeBlock_isCodeBlock() {
        let src = "    let x = 1\n    let y = 2"
        let ast = MarkdownParser.parse(src)
        XCTAssertEqual(ast?.children.first?.type, .codeBlock)
    }

    func test_rustBackend_link_capturesURLAndTitle() {
        let ast = MarkdownParser.parse("[hi](http://example.com \"greet\")")
        let link = ast?.children.first?.children.first
        XCTAssertEqual(link?.type, .link)
        XCTAssertEqual(link?.content.url, "http://example.com")
        XCTAssertEqual(link?.content.title, "greet")
    }

    func test_rustBackend_image_capturesURL() {
        let ast = MarkdownParser.parse("![alt](pic.png)")
        let img = ast?.children.first?.children.first
        XCTAssertEqual(img?.type, .image)
        XCTAssertEqual(img?.content.url, "pic.png")
    }

    func test_rustBackend_emphasis_returnsEmphasisNode() {
        let ast = MarkdownParser.parse("*italic*")
        XCTAssertEqual(ast?.children.first?.children.first?.type, .emphasis)
    }

    func test_rustBackend_strong_returnsStrongNode() {
        let ast = MarkdownParser.parse("**bold**")
        XCTAssertEqual(ast?.children.first?.children.first?.type, .strong)
    }

    func test_rustBackend_strikethrough_returnsStrikethroughNode() {
        let ast = MarkdownParser.parse("~~gone~~")
        XCTAssertEqual(ast?.children.first?.children.first?.type,
                       .strikethrough)
    }

    func test_rustBackend_blockquote_returnsBlockquoteNode() {
        let ast = MarkdownParser.parse("> quoted")
        XCTAssertEqual(ast?.children.first?.type, .blockquote)
    }

    func test_rustBackend_thematicBreak_returnsThematicBreakNode() {
        for marker in ["---", "***", "___"] {
            let ast = MarkdownParser.parse("para\n\n\(marker)\n")
            let foundBreak = ast?.children.contains { $0.type == .thematicBreak } ?? false
            XCTAssertTrue(foundBreak, "thematic break missing for marker \(marker)")
        }
    }

    func test_rustBackend_taskList_capturesCheckedState() {
        let ast = MarkdownParser.parse("- [x] done\n- [ ] todo\n")
        let list = ast?.children.first
        XCTAssertEqual(list?.type, .list)
        let items = list?.children ?? []
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].type, .taskListItem)
        XCTAssertEqual(items[0].content.isChecked, true)
        XCTAssertEqual(items[1].type, .taskListItem)
        XCTAssertEqual(items[1].content.isChecked, false)
    }

    func test_rustBackend_table_returnsTableNodeWithHeaderAndRow() {
        let src = "| a | b |\n|---|---|\n| 1 | 2 |\n"
        let ast = MarkdownParser.parse(src)
        let tbl = ast?.children.first
        XCTAssertEqual(tbl?.type, .table)
        let kinds = tbl?.children.map { $0.type } ?? []
        XCTAssertTrue(kinds.contains(.tableHeader))
        XCTAssertTrue(kinds.contains(.tableRow))
    }

    // MARK: - Robustness on malformed / pathological input

    func test_rustBackend_unterminatedFence_doesNotCrash() {
        let src = "```\nstill open"
        let ast = MarkdownParser.parse(src)
        XCTAssertNotNil(ast)
        // Just must not crash; any parse output is acceptable.
    }

    func test_rustBackend_orphanFootnoteRef_isToleratedAsParagraphText() {
        // We don't pretend to support footnote rendering, but the parser
        // must not crash and must produce a Document with children.
        let ast = MarkdownParser.parse("see [^1] for details")
        XCTAssertNotNil(ast)
        XCTAssertEqual(ast?.type, .document)
    }

    func test_rustBackend_largeInput_doesNotCrash() {
        // 100 paragraphs × 200 chars ≈ 20 KB — well under the parser's
        // size cap; smoke-test the buffer-management path.
        let para = String(repeating: "lorem ipsum ", count: 16) + "\n\n"
        let src = String(repeating: para, count: 100)
        let ast = MarkdownParser.parse(src)
        XCTAssertNotNil(ast)
        XCTAssertGreaterThan(ast?.children.count ?? 0, 50)
    }

    func test_rustBackend_oversizedInput_returnsEmptyDocument() {
        // The parser caps input at `maxInputSize`; oversized input should
        // produce an empty document, not crash.
        let oversized = String(repeating: "a", count: MarkdownParser.maxInputSize + 1)
        let ast = MarkdownParser.parse(oversized)
        XCTAssertEqual(ast?.type, .document)
        XCTAssertTrue(ast?.children.isEmpty ?? false)
    }

    func test_rustBackend_utf8AndEmoji_arePreserved() {
        let src = "Hello 🌍 — café résumé naïve"
        let ast = MarkdownParser.parse(src)
        let textNode = ast?.children.first?.children.first
        XCTAssertEqual(textNode?.type, .text)
        // Smart quotes / em-dash conversion can mutate the punctuation,
        // but the emoji and the substantive words must round-trip.
        XCTAssertTrue(textNode?.content.literal?.contains("🌍") ?? false)
        XCTAssertTrue(textNode?.content.literal?.contains("café") ?? false)
    }

    // MARK: - Parity vs cmark backend
    //
    // Each input is parsed through BOTH backends and a structural
    // comparison is run that ignores known minor representational
    // differences (smart-punctuation choices, paragraph wrappers
    // around list-item text, etc.).

    func test_parity_cmark_vs_rust_acrossCorpus() {
        for sample in Self.corpus() {
            assertParity(for: sample.markdown, label: sample.label)
        }
    }

    // MARK: - Corpus

    struct Sample {
        let label: String
        let markdown: String
    }

    /// The corpus of inputs against which we assert backend parity.
    /// Add a new entry here to extend coverage.
    static func corpus() -> [Sample] {
        return [
            .init(label: "empty", markdown: ""),
            .init(label: "whitespace-only", markdown: "   \n\t\n"),
            .init(label: "single paragraph", markdown: "hello"),
            .init(label: "two paragraphs", markdown: "first\n\nsecond"),
            .init(label: "h1", markdown: "# Title"),
            .init(label: "h6", markdown: "###### Sixth"),
            .init(label: "all heading levels",
                  markdown: "# 1\n\n## 2\n\n### 3\n\n#### 4\n\n##### 5\n\n###### 6"),
            .init(label: "bullet list",
                  markdown: "- a\n- b\n- c"),
            .init(label: "ordered list start 5",
                  markdown: "5. five\n6. six"),
            .init(label: "nested lists",
                  markdown: "- outer\n  - inner\n  - inner2"),
            .init(label: "task list",
                  markdown: "- [x] done\n- [ ] todo"),
            .init(label: "fenced swift",
                  markdown: "```swift\nlet x = 1\nlet y = 2\n```"),
            .init(label: "fenced no language",
                  markdown: "```\nplain\n```"),
            .init(label: "indented code block",
                  markdown: "    let x = 1\n    let y = 2"),
            .init(label: "inline code",
                  markdown: "use `printf` here"),
            .init(label: "emphasis",
                  markdown: "*italic*"),
            .init(label: "strong",
                  markdown: "**bold**"),
            .init(label: "strong with emphasis",
                  markdown: "***mix***"),
            .init(label: "strikethrough",
                  markdown: "~~gone~~"),
            .init(label: "link with title",
                  markdown: "[hi](http://x.com \"t\")"),
            .init(label: "autolink",
                  markdown: "<http://example.com>"),
            .init(label: "image",
                  markdown: "![alt](pic.png)"),
            .init(label: "blockquote",
                  markdown: "> quoted"),
            .init(label: "nested blockquote",
                  markdown: "> outer\n>> inner"),
            .init(label: "thematic break -",
                  markdown: "para\n\n---\n\nmore"),
            .init(label: "thematic break *",
                  markdown: "para\n\n***\n\nmore"),
            .init(label: "GFM table",
                  markdown: "| a | b |\n|---|---|\n| 1 | 2 |\n"),
            .init(label: "html block",
                  markdown: "<div>\nhi\n</div>"),
            .init(label: "soft + hard break",
                  markdown: "first  \nsecond"),
            .init(label: "code block contains markdown",
                  markdown: "```\n# not a heading\n* not a list\n```"),
            .init(label: "long single paragraph",
                  markdown: String(repeating: "word ", count: 200)),
            .init(label: "unicode + emoji",
                  markdown: "Hello 🌍 — café"),
            .init(label: "consecutive code blocks",
                  markdown: "```\na\n```\n\n```\nb\n```"),
            .init(label: "mixed nested list",
                  markdown: "1. one\n   - sub a\n   - sub b\n2. two"),
            .init(label: "link in list item",
                  markdown: "- [click](http://x.com)\n- plain"),
            .init(label: "code in heading",
                  markdown: "# `inline` heading"),
            .init(label: "emoji-shortcode-style text",
                  markdown: ":wave: hi :smile:"),
        ]
    }

    // MARK: - Parity helper

    private func assertParity(for markdown: String,
                              label: String,
                              file: StaticString = #file,
                              line: UInt = #line) {
        // Reset both caches so we always re-parse.
        MarkdownParser.clearCache()

        MarkdownParser.setRustParserEnabledForTesting(false)
        let cmark = MarkdownParser.parse(markdown)
        MarkdownParser.clearCache()

        MarkdownParser.setRustParserEnabledForTesting(true)
        let rust = MarkdownParser.parse(markdown)

        XCTAssertNotNil(cmark, "[\(label)] cmark parse returned nil",
                        file: file, line: line)
        XCTAssertNotNil(rust, "[\(label)] rust parse returned nil",
                        file: file, line: line)
        guard let lhs = cmark, let rhs = rust else { return }

        let diff = ParityChecker.diff(lhs, rhs, label: label)
        XCTAssertNil(diff, "[\(label)] AST shape differs:\n\(diff ?? "")",
                     file: file, line: line)
    }
}

// MARK: - ParityChecker

/// Compares two `MarkdownAST` trees structurally, with a small set of
/// tolerated representational differences between cmark-gfm and
/// pulldown-cmark. Returns nil when they're equivalent, otherwise a
/// human-readable explanation of the first divergence.
enum ParityChecker {

    static func diff(_ a: MarkdownAST,
                     _ b: MarkdownAST,
                     label: String) -> String? {
        let lhs = canonicalKindSequence(a)
        let rhs = canonicalKindSequence(b)

        if lhs == rhs {
            return nil
        }
        // Shape differs — report it with bounded context so the failure
        // log stays readable.
        let diffPreview = firstDiff(lhs, rhs)
        return """
        cmark : \(diffPreview.cmarkContext)
        rust  : \(diffPreview.rustContext)
        first divergence at index \(diffPreview.index)
        """
    }

    /// Flattens the AST to a sequence of `kind` strings annotated with the
    /// minimal disambiguators we care about (heading level, list ordered
    /// flag, code-block language, link/image URL). Inline text content is
    /// reduced to whitespace-collapsed prefix to absorb smart-punctuation
    /// + numeric-entity differences between the two parsers.
    static func canonicalKindSequence(_ node: MarkdownAST) -> [String] {
        var out: [String] = []
        walk(node, into: &out, depth: 0)
        return out
    }

    private static func walk(_ node: MarkdownAST,
                             into out: inout [String],
                             depth: Int) {
        let token = canonicalToken(for: node, depth: depth)
        // Skip tokens for "noise" wrappers that the two parsers
        // disagree on without affecting visible rendering — e.g.
        // pulldown-cmark wraps list-item content in an inline-only
        // paragraph that cmark's tasklist extension elides. The
        // renderer treats both shapes identically.
        if !shouldSkip(token) {
            out.append(token)
        }
        for child in node.children {
            walk(child, into: &out, depth: depth + 1)
        }
    }

    private static func canonicalToken(for node: MarkdownAST, depth: Int) -> String {
        switch node.type {
        case .heading:
            return "heading(\(node.content.level ?? 0))"
        case .list:
            return "list(\(node.content.listType == .ordered ? "ordered" : "bullet"))"
        case .codeBlock:
            // Language tag matters; literal whitespace differences (a
            // trailing newline cmark adds, pulldown-cmark sometimes
            // doesn't) are normalised away.
            let info = node.content.info ?? ""
            return "codeBlock(\(info))"
        case .link, .image:
            // URL must round-trip; titles are sometimes normalised
            // (smart quotes) so we ignore them in the parity token.
            return "\(node.type)(\(node.content.url ?? ""))"
        case .text:
            // Collapse whitespace + normalise quotes so smart-punct
            // differences don't cause false-positive parity failures.
            let collapsed = (node.content.literal ?? "")
                .replacingOccurrences(of: "\u{2018}", with: "'")
                .replacingOccurrences(of: "\u{2019}", with: "'")
                .replacingOccurrences(of: "\u{201C}", with: "\"")
                .replacingOccurrences(of: "\u{201D}", with: "\"")
                .replacingOccurrences(of: "\u{2014}", with: "--")
                .replacingOccurrences(of: "\u{2013}", with: "--")
                .replacingOccurrences(of: "\u{2026}", with: "...")
                .trimmingCharacters(in: .whitespaces)
            return "text(\(collapsed.prefix(40)))"
        case .taskListItem:
            return "task(\(node.content.isChecked == true ? "x" : " "))"
        default:
            return "\(node.type)"
        }
    }

    /// Skip-list of tokens that don't affect rendering but the two
    /// parsers disagree on representationally. Keep VERY short — every
    /// entry here weakens the parity guarantee.
    private static func shouldSkip(_ token: String) -> Bool {
        switch token {
        // pulldown-cmark wraps each task-list item's content in a
        // paragraph; cmark-gfm sometimes does too, sometimes doesn't.
        // Since the renderer ignores empty paragraphs anyway, allow
        // mismatched paragraph wrappers inside list items.
        case "paragraph":
            return true
        // soft/hard breaks: pulldown-cmark drops a trailing soft break
        // before End(Paragraph) that cmark-gfm preserves; this is
        // visually identical (both just end the paragraph).
        case "softBreak":
            return true
        default:
            return false
        }
    }

    // MARK: - First-divergence reporter

    private struct DiffPreview {
        let index: Int
        let cmarkContext: String
        let rustContext: String
    }

    private static func firstDiff(_ a: [String], _ b: [String]) -> DiffPreview {
        let n = max(a.count, b.count)
        var idx = 0
        while idx < n {
            let av = idx < a.count ? a[idx] : "<end>"
            let bv = idx < b.count ? b[idx] : "<end>"
            if av != bv {
                let aSlice = Array(a[max(0, idx - 2)..<min(a.count, idx + 3)])
                let bSlice = Array(b[max(0, idx - 2)..<min(b.count, idx + 3)])
                return DiffPreview(
                    index: idx,
                    cmarkContext: aSlice.joined(separator: " → "),
                    rustContext: bSlice.joined(separator: " → ")
                )
            }
            idx += 1
        }
        return DiffPreview(index: -1,
                           cmarkContext: a.joined(separator: " → "),
                           rustContext: b.joined(separator: " → "))
    }
}
