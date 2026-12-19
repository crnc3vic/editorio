//
//  SplitScrollFollower.swift
//  Editorio
//
//  Created on 2026-08-24.
//
//  The follow rule for one direction of split-view scroll sync: given
//  where the driving pane is now, where should the followed pane go?
//
//  Split out of `SplitScrollSyncController` when sync became
//  bidirectional (D-SV-A): the controller then needs this rule twice,
//  once per direction, and duplicating it inline is exactly how the two
//  directions would acquire subtly different behaviour. Pure value type
//  with no view references, so the properties the brief requires are
//  asserted directly instead of through a view hierarchy.
//
//  **The three properties, and why the naive rule violated all of them.**
//
//  The shipped rule was `follower = driverFraction × followerMaxScroll`,
//  recomputed from scratch on every sync. That is *stateless*, which is
//  why it never accumulates drift — but statelessness is also why it
//  teleports. Measured on the 5 MB fixture: with the panes desynced
//  (trivially easy before this change, since a preview scroll moved
//  nothing at all), a +90 pt source scroll snapped the preview
//  **backwards 14 814–19 238 pt — 16 to 21 screen heights** — because
//  the absolute mapping simply discarded wherever the preview actually
//  was. One +500 pt source scroll was measured throwing the preview
//  −129 965 pt (~142 screens).
//
//  So the rule here separates the two things that make a target move:
//
//   1. **The driver moved** (`driverDelta`). Honour this in full and
//      without a cap: the reader asked for it, and capping it would make
//      a legitimate large jump (⌘↓, find-next, minimap drag) lag behind
//      by design.
//   2. **The panes were already out of step** (`residual`). Close this
//      *gradually* — proportional to the gesture, and never more than one
//      viewport in a single sync — so a desynced pair re-converges over a
//      gesture instead of snapping.
//
//  And then one hard invariant on top: **monotonic input → monotonic
//  output**, evaluated against the driver's real clip origin rather than
//  against the computed target. This is what makes a revised height
//  estimate harmless. Both panes' heights are live estimates revised
//  upward as TextKit lays out — the source's by hundreds of thousands of
//  points, observed churning 3.02 M → 3.75 M pt between consecutive
//  samples *during a scroll* — and since the height is the fraction's
//  divisor, an upward revision makes the same clip origin report a
//  *smaller* fraction. Keyed on the target, that is indistinguishable
//  from "the reader scrolled back" and moves the follower backwards
//  under a reader who is moving forwards. Keyed on the driver's origin,
//  it cannot: if the origin did not decrease, the follower does not
//  decrease, whatever the mapping now says.
//

import Cocoa

/// One direction of split-view scroll following. Hold one per direction.
struct SplitScrollFollower {

    /// Geometry of both panes for one sync. Grouped because every entry
    /// point needs all five numbers and a 5-argument list repeated three
    /// times is how two of them end up transposed.
    struct Geometry {
        let driverOriginY: CGFloat
        let driverDocumentHeight: CGFloat
        let driverClipHeight: CGFloat
        let followerDocumentHeight: CGFloat
        let followerClipHeight: CGFloat

        /// Build the geometry for one sync from the two panes and which one
        /// is driving.
        ///
        /// The `driverIsSource ? … : …` ternary appeared five times inline in
        /// `SplitScrollSyncController.performSync`, which is exactly the
        /// transposition hazard the struct's own doc-comment warns about —
        /// with the driver/follower swap now expressed once, a mismatched
        /// pair is unrepresentable. Moved here 2026-08-25.
        static func make(driverIsSource: Bool,
                         source: NSScrollView,
                         preview: NSScrollView,
                         sourceHeight: CGFloat,
                         previewHeight: CGFloat) -> Geometry {
            let sourceClip = source.contentView.bounds.height
            let previewClip = preview.contentView.bounds.height
            let driver = driverIsSource ? source : preview
            return Geometry(
                driverOriginY: driver.contentView.bounds.origin.y,
                driverDocumentHeight: driverIsSource ? sourceHeight : previewHeight,
                driverClipHeight: driverIsSource ? sourceClip : previewClip,
                followerDocumentHeight: driverIsSource ? previewHeight : sourceHeight,
                followerClipHeight: driverIsSource ? previewClip : sourceClip)
        }

        /// The same alignment seen from the opposite direction, anchored at
        /// `followerOriginY` (where the controller's write just left the
        /// follower). Handed to the reverse direction's `noteAlignment` so
        /// our own programmatic write is not later mistaken for a reader
        /// gesture and double-counted.
        func reversed(followerOriginY: CGFloat) -> Geometry {
            Geometry(driverOriginY: followerOriginY,
                     driverDocumentHeight: followerDocumentHeight,
                     driverClipHeight: followerClipHeight,
                     followerDocumentHeight: driverDocumentHeight,
                     followerClipHeight: driverClipHeight)
        }
    }

    /// The driver's scroll **fraction** last sync — not the follower offset it
    /// mapped to.
    ///
    /// Storing the fraction is what keeps a revised height estimate out of the
    /// reader's delta. Differencing two absolute targets computed under
    /// *different* follower heights mixes the two causes: measured live on the
    /// 5 MB fixture, a preview-height revision mid-walk produced a **+7 284 pt
    /// forward lurch (≈8 viewports)** for an unchanged reader gesture, because
    /// the height change landed in the uncapped delta term. Re-basing the
    /// previous fraction onto *today's* follower range makes the delta purely
    /// the reader's contribution and pushes the geometry change into
    /// `residual`, which is capped.
    private var lastFraction: CGFloat?

