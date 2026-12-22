//
//  PreviewDefaultModeFourthRegressionTests.swift
//  EditorioTests
//
//  Regression suite for the FOURTH consecutive Default-mode / Preview-
//  render regression.
//
//  These tests lock in four invariants that are individually sufficient
//  to detect every previously-shipped failure mode and any regression
//  on those failure modes:
//
//    I1: rendered editor mode == toggle active segment == Default-mode
//        preference, at first observable frame, on every document size.
//    I2: Preview pane is populated whenever it is visible, on every
//        document size, on every Preview entry.
//    I3: Document open and Preview click never block the main thread
//        beyond the documented budget (~500 ms on a 2.1 MB markdown).
//    I4: Behavior is size-agnostic in correctness; the open path does
//        not branch on `markdownContent.length` for the purpose of
//        mode selection.
//
//  Test T2 specifically must FAIL on the pre-fix (HEAD-uncommitted)
//  code and PASS after the architectural revert in `applyDocument`.
//

import XCTest
import AppKit
@testable import Editorio

final class PreviewDefaultModeFourthRegressionTests: XCTestCase {

    private var container: ContentContainerViewController!
    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        container = ContentContainerViewController()
        // Force-load the view hierarchy and child view controllers.
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// Builds a Don-Quixote-shaped markdown input ~2.1 MB, identical
    /// shape to `LargeFileOpenPerfTests.buildLargeMarkdown()`. Above
    /// the 100K large-file threshold by ~20×.
    private func buildLargeMarkdown() -> String {
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. " +
                   "Quixote rode through La Mancha with Sancho at his side."
        let block = (1...370).map { "\($0). \(line)" }.joined(separator: "\n")
        return (1...100).map { "## Chapter \($0)\n\n\(block)" }
            .joined(separator: "\n\n")
    }

    /// Constructs a `MarkdownDocument` with the given content and a
    /// stable URL. Avoids the file-system read path (slow, unrelated).
    /// The kind is forced to `.markdown` because the bare `init()`
    /// produces an untitled document, which would not exercise the
    /// markdown-mode path under test.
    private func makeDoc(content: String, name: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/\(name).md")
        doc.preferredDisplayMode = nil
        doc.setDocumentKind(.markdown)
        doc.updateContent(content, immediately: content.count <= 100_000)
        return doc
    }

