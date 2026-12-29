//
//  SplitAnchorScroll.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  The two view-touching halves of content-anchored split sync:
//  reading heading anchors out of a rendered attributed string, and
//  converting between "character offset" and "scroll position" for each
//  of the four text backends this app runs.
//
//  --------------------------------------------------------------------
//  The layout-cost rule that governs every function here
//  --------------------------------------------------------------------
//  `NSLayoutManager.ensureLayout(for: textContainer)` and
//  `glyphRange(for: textContainer)` lay out the WHOLE document. On a
//  multi-MB file that is a multi-hundred-millisecond to multi-second
//  main-thread stall, and an
//  outright violation of CONTRIBUTING.md, "Engineering standards". Neither appears here, and
//  neither may be added.
//
//  Everything below is bounded to a range:
//   * TextKit 1 read: `glyphRange(forBoundingRect:in:)` over the visible
//     rect only — the same call `SourceViewController.computeVisibleCharacterRange()`
//     and `NSTextViewFindTarget.visibleRange` already make on every
//     keystroke, so its cost is already on the measured hot path.
//   * TextKit 1 write: `ensureLayout(forGlyphRange:)` for the target
//     glyph range, then `boundingRect(forGlyphRange:in:)` — the same pair
//     `ContentContainer+Find.revealRangeViaTarget` uses for find-next.
//   * TextKit 2 read: `textViewportLayoutController.viewportRange`, which
//     is already-computed state (precedent:
//     `LargeFileEditorView.performViewportHighlight`).
//   * TextKit 2 write: `EditorTextView.scrollRangeToVisible(_:)`, which
//     relocates the viewport anchor and lays out lazily around the target
//     — measured affordable at 58 MB (find-next ≈ 40 ms).
//
//  Note that `scrollRangeToVisible` IS the right call on the EditorTextView
//  path, despite the blanket prohibition in
//  `SplitScrollSyncController`'s header (corrected there in this change).
//  That prohibition was written about TextKit 1's `NSTextView.scrollRangeToVisible`,
//  which does force glyph generation; EditorTextView's same-named method is a
//  different implementation with the D-043-audited lazy behaviour.
//

import Cocoa

/// Reading heading anchors back out of a rendered preview string.
enum SplitAnchorReader {

    /// Every top-level heading in `rendered`, as
    /// `SplitAnchorMap.Candidate` values in rendered-string coordinates.
    ///
    /// Reads the `.editorioHeadingAnchor` attribute `MarkdownRenderer`
    /// writes on the first character of each heading, so this is a single
    /// run-array walk — no re-parse, no AST, no text scan. The attribute
    /// approach also means offsets are automatically correct after
    /// `displayContent`'s trailing-newline trim and after `applyZoom`,
    /// both of which produce a new string from this one.
    static func headings(in rendered: NSAttributedString) -> [SplitAnchorMap.Candidate] {
        var candidates: [SplitAnchorMap.Candidate] = []
        let full = NSRange(location: 0, length: rendered.length)
        rendered.enumerateAttribute(.editorioHeadingAnchor,
                                    in: full,
                                    options: []) { value, range, _ in
            guard let title = value as? String else { return }
            candidates.append(SplitAnchorMap.Candidate(offset: range.location, title: title))
        }
        return candidates
    }
}

/// Offset ↔ scroll-position conversion for one pane, whichever text
/// backend it happens to be using.
///
/// A free-standing enum rather than methods on `SplitPane` because
/// `SplitPane` is deliberately backend-agnostic plumbing (it vends a
/// scroll view and a document view); these operations are inherently
/// backend-specific and would push the branching back into the shared
/// type.
enum SplitAnchorScroll {

    // MARK: - Y → offset

    /// UTF-16 offset of the topmost character currently visible in
    /// `documentView`, or `nil` when the backend cannot answer yet
    /// (no layout manager, no viewport, zero-size frame — all normal
    /// before the first layout pass and permanent in headless tests).
    ///
    /// `nil` must be read as "cannot anchor right now", never as
    /// "offset 0": returning 0 would silently scroll the follower to the
    /// top of the document on every sync during startup.
    /// `exact` refuses the TextKit 2 viewport-range fallback, which can sit
    /// hundreds of lines above the visible top (the minimap needs the line).
    static func topVisibleOffset(in documentView: NSView,
                                 scrollView: NSScrollView, exact: Bool = false) -> Int? {
        if let editorView = documentView as? EditorTextView {
            return topVisibleOffsetTK2(editorView, scrollView: scrollView, exact: exact)
        }
        if let textView = documentView as? NSTextView {
            return topVisibleOffsetTK1(textView, scrollView: scrollView)
        }
        return nil
    }

