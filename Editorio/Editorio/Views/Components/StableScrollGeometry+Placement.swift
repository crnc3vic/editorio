//
//  StableScrollGeometry+Placement.swift
//  Editorio
//
//  Placement for `StableScrollGeometry`: fraction and character jumps and
//  the document end. Split from `StableScrollGeometry.swift` to keep both
//  inside the ≤300 service budget (CONTRIBUTING.md, "File size limits").
//

import AppKit

extension StableScrollGeometry {
    // MARK: - Placement

    /// Scroll so `fraction` of the model's scrollable range is at the top:
    /// the line the model puts there. False until the model exists.
    func scroll(toFraction fraction: CGFloat) -> Bool {
        if fraction >= 1 { return scrollToDocumentEnd() }  // a line start would stop short of the end
        guard let scrollView, let modelHeight = paddedModelHeight else { return false }
        let maxScroll = max(0, modelHeight - scrollView.contentView.bounds.height)
        guard let target = offset(atY: max(0, min(1, fraction)) * maxScroll) else { return false }
        return scroll(toOffset: target)
    }

    /// Scroll so the line holding UTF-16 `offset` is at the top of the
    /// viewport (or as close as the document end allows). False until the
    /// model exists. `hidden`: how much of that line is above the viewport, in points.
    func scroll(toOffset offset: Int, hidden: CGFloat = 0) -> Bool {
        guard let model, documentHeight != nil else { return false }
        wantsEnd = false
        widthAnchor = nil  // a jump replaces what a width change kept
        place(max(0, min(offset, model.length)), passesLeft: 3, hidden: hidden)
        return true
    }

    /// Show the document's last line at the frame bottom (⌘↓, End, the knob
    /// at the bottom).
    @discardableResult
    func scrollToDocumentEnd() -> Bool {
        guard let textView, documentHeight != nil else { return false }
        pendingTarget = nil
        wantsEnd = true
        widthAnchor = nil
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager, let modelHeight = paddedModelHeight else { return false }
        // Room first: TextKit may place the end past the modelled frame, and
        // AppKit's scroll to it stops at the frame.
        if let estimate = Self.endY(textLayout, content.documentRange) { ensureRoom(for: estimate + 2 * insetY) }
        withPlacing { textView.scrollRangeToVisible(NSRange(location: textView.textLength, length: 0)) }
        if let end = Self.endY(textLayout, content.documentRange) {
            endCorrection = end + 2 * insetY - modelHeight
            applyHeight()
        }
        pinToEnd()
        // Lay the end out now, from the pinned clip: the viewport (what the
        // find bar, the minimap and the ruler read) then names the end at once
        // instead of after the next display cycle, which a busy or headless
        // run can leave pending (macOS 15).
        textLayout.textViewportLayoutController.layoutViewport()
        textView.needsLayout = true
        return true
    }

    /// Put the line holding `offset` at the clip top. TextKit is relocated
    /// onto the character when it is not laid out; the next pass refines the
    /// clip onto the character's laid-out line.
    func place(_ offset: Int, passesLeft: Int, hidden: CGFloat = 0) {
        guard let textView else { return }
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager,
              let location = content.location(content.documentRange.location, offsetBy: offset) else {
            pendingTarget = nil
            return
        }
        let viewport = textLayout.textViewportLayoutController.viewportRange
        let laidOut = viewport.map { $0.contains(location) || $0.endLocation.compare(location) == .orderedSame } ?? false
        if laidOut, let top = Self.segmentTop(textLayout, location) {
            pendingTarget = nil
            Self.trace?("place \(offset) at \(Int(top))")
            setClip(clipY(forLineTop: top, hidden: hidden))
            return
        }
        guard passesLeft > 0 else { pendingTarget = nil; return }
        pendingTarget = (offset, passesLeft - 1, hidden)
        withPlacing {
            textView.scrollRangeToVisible(NSRange(location: offset, length: offset < textView.textLength ? 1 : 0))
        }
        if let top = Self.segmentTop(textLayout, location) {
            Self.trace?("relocated \(offset) to \(Int(top))")
            setClip(clipY(forLineTop: top, hidden: hidden))
        }
        textView.needsLayout = true
    }

    /// Clip y that puts a line (layout top `top`) at the clip top; the first
    /// line keeps the top inset in view.
    func clipY(forLineTop top: CGFloat, hidden: CGFloat = 0) -> CGFloat {
        top + hidden <= 0.5 ? 0 : top + hidden + insetY
    }