    private func setDefaultMode(_ raw: String) throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = raw
            s.tabBarDisplayModeByURL = nil
        }
    }

    // MARK: - I1 — Mode == preference at first observable frame

    /// T1: small markdown + Preview default → preview visible, source
    /// hidden, toggle reads preview.
    func test_T1_smallFile_previewDefault_showsPreview() throws {
        try setDefaultMode("preview")
        let doc = makeDoc(content: "# Title\n\nBody.", name: "T1-small-preview")

        // Diagnostic preconditions — fail loudly if the test fixture
        // isn't shaped right.
        XCTAssertTrue(doc.documentKind.isMarkdown,
                      "Precondition: doc must be markdown")
        XCTAssertTrue(doc.documentKind.supportsPreview,
                      "Precondition: doc must support preview")
        XCTAssertEqual(TabModel.persistedDisplayMode(for: doc), .preview,
                       "Precondition: persistedDisplayMode must report .preview")

        container.applyDocument(doc)

        XCTAssertFalse(container.isShowingSource,
                       "I1: small file with Preview default must show preview")
        XCTAssertFalse(container.previewViewController?.view.isHidden ?? true,
                       "I1: preview view must be visible")
        XCTAssertTrue(container.sourceViewController?.view.isHidden ?? false,
                      "I1: source view must be hidden")
    }

    /// T2: large markdown + Preview default → preview visible, source
    /// hidden. **This test fails on the pre-fix code** (which forced
    /// source for >100K chars regardless of preference) and passes
    /// after the architectural revert.
    func test_T2_largeFile_previewDefault_showsPreview() throws {
        try setDefaultMode("preview")
        let big = buildLargeMarkdown()
        XCTAssertGreaterThan((big as NSString).length,
                              SourceViewController.largeFileHighlightThreshold,
                              "Precondition: fixture must exceed the large-file threshold")
        let doc = makeDoc(content: big, name: "T2-large-preview")

        container.applyDocument(doc)

        XCTAssertFalse(container.isShowingSource,
                       "I1: large file with Preview default MUST show preview (regression #4 contract)")
        XCTAssertFalse(container.previewViewController?.view.isHidden ?? true,
                       "I1: preview view must be visible for large files when default = preview")
        XCTAssertTrue(container.sourceViewController?.view.isHidden ?? false,
                      "I1: source view must be hidden for large files when default = preview")
        // The document must NOT have its preferredDisplayMode mutated
        // by the open path. The previous fix attempt mutated it to
        // .source, which broke I1 + I4.
        XCTAssertNil(doc.preferredDisplayMode,
                     "I4: applyDocument must not mutate document.preferredDisplayMode")
    }

    /// T3: large markdown + Source default → source visible, preview
    /// hidden. Symmetric assertion.
    func test_T3_largeFile_sourceDefault_showsSource() throws {
        try setDefaultMode("source")
        let big = buildLargeMarkdown()
        let doc = makeDoc(content: big, name: "T3-large-source")

        container.applyDocument(doc)

        XCTAssertTrue(container.isShowingSource,
                      "I1: large file with Source default must show source")
        XCTAssertTrue(container.previewViewController?.view.isHidden ?? false,
                      "I1: preview view must be hidden")
        XCTAssertFalse(container.sourceViewController?.view.isHidden ?? true,
                       "I1: source view must be visible")
    }

    // MARK: - I2 — Preview pane is never empty when shown

    /// T4: small file with Preview default — preview is populated by
    /// the synchronous parse path. (The async-parse simulation for
    /// large files is exercised in T5.)
    func test_T4_smallFile_previewDefault_previewIsPopulated() throws {
        try setDefaultMode("preview")
        let doc = makeDoc(content: "# Title\n\nBody paragraph.", name: "T4-small")

        container.applyDocument(doc)

        XCTAssertNotNil(doc.renderedContent,
                        "Precondition: small file should be parsed synchronously")
        // The preview view's text storage holds the rendered content.
        let previewLength = container.previewViewController?.textView.textStorage?.length ?? 0
        XCTAssertGreaterThan(previewLength, 0,
                             "I2: preview pane must be populated on Preview default for small file")
    }

    /// T5 (I2 fallback): switching to Preview on a large doc whose
    /// async parse is pending must produce a populated preview pane
    /// **synchronously** — either via a rendered text storage write or
    /// (post-2026-05-21) by displaying the loading-indicator overlay.
    /// The preview is then refreshed when the parse completes.
    func test_T5_largeFile_clickPreview_populatesViaPlaceholder() throws {
        try setDefaultMode("source")
        let big = buildLargeMarkdown()
        let doc = makeDoc(content: big, name: "T5-large-fallback")

        // Open in Source default first.
        container.applyDocument(doc)
        XCTAssertTrue(container.isShowingSource, "Precondition: opened in source")

        // Now toggle to Preview before the async parse completes.
        container.setDisplayMode(.preview)

        // Preview must be populated immediately — either with text
        // (legacy raw-markdown placeholder or already-rendered output)
        // or with the loading-indicator overlay (the new always-
        // available preview UX). One of the two must be observable.
        let previewVC = container.previewViewController!
        let previewLength: Int
        if let stPreview = previewVC.largePreviewTextView {
            previewLength = stPreview.attributedText?.length ?? 0
        } else {
            previewLength = previewVC.textView.textStorage?.length ?? 0
        }
        // Loading-indicator overlay is a sibling view of the text view;
        // when visible the user sees a spinner instead of an empty pane.
        let loadingIndicatorVisible = previewVC.view.subviews.contains { sub in
            !sub.isHidden && sub.subviews.contains(where: { $0 is NSProgressIndicator })
        }
        XCTAssertTrue(previewLength > 0 || loadingIndicatorVisible,
                      "I2: preview must be populated synchronously (text or loading indicator) even when async parse pending")
    }

    // MARK: - I3 — Synchronous open and switch budgets

    /// T6: applyDocument on a 2.1 MB synthetic markdown returns within
    /// 500 ms. Mirrors `LargeFileOpenPerfTests` budget on the open
    /// path level rather than the displayContent level.
    func test_T6_applyDocument_2MB_synchronousBudget_isUnder500ms() throws {
        try PerfBudget.skipUnlessEnforced()
        try setDefaultMode("preview")
        let big = buildLargeMarkdown()
        let doc = makeDoc(content: big, name: "T6-budget")

        let start = CFAbsoluteTimeGetCurrent()
        container.applyDocument(doc)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        print("[perf] T6 applyDocument 2MB: \(Int(elapsed * 1000)) ms")
        XCTAssertLessThan(elapsed, 0.5,
                          "I3: applyDocument for 2 MB markdown must return in <500 ms (was \(Int(elapsed * 1000)) ms)")
    }

    /// T7: switching to Preview on a large doc returns within 500 ms.
    /// The async-parse-kick path must not block the main thread.
    func test_T7_switchToPreview_2MB_synchronousBudget_isUnder500ms() throws {
        try PerfBudget.skipUnlessEnforced()
        try setDefaultMode("source")
        let big = buildLargeMarkdown()
        let doc = makeDoc(content: big, name: "T7-switch-budget")

        container.applyDocument(doc)

        let start = CFAbsoluteTimeGetCurrent()
        container.setDisplayMode(.preview)
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        print("[perf] T7 setDisplayMode(.preview) 2MB: \(Int(elapsed * 1000)) ms")
        XCTAssertLessThan(elapsed, 0.5,
                          "I3: setDisplayMode(.preview) on 2 MB markdown must return in <500 ms (was \(Int(elapsed * 1000)) ms)")
    }

    // MARK: - I4 — Size-agnostic mode decision

    /// T8: behavioral assertion that small and large files with the
    /// same preference produce the same isShowingSource result. This
    /// is the structural lock against any future "if size > X then
    /// force-source" branch in `applyDocument`.
    func test_T8_modeDecision_isSizeAgnostic() throws {
        try setDefaultMode("preview")

        let smallDoc = makeDoc(content: "# Small\n\nBody.", name: "T8-small")
        let largeDoc = makeDoc(content: buildLargeMarkdown(), name: "T8-large")

        let smallContainer = ContentContainerViewController()
        smallContainer.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = smallContainer.view
        smallContainer.applyDocument(smallDoc)

        let largeContainer = ContentContainerViewController()
        largeContainer.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = largeContainer.view
        largeContainer.applyDocument(largeDoc)

        XCTAssertEqual(smallContainer.isShowingSource, largeContainer.isShowingSource,
                       "I4: identical preference must yield identical mode for small and large files")
        XCTAssertFalse(smallContainer.isShowingSource,
                       "I4: with Preview default both files must land in preview")
        XCTAssertFalse(largeContainer.isShowingSource,
                       "I4: with Preview default large file must also land in preview (regression #4 lock)")
    }
}