    /// TextKit 1: glyphs intersecting the clip view's bounds → characters.
    ///
    /// The clip view's `bounds` is used rather than `textView.visibleRect`
    /// because the caller (`SplitScrollSyncController`) already keys every
    /// other geometry read off the clip view, and the two disagree by the
    /// text container inset.
    private static func topVisibleOffsetTK1(_ textView: NSTextView,
                                            scrollView: NSScrollView) -> Int? {
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer,
              let storage = textView.textStorage,
              storage.length > 0 else { return nil }
        var rect = scrollView.contentView.bounds
        guard rect.height > 0 else { return nil }
        // Shift out of clip-view space into text-container space. Without
        // this the reported offset is one inset (20 pt) too early — about
        // one line, which is exactly the kind of small constant error that
        // reads as "close but not the same text".
        rect.origin.y -= textView.textContainerInset.height
        rect.origin.y = max(0, rect.origin.y)
        let glyphRange = layoutManager.glyphRange(forBoundingRect: rect, in: container)
        let charRange = layoutManager.characterRange(forGlyphRange: glyphRange,
                                                     actualGlyphRange: nil)
        return max(0, min(charRange.location, storage.length))
    }

    /// TextKit 2: the character at the top of the CLIP VIEW, found by asking
    /// the layout manager which fragment sits at that point.
    ///
    /// **Why not `textViewportLayoutController.viewportRange.location`,** which
    /// is the precedent used by `LargeFileEditorView.performViewportHighlight`
    /// and `EditorTextViewFindTarget.visibleRange: `the viewport is deliberately
    /// LARGER than the visible rect — EditorTextView over-lays fragments above and
    /// below the visible area so scrolling stays smooth — so its `location` is
    /// some way *above* the top of what the reader sees. That is exactly right
    /// for those two callers (highlight a bit more than is visible; anchor a
    /// find-highlight band), and wrong here.
    ///
    /// Wrong because it makes the read and the write use different reference
    /// points: `scroll(_:documentView:toOffset:)` puts the target at the top of
    /// the CLIP view, but this would report the offset of the top of the
    /// VIEWPORT. Measured live on the 5 MB fixture: the anchor map correctly
    /// answered preview char 3,549,659 for the source's position — verbatim the
    /// same sentence, "…icott was cordial to Fern Mullins, teased her…" — and
    /// the pane reported 3,545,862, off by 3,797 characters and showing
    /// different text. Both panes' scroll percentages agreed to 0.1 %, which is
    /// precisely the reader's complaint: aligned-looking, different text.
    ///
    /// The fragment is found by walking the LIVE viewport, not by
    /// `textLayoutFragment(for: point)`: after a viewport relocation that call
    /// can answer with a stale fragment laid out for the previous position
    /// (measured: char 146,565 reported at y 70,336 while the viewport began at
    /// char 147,956 — D-TK2TOP). Within the fragment, the line at the clip top
    /// gives the offset, so a long paragraph does not snap to its first line.
    ///
    /// Falls back to the viewport range when no laid-out fragment reaches the
    /// clip top (before the first layout pass, and always in headless tests).
    private static func topVisibleOffsetTK2(_ textView: EditorTextView,
                                            scrollView: NSScrollView, exact: Bool) -> Int? {
        let layoutManager = textView.textKit2LayoutManager
        guard let contentManager = layoutManager.textContentManager,
              let viewportRange = layoutManager.textViewportLayoutController.viewportRange
        else { return nil }
        let docStart = contentManager.documentRange.location
        // Fragment frames are in layout coordinates: drop the container inset. A jump stops at the full
        // point above its line: a row with less than one point in view is not the top one.
        let clipTop = scrollView.contentView.bounds.origin.y - textView.textContainerOrigin.y + 1
        var found: Int?
        layoutManager.enumerateTextLayoutFragments(from: viewportRange.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > clipTop else {
                return fragment.rangeInElement.endLocation.compare(viewportRange.endLocation) == .orderedAscending
            }
            let start = contentManager.offset(from: docStart, to: fragment.rangeInElement.location)
            let line = fragment.textLineFragments.first { frame.minY + $0.typographicBounds.maxY > clipTop }
            found = start + (line?.characterRange.location ?? 0)
            return false
        }
        if let found, found >= 0 { return found }
        if exact { return nil }
        let offset = contentManager.offset(from: docStart, to: viewportRange.location)
        return offset >= 0 ? offset : nil
    }

