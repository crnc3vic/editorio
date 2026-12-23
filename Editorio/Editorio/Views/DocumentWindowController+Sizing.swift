//
//  DocumentWindowController+Sizing.swift
//  Editorio
//
//  Window size rules: the default and minimum size (moved out of
//  `DocumentWindowController.swift`, over its size budget), and the frame
//  kept across fullscreen.
//

import AppKit

extension DocumentWindowController {
    /// Title bar, sidebar, menus and sheets are light or dark with the theme, whatever the system uses.
    func followThemeAppearance() {
        window?.appearance = NSAppearance(named: ThemeManager.shared.currentTheme.backgroundColor.isDark ? .darkAqua : .aqua)
    }

    /// Puts the window where the last one was, or in the middle of the screen
    /// when that place is too small or its title bar is on no screen now.
    func placeWindow(_ window: NSWindow) {
        if let saved = WindowStateManager.shared.restoreWindowFrame(),
           saved.width >= Self.minimumWidth, saved.height >= Self.minimumHeight,
           NSScreen.screens.contains(where: {
               let titleBar = NSRect(x: saved.minX, y: saved.maxY - 28, width: saved.width, height: 28)
               let seen = $0.visibleFrame.intersection(titleBar)
               return seen.width >= 100 && seen.height >= 14
           }) {
            window.setFrame(saved, display: true)
        } else {
            window.setContentSize(Self.defaultWindowSize())
            window.center()
        }
    }

    /// Checks the current window frame against our minimum requirements and expands
    /// to the default size (centred on screen) if either dimension is too small.
    func enforceMinimumWindowSize() {
        guard let window = window else { return }
        
        if window.frame.width < Self.minimumWidth || window.frame.height < Self.minimumHeight {
            let defaultSize = Self.defaultWindowSize()
            
            var newFrame = window.frame
            newFrame.size = defaultSize
            
            // Re-centre on the visible screen area
            if let visibleFrame = NSScreen.main?.visibleFrame {
                newFrame.origin.x = visibleFrame.origin.x + (visibleFrame.width - defaultSize.width) / 2
                newFrame.origin.y = visibleFrame.origin.y + (visibleFrame.height - defaultSize.height) / 2
            }
            
            window.setFrame(newFrame, display: true, animate: false)
        }
    }
    
    
    /// Computes a sensible default window size based on content-driven dimensions.
    /// Width: 55% of screen, clamped to [820, 1100] — driven by content max-width (720pt) + margins (96pt).
    /// Height: 80% of screen, clamped to [640, 1000] — generous vertical reading space, capped on large displays.
    static func defaultWindowSize() -> NSSize {
        if let visibleFrame = NSScreen.main?.visibleFrame {
            // Width: 55% of screen, clamped to [820, 1100]
            // Driven by content max-width (720pt) + margins (96pt)
            let rawWidth  = visibleFrame.width * 0.55
            let width     = min(max(rawWidth, 820), 1100)
            
            // Height: 80% of screen, clamped to [640, 1000]
            // Generous vertical space for reading; capped on large displays
            let rawHeight = visibleFrame.height * 0.80
            let height    = min(max(rawHeight, 640), 1000)
            
            return NSSize(width: width, height: height)
        }
        return NSSize(width: 820, height: 640)
    }
}

/// Keeps the window's frame for the next launch, at each change: the system can
/// end the app without a word (`NSSupportsSuddenTermination`), and ⌘Q closes no window.
///
/// Also puts the window back at the frame it had before fullscreen. Leaving
/// fullscreen, AppKit brought it back at its minimum size, 730×300, instead
/// (RC sweeps 7f4ec80, 141dffe, caed9b6; D-FSRESTORE).
final class FullScreenFrameKeeper: NSObject {
    private weak var window: NSWindow?
    private var frameBefore: NSRect?
    private static var key: UInt8 = 0

    /// One keeper per window, alive as long as the window.
    static func attach(to window: NSWindow) {
        let keeper = FullScreenFrameKeeper()
        keeper.window = window
        objc_setAssociatedObject(window, &key, keeper, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        let center = NotificationCenter.default
        center.addObserver(keeper, selector: #selector(willEnter), name: NSWindow.willEnterFullScreenNotification, object: window)
        center.addObserver(keeper, selector: #selector(didExit), name: NSWindow.didExitFullScreenNotification, object: window)
        for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
            center.addObserver(keeper, selector: #selector(frameChanged), name: name, object: window)
        }
    }

    @objc private func frameChanged(_ note: Notification) {
        guard let window, window.isVisible, frameBefore == nil, !window.styleMask.contains(.fullScreen) else { return }
        WindowStateManager.shared.saveWindowFrame(window.frame)
    }

    @objc private func willEnter(_ note: Notification) { frameBefore = window?.frame }

    @objc private func didExit(_ note: Notification) {
        guard let window, let frame = frameBefore else { return }
        frameBefore = nil
        if window.frame.size != frame.size { window.setFrame(frame, display: true) }
    }
}
