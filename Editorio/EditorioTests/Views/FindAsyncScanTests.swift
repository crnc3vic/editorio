//
//  FindAsyncScanTests.swift
//  EditorioTests
//
//  D-043 — find-bar typing latency fix.
//
//  --------------------------------------------------------------------
//  What these tests are guarding
//  --------------------------------------------------------------------
//  The fix for the find-typing hang introduced two things that are silent
//  when they break, which is exactly the profile of earlier
//  regressions:
//
//    1. An ASYNC scan. Its failure mode is not "slow" — it is a stale
//       result overwriting fresh UI state, producing a match count that
//       does not describe the text in the search field. That is the same
//       *confidently wrong* class of defect `25bb9c6` was written to fix,
//       so it gets its own tests rather than being trusted to review.
//
//    2. A BOUNDED highlight painter. Its failure mode is a wrong COUNT —
//       if capping the painting ever leaks into the match array, the
//       counter starts lying. `25bb9c6`'s correctness (48,384 matches for
//       "Carol" on the 58 MB fixture, verified against `grep -o -i`) must
//       survive every painting optimisation, forever.
//
//  Both subjects are deliberately UI-free (`FindScanCoordinator`,
//  `FindHighlightBudget`), so these tests need no window, no
//  first-responder chain, and no run loop — same rationale as
//  `FindMatcher` being extracted in the first place.
//

import XCTest
@testable import Editorio

// MARK: - Stale-result rejection

/// `FindScanCoordinator.isResultCurrent` is the single gate deciding whether
/// an async find result is allowed to touch the UI. Every rejection reason it
/// implements gets a test, because a missing one does not fail loudly — it
/// paints the wrong answer.
final class FindScanStalenessTests: XCTestCase {

    private let liveRevision = 7
    private let liveGeneration = 3

    private func makeResult(query: String,
                            caseSensitive: Bool = false,
                            wholeWord: Bool = false,
                            regex: Bool = false,
                            revision: Int? = nil,
                            generation: Int? = nil,
                            matches: [NSRange]? = []) -> FindScanResult {
        let request = FindScanRequest(
            query: query,
            caseSensitive: caseSensitive,
            wholeWord: wholeWord,
            regex: regex,
            content: "haystack" as NSString,
            documentRevision: revision ?? liveRevision,
            targetGeneration: generation ?? liveGeneration
        )
        return FindScanResult(matches: matches, request: request)
    }

    private func isCurrent(_ result: FindScanResult,
                           query: String = "carol",
                           options: (caseSensitive: Bool, wholeWord: Bool, regex: Bool) = (false, false, false),
                           barOpen: Bool = true) -> Bool {
        FindScanCoordinator.isResultCurrent(
            result,
            currentQuery: query,
            currentOptions: options,
            currentDocumentRevision: liveRevision,
            currentTargetGeneration: liveGeneration,
            isFindBarOpen: barOpen
        )
    }

    /// Baseline: nothing changed, so the result must be applied. Without this
    /// the other tests could all pass with a gate that rejects everything.
    func test_result_isCurrent_whenNothingChanged() {
        XCTAssertTrue(isCurrent(makeResult(query: "carol")),
                      "A result matching live state must be accepted — otherwise find never updates")
    }

    /// The core race: user typed `carol` while the `caro` scan was in flight.
    /// Applying `caro`'s result would show a count for text no longer in the
    /// field.
    func test_result_isStale_whenQueryChangedDuringScan() {
        XCTAssertFalse(isCurrent(makeResult(query: "caro"), query: "carol"),
                       "A result for a superseded query must be discarded")
    }

    /// Options are part of the query's identity: `carol` case-sensitive and
    /// `carol` case-insensitive have different match counts on the same text.
    func test_result_isStale_whenCaseSensitivityToggledDuringScan() {
        XCTAssertFalse(
            isCurrent(makeResult(query: "carol", caseSensitive: false),
                      options: (caseSensitive: true, wholeWord: false, regex: false)),
            "Toggling Aa mid-scan must invalidate the in-flight result"
        )
    }

    func test_result_isStale_whenWholeWordToggledDuringScan() {
        XCTAssertFalse(
            isCurrent(makeResult(query: "carol", wholeWord: false),
                      options: (caseSensitive: false, wholeWord: true, regex: false)),
            "Toggling whole-word mid-scan must invalidate the in-flight result"
        )
    }

