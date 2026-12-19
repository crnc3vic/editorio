//
//  SplitScrollFollowerTests.swift
//  EditorioTests
//
//  Created on 2026-08-24.
//
//  Regression guards for D-SV-A (scroll sync one-way + backwards
//  teleport) and D-SV-B (untitled document showing the previous
//  document's preview), both filed by the adversarial UI tester against
//  the 854365d–be86d15 fixes.
//
//  The three properties the brief demands of sync, each asserted here:
//   1. **Bidirectional.** Scrolling the preview moves the source.
//      Measured 0/7 before this change; the source stayed at fraction
//      0.00000 while the preview travelled 334 730 characters.
//   2. **Bounded correction after desync.** A desynced pair converges
//      over the next gesture; no single sync moves the follower more
//      than one viewport past what the driver asked for. Measured
//      before: a +90 pt source scroll threw the preview backwards
//      14 814–19 238 pt (16–21 screens), worst case −129 965 pt.
//   3. **A revised height estimate cannot move the non-driven pane
//      backwards.** The heights are live estimates — the tester watched
//      the source's churn 3.02 M → 3.75 M pt between consecutive samples
//      *during* a scroll — and they are the fraction's divisor.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitScrollFollowerTests: XCTestCase {

    // MARK: - Helpers

    private func makeScrollView(docHeight: CGFloat,
                                clipHeight: CGFloat,
                                width: CGFloat = 400) -> NSScrollView {
        let sv = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: clipHeight))
        let doc = NSView(frame: NSRect(x: 0, y: 0, width: width, height: docHeight))
        sv.documentView = doc
        sv.contentView.frame = NSRect(x: 0, y: 0, width: width, height: clipHeight)
        return sv
    }

    /// Move a clip view as the reader would and drain the controller's
    /// one-per-runloop-turn coalescing hop, so the resulting write has landed.
    private func scroll(_ scrollView: NSScrollView, toY y: CGFloat) {
        var b = scrollView.contentView.bounds
        b.origin.y = y
        scrollView.contentView.bounds = b
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: scrollView.contentView)
        drain()
    }

    private func drain() {
        let exp = expectation(description: "main queue drained")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    // MARK: - D-SV-A1: reverse direction fires at all

    /// The headline defect: 7/7 reproductions where scrolling the preview pane
    /// left the source pinned at exactly fraction 0.
    func test_DSVA_previewScroll_movesSource() {
        let source = makeScrollView(docHeight: 20_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        let previewMax: CGFloat = 10_000 - 800
        scroll(preview, toY: previewMax * 0.5)

        XCTAssertEqual(source.contentView.bounds.origin.y,
                       (20_000 - 800) * 0.5,
                       accuracy: 2.0,
                       "D-SV-A1: scrolling the preview pane must move the source pane "
                       + "(measured 0/7 before: source frozen at fraction 0.00000)")
        sync.invalidate()
    }

    /// Both directions must reach the same place, so "the end of the document"
    /// means one thing whichever pane the reader drove.
    func test_DSVA_endpointsCoincide_inBothDirections() {
        let sourceMax: CGFloat = 20_000 - 800
        let previewMax: CGFloat = 10_000 - 800

        let sourceA = makeScrollView(docHeight: 20_000, clipHeight: 800)
        let previewA = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let syncA = SplitScrollSyncController(sourceScrollView: sourceA,
                                             previewScrollView: previewA,
                                             previewDocumentView: previewA.documentView!,
            settleDelay: 0)
        scroll(sourceA, toY: sourceMax)
        XCTAssertEqual(previewA.contentView.bounds.origin.y, previewMax, accuracy: 2.0,
                       "source→preview: bottom must map to bottom")
        syncA.invalidate()

        let sourceB = makeScrollView(docHeight: 20_000, clipHeight: 800)
        let previewB = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let syncB = SplitScrollSyncController(sourceScrollView: sourceB,
                                             previewScrollView: previewB,
                                             previewDocumentView: previewB.documentView!,
            settleDelay: 0)
        scroll(previewB, toY: previewMax)
        XCTAssertEqual(sourceB.contentView.bounds.origin.y, sourceMax, accuracy: 2.0,
                       "preview→source: bottom must map to bottom")
        syncB.invalidate()
    }

    /// A programmatic write must not be re-read as a reader gesture, or the two
    /// panes ping-pong forever now that both directions are live.
    func test_DSVA_programmaticWrite_doesNotDriveBack() {
        let source = makeScrollView(docHeight: 20_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        let sourceTarget: CGFloat = (20_000 - 800) * 0.25
        scroll(source, toY: sourceTarget)
        // Extra drains: a ping-pong would show up as continued movement in
        // later runloop turns even after the initial write settled.
        drain(); drain()

        XCTAssertEqual(source.contentView.bounds.origin.y, sourceTarget, accuracy: 0.5,
                       "The driven pane must stay exactly where the reader put it")
        sync.invalidate()
    }

    // MARK: - D-SV-A2: bounded correction after desync

    /// The teleport, at the level it occurs.
    ///
    /// The panes are forced out of step behind sync's back (which is what a
    /// bounds change we do not observe — a re-layout, an AppKit clamp — does in
    /// production), then the reader nudges the source. Before this change the
    /// preview was repositioned absolutely and jumped backwards by however far
    /// it happened to be ahead: 16–21 screen heights, measured 7/7.
    func test_DSVA_smallSourceScrollAfterDesync_correctionIsBoundedAndForward() {
        let clip: CGFloat = 916          // the tester's real viewport height
        let source = makeScrollView(docHeight: 300_000, clipHeight: clip)
        let preview = makeScrollView(docHeight: 200_000, clipHeight: clip)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        // Establish an anchor at the top, then desync: put the preview far
        // ahead without telling sync (no notification posted).
        scroll(source, toY: 1_000)
        var previewBounds = preview.contentView.bounds
        previewBounds.origin.y = 120_000
        preview.contentView.bounds = previewBounds
        let previewBefore = preview.contentView.bounds.origin.y

        // The reader nudges the source forward by 90 pt — the exact gesture
        // that produced −14 814 … −19 238 pt.
        scroll(source, toY: 1_090)
        let delta = preview.contentView.bounds.origin.y - previewBefore

        XCTAssertGreaterThanOrEqual(delta, 0,
            "D-SV-A2: a forward source scroll must never move the preview backwards "
            + "(measured −14 814 … −19 238 pt, worst case −129 965 pt)")
        XCTAssertLessThanOrEqual(delta, clip,
            "D-SV-A2: one sync must not move the preview more than a viewport")
        sync.invalidate()
    }

    /// …and the pair actually converges: repeated scrolling closes the gap
    /// rather than holding it open forever.
    func test_DSVA_desyncedPair_convergesOverSuccessiveScrolls() {
        let clip: CGFloat = 800
        let source = makeScrollView(docHeight: 100_000, clipHeight: clip)
        let preview = makeScrollView(docHeight: 100_000, clipHeight: clip)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        scroll(source, toY: 10_000)
        // Same-height panes, so aligned means equal. Force a 5 000 pt lag.
        var b = preview.contentView.bounds
        b.origin.y = 5_000
        preview.contentView.bounds = b
        let gapBefore = abs(source.contentView.bounds.origin.y - preview.contentView.bounds.origin.y)

        var y: CGFloat = 10_000
        for _ in 0..<12 {
            y += 300
            scroll(source, toY: y)
        }
        let gapAfter = abs(source.contentView.bounds.origin.y - preview.contentView.bounds.origin.y)

        XCTAssertLessThan(gapAfter, gapBefore * 0.5,
                          "D-SV-A: a desynced pair must re-converge as the reader scrolls "
                          + "(gap \(gapBefore) → \(gapAfter))")
        sync.invalidate()
    }

    /// Monotonic input → monotonic output, over a long walk, in both
    /// directions. The property the brief states as "no backwards jumps ever".
    func test_DSVA_monotonicInput_producesMonotonicOutput() {
        let source = makeScrollView(docHeight: 400_000, clipHeight: 900)
        let preview = makeScrollView(docHeight: 150_000, clipHeight: 900)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        var previousPreview = preview.contentView.bounds.origin.y
        var y: CGFloat = 0
        for step in 0..<40 {
            y += 900
            scroll(source, toY: y)
            let now = preview.contentView.bounds.origin.y
            XCTAssertGreaterThanOrEqual(now, previousPreview - 0.5,
                "D-SV-A: preview moved backwards at step \(step) "
                + "(\(previousPreview) → \(now)) under a monotonically forward source")
            previousPreview = now
        }
        sync.invalidate()
    }

    // MARK: - D-SV-A: a revised estimate must not move the non-driven pane back

    /// The tester watched the source height estimate churn 3.02 M → 3.75 M pt
    /// between consecutive samples during a scroll. Since it is the divisor, an
    /// upward revision shrinks the reported fraction for an unchanged origin —
    /// which the absolute mapping cannot tell apart from "the reader went back".
    func test_DSVA_heightEstimateRevisedMidScroll_previewDoesNotGoBackwards() {
        var reported: CGFloat = 3_020_000
        let source = makeScrollView(docHeight: 3_020_000, clipHeight: 916)
        let preview = makeScrollView(docHeight: 900_000, clipHeight: 916)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { reported },
            settleDelay: 0)

        scroll(source, toY: 1_000_000)
        scroll(source, toY: 1_000_916)
        let before = preview.contentView.bounds.origin.y

        // The estimate catches up while the reader keeps moving forward.
        reported = 3_750_000
        scroll(source, toY: 1_001_832)
        let after = preview.contentView.bounds.origin.y

        XCTAssertGreaterThanOrEqual(after, before - 0.5,
            "D-SV-A: revising the height estimate must not move the preview backwards "
            + "under a forward-moving reader (\(before) → \(after))")
        XCTAssertLessThanOrEqual(after - before, 916,
            "D-SV-A: and the correction it triggers must stay within one viewport")
        sync.invalidate()
    }

    /// The estimate revision must not move the non-driven pane *at all* while
    /// the reader is stationary — the shape the earlier SV-3 fix targeted, kept
    /// as an explicit guard now that the mechanism protecting it has changed.
    func test_DSVA_heightEstimateRevised_withStationaryReader_doesNotMovePreview() {
        var reported: CGFloat = 250_000
        let source = makeScrollView(docHeight: 500_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 200_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            sourceHeight: { reported },
            settleDelay: 0)

        scroll(source, toY: 100_000)
        scroll(source, toY: 100_000)
        let before = preview.contentView.bounds.origin.y

        reported = 500_000
        // Re-post without moving the clip view: only the mapping changed.
        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification,
                                        object: source.contentView)
        drain()

        XCTAssertEqual(preview.contentView.bounds.origin.y, before, accuracy: 1.0,
            "D-SV-A: a stationary reader plus a revised estimate must move nothing")
        sync.invalidate()
    }

    /// The *follower's* height is also a live estimate, and revising it moved
    /// the follower by ≈8 viewports for an unchanged gesture — measured live on
    /// the 5 MB fixture during the preview→source walk (+7 284 pt with a 916 pt
    /// viewport). Differencing two absolute targets computed under different
    /// follower heights put the geometry change into the *uncapped* delta term;
    /// storing the driver's fraction and re-basing it onto today's range keeps
    /// the delta purely the reader's.
    ///
    /// The leak scales with the driver's fraction (`f × Δrange`), so this drives
    /// the same depth the live walk had reached rather than the top of the
    /// document, where it would be too small to see.
    func test_DSVA_followerHeightRevised_doesNotLeakIntoTheGestureDelta() {
        var follower = SplitScrollFollower()
        let viewport: CGFloat = 916
        func geometry(driverOriginY: CGFloat, followerHeight: CGFloat)
        -> SplitScrollFollower.Geometry {
            SplitScrollFollower.Geometry(driverOriginY: driverOriginY,
                                        driverDocumentHeight: 3_200_000,
                                        driverClipHeight: viewport,
                                        followerDocumentHeight: followerHeight,
                                        followerClipHeight: viewport)
        }

        // Settle deep in the document (~4% in, matching the live walk) with the
        // follower converged onto the mapping.
        var y: CGFloat = 130_000
        var current = follower.nextOffset(
            geometry(driverOriginY: y, followerHeight: 1_500_000),
            followerCurrentY: 0) ?? 0
        for _ in 0..<3 {
            y += 800
            current = follower.nextOffset(
                geometry(driverOriginY: y, followerHeight: 1_500_000),
                followerCurrentY: current)!
        }

        // The follower's own height estimate jumps (1.50 M → 1.68 M pt, the
        // revision observed live) while the reader takes one more 800 pt step.
        let next = follower.nextOffset(
            geometry(driverOriginY: y + 800, followerHeight: 1_680_000),
            followerCurrentY: current)!
        let moved = next - current

        XCTAssertGreaterThanOrEqual(moved, 0,
            "D-SV-A: a follower-height revision must not move the follower backwards")
        XCTAssertLessThanOrEqual(moved, 800 + viewport,
            "D-SV-A: a follower-height revision must not lurch the follower "
            + "(measured +7 284 pt for a 916 pt viewport before re-basing) — moved \(moved)")
    }

    // MARK: - The follow rule, directly

    func test_convergentStep_forwardDriver_neverReturnsNegative() {
        // A follower 100 000 pt ahead, driver nudging forward by 90: the step
        // may shrink to zero but must not reverse.
        let step = SplitScrollFollower.convergentStep(
            driverDelta: 90, residual: -100_000, maxCorrection: 916)
        XCTAssertGreaterThanOrEqual(step, 0)
        XCTAssertLessThanOrEqual(step, 90 + 916)
    }

    func test_convergentStep_backwardDriver_neverReturnsPositive() {
        let step = SplitScrollFollower.convergentStep(
            driverDelta: -90, residual: 100_000, maxCorrection: 916)
        XCTAssertLessThanOrEqual(step, 0)
        XCTAssertGreaterThanOrEqual(step, -(90 + 916))
    }

    /// The bound the brief states, over the whole space rather than at a few
    /// hand-picked points: the correction on top of the driver's own delta is
    /// never more than a viewport, and the step never reverses the driver.
    func test_convergentStep_isBoundedAndSignPreservingAcrossTheSpace() {
        let viewport: CGFloat = 916
        for delta in [CGFloat(-90_000), -916, -90, -0.4, 0, 0.4, 90, 916, 90_000] {
            for residual in [CGFloat(-250_000), -916, -3, 0, 3, 916, 250_000] {
                let step = SplitScrollFollower.convergentStep(
                    driverDelta: delta, residual: residual, maxCorrection: viewport)
                XCTAssertLessThanOrEqual(abs(step - delta), viewport + 0.0001,
                    "correction exceeded one viewport for delta=\(delta) residual=\(residual)")
                if delta > 0 {
                    XCTAssertGreaterThanOrEqual(step, 0,
                        "forward driver produced a backwards step (delta=\(delta) residual=\(residual))")
                } else if delta < 0 {
                    XCTAssertLessThanOrEqual(step, 0,
                        "backward driver produced a forwards step (delta=\(delta) residual=\(residual))")
                } else {
                    XCTAssertEqual(step, 0, accuracy: 0.0001,
                        "stationary driver moved the follower (residual=\(residual))")
                }
            }
        }
    }

    func test_convergentStep_stationaryDriver_doesNotMove() {
        XCTAssertEqual(SplitScrollFollower.convergentStep(
            driverDelta: 0, residual: 50_000, maxCorrection: 916), 0, accuracy: 0.0001,
            "A stationary driver must not drag the follower toward the mapping")
    }

    func test_convergentStep_alignedPair_followsDriverExactly() {
        XCTAssertEqual(SplitScrollFollower.convergentStep(
            driverDelta: 240, residual: 0, maxCorrection: 916), 240, accuracy: 0.0001)
    }

    func test_convergentStep_lagBehind_catchesUpButBoundedByViewport() {
        // Follower 100 000 pt behind, driver moving 100: correction is
        // gesture-proportional, so the step is at most double the gesture.
        XCTAssertEqual(SplitScrollFollower.convergentStep(
            driverDelta: 100, residual: 100_000, maxCorrection: 916),
            200, accuracy: 0.0001)
        // …and the viewport cap binds instead once the gesture is the larger
        // of the two (⌘End, find-next, a minimap drag).
        XCTAssertEqual(SplitScrollFollower.convergentStep(
            driverDelta: 50_000, residual: 100_000, maxCorrection: 916),
            50_916, accuracy: 0.0001)
    }

    func test_follower_firstSyncAfterReanchor_landsExactlyOnMapping() {
        var follower = SplitScrollFollower()
        let g = SplitScrollFollower.Geometry(driverOriginY: 4_600,
                                            driverDocumentHeight: 10_000,
                                            driverClipHeight: 800,
                                            followerDocumentHeight: 5_000,
                                            followerClipHeight: 800)
        // Follower parked somewhere unrelated; the first sync ignores that.
        XCTAssertEqual(follower.nextOffset(g, followerCurrentY: 3_000)!,
                       (4_600 / 9_200) * 4_200, accuracy: 0.5)

        follower.reanchor()
        XCTAssertEqual(follower.nextOffset(g, followerCurrentY: 3_000)!,
                       (4_600 / 9_200) * 4_200, accuracy: 0.5,
                       "reanchor() must restore absolute positioning")
    }

    func test_follower_nonScrollableDriver_returnsNil() {
        var follower = SplitScrollFollower()
        XCTAssertNil(follower.nextOffset(
            SplitScrollFollower.Geometry(driverOriginY: 0,
                                         driverDocumentHeight: 300,
                                         driverClipHeight: 900,
                                         followerDocumentHeight: 5_000,
                                         followerClipHeight: 900),
            followerCurrentY: 0))
    }

    // MARK: - noteUserEdit re-anchors

    /// After an edit the rendered document changed shape, so the offset each
    /// direction was converging toward describes text that may not be there.
    /// The next sync must position absolutely rather than spend a gesture
    /// correcting toward a stale anchor.
    func test_DSVA_noteUserEdit_reanchorsBothDirections() {
        let source = makeScrollView(docHeight: 20_000, clipHeight: 800)
        let preview = makeScrollView(docHeight: 10_000, clipHeight: 800)
        let sync = SplitScrollSyncController(
            sourceScrollView: source,
            previewScrollView: preview,
            previewDocumentView: preview.documentView!,
            settleDelay: 0)

        scroll(source, toY: 5_000)
        // Desync behind sync's back, then declare an edit.
        var b = preview.contentView.bounds
        b.origin.y = 9_000
        preview.contentView.bounds = b
        sync.noteUserEdit()

        scroll(source, toY: 5_100)
        XCTAssertEqual(preview.contentView.bounds.origin.y,
                       (5_100 / (20_000 - 800)) * (10_000 - 800),
                       accuracy: 2.0,
                       "After noteUserEdit() the next sync must position absolutely")
        sync.invalidate()
    }
}
