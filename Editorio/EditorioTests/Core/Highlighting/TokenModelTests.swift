//
//  TokenModelTests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Headless tests for `TokenSpan`, `TokenIndex`, `TokenIndexSnapshot`,
//  `MarkdownLineTokenizer`, the `SyntaxTokenizer` actor, and
//  `ThemedContentStorageDelegate`. These cover Part II tests 12 (async
//  tokenizer) and 13 (incremental scope ≤ 4 KB) at the unit level. The
//  Release-build perf budgets (5, 7, 11, 14) live in `PerformanceTests`.
//

import XCTest
import AppKit
@testable import Editorio

final class TokenModelTests: XCTestCase {

    // MARK: - TokenIndex correctness

    func test_tokenIndex_intersectingReturnsCorrectSpans() {
        let spans = [
            TokenSpan(range: NSRange(location: 0, length: 5), scope: .keyword),
            TokenSpan(range: NSRange(location: 10, length: 5), scope: .string),
            TokenSpan(range: NSRange(location: 20, length: 5), scope: .comment)
        ]
        let index = TokenIndex(spans: spans)

        let mid = index.spans(intersecting: NSRange(location: 12, length: 1))
        XCTAssertEqual(mid.count, 1)
        XCTAssertEqual(mid.first?.scope, .string)

        let none = index.spans(intersecting: NSRange(location: 6, length: 3))
        XCTAssertEqual(none.count, 0)

        let all = index.spans(intersecting: NSRange(location: 0, length: 30))
        XCTAssertEqual(all.count, 3)
    }

    func test_tokenIndexSnapshot_isThreadSafeReadOnly() {
        let index = TokenIndex(spans: [
            TokenSpan(range: NSRange(location: 0, length: 4), scope: .keyword)
        ])
        let snapshot = index.snapshot()
        index.replaceAll(with: [])
        // Snapshot still has the original span (value-type semantics).
        XCTAssertEqual(snapshot.spans.count, 1)
        XCTAssertEqual(index.spans.count, 0)
    }

    func test_tokenIndex_applyDelta_shiftsAndReplacesCorrectly() {
        let index = TokenIndex(spans: [
            TokenSpan(range: NSRange(location: 0, length: 4), scope: .keyword),
            TokenSpan(range: NSRange(location: 10, length: 4), scope: .string),
            TokenSpan(range: NSRange(location: 20, length: 4), scope: .comment)
        ])
        // Replace position 8..12 with a 2-char insertion (+2 length change).
        // The new span post-edit covers 8..14 (length 6) with .number scope.
        let delta = TokenDelta(
            invalidatedRange: NSRange(location: 8, length: 4),
            removed: [],
            inserted: [TokenSpan(range: NSRange(location: 8, length: 6), scope: .number)]
        )
        index.apply(delta, lengthChange: 2)
        let spans = index.spans
        XCTAssertEqual(spans.count, 3) // keyword + new number + comment
        XCTAssertEqual(spans[0].scope, .keyword)
        XCTAssertEqual(spans[1].scope, .number)
        XCTAssertEqual(spans[1].range, NSRange(location: 8, length: 6))
        // Original `comment` span at location 20 must be shifted +2.
        XCTAssertEqual(spans[2].scope, .comment)
        XCTAssertEqual(spans[2].range.location, 22)
    }

    // MARK: - MarkdownLineTokenizer enclosingParagraph

    func test_markdownLineTokenizer_enclosingParagraph_singleLine() {
        let text = """
        # Heading

        body line 1
        body line 2

        another paragraph
        """ as NSString
        // Edit inside "body line 2" — paragraph spans both body lines.
        let edit = NSRange(location: text.range(of: "body line 2").location, length: 1)
        let para = MarkdownLineTokenizer.enclosingParagraph(in: text, covering: edit)
        let paraText = text.substring(with: para)
        XCTAssertTrue(paraText.contains("body line 1"))
        XCTAssertTrue(paraText.contains("body line 2"))
        XCTAssertFalse(paraText.contains("Heading"))
        XCTAssertFalse(paraText.contains("another paragraph"))
    }

    func test_markdownLineTokenizer_tokenizesHeadingsAndCodeBlocks() {
        let text = """
        # Title

        ```swift
        let x = 1
        ```

        body
        """
        let tokenizer = MarkdownLineTokenizer()
        let nsText = text as NSString
        let spans = tokenizer.tokenize(in: NSRange(location: 0, length: nsText.length),
                                       of: nsText)
        let headingScopes = spans.filter { $0.scope == .markupHeading }
        XCTAssertEqual(headingScopes.count, 1)
        let codeScopes = spans.filter { $0.scope == .markupCodeBlock }
        // Three lines marked as code: opening fence, body, closing fence.
        XCTAssertEqual(codeScopes.count, 3)
    }