    func test_result_isStale_whenRegexToggledDuringScan() {
        XCTAssertFalse(
            isCurrent(makeResult(query: "carol", regex: false),
                      options: (caseSensitive: false, wholeWord: false, regex: true)),
            "Toggling regex mid-scan must invalidate the in-flight result"
        )
    }

    /// The dangerous one. Offsets from revision N describe text the user has
    /// already edited at N+1, so selecting/painting them would land on the
    /// wrong characters — not merely a wrong number.
    func test_result_isStale_whenDocumentEditedDuringScan() {
        XCTAssertFalse(isCurrent(makeResult(query: "carol", revision: liveRevision - 1)),
                       "A result computed against pre-edit text must be discarded")
    }

    /// Source↔preview toggle / tab switch: same text length possible, entirely
    /// different string. Ranges are meaningless across the swap.
    func test_result_isStale_whenEditorSwappedDuringScan() {
        XCTAssertFalse(isCurrent(makeResult(query: "carol", generation: liveGeneration - 1)),
                       "A result for a different editor target must be discarded")
    }

    /// Esc during a scan. There is no UI left to update.
    func test_result_isStale_whenFindBarClosedDuringScan() {
        XCTAssertFalse(isCurrent(makeResult(query: "carol"), barOpen: false),
                       "A result arriving after the find bar closed must be discarded")
    }

    /// A failed regex compile is reported as `nil` matches, distinct from `[]`.
    /// Staleness must be judged on the request, not on whether the scan found
    /// anything, or a half-typed regex would bypass the gate.
    func test_nilMatches_stillSubjectToStalenessRules() {
        XCTAssertFalse(isCurrent(makeResult(query: "caro", matches: nil), query: "carol"),
                       "A nil (invalid-regex) result for a stale query must still be rejected")
        XCTAssertTrue(isCurrent(makeResult(query: "carol", matches: nil)),
                      "A nil result for the CURRENT query is valid input — it clears the count")
    }
}

// MARK: - Coordinator scheduling / token behaviour

final class FindScanCoordinatorTests: XCTestCase {

    /// The size gate. Small documents keep the synchronous path because the
    /// whole pass was measured at 0.3–0.5 ms — async would only add latency to
    /// something already instant.
    func test_asyncThreshold_matchesExistingLargeFileThreshold() {
        XCTAssertEqual(FindScanCoordinator.asyncScanThreshold,
                       SourceViewController.largeFileHighlightThreshold,
                       "The async gate must reuse the app's existing large-file threshold, not a new constant")
        XCTAssertFalse(FindScanCoordinator.shouldScanAsynchronously(contentLength: 13_355),
                       "The 13 KB control fixture must stay on the synchronous path")
        XCTAssertTrue(FindScanCoordinator.shouldScanAsynchronously(contentLength: 14_999_938),
                      "The 15 MB fixture — where the 29.5 s hang was measured — must scan asynchronously")
    }

    /// Debounce must sit inside the band the perf report recommended. Pinning
    /// it stops a later "just make it snappier" edit from silently reinstating
    /// per-keystroke scanning.
    func test_debounceInterval_isWithinRecommendedBand() {
        XCTAssertGreaterThanOrEqual(FindScanCoordinator.debounceInterval, 0.12)
        XCTAssertLessThanOrEqual(FindScanCoordinator.debounceInterval, 0.25)
    }

    /// Only the newest scheduled pass may run: that is what makes typing cost
    /// one scan instead of one per character.
    func test_schedule_coalescesRapidKeystrokes_intoASingleRun() {
        let coordinator = FindScanCoordinator()
        var runs = 0
        for _ in 0..<5 {
            coordinator.schedule { runs += 1 }
        }
        XCTAssertEqual(runs, 0, "No pass may run synchronously — that would defeat the debounce")
        XCTAssertTrue(coordinator.hasPendingScan)

        let done = expectation(description: "debounced pass runs")
        coordinator.schedule { runs += 1; done.fulfill() }
        wait(for: [done], timeout: 2.0)
        XCTAssertEqual(runs, 1, "Six scheduled passes must collapse to exactly one execution")
    }

