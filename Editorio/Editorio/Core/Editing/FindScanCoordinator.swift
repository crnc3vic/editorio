//
//  FindScanCoordinator.swift
//  Editorio
//
//  Created 2026-08-24 for D-043 (find-bar typing latency).
//
//  --------------------------------------------------------------------
//  Why the scan must leave the main thread
//  --------------------------------------------------------------------
//  Profiling measured a
//  ~530 ms-per-keystroke floor on the 58 MB fixture with ZERO matches and
//  ZERO painting — that is `FindMatcher` walking 61 M characters. The same
//  report proved it is not a Debug artifact (`-Onone` 524 ms vs `-O`
//  529 ms), so no amount of debouncing or highlight tuning reaches the
//  ≲ 50 ms native-feel bar: the scan itself has to move.
//
//  --------------------------------------------------------------------
//  Why a separate object
//  --------------------------------------------------------------------
//  Async find has four failure modes that are all invisible until they
//  ship, and all four are ordering bugs rather than search bugs:
//
//    1. STALE QUERY — the user typed `car` while the `ca` scan was still
//       running; `ca`'s results land last and the bar shows the wrong
//       count for the text in the field.
//    2. DOCUMENT EDITED mid-scan — offsets computed against the old
//       content would select and paint the wrong text.
//    3. FIND BAR CLOSED mid-scan — results arrive for UI that is gone.
//    4. TARGET SWAPPED mid-scan (source↔preview toggle, tab switch) — the
//       ranges belong to a different string entirely.
//
//  Putting that state machine in the view controller would bury it in
//  1,200 lines of layout code and make it untestable without a window.
//  Here it is a value-checked generation counter with no AppKit
//  dependency, so `FindScanCoordinatorTests` can drive every rejection
//  path directly. `FindMatcher` set the precedent: search algebra stays
//  out of the view layer.
//
//  --------------------------------------------------------------------
//  Snapshot immutability (the reason this is safe at all)
//  --------------------------------------------------------------------
//  The haystack is captured on the main thread as an `NSString` obtained
//  via `copy()`. That choice is measured, not assumed — the obvious
//  alternative is a trap:
//
//    `NSTextStorage.string` bridged to Swift `String` LOOKS like a value
//    copy but is not. Bridging back yields the same live
//    `NSBigMutableString` (`snap as NSString is NSMutableString == true`),
//    and forcing native storage with `makeContiguousUTF8()` costs 180 ms
//    at 7.5 M chars — reintroducing on the main thread most of the cost
//    this whole change exists to remove. Scanning that facade from a
//    background queue while the main thread splices edits into the same
//    storage is a data race whose usual symptom is a crash inside
//    CoreFoundation, not a wrong count.
//
//  `(storage.string as NSString).copy()` measured 0.0 ms at 7.5 M chars
//  (copy-on-write, no memcpy) and is genuinely independent: after 500
//  scattered edits plus a full replace of the source storage, a sentinel
//  read at offset 3,000,000 was byte-identical and a full scan over the
//  snapshot completed normally. That is the primitive used here — free
//  and safe, where the String bridge is cheap and unsafe.
//
//  What the snapshot cannot protect against is the document being
//  *edited* while the scan runs — the results would then describe text
//  the user has already changed. That is what `documentRevision` is for:
//  the caller bumps it on every edit and results from an older revision
//  are discarded rather than applied to stale offsets.
//

import Foundation

/// Everything needed to run one find pass, captured on the main thread.
struct FindScanRequest {
    let query: String
    let caseSensitive: Bool
    let wholeWord: Bool
    let regex: Bool

    /// Immutable haystack, snapshotted via `NSString.copy()`. See the file
    /// header for why this is an `NSString` and not a Swift `String`: the
    /// bridged `String` is a live facade over the editor's mutable storage,
    /// which is unsafe to touch off the main thread.
    let content: NSString

    /// Monotonic document-edit counter at capture time.
    let documentRevision: Int

    /// Identifies which editor/target the offsets belong to. A source↔preview
    /// toggle or a tab switch changes this, invalidating in-flight results
    /// whose ranges describe a different string.
    let targetGeneration: Int
}

/// Outcome of a completed scan.
struct FindScanResult {
    /// `nil` means the pattern failed to compile — preserved distinctly from
    /// `[]` ("valid search, no hits") exactly as `FindMatcher` defines it, so
    /// the async path reports a half-typed regex the same way the synchronous
    /// path always has.
    let matches: [NSRange]?
    let request: FindScanRequest
}

/// Serialises find scans onto a background queue and discards results that
/// no longer describe the current state.
///
/// Not thread-safe by design: every method is main-thread only (the caller is
/// a view controller). Only the scan body runs off-main, and it touches
/// nothing but its own captured `FindScanRequest`.
final class FindScanCoordinator {

    /// Documents at least this many UTF-16 chars go through the background
    /// scan; smaller ones stay synchronous.
    ///
    /// Reuses `SourceViewController.largeFileHighlightThreshold` (100 K) —
    /// the existing "this document is big" line in the app, already the
    /// boundary at which the editor swaps NSTextView for EditorTextView. CONTRIBUTING.md
    /// discourages inventing a parallel constant, and the measurements agree
    /// with the reuse: at 13 KB the whole synchronous pass was 0.3–0.5 ms, so
    /// everything below the threshold is free and async would only add a
    /// frame of latency to a path that is already instant.
    static let asyncScanThreshold = SourceViewController.largeFileHighlightThreshold

