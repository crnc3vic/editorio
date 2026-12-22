//
//  PreviewImageWidthTracker.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Board #68: preview images are decoded at exactly the pixel width they
//  are shown at (text column × backing scale), so they are crisp on Retina
//  and no larger than needed. This invisible view fills the preview pane,
//  reports that width to `InlineImageDecoder.targetPixelWidth` (the widest
//  open preview wins), and when it changes by more than 10 % (window
//  resize, a move to a screen with another scale) re-decodes the visible
//  document's images, debounced until a live resize ends.
//

import Cocoa

final class PreviewImageWidthTracker: NSView {
    private static let debounce: TimeInterval = 0.3
    /// Last reported pixel width per live tracker (main thread only).
    private static var widths: [ObjectIdentifier: Int] = [:]

    private var pending: DispatchWorkItem?

    /// Pins an invisible, click-through tracker to `container`'s edges.
    static func install(in container: NSView) {
        let tracker = PreviewImageWidthTracker()
        tracker.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(tracker, positioned: .below, relativeTo: nil)
        NSLayoutConstraint.activate([
            tracker.topAnchor.constraint(equalTo: container.topAnchor),
            tracker.bottomAnchor.constraint(equalTo: container.bottomAnchor),
            tracker.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            tracker.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
    }

    deinit {
        let key = ObjectIdentifier(self)
        DispatchQueue.main.async { Self.widths[key] = nil }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func accessibilityIsIgnored() -> Bool { true }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        schedule()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        schedule()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        schedule()
    }

    override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
        schedule()
    }

    /// The width of the text: the images are not wider.
    private var textWidth: CGFloat {
        let fontSize = (superview?.nextResponder as? PreviewViewController)?.shownFontSize ?? PreferencesManager.shared.fontSize
        return ReadingWidth.textWidth(for: bounds.width, fontSize: fontSize)
    }

    func schedule() {
        // The first width is reported at once: images wait for it before decoding.
        if InlineImageDecoder.targetPixelWidth == nil { report(); if InlineImageDecoder.targetPixelWidth != nil { return } }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.report() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.debounce, execute: work)
    }

    private func report() {
        guard let window, !inLiveResize, textWidth > 0 else { return }
        let pixels = Int((textWidth * window.backingScaleFactor).rounded(.up))
        Self.widths[ObjectIdentifier(self)] = pixels
        let widest = Self.widths.values.max() ?? pixels
        // Wider: re-decode now (sharpness). Narrower: only past 23 % (memory), so small drags don't churn.
        if let current = InlineImageDecoder.targetPixelWidth {
            guard widest > current + 2 || widest < current * 77 / 100 else { return }
        }
        InlineImageDecoder.targetPixelWidth = widest
        guard let wc = window.windowController as? DocumentWindowController,
              let doc = wc.workspace.activeDocument ?? (wc.document as? MarkdownDocument) else { return }
        doc.refreshInlineImages(widthChanged: true)
    }
}
