//
//  PreviewViewController+InlineImages.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Board #68. With non-contiguous layout the preview's height is an
//  estimate until text is laid out, and the estimate knows nothing of
//  image heights: a short README with a tall screenshot reported ~700 pt
//  instead of ~10,900 pt, so the minimap's viewport box stayed full-height
//  until the first scroll. When the set of images in a TextKit 1 render
//  changes (not on every keystroke), lay out up to the last image once,
//  measured at 1.4 ms (2 K chars) to 22 ms (47 K chars), capped at 50 K.
//

import Cocoa

extension PreviewViewController {
    /// A scroll, and a change of the document's height, move the text away from under the pointer.
    func hideHoverOnScroll(clip: NSClipView, document: NSView) {
        document.postsFrameChangedNotifications = true
        for (name, object) in [(NSView.boundsDidChangeNotification, clip), (NSView.frameDidChangeNotification, document)] {
            NotificationCenter.default.addObserver(self, selector: #selector(scrollViewDidScroll), name: name, object: object)
        }
    }

    /// Lays out up to the last image when the shown images changed.
    func settleImageLayout(in content: NSAttributedString) {
        var signature = 0, lastImageEnd = 0
        content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: content.length)) { value, range, _ in
            guard let image = value as? InlineImageAttachment else { return }
            signature = signature &* 31 &+ Int(image.fittedBounds(lineWidth: .greatestFiniteMagnitude).height)
            lastImageEnd = NSMaxRange(range)
        }
        guard signature != settledImageSignature else { return }
        settledImageSignature = signature
        guard lastImageEnd > 0, lastImageEnd <= 50_000, let layoutManager = textView.layoutManager else { return }
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: lastImageEnd))
    }

    /// A render published by an image refresh is shown even when it reads the
    /// same as the one shown (a re-decode at a new width), and the reader is put
    /// back where they were once the swap has settled. Consumes the mark.
    func redisplaysImages(_ content: NSAttributedString) -> Bool {
        guard InlineImages.takeRepublished(content) else { return false }
        guard let scroll = largePreviewScrollView ?? textView.enclosingScrollView else { return true }
        let origin = scroll.contentView.bounds.origin
        DispatchQueue.main.async { [weak scroll] in
            guard let scroll else { return }
            scroll.contentView.scroll(to: origin)  // SCROLL-KERNEL-EXEMPT: restores the reader's place after an image swap
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        return true
    }

    /// The shown document decodes a render's pending images (hidden tabs never do).
    func decodeImagesIfPending(in content: NSAttributedString) {
        guard InlineImages.hasPendingImages(content),
              let wc = view.window?.windowController as? DocumentWindowController,
              let document = wc.workspace.activeDocument ?? (wc.document as? MarkdownDocument) else { return }
        document.refreshInlineImages()
    }
}