    /// Clip top at `y`, the frame grown when TextKit put the text below it.
    func setClip(_ y: CGFloat) {
        guard let scrollView else { return }
        let clip = scrollView.contentView
        ensureRoom(for: y + clip.bounds.height)
        let wanted = max(0, y.rounded(.down))  // never below the line: a read there names the next row
        guard abs(clip.bounds.origin.y - wanted) >= 0.5 else { return }
        withPlacing {
            // SCROLL-KERNEL-EXEMPT: the large-file pane has no scroll kernel
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: wanted))
            scrollView.reflectScrolledClipView(clip)
        }
    }

    /// Keep the clip at the frame bottom.
    func pinToEnd() {
        guard let textView, let scrollView else { return }
        let clip = scrollView.contentView
        let bottom = max(0, textView.frame.height - clip.bounds.height)
        guard abs(clip.bounds.origin.y - bottom) >= 0.5 else { return }
        withPlacing {
            // SCROLL-KERNEL-EXEMPT: the large-file pane has no scroll kernel
            clip.scroll(to: NSPoint(x: clip.bounds.origin.x, y: bottom))
            scrollView.reflectScrolledClipView(clip)
        }
    }

    func withPlacing(_ body: () -> Void) {
        let was = isPlacing
        isPlacing = true
        defer { isPlacing = was }
        body()
    }

    /// Top of the visual line holding the character at `location` (the
    /// character's own segment: a zero-length range at a soft line break can
    /// answer with the row before or after).
    static func segmentTop(_ textLayout: NSTextLayoutManager, _ location: NSTextLocation) -> CGFloat? {
        let next = textLayout.textContentManager?.location(location, offsetBy: 1)
        let range = next.flatMap { NSTextRange(location: location, end: $0) } ?? NSTextRange(location: location)
        var top: CGFloat?
        textLayout.enumerateTextSegments(in: range, type: .standard, options: []) { _, rect, _, _ in
            top = rect.minY
            return false
        }
        return top
    }

    /// The end request met an estimate far below: relocate onto the end
    /// again (each pass brings TextKit's estimate closer, until the end itself
    /// is laid out).
    func showEndAgain() {
        guard let textView else { return }
        withPlacing { textView.scrollRangeToVisible(NSRange(location: textView.textLength, length: 0)) }
        pinToEnd()
        textView.needsLayout = true
    }

    // MARK: - Width changes

    /// The text is about to re-wrap (a new pane width: side by side, window
    /// resize; a new font: zoom): remember the line at the clip top while the
    /// old layout still exists, and put it back at the top once TextKit has
    /// laid the text out again. A reader at the top or the end needs
    /// nothing: those edges hold.
    /// `offset`: a top line read before the change began (`topLineOffset`).
    func keepTopLine(at offset: Int? = nil) {
        if now() - widthChangedAt > 1 { widthAnchor = nil }  // kept by an earlier change, not this one
        if let offset {
            widthAnchor = offset
        } else if widthAnchor == nil, pendingTarget == nil, !wantsEnd {
            widthAnchor = topLineOffset()
        }
        guard widthAnchor != nil else { return }
        widthChangedAt = now()
        DispatchQueue.main.async { [weak self] in self?.restoreWidthAnchor(final: false) }
    }

    /// The offset of the line at the clip top; nil at the top of the document,
    /// and at the frame bottom unless `evenAtBottom` (a zoom: a placement can
    /// leave the frame ending exactly at the clip).
    func topLineOffset(evenAtBottom: Bool = false) -> Int? {
        guard let textView, let scrollView else { return nil }
        let clip = scrollView.contentView.bounds
        guard clip.minY > 0.5, evenAtBottom || clip.maxY < textView.frame.height - 0.5 else { return nil }
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager,
              let fragment = textLayout.textLayoutFragment(for: CGPoint(x: 0, y: clip.minY - insetY + 1)) else { return nil }
        return content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
    }

    /// `topLineOffset`, or the line that a change still under way will put at the top:
    /// until then the layout shows another place.
    func keptOrTopLineOffset() -> Int? {
        if let widthAnchor, isRebuilding || now() - widthChangedAt <= 1 { return widthAnchor }
        return topLineOffset(evenAtBottom: true)
    }

    /// Place the anchored line at the clip top; `final` once the model of the
    /// new wrap is installed (later scrolls are the reader's again).
    func now() -> CFTimeInterval { CACurrentMediaTime() }

    func restoreWidthAnchor(final: Bool) {
        guard let offset = widthAnchor else { return }
        guard let model, documentHeight != nil else { return }  // no row height yet: a later install restores
        if final { widthAnchor = nil }
        place(max(0, min(offset, model.length)), passesLeft: 3)
    }

    /// The reader's position as a 0…1 fraction of the model's scrollable
    /// range: the line at the clip top through the model, plus how far into
    /// that line's paragraph the clip is.
    var readingFraction: CGFloat? {
        guard let textView, let scrollView, let modelHeight = paddedModelHeight else { return nil }
        let clip = scrollView.contentView.bounds
        let layoutTop = clip.minY - insetY
        if clip.minY <= 0.5 { return 0 }
        if clip.maxY >= textView.frame.height - 0.5 { return 1 }
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager,
              let fragment = textLayout.textLayoutFragment(for: CGPoint(x: 0, y: max(0, layoutTop))),
              let lineY = y(forOffset: content.offset(from: content.documentRange.location,
                                                      to: fragment.rangeInElement.location))
        else { return nil }
        let into = max(0, min(layoutTop - fragment.layoutFragmentFrame.minY, fragment.layoutFragmentFrame.height))
        let maxScroll = max(1, modelHeight - clip.height)
        return max(0, min(1, (lineY + into) / maxScroll))
    }
}
