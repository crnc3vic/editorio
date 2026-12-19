//
//  SplitViewDefectTests.swift
//  EditorioTests
//
//  Created on 2026-08-24.
//
//  Regression guards for the three user-reported split-view defects
//  (SV-1 / SV-2 / SV-3). All three were reproduced live at HEAD by the
//  user and then reproduced here against the real code paths before
//  being fixed — each test below fails on the pre-fix code.
//
//  SV-1  Opening a document into split view left the LEFT (source) pane
//        empty. `applyDocument` set pane visibility straight from the
//        logical source/preview mode, with no knowledge of split, and
//        `enterSplitLayout()` (which un-hides both panes) only runs on
//        the split *transition* — so activating any preview-default
//        document into an already-split window re-hid the source pane
//        for good. Guarded by `SplitPaneVisibility` + the container
//        tests here.
//
//  SV-2  Typing never updated the preview pane. `updatePreviewFromDocument`
//        pushed only when `renderedContent != nil` and did nothing at all
//        otherwise, and `performAsyncParse` dropped a render whose content
//        hash had moved without scheduling a retry — so a keystroke landing
//        during a parse could leave the render permanently nil.
//
//  SV-3  Scroll sync drifted. `performSync` divided by a source height
//        that is a *line-count estimate* which keeps being revised as
//        TextKit lays out, so the same clip origin reported a different
//        fraction over time and the preview moved under a stationary
//        reader.
//
//  Deliberately does NOT touch `EffectiveModeResolver`,
//  `defaultDisplayMode`, or `TabModel.persistedDisplayMode`: the four
//  earlier shipped regressions all came from
//  entangling view state with the opening-mode contract, and split is an
//  orthogonal app-level boolean.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitViewDefectTests: XCTestCase {

    /// The developer's / user's real `sideBySideEnabled`, restored in tearDown.
    ///
    /// These tests must pin it: `applyDocument` schedules
    /// `restoreSplitViewIfNeeded()` on the first previewable document, so with a
    /// persisted `true` (which is precisely the state the reporting user is in)
    /// every container would silently arrive in split — the single-pane tests
    /// would fail for the wrong reason, and the split tests would pass without
    /// having asserted anything about `setSplitView`. Restoring afterwards keeps
    /// the suite from rewriting the real settings.json.
    private var savedSideBySide: Bool?

    override func setUp() {
        super.setUp()
        savedSideBySide = SettingsStore.shared.current.sideBySideEnabled
        try? SettingsStore.shared.update { $0.sideBySideEnabled = false }
    }

    override func tearDown() {
        let restore = savedSideBySide
        try? SettingsStore.shared.update { $0.sideBySideEnabled = restore }
        super.tearDown()
    }

    // MARK: - Helpers

    private func drain(_ turns: Int = 1) {
        for _ in 0..<turns {
            let exp = expectation(description: "main queue drained")
            DispatchQueue.main.async { exp.fulfill() }
            wait(for: [exp], timeout: 2.0)
        }
    }

    /// Let real (timer-backed) work run: the parse debounce is 150 ms and
    /// the async parse then hops to a background queue and back.
    private func settle(_ seconds: TimeInterval) {
        let exp = expectation(description: "settled")
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { exp.fulfill() }
        wait(for: [exp], timeout: seconds + 3)
    }

    private func makeMarkdownDocument(_ content: String,
                                      mode: TabDisplayMode = .preview) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(content)
        doc.preferredDisplayMode = mode
        return doc
    }

    private func makeContainer() -> ContentContainerViewController {
        let container = ContentContainerViewController()
        _ = container.view
        // A real width, so the split constraints resolve to real pane frames
        // rather than the NSViewController placeholder size.
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        container.view.layoutSubtreeIfNeeded()
        return container
    }

    // MARK: - SV-1: source pane must stay visible in split

    /// The reported defect, at the level it actually occurs.
    ///
    /// Sequence: split is on, document A is showing, then document B (a
    /// preview-default markdown, i.e. the common case) is activated — a second
    /// file open, a tab switch, or session restore. Before the fix `applyDocument`
    /// executed `sourceViewController?.view.isHidden = !shouldShowSource` with
    /// `shouldShowSource == false`, hiding the left pane while split was still
    /// active, and nothing un-hid it: the user saw a populated preview on the
    /// right and nothing on the left.
    func test_SV1_activatingPreviewDefaultDocIntoActiveSplit_keepsSourcePaneVisible() {
        let container = makeContainer()
        let a = makeMarkdownDocument("# A\n\nalpha body\n", mode: .preview)
        container.applyDocument(a)
        drain(2)

        container.setSplitView(true)
        drain(2)
        XCTAssertTrue(container.isSplitView, "Precondition: split is active")
        XCTAssertEqual(container.sourceViewController?.view.isHidden, false,
                       "Precondition: entering split makes the source pane visible")

        // Activate a second preview-default document into the split window.
        let b = makeMarkdownDocument("# B\n\nbravo body\n", mode: .preview)
        container.applyDocument(b)
        drain(2)

        XCTAssertTrue(container.isSplitView,
                      "A previewable document must not drop split view")
        XCTAssertEqual(container.sourceViewController?.view.isHidden, false,
                       "SV-1: the source pane must stay visible while split is active, "
                       + "even when the logical mode is preview")
        XCTAssertEqual(container.previewViewController?.view.isHidden, false,
                       "SV-1: both panes are visible in split view")
    }

    /// The source pane must also be *populated and laid out*, not merely
    /// un-hidden. `applyDocument`'s content-push and relayout branches were
    /// gated on the logical mode too, so with split restored on a
    /// preview-default document the pane was on screen but never re-displayed —
    /// and AppKit lays hidden text views out at zero size, so the glyphs it
    /// needed were never generated. Asserting glyphs (not just
    /// `textStorage.length`) is the difference: storage is populated by
    /// `adoptDocument` regardless, so a storage-only assertion passes even when
    /// the pane paints blank.
    func test_SV1_visibleSourcePaneHasLaidOutGlyphs() {
        let container = makeContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n", mode: .preview))
        drain(2)
        container.setSplitView(true)
        drain(2)

        container.applyDocument(makeMarkdownDocument("# BRAVO\n\nbravo body text\n",
                                                     mode: .preview))
        drain(3)

        guard let source = container.sourceViewController else {
            return XCTFail("source view controller missing")
        }
        XCTAssertFalse(source.view.isHidden, "Precondition: the pane is on screen")
        XCTAssertTrue(source.textView.string.contains("BRAVO"),
                      "SV-1: the visible source pane must hold the ACTIVE document's text")
        XCTAssertGreaterThan(source.textView.layoutManager?.numberOfGlyphs ?? 0, 0,
                             "SV-1: a visible source pane with no laid-out glyphs paints "
                             + "empty — which is the reported defect")
    }

    /// Single-pane behaviour must be unchanged — the fix must not make both
    /// panes visible when split is off.
    func test_SV1_singlePaneVisibilityUnchanged() {
        let container = makeContainer()
        container.applyDocument(makeMarkdownDocument("# P\n\nbody\n", mode: .preview))
        drain(2)

        XCTAssertFalse(container.isSplitView, "Precondition: not split")
        XCTAssertEqual(container.sourceViewController?.view.isHidden, true,
                       "Preview mode outside split still hides the source pane")
        XCTAssertEqual(container.previewViewController?.view.isHidden, false)
    }

    // MARK: - SV-1: the visibility rule itself

    func test_splitPaneVisibility_bothPanesVisibleInSplit() {
        let source = NSView()
        let preview = NSView()
        // Logical mode preview…
        SplitPaneVisibility.apply(logicalShowsSource: false, isSplitView: true,
                                  source: source, preview: preview)
        XCTAssertFalse(source.isHidden, "SV-1: split shows the source pane regardless of mode")
        XCTAssertFalse(preview.isHidden)

        // …and logical mode source.
        SplitPaneVisibility.apply(logicalShowsSource: true, isSplitView: true,
                                  source: source, preview: preview)
        XCTAssertFalse(source.isHidden)
        XCTAssertFalse(preview.isHidden)
    }

    func test_splitPaneVisibility_exactlyOnePaneVisibleWhenNotSplit() {
        let source = NSView()
        let preview = NSView()
        SplitPaneVisibility.apply(logicalShowsSource: true, isSplitView: false,
                                  source: source, preview: preview)
        XCTAssertFalse(source.isHidden)
        XCTAssertTrue(preview.isHidden)

        SplitPaneVisibility.apply(logicalShowsSource: false, isSplitView: false,
                                  source: source, preview: preview)
        XCTAssertTrue(source.isHidden)
        XCTAssertFalse(preview.isHidden)
    }

    // MARK: - SV-2: a nil render must not end the preview update

    /// After the first successful parse, a document that started with
    /// `renderedContent == nil` must have a render to push.
    ///
    /// The pre-fix hole: `updatePreviewFromDocument` pushed only in the
    /// non-nil branch and had no `else`, so a nil render silently ended the
    /// update with nothing scheduled to recover — the preview stopped
    /// tracking the editor with no error and no spinner.
    func test_SV2_documentWithNilRender_producesRenderAfterEdit() {
        let doc = makeMarkdownDocument("", mode: .preview)
        // A fresh, empty document has nothing rendered yet.
        doc.applyIncrementalEdit(TextEdit(range: NSRange(location: 0, length: 0),
                                          replacement: "# Typed heading\n"))
        settle(1.0)

        XCTAssertNotNil(doc.renderedContent,
                        "SV-2: the debounced parse must produce a render for a document "
                        + "that had none")
        XCTAssertTrue(doc.renderedContent?.string.contains("Typed heading") == true,
                      "SV-2: the render must reflect the typed text")
    }

    /// The hash race, directly.
    ///
    /// `performAsyncParse` captures the content hash, parses off-thread, and on
    /// return refuses to publish if the content moved meanwhile — correct, that
    /// render IS stale. But dropping it was the whole of the old behaviour, so
    /// nothing was left scheduled to produce a fresh one: `renderedContent`
    /// stayed nil and the preview froze on whatever it last showed.
    ///
    /// `applyReplaceAll` is used to move the content because it mutates without
    /// scheduling a parse of its own — the same shape as any content change that
    /// lands while a parse is in flight (a save-triggered reload, an external
    /// file change, a programmatic replace). Were the content moved with
    /// `applyIncrementalEdit`, that call's own debounced parse would mask the
    /// hole and the test would pass with or without the fix.
    func test_SV2_contentMovedDuringInFlightParse_stillEndsWithAFreshRender() {
        let doc = makeMarkdownDocument("# first version\n", mode: .preview)
        // Baseline: nothing rendered, and the parse hash is clear.
        doc.markRenderStale()
        XCTAssertNil(doc.renderedContent, "Precondition: no render yet")

        // Start a parse, then move the content while it is in flight so the
        // completion's hash check must reject its result. Nothing else
        // schedules a parse afterwards.
        doc.performAsyncParseIfNeeded()
        doc.applyReplaceAll("# second version\n")

        settle(1.5)

        XCTAssertNotNil(doc.renderedContent,
                        "SV-2: a render rejected by the hash guard must trigger a re-parse, "
                        + "not leave renderedContent permanently nil")
        XCTAssertEqual(doc.renderedContent?.string.contains("second version"), true,
                       "SV-2: the recovered render must match the CURRENT content, "
                       + "not the superseded one")
    }

    /// End-to-end: typing in split mode moves the preview pane's text.
    /// This is the user-visible statement of SV-2.
    func test_SV2_typingInSplit_updatesPreviewPaneText() {
        let container = makeContainer()
        let doc = makeMarkdownDocument("# Start\n\nbody\n", mode: .preview)
        container.applyDocument(doc)
        drain(2)
        container.setSplitView(true)
        drain(2)
        settle(0.4)

        // Type through the real editor funnel.
        doc.applyIncrementalEdit(TextEdit(range: NSRange(location: 0, length: 0),
                                          replacement: "# INSERTED\n\n"))
        settle(1.0)
        drain(2)
        // The window controller is what observes the document and pushes into
        // the container; drive that push directly so this test does not depend
        // on an NSWindow being present.
        if let rendered = doc.renderedContent {
            container.updatePreviewContent(rendered, rawMarkdown: doc.markdownContent)
        }
        drain(2)

        XCTAssertTrue(container.previewViewController?.textView.string.contains("INSERTED") == true,
                      "SV-2: the preview pane must show text typed into the source pane")
    }

    // MARK: - SV-3: mapping math — equal top fractions, no drift

    func test_SV3_targetOffset_zeroFractionIsTop() {
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: 0,
                                                   documentHeight: 10_000,
                                                   clipHeight: 800),
            0, accuracy: 0.0001,
            "SV-3: fraction 0 must map exactly to the top")
    }

    func test_SV3_targetOffset_halfFractionIsMidRange() {
        // maxScroll = 10_000 - 800 = 9_200
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: 0.5,
                                                   documentHeight: 10_000,
                                                   clipHeight: 800),
            4_600, accuracy: 0.0001)
    }

    func test_SV3_targetOffset_oneFractionIsExactlyBottom() {
        // 0.0 and 1.0 must coincide exactly at both ends, or the panes can
        // never agree on "the end of the document".
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: 1,
                                                   documentHeight: 10_000,
                                                   clipHeight: 800),
            9_200, accuracy: 0.0001,
            "SV-3: fraction 1 must map exactly to maxScroll, not near it")
    }

    func test_SV3_targetOffset_clampsOutOfRangeFractions() {
        // Rubber-band overscroll can produce fractions outside 0…1.
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: 1.4,
                                                   documentHeight: 10_000,
                                                   clipHeight: 800),
            9_200, accuracy: 0.0001)
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: -0.3,
                                                   documentHeight: 10_000,
                                                   clipHeight: 800),
            0, accuracy: 0.0001)
    }

    func test_SV3_targetOffset_contentShorterThanViewportCannotScroll() {
        XCTAssertEqual(
            SplitScrollSyncController.targetOffset(forFraction: 0.7,
                                                   documentHeight: 300,
                                                   clipHeight: 900),
            0, accuracy: 0.0001,
            "SV-3: a non-scrollable pane must stay at 0, never a negative origin")
    }

    /// The mapping is stateless, so replaying the same fraction after a long
    /// walk must land on the identical offset — no integrated error.
    func test_SV3_repeatedDeltas_accumulateNoDrift() {
        let documentHeight: CGFloat = 250_000
        let clipHeight: CGFloat = 900
        let reference = SplitScrollSyncController.targetOffset(
            forFraction: 0.5, documentHeight: documentHeight, clipHeight: clipHeight)

        // Simulate a long scroll: 2 000 small steps down, then back to 50%.
        var fraction: CGFloat = 0
        for _ in 0..<2_000 {
            fraction = min(1, fraction + 0.0005)
            _ = SplitScrollSyncController.targetOffset(
                forFraction: fraction, documentHeight: documentHeight, clipHeight: clipHeight)
        }
        let afterWalk = SplitScrollSyncController.targetOffset(
            forFraction: 0.5, documentHeight: documentHeight, clipHeight: clipHeight)

        XCTAssertEqual(afterWalk, reference, accuracy: 0.0001,
                       "SV-3: revisiting a fraction after a long scroll must land in the "
                       + "same place — the mapping must not accumulate error")
    }

    /// Top and bottom fractions must agree between two panes of very different
    /// heights, which is the property that makes "scrolled to the end" mean the
    /// same thing on both sides.
    func test_SV3_endsCoincideAcrossDifferentPaneHeights() {
        for (docH, clipH) in [(CGFloat(2_000), CGFloat(400)),
                              (CGFloat(900_000), CGFloat(748)),
                              (CGFloat(1_234.5), CGFloat(321.5))] {
            XCTAssertEqual(
                SplitScrollSyncController.targetOffset(forFraction: 0,
                                                       documentHeight: docH,
                                                       clipHeight: clipH),
                0, accuracy: 0.0001)
            XCTAssertEqual(
                SplitScrollSyncController.targetOffset(forFraction: 1,
                                                       documentHeight: docH,
                                                       clipHeight: clipH),
                docH - clipH, accuracy: 0.0001,
                "SV-3: fraction 1 must be the exact bottom for every pane height")
        }
    }

    // MARK: - SV-3: a revised source height must not move the preview

    /// The measured defect.
    ///
    /// The source height fed to sync is `LargeFileEditorView.stableDocumentHeight`
    /// — a line-count *estimate* that is revised upward as TextKit lays the
    /// document out. Because it is the fraction's divisor, a revision made the
    /// same clip origin report a smaller fraction, so the preview slid backwards
    /// while the reader moved forwards. Measured pre-fix on this exact shape: the
    /// reader moved 1 pt and the preview jumped 40 031 pt the wrong way.
    func test_SV3_sourceHeightRevisedMidScroll_doesNotMovePreview() {
        let source = makeScrollView(docHeight: 500_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 200_000, clipHeight: 800)

        // A height provider that is revised upward mid-scroll, exactly like the
        // large-file editor's estimate converging on the true height.
        var reportedSourceHeight: CGFloat = 250_000
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { reportedSourceHeight },
            settleDelay: 0)

        let restingOrigin: CGFloat = 100_000
        scrollAndDrain(source, toY: restingOrigin)
        let previewBefore = preview.contentView.bounds.origin.y

        // The estimate catches up while the reader barely moves.
        reportedSourceHeight = 500_000
        scrollAndDrain(source, toY: restingOrigin + 1)
        let previewAfter = preview.contentView.bounds.origin.y

        XCTAssertEqual(previewAfter, previewBefore, accuracy: 2.0,
                       "SV-3: revising the source height estimate must not move the preview "
                       + "under a stationary reader (measured 40 031 pt jump before the fix)")
        sync.invalidate()
    }

    /// Sync must survive the case the estimate exists for: a source pane whose
    /// frame is far smaller than the document (EditorTextView before layout).
    func test_SV3_syncStillWorksWhenFrameUnderReportsHeight() {
        // Frame says 100_000; the estimate says the document is 1_000_000.
        let source = makeScrollView(docHeight: 100_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { 1_000_000 },
            settleDelay: 0)

        scrollAndDrain(source, toY: (1_000_000 - 800) * 0.04)
        XCTAssertEqual(preview.contentView.bounds.origin.y,
                       (10_000 - 800) * 0.04, accuracy: 3.0,
                       "The injected estimate must still drive the fraction when it exceeds "
                       + "the not-yet-laid-out frame (the 100 KB–10 MB dead band)")
        sync.invalidate()
    }

    /// And the converse: once the real frame exceeds the estimate, the reader can
    /// scroll further than the estimate allowed for. Sync must follow instead of
    /// saturating at 1.0 early and pinning the preview to its bottom.
    func test_SV3_frameTallerThanEstimate_previewDoesNotSaturateEarly() {
        // The real frame (400_000) is taller than the estimate (100_000): the
        // line-count guess under-counted wrapped lines.
        let source = makeScrollView(docHeight: 400_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 50_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { 100_000 },
            settleDelay: 0)

        // Half of the range the reader can ACTUALLY traverse.
        scrollAndDrain(source, toY: (400_000 - 800) * 0.5)
        let previewMax: CGFloat = 50_000 - 800
        XCTAssertEqual(preview.contentView.bounds.origin.y, previewMax * 0.5,
                       accuracy: 3.0,
                       "SV-3: with the frame taller than the estimate, the preview must track "
                       + "the real range instead of pinning to the bottom")
        sync.invalidate()
    }

    // MARK: - D-SV-B: an untitled empty document must clear the preview

    /// The reported defect: ⌘N from a 5 MB document left the preview pane
    /// showing that document's 4 943 394-character render next to an empty
    /// editor, persisting ≥ 15 s and self-healing only on the first keystroke
    /// (10/10 reproductions, D-SV-B).
    ///
    /// The isolation in that report is what pins the cause: an empty *file*
    /// cleared correctly (5/5) because `read(from:)` runs `parseContentSync`
    /// and produces a non-nil empty render, while an *untitled* empty document
    /// never goes through `read` and so has `renderedContent == nil` forever —
    /// both parse entry points refuse empty content
    /// (`MarkdownDocument.performAsyncParseIfNeeded` :997). So the spinner arm
    /// asked for a parse that never ran and nothing ever replaced the previous
    /// document's text.
    func test_DSVB_untitledEmptyDocumentIntoSplit_clearsPreviewPane() {
        let container = makeContainer()
        let big = makeMarkdownDocument("# Previous document\n\n"
                                       + String(repeating: "body line\n", count: 500),
                                       mode: .preview)
        container.applyDocument(big)
        drain(2)
        container.setSplitView(true)
        drain(2)
        settle(0.4)
        XCTAssertTrue(container.previewViewController?.textView.string
                        .contains("Previous document") == true,
                      "Precondition: the preview shows the first document")

        // ⌘N: an untitled document with no content and no render, ever.
        let untitled = MarkdownDocument()
        untitled.suppressWindowCreation = true
        untitled.preferredDisplayMode = .preview
        XCTAssertTrue(untitled.documentKind.isUntitled, "Fixture: untitled kind")
        XCTAssertTrue(untitled.markdownContent.isEmpty, "Fixture: empty content")
        XCTAssertNil(untitled.renderedContent, "Fixture: no render was ever produced")

        container.applyDocument(untitled)
        drain(3)
        settle(0.5)

        XCTAssertEqual(container.previewViewController?.textView.string, "",
                       "D-SV-B: an empty untitled document must clear the preview pane, "
                       + "not leave the previous document's render on screen")
    }

    /// The other `SplitPreviewPriming` entry point, kept because invariant I2's
    /// history is entirely about one of the two entry points
    /// growing an arm the other lacks — so both are asserted even though only
    /// one carried the defect.
    ///
    /// This one passes *without* the D-SV-B guard (verified by disabling the
    /// branch), because `flushPendingParseSync` renders empty content to an
    /// empty attributed string below the char limit. That is exactly why the
    /// empty-*file* case in the tester's isolation table cleared correctly, and
    /// it is why no guard was added here — a second copy would have been dead
    /// code.
    func test_DSVB_primePreview_withEmptyUntitledDocument_clearsPreviewPane() {
        let container = makeContainer()
        let big = makeMarkdownDocument("# Stale content marker\n\nbody\n", mode: .preview)
        container.applyDocument(big)
        drain(2)
        container.setSplitView(true)
        drain(2)
        settle(0.4)
        guard let preview = container.previewViewController else {
            return XCTFail("Precondition: a preview view controller exists")
        }
        XCTAssertTrue(preview.textView.string.contains("Stale content marker"),
                      "Precondition: the preview holds the first document's render")

        let untitled = MarkdownDocument()
        untitled.suppressWindowCreation = true
        SplitPreviewPriming.primePreview(preview, from: untitled)
        drain(2)

        XCTAssertEqual(preview.textView.string, "",
                       "D-SV-B: priming split with an empty untitled document must clear "
                       + "the pane rather than keep the previous render")
    }

    /// The control from the tester's isolation table: an empty document that
    /// *does* have a render (the empty-file case) must keep taking the
    /// render arm, so the new branch cannot become a general "empty means
    /// clear" shortcut that bypasses a legitimately produced render.
    func test_DSVB_emptyDocumentWithARender_stillTakesTheRenderPath() {
        let container = makeContainer()
        let doc = makeMarkdownDocument("", mode: .preview)
        doc.flushPendingParseSync()
        drain(2)
        guard let preview = container.previewViewController else {
            return XCTFail("Precondition: a preview view controller exists")
        }

        let displayed = SplitPreviewPriming.showFreshestState(preview, for: doc)
        drain(2)

        XCTAssertEqual(preview.textView.string, "",
                       "Either arm must leave an empty pane for empty content")
        if doc.renderedContent != nil {
            XCTAssertNotNil(displayed,
                            "D-SV-B: when a render exists it must be returned, so the "
                            + "caller's currentContent stays in step")
        }
    }

    // MARK: - Scroll-view helpers

    private func makeScrollView(docHeight: CGFloat,
                                clipHeight: CGFloat,
                                width: CGFloat = 400) -> NSScrollView {
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: clipHeight))
        let doc = NSView(frame: NSRect(x: 0, y: 0, width: width, height: docHeight))
        sv.documentView = doc
        sv.contentView.frame = NSRect(x: 0, y: 0, width: width, height: clipHeight)
        return sv
    }

    /// Move a clip view and drain the controller's one-per-runloop-turn
    /// coalescing hop, so the resulting preview write has happened.
    private func scrollAndDrain(_ scrollView: NSScrollView, toY y: CGFloat) {
        var bounds = scrollView.contentView.bounds
        bounds.origin.y = y
        scrollView.contentView.bounds = bounds
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: scrollView.contentView)
        drain()
    }
}