    /// Esc / query-clear / any immediate pass must be able to cancel a pending
    /// scan outright.
    func test_cancelPending_preventsScheduledWorkFromRunning() {
        let coordinator = FindScanCoordinator()
        var ran = false
        coordinator.schedule { ran = true }
        XCTAssertTrue(coordinator.hasPendingScan)
        coordinator.cancelPending()
        XCTAssertFalse(coordinator.hasPendingScan)

        let settle = expectation(description: "past the debounce window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settle.fulfill() }
        wait(for: [settle], timeout: 2.0)
        XCTAssertFalse(ran, "A cancelled pass must never execute")
    }

    /// End-to-end through the real queue: a scan delivers on the main thread
    /// and returns the same matches the synchronous path would.
    func test_scan_deliversOnMainThread_withMatchingCounts() {
        let coordinator = FindScanCoordinator()
        let haystack = String(repeating: "alpha carol beta\n", count: 5_000) as NSString
        let request = FindScanRequest(query: "carol",
                                      caseSensitive: false,
                                      wholeWord: false,
                                      regex: false,
                                      content: haystack,
                                      documentRevision: 0,
                                      targetGeneration: 0)
        let delivered = expectation(description: "scan completes")
        var onMain = false
        var count = -1
        coordinator.scan(request) { result in
            onMain = Thread.isMainThread
            count = result.matches?.count ?? -1
            delivered.fulfill()
        }
        wait(for: [delivered], timeout: 10.0)
        XCTAssertTrue(onMain, "Results must marshal back to the main thread before touching UI")
        XCTAssertEqual(count, 5_000, "Async scan must find every occurrence")

        // The whole point of sharing FindMatcher: identical answers.
        let sync = FindMatcher.matches(for: "carol", in: haystack,
                                       caseSensitive: false, wholeWord: false, regex: false)
        XCTAssertEqual(sync?.count, count,
                       "Async and synchronous scans must never disagree on a count")
    }

    /// A superseded scan's completion must not fire, even though its work
    /// already ran to completion on the background queue.
    func test_scan_supersededByNewerScan_doesNotDeliver() {
        let coordinator = FindScanCoordinator()
        let haystack = String(repeating: "carol\n", count: 20_000) as NSString
        func request(_ q: String) -> FindScanRequest {
            FindScanRequest(query: q, caseSensitive: false, wholeWord: false, regex: false,
                            content: haystack, documentRevision: 0, targetGeneration: 0)
        }
        var firstDelivered = false
        let secondDelivered = expectation(description: "second scan delivers")
        coordinator.scan(request("caro")) { _ in firstDelivered = true }
        coordinator.scan(request("carol")) { _ in secondDelivered.fulfill() }
        wait(for: [secondDelivered], timeout: 10.0)

        let settle = expectation(description: "give the stale completion a chance to misfire")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { settle.fulfill() }
        wait(for: [settle], timeout: 2.0)
        XCTAssertFalse(firstDelivered,
                       "The superseded scan's completion must be dropped by the token check")
    }
}

// MARK: - Snapshot safety

/// The async design rests on one claim: the snapshot cannot change while the
/// background queue reads it. That claim was wrong for the obvious
/// implementation (`content as NSString`), so it is pinned by a test rather
/// than by a comment.
final class FindSnapshotImmutabilityTests: XCTestCase {

    /// `NSTextStorage.string` bridged through Swift `String` hands back the
    /// LIVE mutable storage. This test documents the trap so nobody
    /// "simplifies" `contentSnapshot` back into it.
    func test_bridgedString_isNotSafeToScanOffMainThread() {
        let storage = NSTextStorage(string: String(repeating: "ab", count: 100_000))
        let bridgedBack = storage.string as NSString
        XCTAssertTrue(bridgedBack is NSMutableString,
                      "Bridging NSTextStorage.string yields live MUTABLE storage — not a snapshot. "
                      + "This is why FindTarget.contentSnapshot uses copy().")
    }

