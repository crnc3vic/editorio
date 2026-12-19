//
//  SplitScrollSyncTests.swift
//  EditorioTests
//
//  Created on 2026-08-23.
//
//  Covers `SplitScrollSyncController` and `SplitViewPreferences` — the
//  scroll-sync + persistence half of the side-by-side split view
//  (see `docs/design/split-view.md`).
//
//  What is being protected:
//   * Fraction math is pure and total (no NaN, no divide-by-zero on a
//     document shorter than the viewport).
//   * Sync follows in **both** directions and neither pane latches into a
//     frozen state (D-SV-A, 2026-08-24 — see the note above
//     `test_previewScroll_movesSourceProportionally` for what this
//     replaced and why). The convergence bounds that stop a desynced
//     pair teleporting live in `SplitScrollFollowerTests`.
//   * The controller holds no strong references to scroll views, so a
//     closed tab's views can deallocate while a stale controller exists.
//   * The persisted fraction is clamped, so a hand-edited or corrupted
//     settings.json cannot feed NaN / 5.0 into a layout constraint.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitScrollSyncTests: XCTestCase {

    // MARK: - Helpers

    /// Build a scroll view whose document view is `docHeight` tall and
    /// whose clip is `clipHeight` tall — i.e. a scrollable pane.
    private func makeScrollView(docHeight: CGFloat,
                                clipHeight: CGFloat,
                                width: CGFloat = 400) -> NSScrollView {
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: clipHeight))
        let doc = NSView(frame: NSRect(x: 0, y: 0, width: width, height: docHeight))
        sv.documentView = doc
        sv.contentView.frame = NSRect(x: 0, y: 0, width: width, height: clipHeight)
        return sv
    }

    /// Post a bounds-changed notification for a clip view and drain the
    /// controller's one-per-runloop-turn coalescing hop.
    private func scroll(_ scrollView: NSScrollView, toY y: CGFloat) {
        var b = scrollView.contentView.bounds
        b.origin.y = y
        scrollView.contentView.bounds = b
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: scrollView.contentView)
        drainMainQueue()
    }

    /// Let the controller's `DispatchQueue.main.async` drain run.
    private func drainMainQueue() {
        let exp = expectation(description: "main queue drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    // MARK: - Fraction math (pure, no views)

    func test_scrollFraction_topIsZero() {
        let f = SplitScrollSyncController.scrollFraction(
            clipOriginY: 0, documentHeight: 1000, clipHeight: 200)
        XCTAssertEqual(f, 0)
    }

    func test_scrollFraction_bottomIsOne() {
        // maxScroll = 1000 - 200 = 800
        let f = SplitScrollSyncController.scrollFraction(
            clipOriginY: 800, documentHeight: 1000, clipHeight: 200)
        XCTAssertEqual(f, 1)
    }

    func test_scrollFraction_midpointIsHalf() {
        let f = SplitScrollSyncController.scrollFraction(
            clipOriginY: 400, documentHeight: 1000, clipHeight: 200)
        XCTAssertEqual(f!, 0.5, accuracy: 0.0001)
    }

    func test_scrollFraction_clampsOverscroll() {
        // Rubber-band overscroll produces origins past the end and
        // negative origins at the top; both must clamp into 0…1 so we
        // never write an out-of-range preview origin.
        XCTAssertEqual(SplitScrollSyncController.scrollFraction(
            clipOriginY: 5000, documentHeight: 1000, clipHeight: 200), 1)
        XCTAssertEqual(SplitScrollSyncController.scrollFraction(
            clipOriginY: -50, documentHeight: 1000, clipHeight: 200), 0)
    }

    func test_scrollFraction_nilWhenNotScrollable() {
        // Document shorter than the viewport: nothing to sync. Must be
        // nil rather than 0/0 = NaN.
        XCTAssertNil(SplitScrollSyncController.scrollFraction(
            clipOriginY: 0, documentHeight: 100, clipHeight: 400))
        XCTAssertNil(SplitScrollSyncController.scrollFraction(
            clipOriginY: 0, documentHeight: 0, clipHeight: 0))
    }

    // MARK: - Source → preview sync

    func test_sourceScroll_movesPreviewProportionally() {
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)   // maxScroll 1600
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)  // maxScroll 600
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        // Scroll source to 50% → preview should land at 50% of 600.
        scroll(source, toY: 800)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 300, accuracy: 1.0)

        // And to 100%.
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 600, accuracy: 1.0)

        sync.invalidate()
    }

    // MARK: - Preview → source sync
    //
    // **Superseded 2026-08-24 (D-SV-A).** Three tests here previously asserted
    // the spec's v1 one-directional rule: `test_previewScroll_doesNotMoveSource`,
    // `test_manualPreviewScroll_pausesSync`, and
    // `test_sourceScrollAfterManualPreviewScroll_resumesSync`. Adversarial
    // testing measured what that rule costs — scrolling the preview half moved
    // the source 0/7 times, so the panes desynced on the reader's first gesture
    // over the right-hand pane, and the next touch of the source then threw the
    // preview backwards 16–21 screen heights. Both directions now follow; the
    // pause/resume state machine those tests pinned no longer exists, because
    // "the reader scrolled the other pane" is now a thing to follow rather than
    // a reason to stop. `SplitScrollFollowerTests` owns the replacement
    // assertions for both directions plus the convergence bounds.

    func test_previewScroll_movesSourceProportionally() {
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)   // maxScroll 1600
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)  // maxScroll 600
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        scroll(preview, toY: 300)
        XCTAssertEqual(source.contentView.bounds.origin.y, 800, accuracy: 2.0,
                       "D-SV-A: the preview pane must drive the source pane too")
        sync.invalidate()
    }

    func test_programmaticSync_doesNotPauseItself() {
        // Regression guard: our own write re-enters the other pane's bounds
        // observer. Without the programmatic-write flag, that write would be
        // read as a reader gesture and schedule a sync back — with sync now
        // bidirectional, the two panes would ping-pong indefinitely.
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        scroll(source, toY: 800)
        XCTAssertEqual(source.contentView.bounds.origin.y, 800, accuracy: 0.5,
                       "The driven pane must not be moved by its own follower write")
        // …and a second source scroll still moves the preview to the end.
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 600, accuracy: 2.0)
        sync.invalidate()
    }

    func test_sourceScrollAfterPreviewScroll_keepsFollowing() {
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        // The reader drives the preview, then goes back to the editor. Both
        // gestures are honoured; neither pane latches into a frozen state.
        scroll(preview, toY: 123)
        XCTAssertGreaterThan(source.contentView.bounds.origin.y, 0,
                             "The preview gesture must have moved the source")
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 600, accuracy: 2.0,
                       "And the next editor gesture must still drive the preview")
        sync.invalidate()
    }

    func test_noteUserEdit_isSafeAndKeepsSyncing() {
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        scroll(source, toY: 800)
        sync.noteUserEdit()
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 600, accuracy: 2.0,
                       "Sync must keep working across an edit (spec §4)")
        sync.invalidate()
    }

    // MARK: - Lifecycle / retain

    func test_controllerHoldsScrollViewsWeakly() {
        weak var weakSource: NSScrollView?
        weak var weakPreview: NSScrollView?
        var sync: SplitScrollSyncController?

        // The scroll views must be created *and* released inside an
        // explicit autorelease pool: AppKit returns them autoreleased, so
        // without the pool they stay alive until the test method's pool
        // drains and the weak refs would read non-nil regardless of what
        // the controller does — the assertion would pass vacuously in one
        // direction and fail spuriously in the other.
        autoreleasepool {
            let source = makeScrollView(docHeight: 2000, clipHeight: 400)
            let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
            weakSource = source
            weakPreview = preview
            sync = SplitScrollSyncController(
                sourceScrollView: source,
                previewScrollView: preview,
                previewDocumentView: preview.documentView!,
            settleDelay: 0)
        }

        XCTAssertNotNil(sync, "Precondition: the controller itself is still alive")
        XCTAssertNil(weakSource, "Sync controller must not retain the source scroll view")
        XCTAssertNil(weakPreview, "Sync controller must not retain the preview scroll view")

        // Still safe to poke after the observed views are gone — every
        // access goes through a weak optional.
        sync?.noteUserEdit()
        sync?.invalidate()
        sync = nil
    }

    // MARK: - Large-file (EditorTextView) source backend

    /// Regression guard for the 100 KB–10 MB dead band.
    ///
    /// Above `SourceViewController.largeFileHighlightThreshold` the source
    /// pane is an `EditorTextView` inside `LargeFileEditorView.editorScrollView`,
    /// and the NSTextView-path `scrollView` is hidden. The first shipped
    /// version of `installSplitScrollSync()` always bound the hidden view,
    /// so source scrolls moved the preview zero pixels for every markdown
    /// document in that band — which split view fully supports.
    ///
    /// `EditorTextView.scrollableTextView()` is not constructed here (it needs
    /// far more setup than a sync test should own); what matters to the
    /// controller is only that it is handed a scroll view whose document
    /// view is the live, scrollable one — so this test drives it through
    /// the same shape the large-file editor presents.
    func test_syncWorksAgainstLargeFileStyleSourceScrollView() {
        // Mimic LargeFileEditorView: an outer scroll view whose document
        // view is a tall text-like view, sized as an 8 MB doc would be.
        let stStyleSource = makeScrollView(docHeight: 250_000, clipHeight: 900)
        let preview = makeScrollView(docHeight: 40_000, clipHeight: 900)
        let sync = SplitScrollSyncController(
            sourceScrollView: stStyleSource,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        // Scroll the source to 25% of its range.
        let sourceMax: CGFloat = 250_000 - 900
        scroll(stStyleSource, toY: sourceMax * 0.25)

        let previewMax: CGFloat = 40_000 - 900
        XCTAssertEqual(preview.contentView.bounds.origin.y,
                       previewMax * 0.25,
                       accuracy: 2.0,
                       "Preview must track a large-file (EditorTextView-backed) source pane")

        // And the far end, where an off-by-one in the fraction math would
        // be most visible.
        scroll(stStyleSource, toY: sourceMax)
        XCTAssertEqual(preview.contentView.bounds.origin.y, previewMax, accuracy: 2.0)

        sync.invalidate()
    }

    // MARK: - Backend swap mid-split

    /// A pane's backing scroll view can be replaced while split is active
    /// (preview crossing `PreviewTextBackend.textKit2Threshold`, or the source activating
    /// the large-file editor on a huge paste). The controller holds views
    /// weakly, so after a swap its refs are nil and sync is dead with no
    /// visible symptom. The container must rebind — this asserts that a
    /// rebuilt controller drives the NEW view and leaves the old one alone.
    func test_reinstallAfterPreviewBackendSwap_resumesSyncOnNewView() {
        let source = makeScrollView(docHeight: 20_000, clipHeight: 500)
        let oldPreview = makeScrollView(docHeight: 10_000, clipHeight: 500)
        var sync: SplitScrollSyncController? = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: oldPreview,
            previewDocumentView: oldPreview.documentView!,
            settleDelay: 0)

        let sourceMax: CGFloat = 20_000 - 500
        scroll(source, toY: sourceMax * 0.5)
        let oldPreviewMax: CGFloat = 10_000 - 500
        XCTAssertEqual(oldPreview.contentView.bounds.origin.y, oldPreviewMax * 0.5,
                       accuracy: 2.0, "Precondition: sync drives the original preview")

        // Backend swap: tear down and rebind to a different scroll view,
        // exactly what `splitPaneBackendDidChange()` does.
        sync?.invalidate()
        let newPreview = makeScrollView(docHeight: 60_000, clipHeight: 500)
        sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: newPreview,
            previewDocumentView: newPreview.documentView!,
            settleDelay: 0)

        let oldFrozenAt = oldPreview.contentView.bounds.origin.y
        scroll(source, toY: sourceMax)

        let newPreviewMax: CGFloat = 60_000 - 500
        XCTAssertEqual(newPreview.contentView.bounds.origin.y, newPreviewMax,
                       accuracy: 2.0,
                       "After a backend swap, sync must drive the NEW preview scroll view")
        XCTAssertEqual(oldPreview.contentView.bounds.origin.y, oldFrozenAt,
                       accuracy: 0.5,
                       "The replaced scroll view must no longer be written to")

        sync?.invalidate()
    }

    // MARK: - Source height provider

    /// EditorTextView grows its frame lazily as TextKit 2 lays out fragments,
    /// so at install time `documentView.frame.height` can read ~16 pt for a
    /// multi-MB document. Reading the frame would make every fraction ~0
    /// and pin the preview to the top — observed live on the 8 MB fixture.
    /// `LargeFileEditorView.stableDocumentHeight` is the trustworthy value,
    /// injected via the `sourceHeight` closure.
    func test_sourceHeightProvider_overridesUnreliableFrameHeight() {
        // The source document view is TALL enough for the clip view to
        // accept a large origin (NSClipView clamps bounds.origin.y to 0
        // when the document view is shorter than the clip — so a literal
        // 16 pt "lying" frame cannot be scrolled at all in a test), but
        // its frame height (100_000) DISAGREES with the stabilised height
        // the provider reports (1_000_000). If the controller read the
        // frame it would compute a 10x too-large fraction and slam the
        // preview to the bottom; using the provider it lands at 4%.
        let source = makeScrollView(docHeight: 100_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let stableHeight: CGFloat = 1_000_000
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { stableHeight },
            settleDelay: 0)

        // Scroll to 4% of the REAL (stabilised) range.
        scroll(source, toY: (stableHeight - 800) * 0.04)

        let previewMax: CGFloat = 10_000 - 800
        XCTAssertEqual(preview.contentView.bounds.origin.y,
                       previewMax * 0.04,
                       accuracy: 2.0,
                       "Sync must use the injected stable height, not documentView.frame.height")
        // Sanity: had it used the 100_000 frame, the fraction would have
        // been ~0.40 and the preview would sit near 3680, not ~368.
        XCTAssertLessThan(preview.contentView.bounds.origin.y, 1000,
                          "Reading the lazily-grown frame height would overshoot ~10x")
        sync.invalidate()
    }

    func test_withoutProvider_fallsBackToDocumentViewFrame() {
        // Default path (NSTextView source) stays frame-based.
        let source = makeScrollView(docHeight: 5000, clipHeight: 500)
        let preview = makeScrollView(docHeight: 2500, clipHeight: 500)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)
        scroll(source, toY: (5000 - 500) * 0.5)
        XCTAssertEqual(preview.contentView.bounds.origin.y, (2500 - 500) * 0.5,
                       accuracy: 2.0)
        sync.invalidate()
    }

    func test_invalidate_stopsSyncing() {
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        sync.invalidate()
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 0,
                       "No sync writes may happen after invalidate()")
    }

    func test_deinit_isSafeWithoutInvalidate() {
        // An abandoned controller must detach its observers on deinit so
        // a later bounds notification cannot reach freed memory.
        let source = makeScrollView(docHeight: 2000, clipHeight: 400)
        let preview = makeScrollView(docHeight: 1000, clipHeight: 400)
        autoreleasepool {
            _ = SplitScrollSyncController(
                sourceScrollView: source,
                previewScrollView: preview,
                previewDocumentView: preview.documentView!,
            settleDelay: 0)
        }
        scroll(source, toY: 1600)
        XCTAssertEqual(preview.contentView.bounds.origin.y, 0)
    }

    // MARK: - SplitViewPreferences

    func test_preferences_clampsOutOfRangeFraction() {
        XCTAssertEqual(SplitViewPreferences.clamp(0.0), SplitViewPreferences.minFraction)
        XCTAssertEqual(SplitViewPreferences.clamp(5.0), SplitViewPreferences.maxFraction)
        XCTAssertEqual(SplitViewPreferences.clamp(-3.0), SplitViewPreferences.minFraction)
        XCTAssertEqual(SplitViewPreferences.clamp(0.42), 0.42, accuracy: 0.0001)
    }

    func test_preferences_nonFiniteFractionFallsBackToDefault() {
        // A corrupted settings.json must never put NaN into an
        // NSLayoutConstraint constant (AppKit raises on that).
        XCTAssertEqual(SplitViewPreferences.clamp(.nan), SplitViewPreferences.defaultFraction)
        XCTAssertEqual(SplitViewPreferences.clamp(.infinity), SplitViewPreferences.defaultFraction)
    }

    func test_preferences_defaultsWhenSettingsEmpty() {
        let empty = EditorioSettings()
        XCTAssertFalse(SplitViewPreferences.storedEnabled(in: empty))
        XCTAssertEqual(SplitViewPreferences.storedFraction(in: empty),
                       SplitViewPreferences.defaultFraction)
    }

    func test_preferences_readsStoredValues() {
        var s = EditorioSettings()
        s.sideBySideEnabled = true
        s.sideBySideFraction = 0.65
        XCTAssertTrue(SplitViewPreferences.storedEnabled(in: s))
        XCTAssertEqual(SplitViewPreferences.storedFraction(in: s), 0.65, accuracy: 0.0001)
    }

    func test_preferences_clampsStoredOutOfRangeFraction() {
        var s = EditorioSettings()
        s.sideBySideFraction = 0.99
        XCTAssertEqual(SplitViewPreferences.storedFraction(in: s),
                       SplitViewPreferences.maxFraction)
    }
}
