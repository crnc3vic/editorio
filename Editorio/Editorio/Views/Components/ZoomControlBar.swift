//
//  ZoomControlBar.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Notification posted when zoom level changes
extension Notification.Name {
    static let zoomLevelDidChange = Notification.Name("EditorioTextZoomLevelDidChange")
}

/// A control bar that displays the current zoom level.
class ZoomControlBar: NSView {
    
    // MARK: - Properties
    
    private var zoomLabel: NSTextField!
    
    // MARK: - Initialization
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        setupThemeObserver()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
        setupThemeObserver()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    private func setupView() {
        wantsLayer = true
        updateTheme()
        
        // Create zoom label
        zoomLabel = NSTextField(labelWithString: "100%")
        zoomLabel.translatesAutoresizingMaskIntoConstraints = false
        zoomLabel.font = NSFont.systemFont(ofSize: 12, weight: .medium)
        zoomLabel.textColor = .white
        zoomLabel.alignment = .center
        
        addSubview(zoomLabel)
        
        NSLayoutConstraint.activate([
            zoomLabel.centerXAnchor.constraint(equalTo: centerXAnchor),
            zoomLabel.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }
    
    private func setupThemeObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }
    
    @objc private func themeDidChange() {
        updateTheme()
    }
    
    private func updateTheme() {
        let theme = ThemeManager.shared.currentTheme
        layer?.backgroundColor = theme.toolbarBackgroundColor.withAlphaComponent(0.7).cgColor
    }
    
    // MARK: - Update
    
    /// Updates the displayed zoom level.
    func updateZoomLevel(_ level: CGFloat) {
        let percentage = Int(level * 100)
        zoomLabel.stringValue = "\(percentage)%"
    }
}
