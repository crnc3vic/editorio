//
//  PreferencesWindowController.swift
//  Editorio
//
//  Created on 2026-02-09.
//  Updated on 2026-05-15: window
//  default size 1080×720, minimum 980×640.
//

import Cocoa

/// Singleton window controller for the Preferences panel.
/// Non-modal, reusable. Default size 1080×720 pt, minimum 980×640 pt.
class PreferencesWindowController: NSWindowController {

    // MARK: - Constants (Part II)

    /// Default window size at first launch (no saved frame).
    static let defaultSize = NSSize(width: 1080, height: 720)

    /// Minimum window size — the user can never resize below this.
    /// Below this width, the appearance tab cannot fit two columns at
    /// the 55/45 ratio with sensible content.
    static let minimumSize = NSSize(width: 980, height: 640)

    // MARK: - Singleton

    static let shared = PreferencesWindowController()

    // MARK: - Properties

    private var tabViewController: NSTabViewController!

    // MARK: - Initialization

    private init() {
        // `EscapeDismissibleWindow` (not `NSWindow`) so Esc closes the panel —
        // see UX-17 note in that file for why this has to be the window class.
        let window = EscapeDismissibleWindow(
            contentRect: NSRect(origin: .zero, size: Self.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: true
        )
        window.title = "Preferences"
        window.tabbingMode = .disallowed
        window.minSize = Self.minimumSize
        window.center()
        window.isReleasedWhenClosed = false

        super.init(window: window)

        setupTabViewController()
    }
    
    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - Public API
    
    /// Shows the Preferences window, creating it if needed.
    /// Brings it to front and activates the app.
    func showPreferences() {
        window?.center()
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
    
    /// Shows the Preferences window with a specific tab selected.
    /// - Parameter selectedTab: The zero-based index of the tab to select.
    func showPreferences(selectedTab: Int) {
        showPreferences()
        if selectedTab < tabViewController.tabViewItems.count {
            tabViewController.selectedTabViewItemIndex = selectedTab
        }
    }

    // MARK: - Dismissal (UX-17)

    /// ⌘W. The File menu binds `w` to
    /// `DocumentWindowController.closeActiveTab(_:)` with `target = nil`, so
    /// AppKit resolves it against the key window's responder chain. With
    /// Preferences key that chain has no `closeActiveTab` responder, so the
    /// menu item validated to disabled and ⌘W did nothing here. Providing
    /// the selector restores keyboard dismissal for this window without
    /// affecting the document window's tab-closing behaviour.
    @objc func closeActiveTab(_ sender: Any?) {
        window?.performClose(nil)
    }
    
    // MARK: - Setup
    
    private func setupTabViewController() {
        tabViewController = NSTabViewController()
        tabViewController.tabStyle = .toolbar
        
        // Appearance tab
        let appearanceTab = NSTabViewItem(viewController: AppearanceTabViewController())
        appearanceTab.label = "Appearance"
        appearanceTab.image = NSImage(systemSymbolName: "paintpalette.fill",
                                       accessibilityDescription: "Appearance")
        tabViewController.addTabViewItem(appearanceTab)
        
        // General tab — rendering behaviour (soft-break handling).
        let generalTab = NSTabViewItem(viewController: GeneralTabViewController())
        generalTab.label = "General"
        generalTab.image = NSImage(systemSymbolName: "gearshape.fill",
                                   accessibilityDescription: "General")
        tabViewController.addTabViewItem(generalTab)
        
        let pluginsTab = NSTabViewItem(viewController: PluginsTabViewController())
        pluginsTab.label = "Plugins"
        pluginsTab.image = NSImage(systemSymbolName: "puzzlepiece.extension.fill",
                                   accessibilityDescription: "Plugins")
        tabViewController.addTabViewItem(pluginsTab)

        window?.contentViewController = tabViewController
    }
}
