//
//  StableScrollGeometry+Continuity.swift
//  Editorio
//
//  Keeps the reader's place while they scroll by wheel or trackpad.
//
//  TextKit 2 forgets the layout of text that was scrolled past and estimates
//  it again later. At that moment the text moves under a clip that did not:
//  the reader sees text from 40 screens earlier, is thrown to the end, or
//  looks at an empty page below the last line. The model knows how far one
//  wheel step goes, so a text that is far from there is put back.
//

import AppKit

extension StableScrollGeometry {
    /// A wheel or trackpad moved the clip. AppKit moves it too, to hold the text still while
    /// TextKit's estimates change: that is no step of the reader.
    func noteWheel() {
        wheelStep = (wheelStep ?? 0) + lastMove
        lastMove = 0
    }

    /// The model's y of the text at the clip top, the way into its paragraph included. It reads the
    /// laid-out viewport: a question for a point can make TextKit estimate again.
    func modelYAtTop(of clip: NSRect) -> CGFloat? {
        guard let textView, let model else { return nil }
        let layoutTop = max(0, clip.minY - insetY)
        let textLayout = textView.textKit2LayoutManager
        guard let content = textLayout.textContentManager,
              let viewport = textLayout.textViewportLayoutController.viewportRange else { return nil }
        var top: CGFloat?
        textLayout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > layoutTop else {
                return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
            }
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            let end = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.endLocation)
            // A picture is one row in the model, however high it is.
            let below = end >= model.length ? model.totalRows : model.rowsBefore(offset: end)
            let rows = max(1, below - model.rowsBefore(offset: start))
            let into = max(0, min(layoutTop - frame.minY, CGFloat(rows) * rowHeight))
            top = y(forOffset: start).map { $0 + into }
            return false
        }
        return top
    }

    /// The clip goes to a place on purpose: what the wheel did before counts no more.
    func forgetPlace() {
        readerPlace = nil
        wheelStep = nil
        lastMove = 0
    }

    /// Called after each layout pass. True when the text had left the reader and was put back.
    func keptPlace(clip: NSRect, hasText: Bool) -> Bool {
        let step = wheelStep, last = readerPlace
        forgetPlace()
        guard let modelHeight = paddedModelHeight, pendingTarget == nil, !wantsEnd, widthAnchor == nil else { return false }
        var actual = hasText ? modelYAtTop(of: clip) : nil
        if hasText, actual == nil {  // the clip moved on after the pass
            withPlacing { textView?.textKit2LayoutManager.textViewportLayoutController.layoutViewport() }
            actual = modelYAtTop(of: clip)
        }
        // Something else moved the clip (an arrow key, a search hit, AppKit): the text there is right,
        // and no text there means that the move went past the end.
        let isStill = last.map { abs($0.clipY - clip.minY) < 0.5 } ?? false
        guard let before = last?.modelY, step != nil || isStill, !isRebuilding || actual == nil else {
            guard let actual else { return scrollToDocumentEnd() }
            readerPlace = (actual, clip.minY)
            return false
        }
        let expected = max(0, min(before + (step ?? 0), modelHeight - clip.height))
        // Less far than the wheel went is right too: a picture is one row in the model, however high.
        let tolerance = 1.5 * clip.height
        let near = (min(before, expected) - tolerance)...(max(before, expected) + tolerance)
        if let actual, near.contains(actual) {
            readerPlace = (actual, clip.minY)
            return false
        }
        Self.trace?("lost: at \(Int(actual ?? -1)), expected \(Int(expected))")
        if expected >= modelHeight - clip.height { return scrollToDocumentEnd() }
        guard let target = offset(inRowAtY: expected) else { return false }
        putBack(target, at: expected, tolerance: tolerance)
        return true
    }

    /// Puts the character at the clip top before the next frame is drawn. TextKit comes closer with
    /// each pass, and AppKit moves the clip in between.
    private func putBack(_ target: Int, at expected: CGFloat, tolerance: CGFloat) {
        guard let textView, let scrollView, let modelHeight = paddedModelHeight else { return }
        let correction = endCorrection
        for _ in 0..<5 {
            pendingTarget = nil
            place(target, passesLeft: 3)
            withPlacing { textView.textKit2LayoutManager.textViewportLayoutController.layoutViewport() }
            let clip = scrollView.contentView.bounds
            guard let top = modelYAtTop(of: clip), abs(top - expected) <= tolerance else { continue }
            pendingTarget = nil
            readerPlace = (top, clip.minY)
            // The way there can have stretched the frame far past the end.
            endCorrection = max(correction, clip.minY - top, clip.maxY - modelHeight)
            applyHeight()
            return
        }
        // No luck: keep the text that is there (another try at each pass would never end).
        readerPlace = nil
        if modelYAtTop(of: scrollView.contentView.bounds) == nil { scrollToDocumentEnd() }
    }

    /// The character that starts the visual row at `y`: in a very long line, far from the line's start.
    private func offset(inRowAtY y: CGFloat) -> Int? {
        guard let model, let start = offset(atY: y) else { return nil }
        let row = max(0, Int((y - insetY) / rowHeight)) - model.rowsBefore(offset: start)
        return min(start + row * model.columns, model.length)
    }

    /// More text follows below: the frame reaches as far as the model says, before the reader gets
    /// to its edge. TextKit's own estimate can be a third too high, and the frame would fall back.
    func growAhead(clip: NSRect) {
        guard let height = documentHeight, let modelHeight = paddedModelHeight,
              clip.maxY > height - 10 * clip.height, let top = modelYAtTop(of: clip) else { return }
        ensureRoom(for: max(clip.minY + modelHeight - top, clip.maxY + clip.height))
    }
}
