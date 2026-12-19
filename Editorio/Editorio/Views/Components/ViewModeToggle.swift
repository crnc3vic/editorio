//
//  ViewModeToggle.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Notification posted when view mode changes via the toggle
extension Notification.Name {
    static let viewModeDidChange = Notification.Name("EditorioTextViewModeDidChange")
}

/// A segmented toggle control for switching between Preview and Source views.
/// Positioned in the top-right corner of the content area.
class ViewModeToggle: NSView {
    
    // MARK: - Types
    
    enum ViewMode: Int {
        case preview = 0
        case source = 1
    }
    
    // MARK: - Properties
    
    private var segmentedControl: NSSegmentedControl!
    private(set) var currentMode: ViewMode = .preview
    private var cursorTrackingArea: NSTrackingArea?
    
    /// Callback when mode changes
    var onModeChange: ((ViewMode) -> Void)?
    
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
    
    // MARK: - Setup
    
    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        
        // Create segmented control
        segmentedControl = CursorTrackingSegmentedControl(labels: ["Preview", "Source"], trackingMode: .selectOne, target: self, action: #selector(segmentChanged(_:)))
        segmentedControl.translatesAutoresizingMaskIntoConstraints = false
        segmentedControl.segmentStyle = .texturedRounded
        segmentedControl.selectedSegment = 0
        
        // Configure appearance for a subtle look
        segmentedControl.controlSize = .small
        segmentedControl.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        
        // Set segment widths for balance
        segmentedControl.setWidth(60, forSegment: 0)
        segmentedControl.setWidth(54, forSegment: 1)
        
        addSubview(segmentedControl)
        
        NSLayoutConstraint.activate([
            segmentedControl.centerXAnchor.constraint(equalTo: centerXAnchor),
            segmentedControl.centerYAnchor.constraint(equalTo: centerYAnchor),
            segmentedControl.leadingAnchor.constraint(greaterThanOrEqualTo: leadingAnchor, constant: 4),
            segmentedControl.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4)
        ])
        
        updateTheme()
    }
    
    private func setupThemeObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }
    
    // MARK: - Actions
    
    @objc private func segmentChanged(_ sender: NSSegmentedControl) {
        let newMode = ViewMode(rawValue: sender.selectedSegment) ?? .preview
        if newMode != currentMode {
            currentMode = newMode
            onModeChange?(newMode)
            NotificationCenter.default.post(name: .viewModeDidChange, object: self, userInfo: ["mode": newMode])
        }
    }
    
    // MARK: - Public API
    
    /// Sets the current mode without triggering the callback.
    /// Use this to sync the toggle state with external changes.
    func setMode(_ mode: ViewMode, animated: Bool = false) {
        guard mode != currentMode else { return }
        currentMode = mode
        
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.allowsImplicitAnimation = true
                segmentedControl.selectedSegment = mode.rawValue
            }
        } else {
            segmentedControl.selectedSegment = mode.rawValue
        }
    }
    
    // MARK: - Theme
    
    @objc private func themeDidChange() {
        updateTheme()
    }
    
    // MARK: - Cursor Handling
    
    /// Installs a tracking area on the toggle container so that `cursorUpdate(with:)`
    /// fires when the mouse enters. This is the primary mechanism for overriding
    /// the I-beam cursor set by the NSTextView underneath.
    private func setupCursorTracking() {
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setupCursorTracking()
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        setupCursorTracking()
    }
    
    /// Intercepts cursor update events so the text view's I-beam never takes effect.
    /// By NOT calling super, the event stops here and does not propagate down
    /// to the NSTextView beneath the toggle.
    override func cursorUpdate(with event: NSEvent) {
        // Do NOT call super — prevents the underlying NSTextView I-beam from leaking through
        NSCursor.pointingHand.set()
    }
    
    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
    
    // MARK: - Theme
    
    private func updateTheme() {
        let theme = ThemeManager.shared.currentTheme
        
        // Use toolbar background color from theme with subtle alpha
        let bgAlpha: CGFloat = theme.backgroundColor.brightnessComponent < 0.5 ? 0.3 : 0.5
        layer?.backgroundColor = theme.toolbarBackgroundColor.withAlphaComponent(bgAlpha).cgColor
        
        // Add subtle border
        layer?.borderWidth = 0.5
        layer?.borderColor = theme.separatorColor.withAlphaComponent(0.3).cgColor
        
        // Set segmented control appearance based on theme brightness.
        // NSSegmentedControl with .texturedRounded style doesn't automatically
        // adapt its text color for custom backgrounds; setting the appearance
        // explicitly tells the system to use appropriate light/dark text.
        let isDark = theme.backgroundColor.brightnessComponent < 0.5
        segmentedControl.appearance = NSAppearance(named: isDark ? .darkAqua : .aqua)
    }
    
}

// MARK: - Cursor Tracking Segmented Control

/// NSSegmentedControl subclass that shows a pointing hand cursor on hover.
/// The tracking area MUST be on the segmented control itself (not its parent)
/// because NSSegmentedControl is the hit-test target for mouse events.
private class CursorTrackingSegmentedControl: NSSegmentedControl {
    
    private var cursorTrackingArea: NSTrackingArea?
    
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        setupCursorTracking()
    }
    
    private func setupCursorTracking() {
        if let existing = cursorTrackingArea {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.cursorUpdate, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        cursorTrackingArea = area
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        setupCursorTracking()
    }
    
    override func cursorUpdate(with event: NSEvent) {
        // Do NOT call super — that would let the default I-beam cursor through
        NSCursor.pointingHand.set()
    }
    
    override func resetCursorRects() {
        discardCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }
}
