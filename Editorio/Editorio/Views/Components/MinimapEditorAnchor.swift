//
//  MinimapEditorAnchor.swift
//  Editorio
//
//  Ties `EditorMinimapView` to the source editor's real lines. Both editor
//  tiers lay text out lazily (TextKit 1 non-contiguous layout, the large-file
//  EditorTextView), so their document height, and with it the scroll fraction, is
//  an estimate: on a 20k-line file the slider sat ~128 lines away from the
//  text on screen (RC sweep 7b48d3d, row 2). The editor's first visible
//  character is exact, so the minimap maps that offset to a line in its own
//  text. Preview mode has no source lines and keeps the fraction path.
//

import AppKit

enum MinimapEditorAnchor {
    struct Viewport: Equatable {
        /// UTF-16 offset of the first visible character; nil while the editor
        /// has no laid-out line at its top (right after a jump). The TextKit 2
        /// fallback offset sat ~200 lines above the visible top (RC sweep
        /// dfbc18e, row 2), so the minimap waits for the exact line instead.
        let topOffset: Int?
        let visibleLines: Int
        /// The top line in a memory-mapped file, where the editor holds only a part of it.
        var topFileLine: Int?
    }

    /// Wires drag-to-scroll and line tracking. `source` returns nil while the
    /// preview is the scrolled pane.
    static func attach(_ minimap: EditorMinimapView,
                       source: @escaping () -> SourceViewController?,
                       preview: @escaping () -> PreviewViewController? = { nil }) {
        minimap.onScroll = { fraction in
            if let controller = source() {
                SplitPane.scrollSource(of: controller, toFraction: fraction)
            } else {
                SplitPane.preview(of: preview())?.scroll(toFraction: fraction)
            }
        }
        minimap.editorViewport = { viewport(of: source()) }
        minimap.onScrollToOffset = { offset in
            guard let pane = SplitPane.source(of: source()) else { return }
            SplitAnchorScroll.scroll(pane.scrollView, documentView: pane.documentView, toOffset: offset)
        }
        minimap.onScrollToFileLine = { source()?.scrollMappedFile(toLine: $0) }
    }

    static func viewport(of source: SourceViewController?) -> Viewport? {
        guard let source, let pane = SplitPane.source(of: source) else { return nil }
        let top = SplitAnchorScroll.topVisibleOffset(in: pane.documentView, scrollView: pane.scrollView, exact: true)
        let rows = pane.scrollView.contentView.bounds.height / rowHeight(fontSize: source.currentEditorFontSize())
        return Viewport(topOffset: top, visibleLines: max(1, Int(rows)), topFileLine: source.topMappedLine(atOffset: top))
    }

    private static var cachedRowHeight: (size: CGFloat, height: CGFloat) = (0, 1)

    /// Editor row height for a font size, cached: this runs on every scroll tick.
    private static func rowHeight(fontSize: CGFloat) -> CGFloat {
        if cachedRowHeight.size != fontSize {
            let font = EditorFontProvider.editorFont(size: fontSize, weight: .regular)
            cachedRowHeight = (fontSize, max(1, ceil(NSLayoutManager().defaultLineHeight(for: font))))
        }
        return cachedRowHeight.height
    }

    // MARK: - Offset ↔ line in the minimap's text

    /// Line-exact scroll and viewport fractions for `lineCount` lines, or nil
    /// when the viewport has no exact top.
    static func fractions(for viewport: Viewport, in text: String, lineStarts: [Int],
                          lineCount: Int) -> (scroll: CGFloat, viewport: CGFloat)? {
        guard let top = viewport.topFileLine ?? viewport.topOffset.flatMap({
            line(forUTF16Offset: $0, in: text, lineStarts: lineStarts)
        }) else { return nil }
        let visible = min(lineCount, viewport.visibleLines)
        let scroll = visible < lineCount ? min(1, CGFloat(top) / CGFloat(lineCount - visible)) : 0
        return (scroll, CGFloat(visible) / CGFloat(lineCount))
    }

    /// 0-based line holding UTF-16 `offset`. `lineStarts` are UTF-8 byte offsets.
    static func line(forUTF16Offset offset: Int, in text: String, lineStarts: [Int]) -> Int? {
        let utf16 = text.utf16
        guard offset >= 0, !lineStarts.isEmpty,
              let index = utf16.index(utf16.startIndex, offsetBy: offset, limitedBy: utf16.endIndex)
        else { return nil }
        let byte = text.utf8.distance(from: text.utf8.startIndex, to: index)
        var low = 0, high = lineStarts.count - 1
        while low < high {
            let mid = (low + high + 1) / 2
            if lineStarts[mid] <= byte { low = mid } else { high = mid - 1 }
        }
        return low
    }

    /// UTF-16 offset of the start of `line`.
    static func utf16Offset(ofLine line: Int, in text: String, lineStarts: [Int]) -> Int? {
        guard lineStarts.indices.contains(line),
              let index = text.utf8.index(text.utf8.startIndex, offsetBy: lineStarts[line],
                                          limitedBy: text.utf8.endIndex)
        else { return nil }
        return text.utf16.distance(from: text.utf16.startIndex, to: index)
    }
}