    /// The driver's clip origin last sync. Sole basis for the monotonicity
    /// clamp — see the file header on why the target cannot be used.
    private var lastDriverOriginY: CGFloat?

    /// Forget the previous anchor, so the next sync positions the follower
    /// absolutely instead of stepping toward the target.
    ///
    /// Called when continuity is meaningless: at install, and after an edit
    /// (the rendered document just changed shape, so the offset we were
    /// converging on describes text that no longer exists).
    mutating func reanchor() {
        lastFraction = nil
        lastDriverOriginY = nil
    }

    /// Record where the mapping stands right now **without moving anything**.
    ///
    /// The controller calls this on the *opposite* direction's follower after
    /// every programmatic write. Without it, our own write shows up in the
    /// reverse direction's `driverDelta` on the reader's next genuine gesture
    /// in that pane — the follower would then be moved by a delta the reader
    /// never produced, double-counting our write.
    mutating func noteAlignment(_ g: Geometry) {
        guard let fraction = Self.driverFraction(g) else { return }
        lastFraction = fraction
        lastDriverOriginY = g.driverOriginY
    }

    /// The offset to write into the follower, or `nil` when the driver has
    /// nothing to scroll (content shorter than its viewport — syncing then
    /// would just pin the follower to the top and fight a follower that
    /// legitimately has more content).
    mutating func nextOffset(_ g: Geometry,
                             followerCurrentY: CGFloat) -> CGFloat? {
        guard let fraction = Self.driverFraction(g) else { return nil }
        let range = max(0, g.followerDocumentHeight - g.followerClipHeight)
        let target = min(1, max(0, fraction)) * range

        defer {
            lastFraction = fraction
            lastDriverOriginY = g.driverOriginY
        }

        // First sync after install or `reanchor()`: there is no continuity to
        // preserve, so land exactly on the mapping. This is also what keeps
        // "endpoints coincide" true from the very first frame of split.
        guard let previousFraction = lastFraction,
              let lastOriginY = lastDriverOriginY else { return target }

        // Re-base the previous position onto TODAY's follower range, so the
        // delta below is the reader's movement alone (see `lastFraction`).
        let rebasedLastTarget = min(1, max(0, previousFraction)) * range

        let stepped = followerCurrentY + Self.convergentStep(
            driverDelta: target - rebasedLastTarget,
            residual: rebasedLastTarget - followerCurrentY,
            maxCorrection: g.followerClipHeight)

        // Monotonicity, keyed on the driver's real input (file header).
        let monotonic: CGFloat
        if g.driverOriginY > lastOriginY {
            monotonic = max(stepped, followerCurrentY)
        } else if g.driverOriginY < lastOriginY {
            monotonic = min(stepped, followerCurrentY)
        } else {
            // The driver did not move: only the mapping did. Hold still.
            monotonic = followerCurrentY
        }

        return min(range, max(0, monotonic))
    }

    /// The driver's 0…1 scroll fraction, or `nil` when it cannot scroll.
    static func driverFraction(_ g: Geometry) -> CGFloat? {
        return SplitScrollSyncController.scrollFraction(
            clipOriginY: g.driverOriginY,
            documentHeight: g.driverDocumentHeight,
            clipHeight: g.driverClipHeight)
    }

    /// Equal-top-edge-fraction mapping, or `nil` when the driver cannot
    /// scroll. The one place the absolute mapping is read from.
    static func mappedTarget(_ g: Geometry) -> CGFloat? {
        guard let fraction = driverFraction(g) else { return nil }
        return SplitScrollSyncController.targetOffset(
            forFraction: fraction,
            documentHeight: g.followerDocumentHeight,
            clipHeight: g.followerClipHeight)
    }

    /// How far to move the follower this sync: the driver's own delta, plus a
    /// bounded correction toward the residual gap.
    ///
    /// The correction magnitude is capped at `min(maxCorrection,
    /// abs(driverDelta))`, and that cap is the whole design:
    ///
    ///  * Capping by `abs(driverDelta)` makes convergence **gesture-
    ///    proportional**. The step is at most twice what the driver asked for,
    ///    so the follower never lurches: a pair N points out of step closes
    ///    that gap over the next N points of scrolling (each sync removes
    ///    `abs(driverDelta)` from the gap — linear, and invisible at trackpad
    ///    granularity). It also makes the *stationary* case fall out for free:
    ///    a driver that did not move cannot move the follower, so a revised
    ///    height estimate under a resting reader is inert.
    ///  * Capping by `maxCorrection` (one viewport) bounds the pathological
    ///    case — a single huge driver delta from ⌘End, find-next or a minimap
    ///    drag — to at most a screen of correction beyond the jump itself.
    ///    This is the brief's "no jump > 1 viewport".
    ///  * The cap is never larger than `abs(driverDelta)`, so the correction
    ///    can shrink the step to zero but never reverse its sign. That is what
    ///    a reader perceives as "it doesn't jump backwards": a follower running
    ///    ahead converges by *moving less* than the driver, not by rewinding.
    ///
    /// The driver's own delta is passed through uncapped — the reader asked for
    /// it, and capping it would make a legitimate large jump lag by design.
    ///
    /// `static` and pure — this is the arithmetic the regression is about.
    static func convergentStep(driverDelta: CGFloat,
                               residual: CGFloat,
                               maxCorrection: CGFloat) -> CGFloat {
        let limit = min(max(0, maxCorrection), abs(driverDelta))
        return driverDelta + min(limit, max(-limit, residual))
    }
}