    // MARK: - offset → scroll

    /// Write an absolute clip-view Y into a pane, using the route its
    /// backend honours.
    ///
    /// The source pane in the ≤100 KB tier is a `FastEditorScrollView` —
    /// the ScrollKernel. Routing
    /// through it is not just contract compliance: the kernel snaps
    /// `WheelInertiaAnimator` to the new offset for non-wheel sources, and
    /// skipping that would leave the animator's `currentY` stale, so the
    /// reader's next wheel notch in the source pane would jump by the whole
    /// accumulated difference.
    ///
    /// Every other pane (the EditorTextView-backed source and both preview
    /// backends) is a plain `NSScrollView` with no kernel.
    /// `contentView.scroll` is used there rather than a raw
    /// `bounds.origin` write because EditorTextView's viewport-layout
    /// controller keys off it — that is how
    /// `LargeFileEditorView.scrollToFraction` already moves that pane.
    ///
    /// The write is always instant (no animation). The settle delay
    /// provides the "wait until done" UX, and animating would post
    /// `boundsDidChangeNotification`s throughout the animation,
    /// re-triggering sync in the reverse direction and creating a feedback
    /// loop — measured dragging the minimap indefinitely.
    ///
    /// Shared by both sync strategies (extracted from
    /// `SplitScrollSyncController.write` on 2026-08-25) so the anchored and
    /// proportional paths cannot acquire different kernel-routing rules.
    static func writeAbsoluteY(_ offset: CGFloat, to scrollView: NSScrollView) {
        if let kernel = scrollView as? FastEditorScrollView {
            kernel.scrollByAbsolute(toY: offset, source: .programmatic)
            return
        }
        // SCROLL-KERNEL-EXEMPT: split-view sync of a non-kernel pane
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// Scroll `scrollView` so the character at `offset` is at the top of
    /// the viewport. Returns `true` when the pane was actually moved, so
    /// the caller can fall back to proportional sync when a backend
    /// declines (e.g. TextKit 1 with no layout manager in a headless test).
    ///
    /// - Parameter documentView: the pane's document view; determines
    ///   which backend route is taken.
    @discardableResult
    static func scroll(_ scrollView: NSScrollView,
                       documentView: NSView,
                       toOffset offset: Int) -> Bool {
        if let editorView = documentView as? EditorTextView {
            // The large-file source editor owns its scroll geometry: a raw
            // TextKit 2 write would be re-anchored away from the target.
            // Every caller is UI code on the main thread.
            let handled = MainActor.assumeIsolated {
                editorView.stableGeometry?.scroll(toOffset: offset) ?? false
            }
            if handled { return true }
            return scrollTK2(editorView, scrollView: scrollView, toOffset: offset)
        }
        if let textView = documentView as? NSTextView {
            return scrollTK1(textView, scrollView: scrollView, toOffset: offset)
        }
        return false
    }

    /// TextKit 1: lay out from the document start through the target, read
    /// the target's rect, write the pane's clip origin.
    ///
    /// **Why layout must start at 0 and not at the target.** A glyph's Y
    /// position is the sum of the heights of everything above it, so
    /// `boundingRect(forGlyphRange:)` cannot answer correctly unless the
    /// preceding text is laid out. `ensureLayout(forGlyphRange:)` over the
    /// target range *alone* returns whatever partial geometry TextKit has —
    /// measured returning y = 3035 for a glyph actually at y = 3422, i.e.
    /// 387 pt (≈19 lines) too early, which put the follower on "code line 72"
    /// instead of "Charlie Section". That is the original defect resurfacing
    /// through a stale coordinate rather than a wrong mapping, so it is worth
    /// naming precisely.
    ///
    /// **Why this is still bounded, and does not freeze the app.** The
    /// range is `0 ..< target`, never the document: everything below the
    /// reader's position stays unlaid. And this path only ever runs on the
    /// TextKit 1 tier — `SourceViewController.largeFileHighlightThreshold`
    /// (100 K chars) and `PreviewTextBackend.textKit2Threshold` (100 K)
    /// both hand documents above that to EditorTextView, which takes `scrollTK2`
    /// instead. So the worst case here is laying out ≲100 K characters, which
    /// is the same work the pane's own scrollbar already forces. The banned
    /// calls — `ensureLayout(for: textContainer)` and
    /// `glyphRange(for: textContainer)`, which lay out *everything* on a
    /// multi-MB document — still do not appear.
    private static func scrollTK1(_ textView: NSTextView,
                                  scrollView: NSScrollView,
                                  toOffset offset: Int) -> Bool {
        guard let layoutManager = textView.layoutManager,
              let container = textView.textContainer,
              let storage = textView.textStorage,
              storage.length > 0 else { return false }
        let safeOffset = max(0, min(offset, max(0, storage.length - 1)))
        let charRange = NSRange(location: safeOffset, length: 1)
        let glyphRange = layoutManager.glyphRange(forCharacterRange: charRange,
                                                  actualCharacterRange: nil)
        layoutManager.ensureLayout(forGlyphRange: NSRange(location: 0,
                                                         length: NSMaxRange(glyphRange)))
        let rect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)

        // The view is only as high as the text that is laid out, and the clamp below believes that
        // height. One screen more, and a heading far down reaches the top on the first jump.
        // `ensureLayout(forBoundingRect:)` works with estimates and stops too early.
        let bottom = rect.minY + scrollView.contentView.bounds.height
        var next = layoutManager.firstUnlaidGlyphIndex()
        while next < layoutManager.numberOfGlyphs, layoutManager.usedRect(for: container).maxY < bottom {
            layoutManager.ensureLayout(forGlyphRange: NSRange(location: next, length: min(500, layoutManager.numberOfGlyphs - next)))
            let reached = layoutManager.firstUnlaidGlyphIndex()
            guard reached > next else { break }
            next = reached
        }
        textView.sizeToFit()

        // **Verify the write instead of assuming it.** A glyph's Y is only
        // valid for the container width it was measured at, and a write can
        // change that width: scrolling a pane that was not scrollable before
        // makes AppKit show the vertical scroller, which narrows the container
        // and re-wraps every line. Observed in a headless harness at 420 → 403
        // pt, which moved the target offset far enough to show "code line 77"
        // where the driver showed "Charlie Section" — the mapping was right and
        // the coordinate had expired.
        //
        // In the shipping app both panes are laid out with settled scrollers
        // long before sync installs (`enterSplitLayout` runs
        // `layoutSubtreeIfNeeded` and `relayoutAfterUnhide` first), so this
        // second pass is expected to be a no-op there. It is kept because the
        // cost when nothing moved is one `boundingRect` read over an
        // already-laid-out range, and the failure it guards against is silent
        // and indistinguishable from the very defect this file exists to fix.
        // One extra iteration suffices: the scroller appears at most once, so
        // the second pass runs against the settled width.
        writeAbsoluteY(clampedTarget(rect.origin.y, textView, scrollView), to: scrollView)

        let settledRect = layoutManager.boundingRect(forGlyphRange: glyphRange, in: container)
        if abs(settledRect.origin.y - rect.origin.y) > 1 {
            writeAbsoluteY(clampedTarget(settledRect.origin.y, textView, scrollView),
                           to: scrollView)
        }
        return true
    }

