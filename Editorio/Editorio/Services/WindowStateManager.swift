//
//  WindowStateManager.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Manages window state persistence and restoration.
class WindowStateManager {
    
    // MARK: - Singleton
    
    static let shared = WindowStateManager()
    
    // MARK: - Constants
    
    private let windowFrameKey = "EditorioTextWindowFrame"
    private let minimapVisibleKey = "EditorioTextMinimapVisible"
    private let zoomLevelKey = "EditorioTextZoomLevel"
    
    // MARK: - Initialization
    
    private init() {}
    
    // MARK: - Window Frame
    
    /// Saves the window frame for restoration.
    func saveWindowFrame(_ frame: NSRect) {
        let frameString = NSStringFromRect(frame)
        UserDefaults.standard.set(frameString, forKey: windowFrameKey)
    }
    
    /// Restores the previously saved window frame.
    func restoreWindowFrame() -> NSRect? {
        guard let frameString = UserDefaults.standard.string(forKey: windowFrameKey) else {
            return nil
        }
        return NSRectFromString(frameString)
    }
    
    // MARK: - Minimap State
    
    /// Saves minimap visibility state.
    func saveMinimapVisible(_ visible: Bool) {
        UserDefaults.standard.set(visible, forKey: minimapVisibleKey)
    }
    
    /// Restores minimap visibility state.
    func restoreMinimapVisible() -> Bool {
        return UserDefaults.standard.bool(forKey: minimapVisibleKey)
    }
    
    // MARK: - Zoom Level
    
    /// Saves zoom level.
    func saveZoomLevel(_ level: CGFloat) {
        UserDefaults.standard.set(Double(level), forKey: zoomLevelKey)
    }
    
    /// Restores zoom level.
    func restoreZoomLevel() -> CGFloat {
        let level = UserDefaults.standard.double(forKey: zoomLevelKey)
        return level > 0 ? CGFloat(level) : 1.0
    }
}
