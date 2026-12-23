//
//  MinimapTopLine.swift
//  Editorio
//
//  The line of text at the top of an editor, from its real layout. The height of a text view is an
//  estimate until all its text is laid out, and so is a scroll fraction; the line on screen is exact.
//

import AppKit

@MainActor
enum MinimapTopLine {
    struct Line {
        /// UTF-16 offset of the first character of the visual line.
        let offset: Int
        /// The part of the line that is scrolled away, from 0 to 1.
        let hidden: CGFloat
    }

    /// Nil while the editor has no laid-out text there: right after a jump.
    static func read(_ textView: NSTextView, clip: NSRect) -> Line? {
        let y = max(0, clip.minY - textView.textContainerOrigin.y)
        if let editor = textView as? EditorTextView {
            return editor.stableGeometry?.hasLeftTheReader(clip: clip) == true ? nil : read(editor, y)
        }
        guard let layout = textView.layoutManager, let container = textView.textContainer, layout.numberOfGlyphs > 0 else { return nil }
        let glyph = layout.glyphIndex(for: NSPoint(x: 0, y: y), in: container)
        var glyphs = NSRange()
        let rect = layout.lineFragmentRect(forGlyphAt: min(glyph, layout.numberOfGlyphs - 1), effectiveRange: &glyphs)
        guard rect.height > 0 else { return nil }
        return Line(offset: layout.characterIndexForGlyph(at: glyphs.location), hidden: share(y - rect.minY, rect.height))
    }

    /// The last line is at the bottom. The end of the view alone does not say so: after a jump the view
    /// can end at the clip, with more text to come.
    static func isAtEnd(_ textView: NSTextView, clip: NSRect) -> Bool {
        guard clip.minY > 0, clip.maxY >= textView.frame.height - 0.5 else { return false }
        if let editor = textView as? EditorTextView {
            let layout = editor.textKit2LayoutManager
            guard let end = layout.textContentManager?.documentRange.endLocation,
                  let shown = layout.textViewportLayoutController.viewportRange?.endLocation else { return false }
            return shown.compare(end) != .orderedAscending
        }
        return textView.layoutManager.map { $0.firstUnlaidGlyphIndex() >= $0.numberOfGlyphs } ?? false
    }

    /// Where to put the clip so that a part of the line at `offset` is scrolled away. TextKit 1 only.
    static func clipY(offset: Int, hidden: CGFloat, in textView: NSTextView) -> CGFloat? {
        guard let layout = textView.layoutManager, layout.numberOfGlyphs > 0 else { return nil }
        let glyph = min(layout.glyphIndexForCharacter(at: offset), layout.numberOfGlyphs - 1)
        layout.ensureLayout(forGlyphRange: NSRange(location: glyph, length: 1))
        let rect = layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return rect.minY + hidden * rect.height + textView.textContainerOrigin.y
    }

    private static func read(_ editor: EditorTextView, _ y: CGFloat) -> Line? {
        let layout = editor.textKit2LayoutManager
        guard let content = layout.textContentManager,
              let viewport = layout.textViewportLayoutController.viewportRange else { return nil }
        var found: Line?
        layout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame
            guard frame.maxY > y else {
                return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
            }
            let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
            guard let line = fragment.textLineFragments.first(where: { frame.minY + $0.typographicBounds.maxY > y }) else { return false }
            let bounds = line.typographicBounds
            // Text far below the top: the viewport is not there yet.
            guard frame.minY + bounds.minY <= y + bounds.height else { return false }
            found = Line(offset: start + line.characterRange.location, hidden: share(y - frame.minY - bounds.minY, bounds.height))
            return false
        }
        return found
    }

    private static func share(_ part: CGFloat, _ height: CGFloat) -> CGFloat { max(0, min(1, part / height)) }
}
