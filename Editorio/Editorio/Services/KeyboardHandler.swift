//
//  KeyboardHandler.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Centralizes keyboard shortcut handling for Editorio.
/// Supports both standard and vim-style navigation.
class KeyboardHandler {
    
    // MARK: - Properties
    
    private weak var windowController: DocumentWindowController?
    
    // MARK: - Initialization
    
    init(windowController: DocumentWindowController) {
        self.windowController = windowController
    }
    
    // MARK: - Key Handling
    
    /// Handles a key down event. Returns true if the event was handled.
    func handleKeyDown(_ event: NSEvent) -> Bool {
        // Get the key without modifiers
        guard let characters = event.charactersIgnoringModifiers else {
            return false
        }
        
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        
        // Command key shortcuts are handled by menu
        if modifiers.contains(.command) {
            return false
        }
        
        // Handle vim-style navigation (no modifiers)
        if modifiers.isEmpty || modifiers == .shift {
            return handleVimNavigation(characters)
        }
        
        return false
    }
    
    /// Handles vim-style navigation keys.
    private func handleVimNavigation(_ key: String) -> Bool {
        switch key.lowercased() {
        case "j":
            // Scroll down
            scrollBy(lines: 3)
            return true
            
        case "k":
            // Scroll up
            scrollBy(lines: -3)
            return true
            
        case "g":
            // Go to top (gg in vim, single g for simplicity)
            scrollToTop()
            return true
            
        case "G":
            // Go to bottom
            scrollToBottom()
            return true
            
        case " ":
            // Page down
            pageDown()
            return true
            
        default:
            return false
        }
    }
    
    // MARK: - Scroll Actions
    
    private func scrollBy(lines: Int) {
        guard let window = windowController?.window,
              let scrollView = findScrollView(in: window.contentView) else {
            return
        }
        
        let lineHeight: CGFloat = 20
        let delta = CGFloat(lines) * lineHeight
        
        var newOrigin = scrollView.contentView.bounds.origin
        newOrigin.y += delta
        
        // Clamp to valid range
        let maxY = max(0, scrollView.documentView!.frame.height - scrollView.contentView.bounds.height)
        newOrigin.y = max(0, min(newOrigin.y, maxY))
        
        // SCROLL-KERNEL-EXEMPT: Cmd+arrow page navigation uses AppKit's
        // animator-based bounds tween for the existing 100 ms ease.
        // This is the documented exempt path; the wheel-inertia
        // animator is for discrete-wheel input only.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.1
            // SCROLL-KERNEL-EXEMPT: see comment above
            scrollView.contentView.animator().bounds.origin = newOrigin
        }
    }
    
    private func scrollToTop() {
        guard let window = windowController?.window,
              let scrollView = findScrollView(in: window.contentView) else {
            return
        }

        if let editorScrollView = scrollView as? FastEditorScrollView {
            editorScrollView.scrollByAbsolute(toY: 0, source: .programmatic)
        } else {
            // SCROLL-KERNEL-EXEMPT: non-editor scroll view (e.g. preferences panel)
            scrollView.contentView.scroll(to: .zero)
        }
    }
    
    private func scrollToBottom() {
        guard let window = windowController?.window,
              let scrollView = findScrollView(in: window.contentView),
              let documentView = scrollView.documentView else {
            return
        }
        
        let maxY = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        if let editorScrollView = scrollView as? FastEditorScrollView {
            editorScrollView.scrollByAbsolute(toY: maxY, source: .programmatic)
        } else {
            // SCROLL-KERNEL-EXEMPT: non-editor scroll view
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        }
    }
    
    private func pageDown() {
        guard let window = windowController?.window,
              let scrollView = findScrollView(in: window.contentView) else {
            return
        }
        
        scrollView.pageDown(nil)
    }
    
    // MARK: - Helpers
    
    private func findScrollView(in view: NSView?) -> NSScrollView? {
        guard let view = view else { return nil }
        
        if let scrollView = view as? NSScrollView {
            return scrollView
        }
        
        for subview in view.subviews {
            if let scrollView = findScrollView(in: subview) {
                return scrollView
            }
        }
        
        return nil
    }
}
