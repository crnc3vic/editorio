//
//  MinimapScrollObserver.swift
//  Editorio
//
//  Tells a minimap that its pane has moved or changed its size.
//

import AppKit

@MainActor
final class MinimapScrollObserver: NSObject {
    var onChange: (() -> Void)?
    private weak var clip: NSClipView?

    /// The pane to follow. The previous one is left alone.
    func observe(_ scrollView: NSScrollView?) {
        guard scrollView?.contentView !== clip else { return }
        let center = NotificationCenter.default
        center.removeObserver(self)
        clip = scrollView?.contentView
        guard let clip else { return }
        clip.postsBoundsChangedNotifications = true
        clip.postsFrameChangedNotifications = true
        // SCROLL-OBSERVER-ALLOWED: minimap-viewport
        center.addObserver(self, selector: #selector(changed), name: NSView.boundsDidChangeNotification, object: clip)
        center.addObserver(self, selector: #selector(changed), name: NSView.frameDidChangeNotification, object: clip)
    }

    @objc private func changed() { onChange?() }
}
