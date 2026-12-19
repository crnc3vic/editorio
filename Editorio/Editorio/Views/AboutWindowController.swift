//
//  AboutWindowController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Custom About window controller that displays app information with the Editorio logo.
/// Follows macOS HIG for About panel design.
final class AboutWindowController: NSWindowController {
    
    // MARK: - Singleton
    
    /// Shared instance for the About window
    static let shared = AboutWindowController()
    
    // MARK: - Initialization
    
    private init() {
        // `EscapeDismissibleWindow` (not `NSWindow`) so Esc closes the panel —
        // see UX-17 note in that file for why this has to be the window class.
        let window = EscapeDismissibleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 480),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        
        window.title = ""
        window.isReleasedWhenClosed = false
        window.center()
        window.isMovableByWindowBackground = true
        
        super.init(window: window)
        
        setupContent()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    // MARK: - UI Setup
    
    private func setupContent() {
        guard let window = window else { return }
        
        let contentView = NSView(frame: window.contentView!.bounds)
        contentView.wantsLayer = true
        
        // Stack view to organize content vertically
        let stackView = NSStackView()
        stackView.orientation = .vertical
        stackView.alignment = .centerX
        stackView.spacing = 12
        stackView.translatesAutoresizingMaskIntoConstraints = false
        
        // Logo image view
        let logoImageView = createLogoImageView()
        stackView.addArrangedSubview(logoImageView)
        
        // Small spacer
        let spacer1 = NSView()
        spacer1.translatesAutoresizingMaskIntoConstraints = false
        spacer1.heightAnchor.constraint(equalToConstant: 8).isActive = true
        stackView.addArrangedSubview(spacer1)
        
        // App name
        let appNameLabel = NSTextField(labelWithString: "Editorio")
        appNameLabel.font = NSFont.systemFont(ofSize: 24, weight: .semibold)
        appNameLabel.textColor = .labelColor
        appNameLabel.alignment = .center
        stackView.addArrangedSubview(appNameLabel)
        
        // Version
        let versionLabel = NSTextField(labelWithString: versionString())
        versionLabel.font = NSFont.systemFont(ofSize: 12, weight: .regular)
        versionLabel.textColor = .secondaryLabelColor
        versionLabel.alignment = .center
        stackView.addArrangedSubview(versionLabel)
        
        // Free-and-open statement.
        let freeLabel = NSTextField(wrappingLabelWithString: "Editorio is free and will always be free.\nLife is too short for a text editor subscription.\nLong live free software.")
        freeLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        freeLabel.textColor = .secondaryLabelColor
        freeLabel.alignment = .center
        freeLabel.maximumNumberOfLines = 0
        freeLabel.preferredMaxLayoutWidth = 280
        stackView.addArrangedSubview(freeLabel)
        
        // Spacer
        let spacer2 = NSView()
        spacer2.translatesAutoresizingMaskIntoConstraints = false
        spacer2.heightAnchor.constraint(equalToConstant: 16).isActive = true
        stackView.addArrangedSubview(spacer2)
        
        // Developer label
        let developerLabel = NSTextField(labelWithString: "Developed by")
        developerLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        developerLabel.textColor = .tertiaryLabelColor
        developerLabel.alignment = .center
        stackView.addArrangedSubview(developerLabel)
        
        // Developer name
        let developerNameLabel = NSTextField(labelWithString: "Lovre Crncevic")
        developerNameLabel.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        developerNameLabel.textColor = .labelColor
        developerNameLabel.alignment = .center
        stackView.addArrangedSubview(developerNameLabel)
        
        // Email link button
        let emailButton = createEmailButton()
        stackView.addArrangedSubview(emailButton)
        
        // Support link button
        let supportButton = createSupportButton()
        stackView.addArrangedSubview(supportButton)
        
        // Buy Me a Coffee section
        let coffeeSpacerTop = NSView()
        coffeeSpacerTop.translatesAutoresizingMaskIntoConstraints = false
        coffeeSpacerTop.heightAnchor.constraint(equalToConstant: 8).isActive = true
        stackView.addArrangedSubview(coffeeSpacerTop)
        
        let coffeeLabel = NSTextField(wrappingLabelWithString: "If you think I deserve it, buy me a coffee! ☕")
        coffeeLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        coffeeLabel.textColor = .secondaryLabelColor
        coffeeLabel.alignment = .center
        coffeeLabel.maximumNumberOfLines = 0
        coffeeLabel.preferredMaxLayoutWidth = 280
        stackView.addArrangedSubview(coffeeLabel)
        
        let coffeeButton = createCoffeeButton()
        stackView.addArrangedSubview(coffeeButton)
        
        // Spacer
        let spacer3 = NSView()
        spacer3.translatesAutoresizingMaskIntoConstraints = false
        spacer3.heightAnchor.constraint(equalToConstant: 16).isActive = true
        stackView.addArrangedSubview(spacer3)
        
        // Copyright
        let copyrightLabel = NSTextField(labelWithString: copyrightString())
        copyrightLabel.font = NSFont.systemFont(ofSize: 10, weight: .regular)
        copyrightLabel.textColor = .tertiaryLabelColor
        copyrightLabel.alignment = .center
        stackView.addArrangedSubview(copyrightLabel)
        
        contentView.addSubview(stackView)
        
        // Center the stack view in the content view
        NSLayoutConstraint.activate([
            stackView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            stackView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 24),
            stackView.bottomAnchor.constraint(lessThanOrEqualTo: contentView.bottomAnchor, constant: -24),
            stackView.leadingAnchor.constraint(greaterThanOrEqualTo: contentView.leadingAnchor, constant: 20),
            stackView.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor, constant: -20)
        ])
        
        window.contentView = contentView
    }
    
    /// Creates the logo image view, loading the SVG from bundle resources.
    private func createLogoImageView() -> NSImageView {
        let imageView = NSImageView()
        imageView.translatesAutoresizingMaskIntoConstraints = false
        imageView.imageScaling = .scaleProportionallyUpOrDown
        
        // Set fixed size for the logo
        NSLayoutConstraint.activate([
            imageView.widthAnchor.constraint(equalToConstant: 128),
            imageView.heightAnchor.constraint(equalToConstant: 128)
        ])
        
        // Try to load SVG from bundle resources
        if let svgURL = Bundle.main.url(forResource: "Logo", withExtension: "svg"),
           let svgData = try? Data(contentsOf: svgURL),
           let svgImage = NSImage(data: svgData) {
            imageView.image = svgImage
        } else {
            // Fallback: Use app icon if SVG not available
            imageView.image = NSApp.applicationIconImage
        }
        
        // Round the corners to match the logo's design
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 20
        imageView.layer?.masksToBounds = true
        
        return imageView
    }
    
    /// Creates a clickable email button that opens the default mail client.
    private func createEmailButton() -> NSButton {
        let button = NSButton(title: "lovre@crncevic.org", target: self, action: #selector(openEmail))
        button.bezelStyle = .inline
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 12)
        
        // Style as a link
        let attributedTitle = NSMutableAttributedString(string: "lovre@crncevic.org")
        let range = NSRange(location: 0, length: attributedTitle.length)
        attributedTitle.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        attributedTitle.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        attributedTitle.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: range)
        button.attributedTitle = attributedTitle
        
        // Cursor on hover
        button.addCursorRect(button.bounds, cursor: .pointingHand)
        
        return button
    }
    
    /// Creates a clickable support link button that opens the support page in the browser.
    private func createSupportButton() -> NSButton {
        let button = NSButton(title: "Support / Tickets", target: self, action: #selector(openSupportPage))
        button.bezelStyle = .inline
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 12)
        
        // Style as a link
        let attributedTitle = NSMutableAttributedString(string: "Support / Tickets")
        let range = NSRange(location: 0, length: attributedTitle.length)
        attributedTitle.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        attributedTitle.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        attributedTitle.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: range)
        button.attributedTitle = attributedTitle
        
        // Cursor on hover
        button.addCursorRect(button.bounds, cursor: .pointingHand)
        
        return button
    }
    
    /// Creates a clickable Buy Me a Coffee button.
    private func createCoffeeButton() -> NSButton {
        let button = NSButton(title: "Buy Me a Coffee", target: self, action: #selector(openBuyMeACoffee))
        button.bezelStyle = .inline
        button.isBordered = false
        button.font = NSFont.systemFont(ofSize: 12)
        
        // Style as a link
        let attributedTitle = NSMutableAttributedString(string: "☕ Buy Me a Coffee")
        let range = NSRange(location: 0, length: attributedTitle.length)
        attributedTitle.addAttribute(.foregroundColor, value: NSColor.linkColor, range: range)
        attributedTitle.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        attributedTitle.addAttribute(.font, value: NSFont.systemFont(ofSize: 12), range: range)
        button.attributedTitle = attributedTitle
        
        // Cursor on hover
        button.addCursorRect(button.bounds, cursor: .pointingHand)
        
        return button
    }
    
    // MARK: - Actions
    
    /// Opens the default mail client with the contact email.
    @objc private func openEmail() {
        guard let url = URL(string: "mailto:lovre@crncevic.org") else { return }
        NSWorkspace.shared.open(url)
    }
    
    /// Opens the support/tickets page in the user's default browser.
    @objc private func openSupportPage() {
        guard let url = URL(string: "https://editorio.crncevic.org/support") else { return }
        NSWorkspace.shared.open(url)
    }
    
    /// Opens the Buy Me a Coffee page in the user's default browser.
    @objc private func openBuyMeACoffee() {
        guard let url = URL(string: "https://buymeacoffee.com/lovrecrncevic") else { return }
        NSWorkspace.shared.open(url)
    }
    
    // MARK: - Helpers
    
    /// Returns the version string from Info.plist.
    private func versionString() -> String {
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "Version \(version) (\(build))"
    }
    
    /// Returns the copyright string from Info.plist or a default value.
    private func copyrightString() -> String {
        if let copyright = Bundle.main.object(forInfoDictionaryKey: "NSHumanReadableCopyright") as? String,
           !copyright.isEmpty {
            return copyright
        }
        let year = Calendar.current.component(.year, from: Date())
        return "Copyright © \(year) Lovre Crnčević and Editorio contributors. MIT License."
    }
    
    // MARK: - Public Interface
    
    /// Shows the About window, bringing it to the front.
    func showAboutWindow() {
        window?.center()
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    // MARK: - Dismissal (UX-17)

    /// ⌘W. The File menu binds `w` to
    /// `DocumentWindowController.closeActiveTab(_:)` with `target = nil`, so
    /// AppKit resolves it against the key window's responder chain. When
    /// About is key, that chain contains no `closeActiveTab` responder, the
    /// item validates to disabled and ⌘W is swallowed — the window could not
    /// be closed from the keyboard at all. Declaring the selector here puts
    /// a valid target back in the chain for this window only; the document
    /// window's tab-closing behaviour is untouched.
    ///
    /// Esc is handled by `EscapeDismissibleWindow`, because
    /// `cancelOperation(_:)` never reaches a window controller.
    @objc func closeActiveTab(_ sender: Any?) {
        window?.performClose(nil)
    }
}
