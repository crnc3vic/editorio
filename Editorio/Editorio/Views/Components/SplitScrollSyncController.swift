//
//  SplitScrollSyncController.swift
//  Editorio
//
//  Created on 2026-08-23.
//
//  Bidirectional scroll sync for side-by-side split view
//  (see `docs/design/split-view.md`).
//
//  **D-SV-A (2026-08-24) — sync is bidirectional now.** The spec's v1
//  wording made the source pane the master and had the preview pause
//  sync when the reader touched it. Adversarial testing measured what
//  that costs in practice: scrolling the preview half moved the source
//  0/7 times, so the panes desynced on the reader's very first gesture
//  over the right-hand pane — and the *next* touch of the source then
//  snapped the preview backwards 14 814–19 238 pt (16–21 screen
//  heights), because the mapping repositions absolutely and had no
//  memory of where the preview actually was. A pane that never follows
//  is not "the master"; it is a pane the reader cannot use. Either pane
//  now drives the other, and the follow rule
//  (`SplitScrollFollower`) is what keeps a desynced pair converging
//  smoothly instead of teleporting.
//
//  Why a dedicated object rather than more code in
//  `ContentContainerViewController`: the container is one of the two
//  grandfathered monoliths (CONTRIBUTING.md, "File size limits") and this is a self-contained
//  observer with its own lifecycle. It is owned strongly by the
//  container, created in `enterSplitLayout()` and torn down in
//  `exitSplitLayout()` — mirroring `splitSourceMinimap`'s lifecycle.
//
//  Performance contract (spec §"Non-negotiable acceptance numbers"):
//  * Nothing here runs on the typing path. `noteUserEdit()` clears two
//    optionals per direction — no layout, no geometry read, no
//    notification.
//  * Sync fires only after a settle delay (200 ms after last scroll event),
//    so momentum scrolling produces ZERO follower writes — the panes
//    move independently during a gesture. Only when the user stops is the
//    follower repositioned, and that write is **instant, never animated**
//    (see `SplitAnchorScroll.writeAbsoluteY`). Do not "restore" an
//    animation here: an animated write keeps posting
//    `boundsDidChangeNotification` after `isPerformingProgrammaticScroll`
//    has already been cleared, so every animation frame reads as a fresh
//    reader scroll, schedules a reverse sync, and the two panes drag each
//    other indefinitely — a shipped defect (the minimap "never stops where
//    I stopped" report, 2026-08-25).
//  * The follower is moved by the smallest write that its backend
//    honours (see `write(offset:to:)`). `NSTextView.scrollRangeToVisible`
//    is deliberately NOT used: it forces glyph generation for the target
//    range, which on a large document is a multi-hundred-ms main-thread
//    stall.
//
//    **Corrected 2026-08-25:** that prohibition was written as a blanket
//    ban on "scrollToVisible", which is wrong for the TextKit 2 pane.
//    `EditorTextView.scrollRangeToVisible` is a different implementation: it
//    relocates the viewport anchor and lays out lazily around the target,
//    measured at ≈40 ms on a 58 MB document (D-043 audit),
//    and it is
//    the route `SplitAnchorScroll` uses for that pane.
//
//  **Content anchoring (2026-08-25) — the mapping the reader complained
//  about.** Equal top-edge fractions are geometrically aligned and
//  semantically wrong: `# Heading` is one source line but ~40 rendered
//  points, code blocks shrink, images and tables expand. The reader
//  reported it exactly: "the minimap visually appears in the same
//  location but doesn't display the same text". `SplitAnchorMap` now
//  maps heading→heading in CHARACTER space and interpolates only within
//  a heading interval, where content is homogeneous and proportional is
//  genuinely accurate. The fraction path below is retained in full as
//  the automatic fallback for documents with no usable anchors (plain
//  text, code files, no headings) and for anchor-table rejection.
//

import Cocoa

/// Keeps the source and preview panes' scroll positions in step, in both
/// directions. Holds every view weakly and is safe if any of them deallocate.
final class SplitScrollSyncController {

    /// Which pane the reader is driving from.
    private enum Driver { case source, preview }

    // MARK: - Observed views (all weak — we never own scroll views)

    private weak var sourceScrollView: NSScrollView?
    private weak var previewScrollView: NSScrollView?
    /// Document view of the preview scroll view. Retained weakly and read
    /// only for its height; may be an `NSTextView` or an `EditorTextView`.
    private weak var previewDocumentView: NSView?

