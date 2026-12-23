//
//  PreviewPlace.swift
//  Editorio
//
//  Keeps the reader's place when the preview shows a new version of the same document.
//

import AppKit

@MainActor
struct PreviewPlace {
    final class Box {
        let place: PreviewPlace
        init(_ place: PreviewPlace) { self.place = place }
    }

    private let offset: Int
    private let old: NSString
    /// How far the first line in sight is scrolled out at the top.
    private let hidden: CGFloat

    /// Nil at the top of the document: that place holds by itself.
    init?(of view: NSTextView) {
        guard let scrollView = view.enclosingScrollView, scrollView.contentView.bounds.minY > 0.5, let storage = view.textStorage else { return nil }
        let clip = scrollView.contentView.bounds
        if let large = view as? EditorTextView {
            guard let top = large.stableGeometry?.keptOrTopLineOffset() else { return nil }
            (offset, hidden) = (top, 0)
        } else {
            guard let top = SplitAnchorScroll.topVisibleOffset(in: view, scrollView: scrollView),
                  let line = Self.lineTop(at: top, in: view) else { return nil }
            (offset, hidden) = (top, clip.minY - line)
        }
        old = NSString(string: storage.string)  // the storage changes its own
    }

    func restore(in view: NSTextView) {
        guard let scrollView = view.enclosingScrollView, let storage = view.textStorage, storage.length > 0 else { return }
        if view is EditorTextView, old.isEqual(to: storage.string) { return }  // the same text keeps its height model, and with it the place
        let new = Self.moved(offset, from: old, to: storage.string as NSString)
        if let large = view as? EditorTextView {
            large.stableGeometry?.keepTopLine(at: new)
            return
        }
        SplitAnchorScroll.scroll(scrollView, documentView: view, toOffset: new)
        guard let line = Self.lineTop(at: new, in: view) else { return }
        let end = max(0, view.frame.height - scrollView.contentView.bounds.height)
        SplitAnchorScroll.writeAbsoluteY(min(max(0, line + hidden), end), to: scrollView)
    }

    private static func lineTop(at offset: Int, in view: NSTextView) -> CGFloat? {
        guard let layout = view.layoutManager, let length = view.textStorage?.length, length > 0 else { return nil }
        let glyph = layout.glyphIndexForCharacter(at: min(offset, length - 1))
        return layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil).minY + view.textContainerOrigin.y
    }

    /// Where the text at `offset` of `old` is in `new`.
    nonisolated static func moved(_ offset: Int, from old: NSString, to new: NSString) -> Int {
        let shorter = min(old.length, new.length)
        let block = 4096  // long equal parts at once, the rest by character
        func isSameBlock(_ i: Int, _ j: Int) -> Bool {
            (old.substring(with: NSRange(location: i, length: block)) as NSString)
                .isEqual(to: new.substring(with: NSRange(location: j, length: block)))
        }
        var start = 0
        while start + block <= min(shorter, offset), isSameBlock(start, start) { start += block }
        while start < shorter, start <= offset, old.character(at: start) == new.character(at: start) { start += 1 }
        if offset < start { return offset }
        var end = 0
        while end + block <= min(shorter - start, old.length - offset),
              isSameBlock(old.length - end - block, new.length - end - block) { end += block }
        while end < shorter - start, old.length - end > offset,
              old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        if end > 0, offset >= old.length - end { return offset + new.length - old.length }
        // More than one part changed: the same words nearest to the old place.
        let words = old.substring(with: NSRange(location: offset, length: min(60, old.length - offset)))
        let near = min(offset, new.length)
        let places = [new.range(of: words, options: .literal, range: NSRange(location: near, length: new.length - near)),
                      new.range(of: words, options: [.literal, .backwards], range: NSRange(location: 0, length: near))]
        return places.map(\.location).filter { $0 != NSNotFound }.min { abs($0 - offset) < abs($1 - offset) } ?? near
    }
}
