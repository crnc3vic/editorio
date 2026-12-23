//
//  PreviewViewController+Zoom.swift
//  Editorio
//
//  ⌘=, ⌘- and ⌘0 in the preview.
//

import Cocoa

extension PreviewViewController {
    
    func zoomIn() {
        setZoom(zoomLevel + zoomStep)
    }
    
    func zoomOut() {
        setZoom(zoomLevel - zoomStep)
    }
    
    func resetZoom() {
        setZoom(1.0)
    }
    
    func setZoom(_ newZoom: CGFloat) {
        let clampedZoom = max(minZoom, min(maxZoom, newZoom))
        guard clampedZoom != zoomLevel else { return }
        
        zoomLevel = clampedZoom
        if let geometry = largePreviewTextView?.stableGeometry {  // the new margins already move the text
            geometry.keepTopLine(at: geometry.keptOrTopLineOffset())
        }
        updateMargins()
        
        // Re-apply zoom to cached unzoomed content
        if let unzoomed = unzoomedContent, let large = largePreviewTextView {
            // The shown (large-file) preview, not the hidden small-file text view
            // (zooming that one laid out the whole document: 3–14 s per key).
            PreviewZoom.reload(large, with: unzoomed, at: clampedZoom) { [weak self] in
                self?.unzoomedContent === unzoomed && self?.zoomLevel == clampedZoom
            }
        } else if let unzoomed = unzoomedContent {
            let zoomedContent = applyZoom(to: unzoomed)
            
            // Preserve scroll position relative to content
            let scrollRatio = scrollView.contentView.bounds.origin.y / max(1, textView.frame.height - scrollView.contentView.bounds.height)
            
            textView.textStorage?.beginEditing()
            textView.textStorage?.setAttributedString(zoomedContent)
            textView.textStorage?.endEditing()
            
            // Restore scroll position
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let newMaxScroll = max(0, self.textView.frame.height - self.scrollView.contentView.bounds.height)
                let newScrollY = scrollRatio * newMaxScroll
                // SCROLL-KERNEL-EXEMPT: preview text view, not the source editor's kernel scroll view
                self.scrollView.contentView.bounds.origin.y = newScrollY
            }
        }
        
        NotificationCenter.default.post(name: .zoomLevelDidChange, object: self, userInfo: ["zoomLevel": zoomLevel])
    }
}
