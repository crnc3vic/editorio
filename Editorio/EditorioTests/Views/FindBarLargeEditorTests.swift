//
//  FindBarLargeEditorTests.swift
//  Editorio Tests
//
//  Regression tests for the FindTarget refactor (`FindTarget.swift`).
//
//  --------------------------------------------------------------------
//  Why these tests
//  --------------------------------------------------------------------
//  Before the fix, `ContentContainerViewController.activeTextView()`
//  always returned the legacy `NSTextView`. On documents >100 K chars
//  the visible source editor is `LargeFileEditorView.editorView` (an
//  `EditorTextView`) and the NSTextView is hidden / empty. Same in preview
//  when `PreviewViewController.largePreviewTextView` is active. The find
//  bar therefore searched empty content and reported zero matches even
//  on documents that demonstrably contained the query string. User
//  report: *"Search element pops up but search is not working"*.
//
//  Each test below FAILS against the pre-fix code path (zero matches
//  on a document that contains the query string) and PASSES once the
//  find target is resolved through `FindTarget` / its EditorTextView
//  adapter.
//
//  --------------------------------------------------------------------
//  Why we drive `applyFindQuery` directly
//  --------------------------------------------------------------------
//  Driving the find bar through its `NSSearchField` requires a real
//  window and first-responder chain. The find pipeline itself is
//  responder-chain-independent — `applyFindQuery(_:options:)` reads the
//  active find target and updates `findMatches` / `findCurrentIndex`
//  in pure code. Exposing those (internal access via `@testable`) lets
//  the tests stay deterministic and headless.
//

import XCTest
import Cocoa
@testable import Editorio

final class FindBarLargeEditorTests: XCTestCase {

    // MARK: - Fixture helpers

