//
//  GraphemeSnap.swift
//  Editorio
//
//  Moved out of SourceViewController.swift on 2026-09-29 (CONTRIBUTING.md, "File size limits" ratchet:
//  that file may not grow, and the D-080 per-document caret/scroll memory had to
//  land in `adoptDocument`). Pure code motion: this is the grapheme-cluster
//  snapping `PlainTextPasteTextView.setSelectedRange(_:affinity:stillSelecting:)`
//  delegates to (2026-05-21 fix for split emoji / ZWJ / Indic conjunct carets).
//  No behavioural change.
//

import Cocoa

extension PlainTextPasteTextView {

    /// Snap a `(location, length)` selection to grapheme-cluster
    /// boundaries inside `nsString`. Used by `setSelectedRange` to
    /// guarantee the caret never sits between codepoints that the
    /// user perceives as one character (emoji + skin tone, ZWJ
    /// family, Indic conjunct, etc.).
    ///
    /// Empty selections (a caret) snap to the *start* of the
    /// containing cluster when the affinity is upstream and to the
    /// *end* when the affinity is downstream — matches the natural
    /// reading direction. Non-empty selections expand outward to
    /// cover any partially-included cluster on either end so that
    /// copy / cut / replace operations never split a grapheme.
    static func snapToGraphemeBoundary(_ range: NSRange,
                                       in nsString: NSString,
                                       affinity: NSSelectionAffinity) -> NSRange {
        let len = nsString.length
        guard len > 0 else { return NSRange(location: 0, length: 0) }
        // Defensive bounds clamp first so `rangeOfComposedCharacterSequence(at:)`
        // never trips on an out-of-range index.
        let clampedLoc = max(0, min(range.location, len))
        let clampedEnd = max(clampedLoc, min(NSMaxRange(range), len))

        if clampedLoc == clampedEnd {
            // Empty selection — snap the caret position only.
            if clampedLoc == 0 || clampedLoc == len {
                return NSRange(location: clampedLoc, length: 0)
            }
            let cluster = nsString.rangeOfComposedCharacterSequence(at: clampedLoc)
            // Already at a cluster boundary — `rangeOfComposed…(at:i)`
            // returns the cluster CONTAINING `i`; if `i == cluster.location`
            // the caret is already at the boundary.
            if clampedLoc == cluster.location || clampedLoc == NSMaxRange(cluster) {
                return NSRange(location: clampedLoc, length: 0)
            }
            // Caret is mid-cluster. Snap based on affinity: upstream
            // (caret was approaching from the right / moving left)
            // → start of cluster; downstream → end of cluster. The
            // affinity check uses the raw rawValue to avoid taking
            // a hard dependency on the enum — `.upstream == 0`,
            // `.downstream == 1` historically.
            let snappedLoc: Int
            if affinity == .upstream {
                snappedLoc = cluster.location
            } else {
                snappedLoc = NSMaxRange(cluster)
            }
            return NSRange(location: snappedLoc, length: 0)
        }

        // Non-empty selection — expand to fully cover any partially
        // included cluster on either end.
        let startCluster = nsString.rangeOfComposedCharacterSequence(at: clampedLoc)
        let safeStart = (clampedLoc == startCluster.location) ? clampedLoc : startCluster.location
        // For the end edge: if `clampedEnd == len`, we're at EOF and
        // there's no cluster to inspect; otherwise inspect the
        // cluster containing the index `clampedEnd - 1` (which is
        // the last character actually included in the selection).
        let safeEnd: Int
        if clampedEnd >= len {
            safeEnd = len
        } else {
            let endCluster = nsString.rangeOfComposedCharacterSequence(at: clampedEnd)
            // If the selection ends mid-cluster, expand to the
            // cluster's full end.
            if clampedEnd == endCluster.location {
                safeEnd = clampedEnd  // already on a boundary
            } else {
                safeEnd = NSMaxRange(endCluster)
            }
        }
        return NSRange(location: safeStart, length: max(0, safeEnd - safeStart))
    }
}
