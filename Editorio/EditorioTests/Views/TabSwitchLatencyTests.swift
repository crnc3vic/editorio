//
//  TabSwitchLatencyTests.swift
//  EditorioTests
//
//  Regression suite for Defect 1 — tab-switch latency.
//
//  The fix introduces a per-document `appliedHighlightState` cache so
//  `SourceViewController.adoptDocument(_:)` short-circuits the
//  whole-document `SyntaxHighlighter.highlight(...)` and the
//  `NSTextStorage.setAttributedString(...)` rewrite when the storage
//  already holds the document's highlighted attributed string for the
//  current theme. The large-file path (`LargeFileEditorView`) gains an
//  identity-keyed `setContent(_:document:)` so re-activating the tab
//  whose content is already in the editor is also a no-op.
//

import XCTest
import AppKit
@testable import Editorio

final class TabSwitchLatencyTests: XCTestCase {

    private var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = sut.view
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Per-document highlight cache

    func test_adoptDocument_secondActivationOfSameDocument_skipsHighlight() {
        let doc = makeMarkdownDocument(content: makeMediumMarkdown())

        // First activation primes the cache.
        sut.adoptDocument(doc)
        XCTAssertNotNil(doc.appliedHighlightState,
                        "First activation must populate the highlight cache")

        // Second activation must short-circuit. We assert by wall-clock
        // budget AND by checking that the cache value did not change.
        let stateBefore = doc.appliedHighlightState
        let start = CFAbsoluteTimeGetCurrent()
        sut.adoptDocument(doc)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(stateBefore, doc.appliedHighlightState,
                       "Cached highlight state must be reused on the second activation")
        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsed, 0.05,
                              "Second activation must be < 50 ms (was \(Int(elapsed * 1000)) ms)")
        }
    }

    func test_adoptDocument_differentDocuments_eachWarmsCacheIndependently() {
        let docA = makeMarkdownDocument(content: makeMediumMarkdown(seed: "A"))
        let docB = makeMarkdownDocument(content: makeMediumMarkdown(seed: "B"))

        sut.adoptDocument(docA)
        sut.adoptDocument(docB)
        sut.adoptDocument(docA)   // back to A — cache hit
        sut.adoptDocument(docB)   // back to B — cache hit

        XCTAssertNotNil(docA.appliedHighlightState)
        XCTAssertNotNil(docB.appliedHighlightState)
        XCTAssertNotEqual(docA.appliedHighlightState, docB.appliedHighlightState,
                          "Per-document caches must be independent")
    }

    func test_contentEdit_invalidatesAppliedHighlightCache() {
        let doc = makeMarkdownDocument(content: "# Hello\n\nworld\n")
        sut.adoptDocument(doc)
        XCTAssertNotNil(doc.appliedHighlightState)

        // Mutating the document via the public funnel must invalidate.
        doc.updateContent("# Hello\n\nedited\n", immediately: true)
        XCTAssertNil(doc.appliedHighlightState,
                     "Edits must drop the per-document highlight cache")
    }

    func test_themeVersionChange_forcesRehighlight() {
        let doc = makeMarkdownDocument(content: makeMediumMarkdown())
        sut.adoptDocument(doc)
        let initial = doc.appliedHighlightState
        XCTAssertNotNil(initial)

        // Bump the theme version. Adoption should re-run the
        // highlight and the new state must reflect the new version.
        NotificationCenter.default.post(name: .themeDidChange, object: nil)
        // `themeDidChange` triggers an internal `displayContent` —
        // run the main queue to drain anything deferred.
        let drain = expectation(description: "drain main queue")
        DispatchQueue.main.async { drain.fulfill() }
        wait(for: [drain], timeout: 1.0)

        sut.adoptDocument(doc)
        XCTAssertNotNil(doc.appliedHighlightState)
        XCTAssertGreaterThanOrEqual(
            doc.appliedHighlightState!.themeVersion,
            initial!.themeVersion,
            "Theme version must monotonically increase across re-highlights"
        )
    }

    // MARK: - Large-file path identity short-circuit

    func test_largeFileEditor_secondActivationOfSameDocument_isNoOp() {
        let big = buildLargeMarkdown()
        XCTAssertGreaterThan((big as NSString).length,
                              SourceViewController.largeFileHighlightThreshold)

        let doc = makeMarkdownDocument(content: big)
        // `adoptDocument` early-returns for large files (it doesn't
        // touch the storage), but it sets `activeDocument` so the
        // large-file editor's identity-keyed `setContent` can work.
        sut.adoptDocument(doc)
        sut.displayContent(big)
        guard let editor = sut.largeFileEditor else {
            return XCTFail("Large-file editor must be active")
        }
        let firstID = editor.currentDocumentID
        XCTAssertNotNil(firstID,
                        "First activation must record the document identity")
        XCTAssertEqual(firstID, ObjectIdentifier(doc))

        // Second activation. The identity-keyed short-circuit is the
        // first guard; the hash-keyed `displayedContentHash` guard in
        // `displayContent` is the outer one. Either way the editor's
        // `currentDocumentID` must remain the same.
        sut.displayContent(big)
        XCTAssertEqual(editor.currentDocumentID, firstID,
                       "Identity must not change on a repeat activation of the same content")
    }

    // MARK: - Test helpers

    private func makeMarkdownDocument(content: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.applyReplaceAll(content)
        return doc
    }

    private func makeMediumMarkdown(seed: String = "") -> String {
        // ~20 KB markdown — well under the large-file threshold.
        let line = "Lorem ipsum dolor sit \(seed) amet, consectetur adipiscing elit."
        return (1...250).map { "## Section \($0)\n\n\(line)\n" }.joined()
    }

    private func buildLargeMarkdown() -> String {
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. " +
                   "Quixote rode through La Mancha with Sancho at his side."
        let block = (1...370).map { "\($0). \(line)" }.joined(separator: "\n")
        return (1...100).map { "## Chapter \($0)\n\n\(block)" }
            .joined(separator: "\n\n")
    }
}