    /// Idle time after the last keystroke before a scan starts.
    ///
    /// 180 ms sits inside the report's suggested 120–250 ms band. Below
    /// ~120 ms a fast typist still triggers a scan mid-word; above ~250 ms
    /// the bar feels laggy rather than responsive. Only applies to documents
    /// over `asyncScanThreshold` — small files keep the immediate path so
    /// there is no perceptible change to the common case.
    static let debounceInterval: TimeInterval = 0.18

    /// Bumped on every request. A result whose token is not the latest is
    /// stale and dropped.
    private var currentToken = 0

    /// Queue for scans. Serial, not concurrent: two overlapping whole-file
    /// scans on a 61 MB document would compete for memory bandwidth to
    /// produce one answer that is thrown away. `.userInitiated` matches the
    /// existing `slideWindowForFind` scan queue.
    private let queue = DispatchQueue(label: "com.editorio.find.scan",
                                      qos: .userInitiated)

    /// Pending debounce timer, if any.
    private var debounceTimer: Timer?

    /// The request currently in flight, for test observation and for the
    /// "same query, nothing changed" short-circuit.
    private(set) var inFlightRequest: FindScanRequest?

    // MARK: - Staleness

    /// Whether a result is still worth applying.
    ///
    /// Pure and static so the rejection rules are testable without spinning
    /// up a queue: this is the function that decides whether an async find
    /// result may touch the UI, and it is the one piece of this file that
    /// must not be wrong.
    static func isResultCurrent(_ result: FindScanResult,
                                currentQuery: String,
                                currentOptions: (caseSensitive: Bool, wholeWord: Bool, regex: Bool),
                                currentDocumentRevision: Int,
                                currentTargetGeneration: Int,
                                isFindBarOpen: Bool) -> Bool {
        guard isFindBarOpen else { return false }
        guard result.request.query == currentQuery else { return false }
        guard result.request.caseSensitive == currentOptions.caseSensitive,
              result.request.wholeWord == currentOptions.wholeWord,
              result.request.regex == currentOptions.regex else { return false }
        guard result.request.documentRevision == currentDocumentRevision else { return false }
        guard result.request.targetGeneration == currentTargetGeneration else { return false }
        return true
    }

    // MARK: - Scheduling

    /// Whether `content` is large enough to warrant the background path.
    static func shouldScanAsynchronously(contentLength: Int) -> Bool {
        contentLength >= asyncScanThreshold
    }

    /// Runs `request` on the background queue, delivering the result on the
    /// main thread — but only if it is still the newest request issued.
    ///
    /// Token filtering happens here as well as in `isResultCurrent` on
    /// purpose: this drops results that a *newer scan* superseded (cheap,
    /// unconditional), while `isResultCurrent` additionally re-validates
    /// against live UI state that may have moved for reasons no scan knows
    /// about — an edit, a mode toggle, the bar closing.
    func scan(_ request: FindScanRequest,
              completion: @escaping (FindScanResult) -> Void) {
        currentToken += 1
        let token = currentToken
        inFlightRequest = request

        queue.async { [weak self] in
            let matches = FindMatcher.matches(
                for: request.query,
                in: request.content,
                caseSensitive: request.caseSensitive,
                wholeWord: request.wholeWord,
                regex: request.regex
            )
            let result = FindScanResult(matches: matches, request: request)
            DispatchQueue.main.async {
                guard let self = self else { return }
                guard token == self.currentToken else {
                    // A newer keystroke already superseded this pass.
                    return
                }
                self.inFlightRequest = nil
                completion(result)
            }
        }
    }

    /// Schedules `work` after the debounce interval, replacing any pending
    /// schedule. Immediate paths (Enter, ⌘G, replace) must NOT go through
    /// this — they call `cancelPending()` and act at once.
    func schedule(_ work: @escaping () -> Void) {
        debounceTimer?.invalidate()
        // `.common` run-loop modes, not `.default`: while the user drags a
        // scroller or holds a menu open the run loop is in a tracking mode
        // and a `.default`-only timer would silently not fire, leaving the
        // find bar showing a stale count with no way to recover.
        let timer = Timer(timeInterval: Self.debounceInterval, repeats: false) { _ in
            work()
        }
        RunLoop.main.add(timer, forMode: .common)
        debounceTimer = timer
    }

    /// Drops any pending debounced pass and invalidates in-flight results.
    ///
    /// Called when find closes, when the query is cleared, and before any
    /// immediate pass, so a scan issued moments earlier cannot land on top of
    /// the state the immediate pass just established.
    func cancelPending() {
        debounceTimer?.invalidate()
        debounceTimer = nil
        currentToken += 1
        inFlightRequest = nil
    }

    /// Whether a debounced pass is waiting to run. Test observation point.
    var hasPendingScan: Bool { debounceTimer?.isValid ?? false }
}
