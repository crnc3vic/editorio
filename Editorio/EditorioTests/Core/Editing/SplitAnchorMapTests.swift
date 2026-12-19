//
//  SplitAnchorMapTests.swift
//  EditorioTests
//
//  Created on 2026-08-25.
//
//  Covers the content-anchored half of split-view scroll sync: the
//  fence-aware heading scan, the ordinal-pairing safety valve, and the
//  piecewise-linear mapping math.
//
//  What is being protected, and why each matters:
//
//   * **The scan must not see `#` inside fenced code.** `SymbolOutline`
//     does (it is a lenient UI affordance), and reusing it would add a
//     phantom anchor per shell comment — which shifts every subsequent
//     ordinal, fails the valve, and silently reverts the whole feature to
//     proportional sync on any document containing a code block. For a
//     developer-facing editor that is most documents.
//
//   * **The valve must reject rather than guess.** Shipping a confident
//     wrong mapping is worse than shipping the coarse one it replaced,
//     because the reader cannot tell the difference until they read the
//     text — which is exactly how the reported defect went unnoticed.
//
//   * **The mapping must be exact at anchors and monotonic everywhere.**
//     Exactness at anchors is the correctness claim ("the same heading is
//     at the top of both panes"); monotonicity is what the reader feels
//     directly, since a non-monotonic mapping makes the follower jump
//     backwards under a reader scrolling forwards.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitAnchorMapTests: XCTestCase {

    // MARK: - Heading scan

    func test_scan_findsATXHeadingsWithUTF16Offsets() {
        let md = "# One\n\nbody\n\n## Two\n"
        let found = MarkdownHeadingScan.headings(in: md as NSString)
        XCTAssertEqual(found.count, 2)
        XCTAssertEqual(found[0].offset, 0)
        XCTAssertEqual(found[0].title, "One")
        // "# One\n" = 6, "\n" = 7, "body\n" = 12, "\n" = 13
        XCTAssertEqual(found[1].offset, 13)
        XCTAssertEqual(found[1].title, "Two")
    }

    /// **The reason this scanner exists rather than reusing `SymbolOutline`.**
    /// Asserted against both so the divergence is explicit: if a future
    /// change makes the outline fence-aware, this test tells you the
    /// duplicate can go.
    func test_scan_ignoresHashInsideFencedCode() {
        let md = """
        # Real

        ```bash
        # not a heading
        ## also not
        ```

        ## Second Real
        """
        let found = MarkdownHeadingScan.headings(in: md as NSString)
        XCTAssertEqual(found.map(\.title), ["Real", "Second Real"])

        // The lenient outline scanner sees the code comments as headings —
        // which is why it cannot be used for anchoring.
        let outline = SymbolOutline.symbols(in: md, language: "markdown")
        XCTAssertEqual(outline.count, 4, "SymbolOutline is deliberately fence-blind")
    }

    func test_scan_ignoresHashInsideTildeFence() {
        let md = "~~~\n# no\n~~~\n\n# yes\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title), ["yes"])
    }

    /// A ``` fence is not closed by a ~~~ line and vice versa — otherwise a
    /// document mixing both styles would leak code comments as anchors.
    func test_scan_fenceIsClosedOnlyByItsOwnMarker() {
        let md = "```\n# no\n~~~\n# still no\n```\n\n# yes\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title), ["yes"])
    }

    func test_scan_ignoresIndentedCodeHeading() {
        // 4 spaces = indented code block, not a heading.
        let md = "para\n\n    # indented\n\n# real\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title), ["real"])
    }

    func test_scan_allowsUpToThreeSpacesIndent() {
        let md = "   # three spaces\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title),
                       ["three spaces"])
    }

    func test_scan_rejectsSevenHashesAndMissingSpace() {
        let md = "####### seven\n#nospace\n# ok\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title), ["ok"])
    }

    func test_scan_stripsClosingHashSequence() {
        let md = "## Titled ##\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title), ["Titled"])
    }

    func test_scan_emptyDocument() {
        XCTAssertTrue(MarkdownHeadingScan.headings(in: "" as NSString).isEmpty)
    }

    func test_scan_documentWithNoHeadings() {
        let md = "Just prose.\n\nMore prose.\n"
        XCTAssertTrue(MarkdownHeadingScan.headings(in: md as NSString).isEmpty)
    }

    /// Setext headings are deliberately NOT recognised (see
    /// `MarkdownHeadingScan`'s header): a `-----` line is ambiguous between
    /// setext-H2 and thematic break, and a phantom anchor is the expensive
    /// direction of error. Documenting the omission as an assertion so it
    /// cannot be "fixed" by accident.
    func test_scan_setextHeadingsAreDeliberatelyIgnored() {
        let md = "Title\n=====\n\nBody\n"
        XCTAssertTrue(MarkdownHeadingScan.headings(in: md as NSString).isEmpty)
    }

    /// The exact shape of the 5 MB verification fixture's separators: a
    /// blank line then `-------`, i.e. thematic breaks. Treating those as
    /// setext H2 would have desynced the table on the very document this
    /// change is verified against.
    func test_scan_thematicBreakIsNotAnAnchor() {
        let md = "## Year: 1920\n\n-------\nProse begins.\n\n## CHAPTER I\n"
        XCTAssertEqual(MarkdownHeadingScan.headings(in: md as NSString).map(\.title),
                       ["Year: 1920", "CHAPTER I"])
    }

    // MARK: - Pairing safety valve

    private func candidates(_ pairs: [(Int, String)]) -> [SplitAnchorMap.Candidate] {
        pairs.map { SplitAnchorMap.Candidate(offset: $0.0, title: $0.1) }
    }

    func test_pairing_acceptsMatchingLists() {
        let map = SplitAnchorMap.paired(
            source: candidates([(0, "Alpha"), (100, "Bravo")]),
            preview: candidates([(0, "Alpha"), (40, "Bravo")]),
            sourceLength: 500, previewLength: 300)
        XCTAssertNotNil(map)
        XCTAssertEqual(map?.anchors.count, 2)
        XCTAssertTrue(map?.isUsable == true)
    }

    /// The valve's primary job. A count mismatch is what an ordinal skew
    /// looks like from outside, and it must produce `nil` (→ proportional
    /// fallback), never a truncated pairing.
    func test_pairing_rejectsMismatchedCounts() {
        XCTAssertNil(SplitAnchorMap.paired(
            source: candidates([(0, "Alpha"), (100, "Bravo"), (200, "Charlie")]),
            preview: candidates([(0, "Alpha"), (40, "Bravo")]),
            sourceLength: 500, previewLength: 300))
    }

    func test_pairing_rejectsNonCorrespondingTitles() {
        XCTAssertNil(SplitAnchorMap.paired(
            source: candidates([(0, "Introduction"), (100, "Methodology")]),
            preview: candidates([(0, "Introduction"), (40, "Conclusions")]),
            sourceLength: 500, previewLength: 300))
    }

    func test_pairing_rejectsNonIncreasingOffsets() {
        XCTAssertNil(SplitAnchorMap.paired(
            source: candidates([(0, "Alpha"), (100, "Bravo")]),
            preview: candidates([(40, "Alpha"), (40, "Bravo")]),
            sourceLength: 500, previewLength: 300))
    }

    func test_pairing_rejectsEmptyLists() {
        XCTAssertNil(SplitAnchorMap.paired(source: [], preview: [],
                                           sourceLength: 500, previewLength: 300))
    }

    /// Smart punctuation is on (`ENABLE_SMART_PUNCTUATION`), so a rendered
    /// title legitimately differs from its raw form by curly quotes, dashes
    /// and consumed inline markup. Normalization must absorb exactly that.
    func test_pairing_toleratesSmartPunctuationAndInlineMarkup() {
        let map = SplitAnchorMap.paired(
            source: candidates([(0, "The **Bold** \"Truth\" -- part one"),
                                (100, "`Code` and _emphasis_")]),
            preview: candidates([(0, "The Bold “Truth” – part one"),
                                 (40, "Code and emphasis")]),
            sourceLength: 500, previewLength: 300)
        XCTAssertNotNil(map, "normalized titles should correspond")
    }

    /// Short chapter markers (`## I`, `## II`) are the 5 MB fixture's shape.
    /// Prefix containment must not degenerate into "any two short titles
    /// match", or the valve would wave through a genuine one-off skew.
    func test_pairing_shortTitlesRequireExactMatch() {
        XCTAssertNil(SplitAnchorMap.paired(
            source: candidates([(0, "I"), (100, "II"), (200, "III")]),
            preview: candidates([(0, "II"), (40, "III"), (80, "IV")]),
            sourceLength: 500, previewLength: 300),
            "an off-by-one chapter skew must be rejected, not prefix-matched")
    }

    // MARK: - Mapping math (pure, no views)

    /// Anchors at 0 / 1000 / 2000 in source ↔ 0 / 200 / 1800 in preview.
    /// Deliberately non-uniform: the second interval is 9× denser in
    /// rendered terms, which is what a code-block-then-headings document
    /// actually looks like and what no single fraction can express.
    private func distortedMap() -> SplitAnchorMap {
        SplitAnchorMap(
            anchors: [.init(sourceOffset: 0, previewOffset: 0),
                      .init(sourceOffset: 1000, previewOffset: 200),
                      .init(sourceOffset: 2000, previewOffset: 1800)],
            sourceLength: 3000,
            previewLength: 2000)
    }

    func test_mapping_isExactAtEveryAnchor() {
        let map = distortedMap()
        for anchor in map.anchors {
            XCTAssertEqual(map.previewOffset(forSourceOffset: anchor.sourceOffset),
                           anchor.previewOffset,
                           "anchor \(anchor.sourceOffset) must map exactly")
            XCTAssertEqual(map.sourceOffset(forPreviewOffset: anchor.previewOffset),
                           anchor.sourceOffset,
                           "inverse must be exact at anchors too")
        }
    }

    func test_mapping_endpointsCoincide() {
        let map = distortedMap()
        XCTAssertEqual(map.previewOffset(forSourceOffset: 0), 0)
        XCTAssertEqual(map.previewOffset(forSourceOffset: 3000), 2000)
        XCTAssertEqual(map.sourceOffset(forPreviewOffset: 0), 0)
        XCTAssertEqual(map.sourceOffset(forPreviewOffset: 2000), 3000)
    }

    /// The whole point: *within* an interval the mapping is proportional to
    /// that interval only, so the distortion between intervals is preserved
    /// instead of being averaged away.
    func test_mapping_interpolatesWithinIntervalOnly() {
        let map = distortedMap()
        // Halfway through the FIRST interval (0…1000 → 0…200).
        XCTAssertEqual(map.previewOffset(forSourceOffset: 500), 100)
        // Halfway through the SECOND interval (1000…2000 → 200…1800).
        XCTAssertEqual(map.previewOffset(forSourceOffset: 1500), 1000)
        // A plain proportional mapping would have said 1500/3000 * 2000 =
        // 1000 for the first case too — off by 900 characters.
        XCTAssertNotEqual(map.previewOffset(forSourceOffset: 500), 333)
    }

    func test_mapping_isMonotonic() {
        let map = distortedMap()
        var previous = -1
        for source in stride(from: 0, through: 3000, by: 7) {
            let mapped = map.previewOffset(forSourceOffset: source)
            XCTAssertGreaterThanOrEqual(mapped, previous,
                                        "mapping went backwards at \(source)")
            previous = mapped
        }
    }

    func test_mapping_clampsOutOfRangeInput() {
        let map = distortedMap()
        XCTAssertEqual(map.previewOffset(forSourceOffset: -500), 0)
        XCTAssertEqual(map.previewOffset(forSourceOffset: 99_999), 2000)
    }

    /// Before the first anchor and after the last, the ramp runs against
    /// document start / end so both extremes still coincide even when the
    /// document does not begin or end with a heading.
    func test_mapping_handlesLeadingAndTrailingRegions() {
        let map = SplitAnchorMap(
            anchors: [.init(sourceOffset: 100, previewOffset: 50)],
            sourceLength: 300, previewLength: 150)
        XCTAssertEqual(map.previewOffset(forSourceOffset: 50), 25)   // 0…100 → 0…50
        XCTAssertEqual(map.previewOffset(forSourceOffset: 200), 100) // 100…300 → 50…150
    }

    func test_mapping_unusableWithoutAnchors() {
        let map = SplitAnchorMap(anchors: [], sourceLength: 100, previewLength: 100)
        XCTAssertFalse(map.isUsable)
    }

    // MARK: - End-to-end build against the real renderer

    /// The integration that the two independent walks actually agree —
    /// asserted through `MarkdownRenderer` rather than a hand-built
    /// preview list, so a renderer change that stops tagging headings (or
    /// tags them at a different offset) fails here.
    func test_build_pairsRealRenderedOutput() throws {
        let md = """
        # Chapter One

        Some prose that is long enough to occupy space.

        ## Section A

        More prose.

        ## Section B

        Final prose.
        """
        let ast = try XCTUnwrap(MarkdownParser.parse(md))
        let rendered = MarkdownRenderer.render(ast)
        let map = try XCTUnwrap(SplitAnchorBuilder.build(rawMarkdown: md as NSString,
                                                         rendered: rendered),
                                "real renderer output must pair with the scanner")
        XCTAssertEqual(map.anchors.count, 3)
        XCTAssertEqual(map.anchors.first?.sourceOffset, 0)
        XCTAssertEqual(map.anchors.first?.previewOffset, 0)
        // Strictly increasing on both axes, which is what makes the mapping
        // monotonic.
        for i in 1..<map.anchors.count {
            XCTAssertGreaterThan(map.anchors[i].sourceOffset, map.anchors[i - 1].sourceOffset)
            XCTAssertGreaterThan(map.anchors[i].previewOffset, map.anchors[i - 1].previewOffset)
        }
    }

    /// A heading that reaches the renderer but not the scanner (or vice
    /// versa) must fail the valve. A fenced code block containing `#`
    /// comments is the realistic instance: the AST emits no heading for
    /// them and the scanner must not either — so if the scanner ever
    /// regresses to fence-blindness, this fails.
    func test_build_codeBlockCommentsDoNotBreakPairing() throws {
        let md = """
        # Setup

        ```sh
        # install
        brew install foo
        ```

        ## Usage

        Run it.
        """
        let ast = try XCTUnwrap(MarkdownParser.parse(md))
        let rendered = MarkdownRenderer.render(ast)
        let map = try XCTUnwrap(SplitAnchorBuilder.build(rawMarkdown: md as NSString,
                                                         rendered: rendered))
        XCTAssertEqual(map.anchors.count, 2,
                       "only the two real headings may become anchors")
    }

    /// A document with no headings must yield no map, so the caller falls
    /// back to proportional sync instead of anchoring on nothing.
    func test_build_returnsNilForHeadinglessDocument() throws {
        let md = "Just a paragraph.\n\nAnd another one.\n"
        let ast = try XCTUnwrap(MarkdownParser.parse(md))
        let rendered = MarkdownRenderer.render(ast)
        XCTAssertNil(SplitAnchorBuilder.build(rawMarkdown: md as NSString,
                                              rendered: rendered))
    }

    /// Blockquote-nested headings are excluded on BOTH sides (the scanner
    /// skips `> #`, the renderer only tags `depth <= 1`). If either side
    /// changed unilaterally the counts would differ and the valve would
    /// reject a perfectly good document — so this pins the agreement.
    func test_build_blockquoteHeadingsExcludedOnBothSides() throws {
        let md = """
        # Top

        > ## Quoted heading
        > Quoted body.

        ## Bottom
        """
        let ast = try XCTUnwrap(MarkdownParser.parse(md))
        let rendered = MarkdownRenderer.render(ast)
        let map = try XCTUnwrap(SplitAnchorBuilder.build(rawMarkdown: md as NSString,
                                                         rendered: rendered),
                                "blockquote headings must be skipped consistently")
        XCTAssertEqual(map.anchors.count, 2)
    }
}