    /// The property the fix actually depends on: a `copy()` snapshot survives
    /// total replacement of the source storage, unchanged.
    func test_copySnapshot_isIndependentOfSubsequentMutation() {
        let storage = NSTextStorage(string: String(repeating: "carol ", count: 50_000))
        let snapshot = (storage.string as NSString).copy() as! NSString
        let lengthBefore = snapshot.length
        let matchesBefore = FindMatcher.matches(for: "carol", in: snapshot,
                                                caseSensitive: false, wholeWord: false, regex: false)

        storage.replaceCharacters(in: NSRange(location: 0, length: storage.length),
                                  with: "totally different content")

        XCTAssertEqual(snapshot.length, lengthBefore,
                       "The snapshot must not shrink when the source storage is replaced")
        let matchesAfter = FindMatcher.matches(for: "carol", in: snapshot,
                                               caseSensitive: false, wholeWord: false, regex: false)
        XCTAssertEqual(matchesAfter?.count, matchesBefore?.count)
        XCTAssertEqual(matchesAfter?.count, 50_000,
                       "Scanning the snapshot after the source was obliterated must still be correct")
    }
}

// MARK: - Tab switch / tier change invalidates in-flight scans

/// `test_result_isStale_whenEditorSwappedDuringScan` proves the *gate* rejects a
/// stale generation. It cannot prove anything about whether a real tab switch
/// actually moves that generation — and it did not: `findTargetGeneration`'s
/// contract claimed "source↔preview toggle, tab switch, tier change" while
/// `performViewSwitch` was its only call site, so the gate was passing results
/// from the previous tab. `applyDocument(_:)` is the funnel every tab switch and
/// tier change goes through, so this suite drives that instead of the predicate.
///
/// `isSuppressingEdits` is why `findDocumentRevision` cannot cover this:
/// `adoptDocument` / `displayContent` run under it during a swap, so the edit
/// counter never moves and every other gate matches. The generation bump is the
/// only thing standing between a mid-scan tab switch and tab A's offsets being
/// applied to tab B.
final class FindTargetGenerationOnDocumentSwapTests: XCTestCase {

    private func makeDocument(_ content: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(content)
        return doc
    }

    private func makeContainer() -> ContentContainerViewController {
        let container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        return container
    }

    /// The regression itself: applying a different document must invalidate an
    /// in-flight scan captured against the previous one.
    ///
    /// Asserted through `isResultCurrent` rather than by comparing raw integers,
    /// because the contract that matters is "this result may not touch the UI",
    /// not "some counter changed".
    func test_applyDocument_invalidatesInFlightScanFromPreviousDocument() {
        let container = makeContainer()
        container.configure(for: .markdown)
        container.applyDocument(makeDocument("tab A: carol carol carol\n"))

        // Snapshot the state a scan would capture on tab A.
        let generationOnTabA = container.findTargetGeneration
        let revisionOnTabA = container.findDocumentRevision
        let inFlight = FindScanResult(
            matches: [NSRange(location: 7, length: 5)],
            request: FindScanRequest(query: "carol",
                                     caseSensitive: false, wholeWord: false, regex: false,
                                     content: "tab A: carol carol carol\n" as NSString,
                                     documentRevision: revisionOnTabA,
                                     targetGeneration: generationOnTabA)
        )

        // Sanity: while still on tab A the result is legitimately current.
        // Without this the test would pass against a gate that rejects
        // everything, which is not the property under test.
        XCTAssertTrue(
            FindScanCoordinator.isResultCurrent(
                inFlight,
                currentQuery: "carol",
                currentOptions: (false, false, false),
                currentDocumentRevision: container.findDocumentRevision,
                currentTargetGeneration: container.findTargetGeneration,
                isFindBarOpen: true),
            "Precondition: on the originating document the result must be accepted"
        )

        // The tab switch.
        container.applyDocument(makeDocument("tab B: entirely different text\n"))

        XCTAssertNotEqual(container.findTargetGeneration, generationOnTabA,
                          "applyDocument must bump findTargetGeneration — it is the funnel every "
                          + "tab switch and tier change goes through")
        XCTAssertEqual(container.findDocumentRevision, revisionOnTabA,
                       "Precondition for this defect: the swap runs under isSuppressingEdits, so "
                       + "findDocumentRevision does NOT move and cannot be what saves us")
        XCTAssertFalse(
            FindScanCoordinator.isResultCurrent(
                inFlight,
                currentQuery: "carol",
                currentOptions: (false, false, false),
                currentDocumentRevision: container.findDocumentRevision,
                currentTargetGeneration: container.findTargetGeneration,
                isFindBarOpen: true),
            "A scan started on tab A must NOT be applied after switching to tab B — that is the "
            + "caret-jump / wrong-highlight defect"
        )
    }

