//
//  SplitPaneHeights.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  Stabilised document heights for the two split panes.
//
//  Extracted from `SplitScrollSyncController` on 2026-08-25 when content
//  anchoring was added: the ratchet is a self-contained piece of state
//  (two monotonic counters plus the rule that raises them) with no
//  dependency on the sync logic, and pulling it out is what pays for the
//  anchored path's lines under the §6 ratchet.
//
//  It is *only* used by the proportional fallback. The anchored path
//  needs no document height at all — character offsets do not depend on
//  layout — which is precisely why anchoring is immune to the height
//  churn documented below.
//

import Cocoa

/// Monotonic high-water marks for both panes' document heights.
///
/// Both numbers move on their own while the reader scrolls: the preview's
/// `documentView.frame.height` grows as TextKit lays out fragments it had
/// not been asked to display, and the source's comes from
/// `LargeFileEditorView.stableDocumentHeight`, a line-count *estimate*
/// blended with a frame high-water mark that keeps being revised
/// (measured churning 3.02 M → 3.75 M pt between consecutive samples
/// *during* a scroll). Ratcheting means each denominator can only grow
/// toward its true value and never shrinks back, so a given clip origin
/// cannot map to two different fractions in successive syncs.
///
/// The ratchet alone is not sufficient — an upward revision still changes
/// the mapping, just monotonically. `SplitScrollFollower` is what makes a
/// revision unable to move the non-driven pane backwards.
struct SplitPaneHeights {

    private var sourceMark: CGFloat = 0
    private var previewMark: CGFloat = 0

    /// The source height to compute fractions from: the largest of the
    /// injected estimate, the pane's real frame, and the viewport —
    /// ratcheted.
    ///
    /// **Why the frame must be included.** The estimate alone was the only
    /// input. But the reader's gesture is bounded by the *real* frame:
    /// AppKit lets the clip view travel up to `frame.height - clipHeight`.
    /// So whenever the frame is taller than the estimate — which is what
    /// happens once TextKit has laid out wrapped lines that the line-count
    /// estimate under-counted — the reader can scroll past the estimated
    /// range, the fraction saturates at 1.0 early, and the preview sits
    /// pinned at its bottom while the source keeps moving.
    ///
    /// **Why the estimate must be kept.** On a multi-MB document the frame
    /// genuinely reads about one viewport at install time; trusting it
    /// alone would make `scrollFraction` see nothing to scroll and kill
    /// sync across the whole 100 KB–10 MB band — the dead band
    /// `test_syncWorksAgainstLargeFileStyleSourceScrollView` exists to
    /// guard.
    ///
    /// Neither number is trustworthy alone; the larger of the two is.
    mutating func source(_ scrollView: NSScrollView,
                         estimate: CGFloat) -> CGFloat {
        let frameHeight = scrollView.documentView?.frame.height ?? 0
        return Self.ratcheted(&sourceMark,
                              candidate: max(estimate, frameHeight),
                              floor: scrollView.contentView.bounds.height)
    }

    /// Same treatment for the preview pane, which is also a *driver* and
    /// so needs a stable denominator of its own, not just a stable range
    /// to be mapped into.
    mutating func preview(_ scrollView: NSScrollView,
                          documentView: NSView?) -> CGFloat {
        return Self.ratcheted(&previewMark,
                              candidate: documentView?.frame.height ?? 0,
                              floor: scrollView.contentView.bounds.height)
    }

    /// Raise `mark` to `candidate` if it grew, and return it, never below
    /// `floor`. One helper for both panes so the two denominators cannot
    /// acquire subtly different stabilisation rules.
    private static func ratcheted(_ mark: inout CGFloat,
                                  candidate: CGFloat,
                                  floor: CGFloat) -> CGFloat {
        if candidate > mark { mark = candidate }
        return max(mark, floor)
    }
}