    /// Height of the SOURCE document, used only while the pane's own frame is
    /// not yet trustworthy.
    ///
    /// A closure rather than `documentView.frame.height` because EditorTextView
    /// (the large-file editor) grows its frame lazily as TextKit 2 lays out
    /// fragments: at install time the frame can read ~16 pt for a 7.6 MB
    /// document, which would make every computed fraction ~0 and pin the
    /// preview to the top — or, worse, make the pane look unscrollable and kill
    /// sync outright across the whole 100 KB–10 MB band.
    /// `LargeFileEditorView` already solved that with `stableDocumentHeight`
    /// (a high-water mark blended with a line-count estimate); this closure
    /// lets the caller supply it. Must not capture the view strongly.
    private let sourceHeightProvider: () -> CGFloat

    /// Monotonic high-water marks for both panes' document heights. Used
    /// only by the proportional fallback — the anchored path needs no
    /// height at all. See `SplitPaneHeights` for why neither pane's raw
    /// number is trustworthy.
    private var heights = SplitPaneHeights()

    // MARK: - State

    /// The follow rule, once per direction. Separate instances because each
    /// direction has its own anchor (last mapped target + last driver origin).
    private var sourceDrivesPreview = SplitScrollFollower()
    private var previewDrivesSource = SplitScrollFollower()

    /// Guards our own writes so each observer can tell "the reader scrolled
    /// this pane" apart from "we just moved this pane".
    private var isPerformingProgrammaticScroll = false

    /// Coalescing: the pane that most recently reported a reader-driven
    /// scroll, drained after the settle delay. Prevents live per-frame
    /// follower writes — the follower only moves once scrolling stops.
    private var pendingDriver: Driver?

    /// Work item for the settle delay. Invalidated on each new scroll
    /// notification so only the last one fires.
    private var settleWorkItem: DispatchWorkItem?

    /// How long after the last scroll event to wait before syncing the
    /// opposite pane. Tuned for trackpad momentum: 200 ms is long enough
    /// that momentum events don't re-trigger, short enough that the user
    /// perceives "it caught up when I stopped".
    private let settleDelay: TimeInterval

    private var sourceObserver: NSObjectProtocol?
    private var previewObserver: NSObjectProtocol?

    /// Document view of the SOURCE pane, needed for the anchored path's
    /// offset↔Y conversions (the fraction path only ever needed heights).
    /// Weak for the same reason as every other view reference here.
    private weak var sourceDocumentView: NSView?

    /// The heading anchor table, or `nil` when this document has none
    /// usable — in which case every sync silently takes the proportional
    /// path below. Set by `updateAnchors(_:)`; never derived here, because
    /// building it needs the raw markdown and the rendered string, which
    /// the owner has and this controller deliberately does not.
    private var anchorMap: SplitAnchorMap?

    /// Whether the last sync actually used the anchored path. Exposed for
    /// tests: the fallback must be silent to the reader but observable to
    /// a test, otherwise a regression that quietly disables anchoring
    /// everywhere would still pass every assertion.
    private(set) var lastSyncUsedAnchors = false

    // MARK: - Lifecycle