    /// Clearing to an empty workspace (last tab closed) does not hide the find
    /// bar, so a scan still running over the closed document is equally stale.
    /// This is why the bump sits BEFORE `applyDocument`'s nil guard rather than
    /// after it.
    func test_applyDocumentNil_alsoInvalidatesInFlightScan() {
        let container = makeContainer()
        container.configure(for: .markdown)
        container.applyDocument(makeDocument("closing tab: carol\n"))
        let generationBefore = container.findTargetGeneration

        container.applyDocument(nil)

        XCTAssertNotEqual(container.findTargetGeneration, generationBefore,
                          "Clearing to an empty workspace must also invalidate in-flight scans")
    }

    /// Painted highlights belong to the outgoing document's text storage; after
    /// a swap their ranges address different characters, so clearing by range
    /// would paint over unrelated text. The set must be dropped, not carried.
    func test_applyDocument_resetsPaintedHighlightSet() {
        let container = makeContainer()
        container.configure(for: .markdown)
        container.applyDocument(makeDocument("tab A: carol\n"))
        container.findPaintedHighlights = [NSRange(location: 7, length: 5)]

        container.applyDocument(makeDocument("tab B: different\n"))

        XCTAssertTrue(container.findPaintedHighlights.isEmpty,
                      "The painted set describes the OLD document's storage and must be dropped")
    }

    /// A pending debounced pass must not survive the swap either: it would scan
    /// the new document but was scheduled for the old query/target state, and
    /// the user did not ask for it on this tab.
    func test_applyDocument_cancelsPendingDebouncedScan() {
        let container = makeContainer()
        container.configure(for: .markdown)
        container.applyDocument(makeDocument("tab A: carol\n"))

        var ran = false
        container.findScanCoordinator.schedule { ran = true }
        XCTAssertTrue(container.findScanCoordinator.hasPendingScan, "Precondition: a pass is pending")

        container.applyDocument(makeDocument("tab B: different\n"))
        XCTAssertFalse(container.findScanCoordinator.hasPendingScan,
                       "applyDocument must cancel the pending debounced pass")

        let settle = expectation(description: "past the debounce window")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settle.fulfill() }
        wait(for: [settle], timeout: 2.0)
        XCTAssertFalse(ran, "The cancelled pass must never execute")
    }

    /// Re-entrant / repeated applies are explicitly allowed to over-bump: a
    /// spurious generation change only discards results, it never applies a
    /// wrong one. Pinned so nobody "optimises" it into a conditional bump and
    /// reintroduces a window where the swap does not invalidate.
    func test_repeatedApplyDocument_bumpsEveryTime_whichIsHarmless() {
        let container = makeContainer()
        container.configure(for: .markdown)
        let doc = makeDocument("same document\n")

        container.applyDocument(doc)
        let first = container.findTargetGeneration
        container.applyDocument(doc)
        let second = container.findTargetGeneration

        XCTAssertNotEqual(first, second,
                          "Bumping unconditionally is the safe direction — a spurious bump only "
                          + "discards results, a missing one applies stale offsets")
    }

    /// The second-order half of the same defect, found by live testing rather
    /// than by reading the code: invalidating the in-flight *scan* is not enough,
    /// because `findMatches` holds **already-committed** offsets into the
    /// outgoing document.
    ///
    /// Observed on the running app before this was fixed: type `carol` on a 5 MB
    /// tab (3,935 matches), switch to a tab containing zero matches, press Enter
    /// → `findBarDidRequestNext` saw a non-empty `findMatches` and no pending
    /// scan, so it called `advanceFindMatch` over tab A's ranges against tab B's
    /// text. Result: "2 of 3935" on a document with no matches, selection landing
    /// mid-word on `"delib"`. Emptying the array routes Enter/⌘G through the
    /// `findMatches.isEmpty` branch, which re-runs the query against the NEW
    /// document instead.
    func test_applyDocument_clearsCommittedMatches_soNavigationCannotUseOldOffsets() {
        let container = makeContainer()
        container.configure(for: .markdown)
        container.applyDocument(makeDocument("tab A: carol carol carol\n"))

        // Simulate a completed pass on tab A.
        container.findMatches = [NSRange(location: 7, length: 5),
                                 NSRange(location: 13, length: 5)]
        container.findCurrentIndex = 0

        container.applyDocument(makeDocument("tab B: no target token here\n"))

        XCTAssertTrue(container.findMatches.isEmpty,
                      "Committed matches describe the OLD document; Enter/⌘G would navigate them "
                      + "against the new text and select garbage")
        XCTAssertEqual(container.findCurrentIndex, -1,
                       "The current-match index must not survive a document swap")
    }
}