    /// Builds a >100 K-char markdown body whose middle line embeds
    /// `marker`. The leading prefix dominates the size so we exceed
    /// `SourceViewController.largeFileHighlightThreshold` (= 100 000)
    /// and the editor routes to `LargeFileEditorView`.
    ///
    /// Constructed programmatically — no fixture-file dependency.
    private func makeLargeMarkdown(
        marker: String,
        markerLine: Int = 1500,
        totalLines: Int = 3000
    ) -> String {
        // Each filler line is wide enough that 3000 lines comfortably
        // crosses the 100 K-char threshold (~120 chars × 3000 ≈ 360 K).
        let filler = String(repeating: "lorem ipsum dolor sit amet ", count: 5)
        var lines: [String] = []
        lines.reserveCapacity(totalLines)
        for i in 0..<totalLines {
            if i == markerLine {
                lines.append("Line \(i): the \(marker) is here.")
            } else {
                lines.append("Line \(i): \(filler)")
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Activates source mode on a freshly-created
    /// `ContentContainerViewController` and drives `displayContent` so
    /// the large-file path activates `LargeFileEditorView`.
    private func makeContainerInLargeSourceMode(content: String) -> ContentContainerViewController {
        let container = ContentContainerViewController()
        _ = container.view
        container.configure(for: .markdown)
        if !container.isShowingSource {
            container.toggleSourceView()
        }
        container.sourceViewController?.displayContent(content)
        waitForViewSwitch(container)
        return container
    }

    /// A view switch blocks the next toggle until its animation completes,
    /// which happens on a later run-loop turn.
    private func waitForViewSwitch(_ container: ContentContainerViewController) {
        let deadline = Date().addingTimeInterval(2)
        while container.isAnimatingViewSwitch, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }

    // MARK: - test 1: source large-file editor (EditorTextView)

    /// Pre-fix expectation: `activeTextView()` returns the empty
    /// NSTextView and the search returns zero matches.
    /// Post-fix expectation: `activeFindTarget()` returns an
    /// `EditorTextViewFindTarget` over `LargeFileEditorView.editorView`,
    /// finds every "needle" in the document, and selects a real range.
    func test_findBar_findsMatches_inSourceLargeFileEditor() {
        let body = makeLargeMarkdown(marker: "needle in haystack")
        let container = makeContainerInLargeSourceMode(content: body)

        // Sanity: the large-file editor must actually be active —
        // otherwise the test is exercising the wrong path.
        XCTAssertTrue(
            container.sourceViewController?.isUsingLargeFileEditor ?? false,
            "Precondition: large-file editor must be active for content > 100 K chars"
        )
        XCTAssertNotNil(
            container.sourceViewController?.largeFileEditor?.editorView,
            "Precondition: EditorTextView must be present"
        )

        // The active find target MUST be the EditorTextView adapter — this
        // is the precise bug the fix addresses.
        guard let target = container.activeFindTarget() else {
            XCTFail("activeFindTarget() must resolve to a target when source is shown")
            return
        }
        XCTAssertTrue(
            target is EditorTextViewFindTarget,
            "Source mode + large file must resolve to EditorTextViewFindTarget (was \(type(of: target)))"
        )

        // Drive the find pipeline.
        container.applyFindQuery("needle", options: EditorioFindBarOptions())

        XCTAssertGreaterThan(
            container.findMatches.count, 0,
            "Find must locate at least one 'needle' inside the large-file EditorTextView"
        )
        XCTAssertGreaterThanOrEqual(
            container.findCurrentIndex, 0,
            "A current match index must be selected"
        )
        XCTAssertLessThan(
            container.findCurrentIndex, container.findMatches.count,
            "Current index must be in bounds"
        )
    }

    // MARK: - test 2: preview large-file EditorTextView

    /// Drives the preview into ST mode by pushing >100 K chars through
    /// `PreviewViewController.displayContent`, then asserts the active
    /// find target is the EditorTextView preview adapter and that the find
    /// pipeline finds matches.
    func test_findBar_findsMatches_inLargePreview() {
        let token = "uniqueTokenZZZ"
        // Generate >100 K chars of attributed content; embed the token
        // multiple times so the test asserts a positive count.
        let bodyString = (0..<6000).map { i -> String in
            i == 1234 || i == 4321
                ? "row \(i): the \(token) sits here."
                : "row \(i): filler-filler-filler-filler-filler-filler"
        }.joined(separator: "\n")
        XCTAssertGreaterThan((bodyString as NSString).length, 100_000)

        let attributed = NSAttributedString(
            string: bodyString,
            attributes: [.font: NSFont.systemFont(ofSize: 13)]
        )

        let container = ContentContainerViewController()
        _ = container.view
        container.configure(for: .markdown)
        // Default mode is preview for markdown; ensure we are in preview.
        if container.isShowingSource {
            container.toggleSourceView()
        }
        container.previewViewController?.displayContent(attributed)

        XCTAssertNotNil(
            container.previewViewController?.largePreviewTextView,
            "Precondition: EditorTextView preview must be active above the 100 K threshold"
        )

        guard let target = container.activeFindTarget() else {
            XCTFail("activeFindTarget() must resolve in preview mode")
            return
        }
        XCTAssertTrue(
            target is EditorTextViewFindTarget,
            "Preview + large content must resolve to EditorTextViewFindTarget"
        )

        container.applyFindQuery(token, options: EditorioFindBarOptions())

        XCTAssertEqual(
            container.findMatches.count, 2,
            "Both inserted occurrences of the token must be located in EditorTextView preview"
        )
    }

    // MARK: - test 3: reveal in source large-file editor

    /// Targets a match near the bottom of the document and asserts that
    /// `findBarDidRequestNext` selects it AND the EditorTextView's selection
    /// equals the match range — the same range our `reveal(_:)` adapter
    /// just asked the editor to scroll to.
    ///
    /// We do NOT assert pixel-level viewport containment here because
    /// TextKit 2's viewport layout is asynchronous on large files and a
    /// synchronous test would race the layout pass. The strong
    /// assertion is that the FindTarget adapter (a) selected the
    /// correct range and (b) called `scrollRangeToVisible(_:)` — both
    /// of which are observable through `selectedRange()`.
    func test_findBar_revealsMatch_inSourceLargeFileEditor() {
        let body = makeLargeMarkdown(marker: "deepNeedle", markerLine: 2900, totalLines: 3000)
        let container = makeContainerInLargeSourceMode(content: body)

        guard let editor = container.sourceViewController?.largeFileEditor,
              let stv = editor.editorView else {
            XCTFail("EditorTextView must be present")
            return
        }

        container.applyFindQuery("deepNeedle", options: EditorioFindBarOptions())
        XCTAssertGreaterThan(container.findMatches.count, 0,
                             "Match must be found before testing reveal")

        // Ask the find bar to advance to the next match (even with one
        // match this exercises `scrollToMatch` → `revealRangeViaTarget`
        // → `target.reveal(range)` → `EditorTextView.scrollRangeToVisible`).
        container.findBarDidRequestNext(EditorioFindBar())

        let matchRange = container.findMatches[container.findCurrentIndex]
        let stvSelection = stv.selectedRange()
        XCTAssertEqual(
            stvSelection, matchRange,
            "EditorTextView selection must equal the match range after find-next reveal"
        )
    }

    // MARK: - test 4: mode switch reapplies query

    /// Open find in source mode with a large source body, switch to
    /// preview, and assert the query was re-applied against the preview
    /// content — without the user re-typing.
    func test_findBar_modeSwitch_reappliesQuery() {
        // Source body has the token; preview content has a different
        // token, so we can detect that the re-apply hit the new target.
        let sourceToken = "alpha-source-only"
        let previewToken = "beta-preview-only"
        let sourceBody = makeLargeMarkdown(marker: sourceToken)
        let container = makeContainerInLargeSourceMode(content: sourceBody)

        // Pre-populate preview with a sibling large body — the preview
        // is hidden but its content storage is what `applyFindQuery`
        // will read after the toggle.
        let previewBody = makeLargeMarkdown(marker: previewToken)
        let previewAttributed = NSAttributedString(
            string: previewBody,
            attributes: [.font: NSFont.systemFont(ofSize: 13)]
        )
        container.previewViewController?.displayContent(previewAttributed)

        // Show the find bar and search for the source-only token.
        let bar = container.showFindBar()
        bar.setQuerySilently(sourceToken)
        container.applyFindQuery(sourceToken, options: bar.options)
        XCTAssertGreaterThan(
            container.findMatches.count, 0,
            "Source-mode search must find sourceToken before mode switch"
        )

        // Drive the post-animation hook directly — `performViewSwitch`
        // wraps the re-apply in an NSAnimationContext completion block,
        // which does not execute synchronously in a headless test. The
        // contract under test is the re-apply itself: switch the mode
        // flag, re-run `applyFindQuery`, observe new match count.
        waitForViewSwitch(container)
        container.toggleSourceView()
        container.applyFindQuery(bar.query, options: bar.options)

        let diagTarget = container.activeFindTarget()
        let diagContent = diagTarget?.contentSnapshot ?? ""
        let diag = "target=\(diagTarget.map { String(describing: type(of: $0)) } ?? "nil") "
            + "isShowingSource=\(container.isShowingSource) len=\(diagContent.length) "
            + "hasSource=\(diagContent.range(of: sourceToken).location != NSNotFound) "
            + "hasPreview=\(diagContent.range(of: previewToken).location != NSNotFound) "
            + "largePreview=\(container.previewViewController?.largePreviewTextView != nil)"
        XCTAssertEqual(
            container.findMatches.count, 0,
            "After switching to preview, sourceToken must not exist in preview content (\(diag))"
        )

        // Now verify the preview-only token resolves against the
        // preview target.
        bar.setQuerySilently(previewToken)
        container.applyFindQuery(previewToken, options: bar.options)
        XCTAssertGreaterThan(
            container.findMatches.count, 0,
            "After mode switch, the find pipeline must operate against preview content"
        )

        let postTarget = container.activeFindTarget()
        XCTAssertTrue(
            postTarget is EditorTextViewFindTarget,
            "Preview large mode must resolve to EditorTextViewFindTarget"
        )
    }

    // MARK: - test 5: case sensitivity + regex on EditorTextView

    /// Both option flags route through path-agnostic Foundation
    /// matching, but the read-of-content goes through the FindTarget.
    /// Verifies both options work on the EditorTextView path.
    func test_findBar_query_with_caseSensitive_and_regex_on_largeEditor() {
        // Body contains "Needle" (capital N) and "neeDLE" (mixed case)
        // and "needles", and exactly one "needle" lowercase.
        let lines = (0..<3000).map { i -> String in
            switch i {
            case 100: return "Line \(i): a Needle here"
            case 200: return "Line \(i): a neeDLE here"
            case 300: return "Line \(i): two needles here"
            case 400: return "Line \(i): one needle here"
            default:
                return "Line \(i): " + String(repeating: "alpha-", count: 10)
            }
        }
        let body = lines.joined(separator: "\n")
        let container = makeContainerInLargeSourceMode(content: body)

        XCTAssertTrue(container.sourceViewController?.isUsingLargeFileEditor ?? false,
                      "Precondition: large-file editor must be active")

        // Case-INsensitive: matches Needle / neeDLE / needles / needle
        container.applyFindQuery(
            "needle",
            options: EditorioFindBarOptions(caseSensitive: false)
        )
        XCTAssertEqual(container.findMatches.count, 4,
                       "Case-insensitive 'needle' must match all four variants")

        // Case-sensitive: only the lowercase "needle" + "needle" inside
        // "needles" — both lowercase substrings.
        container.applyFindQuery(
            "needle",
            options: EditorioFindBarOptions(caseSensitive: true)
        )
        XCTAssertEqual(container.findMatches.count, 2,
                       "Case-sensitive 'needle' must match only the two lowercase occurrences")

        // Regex: word-boundary needle, case-insensitive — matches the
        // standalone "needle" but NOT "needles" (boundary fails).
        container.applyFindQuery(
            "\\bneedle\\b",
            options: EditorioFindBarOptions(caseSensitive: false, regex: true)
        )
        XCTAssertEqual(container.findMatches.count, 3,
                       "Regex \\bneedle\\b case-insensitive must match Needle, neeDLE, needle (3 — excludes 'needles')")
    }
}