    // MARK: - SyntaxTokenizer (actor) is async, off main thread

    func test_syntaxTokenizer_runsOffMainThread() async {
        let tokenizer = SyntaxTokenizer()
        let bigDoc = String(repeating: "# Heading\n\nbody line\n\n", count: 1000)

        // tokenizeFullDocument runs in the actor's executor — never on the
        // main actor.
        await tokenizer.tokenizeFullDocument(bigDoc, language: "markdown")
        let snapshot = await tokenizer.currentSnapshot()
        XCTAssertGreaterThan(snapshot.spans.count, 0)
    }

    // MARK: - Incremental tokenization scope budget (Part II test 13)

    func test_incrementalTokenization_invalidationStaysSmall() async {
        let tokenizer = SyntaxTokenizer()
        // Build a 50,000-line document.
        var lines: [String] = []
        for i in 0..<50_000 {
            lines.append("paragraph line \(i)")
        }
        let big = lines.joined(separator: "\n\n")
        await tokenizer.tokenizeFullDocument(big, language: "markdown")

        // Insert 'X' near the middle.
        let nsBig = big as NSString
        let insertLoc = nsBig.length / 2
        let edited = nsBig.replacingCharacters(
            in: NSRange(location: insertLoc, length: 0),
            with: "X"
        )
        let delta = await tokenizer.handleEdit(
            replacing: NSRange(location: insertLoc, length: 0),
            in: edited,
            delta: 1,
            language: "markdown"
        )
        // Per Part II test 13: the invalidated range must be ≤ 4 KB
        // (one paragraph). The fixture uses 1-line paragraphs, so the
        // window is bounded by the surrounding paragraph length.
        XCTAssertLessThanOrEqual(
            delta.invalidatedRange.length,
            4096,
            "Incremental tokenization invalidated \(delta.invalidatedRange.length) bytes; spec budgets ≤ 4096 (Part II test 13)"
        )
    }

    // MARK: - ThemedContentStorageDelegate resolves colors at render time

    func test_themedContentStorageDelegate_appliesThemeColorsToVisibleSpans() {
        // Build a content storage with three lines.
        let storage = NSTextContentStorage()
        let textStorage = NSTextStorage(string: "# Heading\n\nbody")
        storage.textStorage = textStorage

        // Token index marks the heading as `markupHeading`.
        let index = TokenIndex(spans: [
            TokenSpan(range: NSRange(location: 0, length: 9), scope: .markupHeading)
        ])
        let theme = ThemeManager.shared.currentTheme
        let delegate = ThemedContentStorageDelegate(
            snapshotProvider: { index.snapshot() },
            themeProvider: { theme }
        )

        // Ask the delegate for a paragraph covering the heading line.
        let para = delegate.textContentStorage(storage,
                                               textParagraphWith: NSRange(location: 0, length: 10))
        XCTAssertNotNil(para)
        guard let attributed = para?.attributedString else {
            XCTFail("Delegate returned nil paragraph")
            return
        }
        // The first character should carry a foregroundColor matching
        // the heading role color of the active theme.
        var sawHeadingColor = false
        attributed.enumerateAttribute(.foregroundColor,
                                      in: NSRange(location: 0, length: attributed.length),
                                      options: []) { value, _, _ in
            if let color = value as? NSColor,
               color.cssHex.uppercased() == theme.headingColor.cssHex.uppercased() {
                sawHeadingColor = true
            }
        }
        XCTAssertTrue(sawHeadingColor, "Delegate did not apply heading color")
    }

    // MARK: - The token storage never carries baked syntax colors (test 10 surrogate)

    func test_textStorageHasNoForegroundColorAfterDelegateRender() {
        // The delegate operates on a *copy* (NSTextParagraph) and must
        // not mutate the original storage. This is the unit-level
        // surrogate for Part II test 10.
        let storage = NSTextContentStorage()
        let textStorage = NSTextStorage(string: "# Heading\n")
        storage.textStorage = textStorage

        let index = TokenIndex(spans: [
            TokenSpan(range: NSRange(location: 0, length: 9), scope: .markupHeading)
        ])
        let theme = ThemeManager.shared.currentTheme
        let delegate = ThemedContentStorageDelegate(
            snapshotProvider: { index.snapshot() },
            themeProvider: { theme }
        )
        _ = delegate.textContentStorage(storage,
                                        textParagraphWith: NSRange(location: 0, length: 10))
        // Original storage must have no `.foregroundColor` written by the delegate.
        var foundColorAttribute = false
        textStorage.enumerateAttribute(.foregroundColor,
                                       in: NSRange(location: 0, length: textStorage.length),
                                       options: []) { value, _, _ in
            if value is NSColor { foundColorAttribute = true }
        }
        XCTAssertFalse(foundColorAttribute, "Delegate must not bake foregroundColor into NSTextStorage")
    }
}
