//
//  RendererBackendParityTests.swift
//  EditorioTests
//
//  End-to-end render-pipeline parity guard. Whereas
//  `MarkdownParserRustBackendTests` asserts AST-shape equivalence
//  between cmark-gfm and the Rust pulldown-cmark backend, this suite
//  goes one layer further: it runs both backends through the FULL
//  `MarkdownParser → MarkdownRenderer` pipeline and compares the
//  resulting `NSAttributedString.string` plus the **shape of the
//  attribute runs** (kind + length per run). If any user-visible
//  rendering output diverges between the two backends, this test
//  catches it before the preview ever sees it.
//
//  The corpus mirrors the parser parity corpus but is exercised
//  through the renderer to also catch:
//    * ordered/unordered list bullet rendering
//    * heading font/colour attribute application
//    * code-block syntax highlighting attribute placement
//    * link / image attribute (`.editorioLinkURL`) attachment
//    * blockquote indentation marker rendering
//    * task-list checkbox glyph
//

import XCTest
import AppKit
@testable import Editorio

final class RendererBackendParityTests: XCTestCase {

    override func setUp() {
        super.setUp()
        MarkdownParser.clearCache()
        MarkdownRenderer.invalidateCache()
    }

    override func tearDown() {
        MarkdownParser.setRustParserEnabledForTesting(false)
        MarkdownParser.clearCache()
        MarkdownRenderer.invalidateCache()
        MarkdownParser.resetRustParserFlagForTesting()
        super.tearDown()
    }

    /// The full corpus of inputs whose rendered output must be
    /// identical across the two parser backends.
    static func corpus() -> [(String, String)] {
        return [
            ("plain paragraph",       "hello world"),
            ("two paragraphs",        "first\n\nsecond"),
            ("heading h1",            "# Title"),
            ("heading h6",            "###### Sixth"),
            ("bold + italic",         "**bold** and *italic*"),
            ("inline code",           "use `printf` here"),
            ("strikethrough",         "~~gone~~"),
            ("link",                  "[click](https://example.com)"),
            ("image",                 "![alt](pic.png)"),
            ("bullet list",           "- a\n- b\n- c"),
            ("ordered list start 5",  "5. five\n6. six"),
            ("nested list",           "- outer\n  - inner"),
            ("task list",             "- [x] done\n- [ ] todo"),
            ("blockquote",            "> quoted line"),
            ("nested blockquote",     "> outer\n>> inner"),
            ("fenced swift",          "```swift\nlet x = 1\nlet y = 2\n```"),
            ("fenced no language",    "```\nplain\n```"),
            ("indented code",         "    let x = 1\n    let y = 2"),
            ("thematic break",        "para\n\n---\n\nmore"),
            ("table",                 "| a | b |\n|---|---|\n| 1 | 2 |"),
            ("smart-punct",           "Smart \"quotes\" — and dashes."),
            ("autolink",              "Visit https://example.com today"),
            ("emoji content",         "Hello 🌍 — café résumé"),
            ("multi-block",           "# Heading\n\nPara *with* style.\n\n```\ncode\n```\n\n- list\n- items"),
            ("code in list item",     "- item\n  ```\n  code\n  ```"),
            ("link in heading",       "## See [docs](https://example.com)"),
            ("complex blockquote",    "> first\n> second\n>\n> > nested\n> > also nested"),
        ]
    }

    func test_renderer_parity_acrossCorpus() {
        for (label, src) in Self.corpus() {
            assertRenderParity(label: label, source: src)
        }
    }

    // MARK: - Helpers

    private func assertRenderParity(label: String,
                                    source: String,
                                    file: StaticString = #file,
                                    line: UInt = #line) {
        // ---- Backend A: cmark (legacy) ---------------------------------
        MarkdownParser.clearCache()
        MarkdownRenderer.invalidateCache()
        MarkdownParser.setRustParserEnabledForTesting(false)
        guard let cmarkAst = MarkdownParser.parse(source) else {
            XCTFail("[\(label)] cmark parse returned nil", file: file, line: line)
            return
        }
        let cmarkRendered = MarkdownRenderer.render(cmarkAst)
        let cmarkSnapshot = RenderSnapshot(string: cmarkRendered)

        // ---- Backend B: Rust -----------------------------------------
        MarkdownParser.clearCache()
        MarkdownRenderer.invalidateCache()
        MarkdownParser.setRustParserEnabledForTesting(true)
        guard let rustAst = MarkdownParser.parse(source) else {
            XCTFail("[\(label)] rust parse returned nil", file: file, line: line)
            return
        }
        let rustRendered = MarkdownRenderer.render(rustAst)
        let rustSnapshot = RenderSnapshot(string: rustRendered)

        // ---- Compare ---------------------------------------------------
        // Plain text must be identical (modulo smart-punctuation noise
        // that the helper normalises away).
        XCTAssertEqual(
            cmarkSnapshot.normalisedText,
            rustSnapshot.normalisedText,
            "[\(label)] rendered plain-text differs",
            file: file,
            line: line
        )

        // The shape of attribute runs (kind sequence + lengths) must
        // match. Differences here would mean different fonts / colours
        // / paragraph styles applied at different positions — i.e. a
        // visible UI regression.
        XCTAssertEqual(
            cmarkSnapshot.runShape,
            rustSnapshot.runShape,
            "[\(label)] attribute-run shape differs",
            file: file,
            line: line
        )
    }
}

// MARK: - Snapshot helper

private struct RenderSnapshot {
    let normalisedText: String
    /// `[font-family-or-class]:length` pairs — granular enough to
    /// detect "wrong code-block font run length" / "missing link
    /// attribute" but resilient to colour-component noise that is
    /// purely theme-driven.
    let runShape: [String]

    init(string attr: NSAttributedString) {
        let raw = attr.string
        // Smart-punctuation differences between cmark and pulldown-cmark
        // are normalised so they don't trip the parity check (the two
        // parsers occasionally pick slightly different glyphs for the
        // same input — see ParityChecker for the same normalisation).
        let normalised = raw
            .replacingOccurrences(of: "\u{2018}", with: "'")
            .replacingOccurrences(of: "\u{2019}", with: "'")
            .replacingOccurrences(of: "\u{201C}", with: "\"")
            .replacingOccurrences(of: "\u{201D}", with: "\"")
            .replacingOccurrences(of: "\u{2014}", with: "--")
            .replacingOccurrences(of: "\u{2013}", with: "--")
            .replacingOccurrences(of: "\u{2026}", with: "...")
        self.normalisedText = normalised

        var shape: [String] = []
        let full = NSRange(location: 0, length: attr.length)
        attr.enumerateAttributes(in: full, options: []) { attrs, range, _ in
            let fontName = (attrs[.font] as? NSFont)?.fontName ?? "?"
            // Bucket by font-family rather than full font (size +
            // weight differences are theme-controlled, not parser-
            // controlled).
            let bucket: String
            if fontName.contains("Mono") || fontName.contains("mono") {
                bucket = "mono"
            } else if (attrs[.editorioLinkURL] as? URL) != nil {
                bucket = "link"
            } else if attrs[.strikethroughStyle] != nil {
                bucket = "strike"
            } else {
                bucket = "text"
            }
            shape.append("\(bucket):\(range.length)")
        }
        self.runShape = shape
    }
}
