//
//  LargeFileEditorView+ScrollGeometry.swift
//  Editorio
//
//  Document height and fraction scrolling for the TextKit 2 editor, read
//  from `StableScrollGeometry` so the minimap, the scroller and the text
//  view's frame share one stable coordinate system (2026-10-21 scroll fix).
//

import AppKit

extension LargeFileEditorView {
    /// The document height every scroll consumer uses: the wrap-aware model
    /// once built (it is also the text view's frame height), else a
    /// line-count estimate so the minimap is scrollable from the first frame
    /// on a huge file (2026-05-21 regression). Never below the viewport.
    var stableDocumentHeight: CGFloat {
        let visibleHeight = editorScrollView.contentView.bounds.height
        if let modelled = scrollGeometry?.documentHeight {
            return max(modelled, visibleHeight)
        }
        let estimated = CGFloat(documentLineCount) * (editorView.font?.pointSize ?? 13) * 1.2
        return max(editorView.frame.height, estimated, visibleHeight)
    }

    var restingClipX: CGFloat { editorScrollView.restingClipX }

    /// Scroll so `fraction` of the scrollable range is at the top of the
    /// viewport. With the model built, the fraction is turned into the line
    /// the model puts there and placed exactly (`StableScrollGeometry`'s
    /// two-phase scroll); before that, the clip view moves and TextKit 2 lays
    /// out whatever it estimates for the destination.
    func scrollToFraction(_ fraction: CGFloat) {
        let clamped = max(0, min(1, fraction))
        let visibleHeight = editorScrollView.contentView.bounds.height
        let maxScroll = max(0, stableDocumentHeight - visibleHeight)
        let targetY = clamped * maxScroll
        if let geometry = scrollGeometry, geometry.scroll(toFraction: clamped) {
            notifyScrollChange()
            return
        }
        // SCROLL-KERNEL-EXEMPT: the large-file editor pane has no scroll kernel
        editorScrollView.contentView.scroll(to: NSPoint(x: restingClipX, y: targetY))
        editorScrollView.reflectScrolledClipView(editorScrollView.contentView)
        notifyScrollChange()
    }

    /// Notifies the scroll callback with current viewport fractions.
    func notifyScrollChange() {
        guard let onScrollChange = onScrollChange else { return }
        let visibleRect = editorScrollView.contentView.bounds
        // The stable height, never TextKit 2's swinging estimate.
        let documentHeight = stableDocumentHeight
        guard documentHeight > 0 else { return }

        let maxScrollY = max(1, documentHeight - visibleRect.height)
        // The reader's position through the model: TextKit's own coordinates
        // drift from the model's by a few per cent across a large document.
        let startFraction = scrollGeometry?.readingFraction ?? min(1.0, visibleRect.origin.y / maxScrollY)
        let heightFraction = visibleRect.height / documentHeight
        onScrollChange(startFraction, heightFraction)
    }
}

extension NSScrollView {
    /// The clip's x origin with the first column at the gutter edge. Where
    /// the line-number ruler lies over the clip (macOS 15 and later), the clip
    /// rests at minus the overlap; x = 0 hides that much text under the gutter.
    var restingClipX: CGFloat {
        guard rulersVisible, let ruler = verticalRulerView, !ruler.isHidden else { return 0 }
        return min(0, contentView.frame.minX - ruler.frame.maxX)
    }
}
