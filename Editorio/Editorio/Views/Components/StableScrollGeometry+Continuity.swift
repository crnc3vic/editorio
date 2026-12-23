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
        wheelTurns &+= 1
        wheelStep = (wheelStep ?? 0) + lastMove
        lastMove = 0
        gaveUpAtTop = false
    }

    /// The clip goes to a place on purpose: what the wheel did before counts no more.
    func forgetPlace() {
        readerPlace = nil
        wheelStep = nil
        lastMove = 0
    }

    /// Called after each layout pass. True when the text had left the reader and was put back.
    func keptPlace(clip: NSRect, hasText: Bool) -> Bool {
        let last = readerPlace, step = stepSincePlace(clip)
        forgetPlace()
        guard let modelHeight = paddedModelHeight, pendingTarget == nil, !wantsEnd, widthAnchor == nil else { return false }
        var actual = hasText ? modelYAtTop(of: clip) : nil
        if hasText, actual == nil {  // the clip moved on after the pass
            withPlacing { textView?.textKit2LayoutManager.textViewportLayoutController.layoutViewport() }
            actual = modelYAtTop(of: clip)
        }
        // The clip is at the top, but TextKit still has later text there. The reader cannot scroll up
        // from here, and TextKit can swap in the first line at any pass.
        let isFalseTop = isAtFalseTop(actual, clip)
        if !isFalseTop { gaveUpAtTop = false }
        // Something else moved the clip (an arrow key, a search hit, AppKit): the text there is right,
        // and no text there means that the move went past the end.
        guard let before = last?.modelY, let step, !isRebuilding || actual == nil else {
            guard let actual else { return isBelowTheEnd(clip) && scrollToDocumentEnd() }
            if isFalseTop {
                guard !isPlacing, !gaveUpAtTop else { return false }  // a placement in progress looks for itself
                putBack(0, at: 0, tolerance: Self.tolerance * clip.height)
                return true
            }
            readerPlace = (actual, clip.minY, 0)
            return false
        }
        let owed = last?.owed ?? 0, bottom = modelHeight - clip.height
        let expected = max(0, min(before + step, bottom))
        // Less far than the wheel went is right too: a picture is one row in the model, however high.
        // Or TextKit still shows the text from before the step, and a later pass brings the rest.
        let far = max(0, min(before + step + owed, bottom))
        let tolerance = Self.tolerance * clip.height
        let near = (min(before, expected, far) - tolerance)...(max(before, expected, far) + tolerance)
        if let actual, near.contains(actual), !isFalseTop {
            let most = max(abs(step), abs(owed))  // one step at most: the way over a picture does not add up
            readerPlace = (actual, clip.minY, max(-most, min(far - actual, most)))
            return false
        }
        Self.trace?("lost: at \(Int(actual ?? -1)), expected \(Int(expected))")
        if expected >= modelHeight - clip.height { return scrollToDocumentEnd() }
        // At a false top the text on show is the reader's: it only has to come down from the edge.
        let goal = isFalseTop ? actual.flatMap { near.contains($0) ? $0 : nil } ?? expected : expected
        guard let target = offset(inRowAtY: goal) else { return false }
        putBack(target, at: goal, tolerance: tolerance)
        return true
    }

    /// How far from the reader's place a text can be and still be theirs, in screens.
    private static let tolerance: CGFloat = 1.5

    /// How far the clip has moved from the reader's place. Without a wheel only a short way counts: AppKit
    /// moves the clip a little to hold the text; nil for a longer one, which somebody asked for.
    private func stepSincePlace(_ clip: NSRect) -> CGFloat? {
        if let wheelStep { return wheelStep }
        guard let last = readerPlace else { return nil }
        let moved = clip.minY - last.clipY
        return abs(moved) <= 2 * clip.height ? moved : nil
    }

    /// TextKit has just laid out a text that is far from the reader's, and the check after this pass
    /// (`keptPlace`) will put theirs back. Who draws in between must not follow it.
    func hasLeftTheReader(clip: NSRect) -> Bool {
        guard let last = readerPlace, pendingTarget == nil, !wantsEnd, widthAnchor == nil, !isRebuilding,
              let moved = stepSincePlace(clip),
              let modelHeight = paddedModelHeight, let actual = modelYAtTop(of: clip) else { return false }
        let limit = Self.tolerance * clip.height
        let places = [last.modelY, last.modelY + moved, last.modelY + moved + last.owed].map { max(0, min($0, modelHeight - clip.height)) }
        return actual < places.min()! - limit || actual > places.max()! + limit
    }

    private func isAtFalseTop(_ modelY: CGFloat?, _ clip: NSRect) -> Bool {
        clip.minY < 0.5 && (modelY ?? 0) > insetY + 0.5
    }

    /// No text at the clip can also mean text that is not laid out yet (new content, a new picture).
    private func isBelowTheEnd(_ clip: NSRect) -> Bool {
        guard let layout = textView?.textKit2LayoutManager, let document = layout.textContentManager?.documentRange,
              let end = Self.endY(layout, document) else { return false }
        return clip.minY > end + insetY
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
            guard let top = modelYAtTop(of: clip), abs(top - expected) <= tolerance, !isAtFalseTop(top, clip) else { continue }
            pendingTarget = nil
            readerPlace = (top, clip.minY, 0)
            // The way there can have stretched the frame far past the end.
            endCorrection = max(correction, clip.minY - top, clip.maxY - modelHeight)
            applyHeight()
            return
        }
        // No luck: keep the text that is there (another try at each pass would never end).
        (readerPlace, pendingTarget) = (nil, nil)
        let clip = scrollView.contentView.bounds, top = modelYAtTop(of: clip)
        gaveUpAtTop = isAtFalseTop(top, clip)
        if top == nil { scrollToDocumentEnd() }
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