    /// Wire up sync between the two panes.
    ///
    /// - Parameters:
    ///   - sourceScrollView: the editor pane's scroll view.
    ///   - previewScrollView: the rendered pane's scroll view.
    ///   - previewDocumentView: the preview's document view; its height
    ///     defines the preview's scrollable range. Passed explicitly
    ///     because the EditorTextView preview path and the NSTextView
    ///     preview path expose different document views and the caller
    ///     already knows which one is live.
    ///   - sourceHeight: returns the source document's current height.
    ///     Defaults to the source document view's frame height, which is
    ///     correct for the NSTextView path; the large-file editor must
    ///     pass `stableDocumentHeight` (see `sourceHeightProvider`).
    ///   - sourceDocumentView: the source pane's TEXT view, for the anchored
    ///     path's offset↔Y conversions.
    ///
    ///     Must be passed explicitly, and defaulting it to
    ///     `sourceScrollView.documentView` is what made anchoring silently
    ///     dead on every document over 100 K chars: in that tier the source
    ///     pane is a `LargeFileEditorView` whose `EditorTextView` is *nested*
    ///     inside the scroll view's document view, so the cast in
    ///     `SplitAnchorScroll.topVisibleOffset` found neither an `NSTextView`
    ///     nor an `EditorTextView`, returned nil, and every sync fell through to
    ///     the proportional path — the exact behaviour this change exists to
    ///     replace, with no symptom other than the original defect.
    ///     `SplitPane.source(of:)` already resolves the live text view for
    ///     both tiers; callers pass its `documentView` here.
    init(sourceScrollView: NSScrollView,
         previewScrollView: NSScrollView,
         previewDocumentView: NSView,
         sourceHeight: (() -> CGFloat)? = nil,
         sourceDocumentView: NSView? = nil,
         settleDelay: TimeInterval = 0.20) {
        self.settleDelay = settleDelay
        self.sourceScrollView = sourceScrollView
        self.previewScrollView = previewScrollView
        self.previewDocumentView = previewDocumentView
        self.sourceDocumentView = sourceDocumentView ?? sourceScrollView.documentView
        if let sourceHeight = sourceHeight {
            self.sourceHeightProvider = sourceHeight
        } else {
            // Default: the source scroll view's own document view. Weakly
            // captured so the controller never keeps the pane alive.
            let docView = sourceScrollView.documentView
            self.sourceHeightProvider = { [weak docView] in docView?.frame.height ?? 0 }
        }

        // Both clip views must opt in to bounds notifications. Idempotent
        // — other observers (minimap, line numbers) already set this on
        // the source side.
        sourceScrollView.contentView.postsBoundsChangedNotifications = true
        previewScrollView.contentView.postsBoundsChangedNotifications = true

        sourceObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: sourceScrollView.contentView,
            queue: nil
        ) { [weak self] _ in
            self?.paneDidScroll(.source)
        }

        previewObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: previewScrollView.contentView,
            queue: nil
        ) { [weak self] _ in
            self?.paneDidScroll(.preview)
        }
    }

    /// Detach both observers and drop all view references. Called from
    /// `exitSplitLayout()`; also runs on `deinit` so an abandoned
    /// controller cannot keep observing.
    func invalidate() {
        settleWorkItem?.cancel()
        settleWorkItem = nil
        if let obs = sourceObserver { NotificationCenter.default.removeObserver(obs) }
        if let obs = previewObserver { NotificationCenter.default.removeObserver(obs) }
        sourceObserver = nil
        previewObserver = nil
        sourceScrollView = nil
        previewScrollView = nil
        previewDocumentView = nil
        sourceDocumentView = nil
        pendingDriver = nil
    }

    deinit {
        invalidate()
    }

    // MARK: - Public API

    /// Re-anchor sync after the user typed. Called from the container's
    /// edit forwarding path.
    ///
    /// The rendered document just changed shape, so the offset each direction
    /// was converging toward describes text that may no longer be there;
    /// carrying that anchor forward would spend the next gesture correcting
    /// toward a stale position. Dropping it makes the next sync position
    /// absolutely, which is the correct behaviour after a re-render.
    ///
    /// Deliberately trivial: the typing path is the most latency-sensitive
    /// path in the app (spec §1 — "typing is never penalized"), so this must
    /// never do geometry work, schedule a sync, or touch a view.
    func noteUserEdit() {
        sourceDrivesPreview.reanchor()
        previewDrivesSource.reanchor()
    }

    /// Install (or clear) the heading anchor table.
    ///
    /// Pass `nil` to drop back to proportional sync — that is the correct
    /// call for a non-markdown document, a document with no headings, or
    /// when `SplitAnchorMap.paired` rejected the table.
    ///
    /// **Invalidation contract.** Anchors are keyed on CHARACTER offsets,
    /// so they are unaffected by anything that only changes *geometry*:
    /// window or pane resize, font size, theme, zoom, line spacing, and a
    /// preview backend swap (NSTextView ↔ EditorTextView) all leave the table
    /// valid. It must be rebuilt only when the text or the rendered string
    /// changes shape — i.e. off `performAsyncParse` and `rerender()`. This
    /// is why the table is injected rather than computed here: the
    /// controller cannot see those events, and giving it the ability to
    /// would put a scan on the typing path.
    func updateAnchors(_ map: SplitAnchorMap?) {
        anchorMap = (map?.isUsable == true) ? map : nil
    }

    /// Whether an anchor table is currently installed. Test-facing
    /// counterpart to `lastSyncUsedAnchors`.
    var hasAnchors: Bool { anchorMap != nil }

    /// Immediately execute any pending settle-sync. Exposed for unit tests
    /// that cannot wait real time; production code never calls this.
    func flushPendingSync() {
        guard let driver = pendingDriver else { return }
        settleWorkItem?.cancel()
        settleWorkItem = nil
        pendingDriver = nil
        performSync(driver: driver)
    }

    // MARK: - Sync

    /// A pane's clip view moved. If we caused it, ignore — otherwise the
    /// follower we just wrote would immediately try to drive back and the two
    /// panes would ping-pong. Genuine reader scrolls schedule a coalesced
    /// write in the opposite direction.
    private func paneDidScroll(_ driver: Driver) {
        guard !isPerformingProgrammaticScroll else { return }
        pendingDriver = driver
        scheduleSync()
    }

    /// Coalesce: reset the settle timer on every scroll event.
    /// The follower only moves once the reader stops scrolling.
    /// When settleDelay is 0 (unit tests), fires on the next runloop
    /// turn like the old immediate coalescing.
    private func scheduleSync() {
        guard pendingDriver != nil else { return }
        // Cancel any previous settle timer
        settleWorkItem?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let driver = self.pendingDriver else { return }
            self.pendingDriver = nil
            self.performSync(driver: driver)
        }
        settleWorkItem = item
        if settleDelay <= 0 {
            DispatchQueue.main.async(execute: item)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + settleDelay, execute: item)
        }
    }

    /// Move the non-driven pane to follow `driver`.
    ///
    /// Two strategies, tried in order:
    ///  1. **Content-anchored** (`syncViaAnchors`) — heading→heading in
    ///     character space. Semantically correct, which is the whole point
    ///     of this controller; used whenever a validated anchor table
    ///     exists and both panes can report their viewport.
    ///  2. **Proportional** — equal top-edge fractions, plus
    ///     `SplitScrollFollower`'s convergence rule. Retained in full
    ///     because case 1 is unavailable for a real and permanent set of
    ///     documents: plain text and code files (no markdown headings at
    ///     all), markdown written entirely with setext headings, and any
    ///     document whose anchor table failed the pairing safety valve.
    private func performSync(driver: Driver) {
        guard let source = sourceScrollView,
              let preview = previewScrollView,
              previewDocumentView != nil else { return }

        if syncViaAnchors(driver: driver, source: source, preview: preview) {
            lastSyncUsedAnchors = true
            return
        }
        lastSyncUsedAnchors = false

        let driverIsSource = driver == .source
        let geometry = SplitScrollFollower.Geometry.make(
            driverIsSource: driverIsSource,
            source: source,
            preview: preview,
            sourceHeight: effectiveSourceHeight(source),
            previewHeight: effectivePreviewHeight(preview))
        let follower = driverIsSource ? preview : source

        guard let offset = (driverIsSource
                            ? sourceDrivesPreview.nextOffset(geometry,
                                                             followerCurrentY: follower.contentView.bounds.origin.y)
                            : previewDrivesSource.nextOffset(geometry,
                                                             followerCurrentY: follower.contentView.bounds.origin.y))
        else { return }

        // Skip sub-pixel no-ops: writing an unchanged origin still costs a
        // `reflectScrolledClipView` pass. Checked before the write so an
        // already-aligned pair is free during a momentum scroll.
        guard abs(follower.contentView.bounds.origin.y - offset) > 0.5 else { return }

        // The write below re-enters the follower's own bounds observer
        // synchronously. The flag is what lets that observer distinguish our
        // write from a genuine reader scroll — without it, each write would
        // schedule a sync in the reverse direction and the panes would fight.
        isPerformingProgrammaticScroll = true
        write(offset: offset, to: follower)
        isPerformingProgrammaticScroll = false

        // Tell the reverse direction that the panes are aligned *here*.
        // Without this, our write shows up as a driver delta the next time the
        // reader touches the follower pane, double-counting it.
        let reverse = geometry.reversed(followerOriginY: follower.contentView.bounds.origin.y)
        if driverIsSource {
            previewDrivesSource.noteAlignment(reverse)
        } else {
            sourceDrivesPreview.noteAlignment(reverse)
        }
    }

    /// Content-anchored sync: read the driver's topmost visible character,
    /// map it through the anchor table, scroll the follower to the mapped
    /// character. Returns `false` when anything needed is unavailable, in
    /// which case the caller runs the proportional path — so a failure
    /// here degrades to the previous behaviour rather than to no sync.
    ///
    /// **Why no `SplitScrollFollower` convergence on this path.** That rule
    /// exists to stop the *absolute* fraction mapping teleporting a
    /// desynced pair (measured at up to 142 screen heights, see that
    /// file's header). It solves a problem the anchored mapping does not
    /// have: an anchored write lands on the same *content*, so it is by
    /// construction where the reader wants to be, and gradually converging
    /// toward it would mean deliberately showing the wrong text for
    /// several gestures. The properties the follower protected are
    /// preserved differently here: monotonicity comes from the anchor
    /// table being strictly increasing on both axes, and there is no
    /// height-estimate divisor to be revised, because character offsets do
    /// not depend on layout at all.
    private func syncViaAnchors(driver: Driver,
                                source: NSScrollView,
                                preview: NSScrollView,
                                retryAttempt: Int = 0) -> Bool {
        guard let map = anchorMap,
              let sourceDoc = sourceDocumentView,
              let previewDoc = previewDocumentView else { return false }

        let driverIsSource = driver == .source
        let driverScroll = driverIsSource ? source : preview
        let driverDoc = driverIsSource ? sourceDoc : previewDoc
        let followerScroll = driverIsSource ? preview : source
        let followerDoc = driverIsSource ? previewDoc : sourceDoc

        guard let driverOffset = SplitAnchorScroll.topVisibleOffset(in: driverDoc,
                                                                   scrollView: driverScroll)
        else { return false }

        let followerOffset = driverIsSource
            ? map.previewOffset(forSourceOffset: driverOffset)
            : map.sourceOffset(forPreviewOffset: driverOffset)

        // Already showing the mapped content: writing again would cost a
        // `reflectScrolledClipView` pass (and on TextKit 2 a viewport
        // relocation) for no visible change. The tolerance is in
        // characters, so it is one short word rather than a pixel.
        if let currentFollowerOffset = SplitAnchorScroll.topVisibleOffset(in: followerDoc,
                                                                         scrollView: followerScroll),
           abs(currentFollowerOffset - followerOffset) <= Self.anchorOffsetTolerance {
            return true
        }

        // Same re-entrancy guard as the proportional path: the write below
        // synchronously re-enters the follower's bounds observer, and
        // without the flag that observer would schedule a sync back in the
        // reverse direction and the panes would fight.
        isPerformingProgrammaticScroll = true
        let moved = SplitAnchorScroll.scroll(followerScroll,
                                             documentView: followerDoc,
                                             toOffset: followerOffset)
        isPerformingProgrammaticScroll = false
        guard moved else { return false }

        // **Verify, and retry on a later runloop turn if we missed.**
        //
        // TextKit 2 lays out asynchronously, so a write into a region it has
        // not laid out yet can land a long way off — measured on the 5 MB
        // fixture at up to 835 373 characters, while the identical gesture a
        // moment later (region now laid out) landed within 6. Retrying
        // *synchronously* was implemented and rejected: it races the same
        // layout and made results non-deterministic run to run (see
        // `SplitAnchorScroll.scrollTK2`).
        //
        // Hopping to a later runloop turn lets TextKit finish, so the retry
        // reads a settled coordinate space. Bounded by `maxAnchorRetries` so a
        // target that genuinely cannot be reached (a clamped final viewport)
        // costs a fixed amount instead of looping.
        scheduleAnchorRetryIfNeeded(driver: driver,
                                    followerDoc: followerDoc,
                                    followerScroll: followerScroll,
                                    expected: followerOffset,
                                    attempt: retryAttempt)

        // Keep the proportional path's follower state in step with where we
        // just put the panes. If the anchor table is later dropped (an edit
        // that changes the heading count, say), the very next proportional
        // sync would otherwise see our anchored writes as a huge unexplained
        // driver delta and lurch.
        reanchorFallbackState()
        return true
    }

    /// Re-run the anchored write on a later runloop turn when the pane did not
    /// land where the mapping asked.
    ///
    /// Deliberately not a loop: each attempt is a separate runloop hop, which
    /// is exactly what gives TextKit 2 the chance to finish laying out the
    /// region the previous attempt requested. A `pendingDriver` check means a
    /// reader who has resumed scrolling always wins over a stale retry.
    private func scheduleAnchorRetryIfNeeded(driver: Driver,
                                             followerDoc: NSView,
                                             followerScroll: NSScrollView,
                                             expected: Int,
                                             attempt: Int) {
        guard attempt < Self.maxAnchorRetries else { return }
        guard let landed = SplitAnchorScroll.topVisibleOffset(in: followerDoc,
                                                             scrollView: followerScroll),
              abs(landed - expected) > Self.anchorOffsetTolerance else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self = self,
                  self.anchorMap != nil,
                  self.pendingDriver == nil,
                  let source = self.sourceScrollView,
                  let preview = self.previewScrollView else { return }
            // Re-derives the target from the driver's CURRENT position, so a
            // retry cannot reinstate content the reader has scrolled away from.
            _ = self.syncViaAnchors(driver: driver,
                                    source: source,
                                    preview: preview,
                                    retryAttempt: attempt + 1)
        }
    }

    /// Retries allowed per settle. Two extra runloop hops covered every
    /// position measured on the 5 MB fixture; more would begin to be visible as
    /// the follower creeping after the reader has stopped.
    private static let maxAnchorRetries = 2

    /// Character tolerance for "the follower already shows this content".
    /// 24 UTF-16 units ≈ a few words — smaller than any heading interval,
    /// large enough to absorb the difference between TextKit 2's
    /// "scrolled to visible" and an exact top alignment.
    private static let anchorOffsetTolerance = 24

    /// Drop the proportional path's per-direction anchors after an anchored
    /// write, so a later fallback positions absolutely instead of stepping
    /// from a stale reference point.
    private func reanchorFallbackState() {
        sourceDrivesPreview.reanchor()
        previewDrivesSource.reanchor()
    }

    /// Write `offset` into a pane, using the route its backend honours.
    /// The routing rules (ScrollKernel vs plain clip-view write, and why
    /// the write must never animate) live in
    /// `SplitAnchorScroll.writeAbsoluteY` — shared with the anchored path
    /// so the two strategies cannot diverge.
    private func write(offset: CGFloat, to scrollView: NSScrollView) {
        SplitAnchorScroll.writeAbsoluteY(offset, to: scrollView)
    }

    /// The source height to compute fractions from. Delegates to
    /// `SplitPaneHeights`, which documents why neither the estimate nor
    /// the frame is trustworthy alone.
    private func effectiveSourceHeight(_ sourceScrollView: NSScrollView) -> CGFloat {
        return heights.source(sourceScrollView, estimate: sourceHeightProvider())
    }

    /// Same treatment for the preview pane.
    private func effectivePreviewHeight(_ previewScrollView: NSScrollView) -> CGFloat {
        return heights.preview(previewScrollView, documentView: previewDocumentView)
    }

    // MARK: - Geometry

    /// Scroll position as a 0…1 fraction of the scrollable range.
    ///
    /// Returns `nil` when the document is not taller than the viewport
    /// (nothing to scroll — syncing would just pin the follower to the
    /// top and fight a pane that legitimately has more content).
    /// `static` and pure so the fraction math is unit-testable without
    /// building a view hierarchy.
    static func scrollFraction(clipOriginY: CGFloat,
                               documentHeight: CGFloat,
                               clipHeight: CGFloat) -> CGFloat? {
        let maxScroll = documentHeight - clipHeight
        guard maxScroll > 1 else { return nil }
        return min(1, max(0, clipOriginY / maxScroll))
    }

    /// The follower clip origin that corresponds to driver fraction `fraction`.
    ///
    /// **The mapping: equal top-edge fractions of the scrollable range.**
    /// Driver fraction f puts the follower at f of its own
    /// `documentHeight - clipHeight`. Chosen over the alternatives because:
    ///
    ///  * It is *exact at both ends by construction* — f = 0 maps to 0 and
    ///    f = 1 maps to `maxScroll`, so top and bottom always coincide (the
    ///    property the brief requires), and it is stateless, so repeated
    ///    deltas cannot accumulate error.
    ///  * Per-block (heading-to-heading) alignment would be more faithful for
    ///    documents whose rendered blocks differ wildly in height, but needs a
    ///    source-line → rendered-offset table that must be rebuilt on every
    ///    edit and re-render. That is real work on the typing path, which this
    ///    controller's performance contract forbids, and the brief explicitly
    ///    scopes it out.
    ///
    /// Statelessness is also why this cannot be the whole rule: repositioning
    /// absolutely is what teleported the preview backwards when the panes were
    /// out of step. `SplitScrollFollower` consumes this as the *target* and
    /// converges toward it.
    static func targetOffset(forFraction fraction: CGFloat,
                             documentHeight: CGFloat,
                             clipHeight: CGFloat) -> CGFloat {
        let maxScroll = max(0, documentHeight - clipHeight)
        return min(1, max(0, fraction)) * maxScroll
    }
}