    /// The clip origin that puts a glyph at `glyphY` at the top of the
    /// viewport, clamped to the pane's real scrollable range.
    ///
    /// The clamp is honest, not defensive. An `isVerticallyResizable`
    /// NSTextView sizes itself to its text, so its maximum offset positions
    /// the LAST line at the bottom of the viewport — a target inside that
    /// final viewport-worth genuinely cannot be brought to the top. Forcing it
    /// was tried and does not work: `setFrameSize` is undone by the next
    /// layout pass and `sizeToFit` shrinks the frame straight back. Landing at
    /// the document end is the closest the follower can get, and is what the
    /// reader wants when the driver is near its own end.
    private static func clampedTarget(_ glyphY: CGFloat,
                                      _ textView: NSTextView,
                                      _ scrollView: NSScrollView) -> CGFloat {
        let desired = max(0, glyphY + textView.textContainerInset.height)
        let maxScroll = max(0, textView.frame.height - scrollView.contentView.bounds.height)
        return min(desired, maxScroll)
    }

    /// TextKit 2: relocate the viewport to the target, then align the target's
    /// own text segment with the top of the clip view.
    ///
    /// **Two calls, in this order, and no synchronous retry loop.**
    ///
    /// `scrollRangeToVisible` alone is not enough: it has scroll-to-*visible*
    /// semantics, so if the target already lies anywhere inside the
    /// deliberately over-laid viewport it does nothing. Measured live on the
    /// 5 MB fixture, with the anchor table installed (1112 anchors) and the
    /// mapping independently verified correct: the preview stayed ~98 000
    /// characters from the requested content while both panes' scroll
    /// percentages agreed to 0.1 % — the reader's complaint precisely.
    ///
    /// So we follow it with an explicit top-alignment write derived from
    /// `textSegmentFrame`, which is the public TextKit 2 "where is this range"
    /// query and the same one EditorTextView's own `scrollToVisible` uses.
    ///
    /// A synchronous convergence loop around those two calls was implemented,
    /// measured, and **rejected**: TextKit 2 lays out asynchronously, so
    /// re-reading the segment frame immediately after a write races that
    /// layout. The loop made results non-deterministic — the same gesture to
    /// the same position landed within 6 characters on one run and 835 373
    /// characters off on the next — which is strictly worse than a single
    /// predictable write, because an intermittent misalignment is far harder
    /// for the next reader to diagnose than a consistent one.
    ///
    /// Residual error is instead absorbed where the design already has a
    /// mechanism for it: `SplitScrollSyncController` syncs on a 200 ms settle,
    /// so a target in a region TextKit 2 had not yet laid out is corrected by
    /// the next settle rather than by spinning here. `anchorOffsetTolerance`
    /// stops that follow-up from becoming a permanent rewrite loop.
    private static func scrollTK2(_ textView: EditorTextView,
                                  scrollView: NSScrollView,
                                  toOffset offset: Int) -> Bool {
        let length = textView.textLength
        guard length > 0 else { return false }
        let target = max(0, min(offset, max(0, length - 1)))

        // Relocate the viewport anchor and lay out around the target. This is
        // the measured-affordable call (≈40 ms at 58 MB, D-043 audit §B).
        textView.scrollRangeToVisible(NSRange(location: target, length: 1))

        // Put the target's own segment at the top of the clip view.
        guard let y = segmentTop(textView, offset: target) else { return true }

        // **Do NOT clamp against `textView.frame.height` here.** EditorTextView
        // grows its frame lazily as TextKit 2 lays out fragments, so straight
        // after a relocation the frame can still describe the *previous*
        // region — and clamping a legitimate target against that stale, too-small
        // height truncates the write. Measured as an intermittent failure: five
        // of six identical gestures to 75 % landed correctly and the sixth threw
        // the follower to 94.6 %, which is the worst possible shape for this
        // defect because it looks like a fixed bug most of the time.
        //
        // The clamp is also unnecessary: `NSClipView.scroll(to:)` already
        // constrains the origin to the document view's real bounds, so writing
        // an over-large Y is safe and lands at the true end. `max(0, …)` is
        // kept because a negative origin is not something AppKit corrects.
        writeAbsoluteY(max(0, y), to: scrollView)
        return true
    }

    /// Y of the text segment containing `offset`, in the text view's own
    /// coordinate space, or `nil` when TextKit 2 cannot answer yet.
    private static func segmentTop(_ textView: EditorTextView, offset: Int) -> CGFloat? {
        let layoutManager = textView.textKit2LayoutManager
        guard let contentManager = layoutManager.textContentManager,
              let start = contentManager.location(contentManager.documentRange.location,
                                                  offsetBy: offset),
              let end = contentManager.location(start, offsetBy: 1),
              let textRange = NSTextRange(location: start, end: end),
              let frame = layoutManager.textSegmentFrame(in: textRange, type: .standard)
        else { return nil }
        // Layout → view coordinates; the first line keeps the top inset in view.
        return frame.origin.y <= 0.5 ? 0 : frame.origin.y + textView.textContainerOrigin.y
    }
}
