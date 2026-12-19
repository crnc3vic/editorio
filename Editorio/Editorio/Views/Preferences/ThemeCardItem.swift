//
//  ThemeCardItem.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

/// Notification posted when a theme card is hovered, for live preview update.
extension Notification.Name {
    static let themeCardDidHover = Notification.Name("EditorioThemeCardDidHover")
}

/// Collection view item representing a single theme card in the Preferences grid.
/// 168×120pt card with rounded corners, themed background, color swatch bar,
/// mini preview text, name, and active pill badge.
class ThemeCardItem: NSCollectionViewItem {
    
    // MARK: - UI Elements
    
    private var cardView: NSView!
    private var swatchBar: ColorSwatchBarView!
    private var miniPreviewField: NSTextField!
    private var nameLabel: NSTextField!
    private var activeBadge: NSView!
    private var activeBadgeLabel: NSTextField!
    
    // MARK: - State
    
    private var trackingArea: NSTrackingArea?
    private var isHovered = false
    private var currentDescriptor: ThemeDescriptor?
    
    // MARK: - View Lifecycle
    
    override func loadView() {
        // Create the root card view
        cardView = NSView(frame: NSRect(x: 0, y: 0, width: 168, height: 120))
        cardView.wantsLayer = true
        cardView.layer?.cornerRadius = 8
        cardView.layer?.masksToBounds = false
        cardView.layer?.borderWidth = 1
        cardView.layer?.borderColor = NSColor.separatorColor.cgColor
        cardView.layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
        
        
        self.view = cardView
        
        setupSubviews()
        setupTrackingArea()
    }
    
    // MARK: - Setup
    
    private func setupSubviews() {
        // Clipping container for rounded corners on content
        let clipView = NSView(frame: .zero)
        clipView.translatesAutoresizingMaskIntoConstraints = false
        clipView.wantsLayer = true
        clipView.layer?.cornerRadius = 8
        clipView.layer?.masksToBounds = true
        cardView.addSubview(clipView)
        
        // Color swatch bar (pill-shaped)
        swatchBar = ColorSwatchBarView(frame: .zero)
        swatchBar.translatesAutoresizingMaskIntoConstraints = false
        clipView.addSubview(swatchBar)
        
        // Mini preview text field (attributed string with theme-colored lines)
        miniPreviewField = NSTextField(labelWithString: "")
        miniPreviewField.translatesAutoresizingMaskIntoConstraints = false
        miniPreviewField.isEditable = false
        miniPreviewField.isSelectable = false
        miniPreviewField.isBordered = false
        miniPreviewField.drawsBackground = false
        miniPreviewField.maximumNumberOfLines = 3
        miniPreviewField.lineBreakMode = .byTruncatingTail
        clipView.addSubview(miniPreviewField)
        
        // Theme name label (positioned at bottom)
        nameLabel = NSTextField(labelWithString: "")
        nameLabel.translatesAutoresizingMaskIntoConstraints = false
        nameLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        nameLabel.textColor = .labelColor
        nameLabel.lineBreakMode = .byTruncatingTail
        nameLabel.maximumNumberOfLines = 1
        clipView.addSubview(nameLabel)
        
        // Active badge — pill-shaped with accent color
        activeBadge = NSView(frame: .zero)
        activeBadge.translatesAutoresizingMaskIntoConstraints = false
        activeBadge.wantsLayer = true
        activeBadge.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        activeBadge.isHidden = true
        clipView.addSubview(activeBadge)
        
        activeBadgeLabel = NSTextField(labelWithString: "✓")
        activeBadgeLabel.translatesAutoresizingMaskIntoConstraints = false
        activeBadgeLabel.font = NSFont.systemFont(ofSize: 10, weight: .bold)
        activeBadgeLabel.textColor = .white
        activeBadgeLabel.alignment = .center
        activeBadge.addSubview(activeBadgeLabel)
        
        NSLayoutConstraint.activate([
            // Clip view fills card
            clipView.topAnchor.constraint(equalTo: cardView.topAnchor),
            clipView.leadingAnchor.constraint(equalTo: cardView.leadingAnchor),
            clipView.trailingAnchor.constraint(equalTo: cardView.trailingAnchor),
            clipView.bottomAnchor.constraint(equalTo: cardView.bottomAnchor),
            
            // Swatch bar: top, full width with padding, 20pt tall
            swatchBar.topAnchor.constraint(equalTo: clipView.topAnchor, constant: 10),
            swatchBar.leadingAnchor.constraint(equalTo: clipView.leadingAnchor, constant: 10),
            swatchBar.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -10),
            swatchBar.heightAnchor.constraint(equalToConstant: 20),
            
            // Mini preview: below swatch bar
            miniPreviewField.topAnchor.constraint(equalTo: swatchBar.bottomAnchor, constant: 6),
            miniPreviewField.leadingAnchor.constraint(equalTo: clipView.leadingAnchor, constant: 10),
            miniPreviewField.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -10),
            
            // Name label: at bottom
            nameLabel.leadingAnchor.constraint(equalTo: clipView.leadingAnchor, constant: 10),
            nameLabel.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -10),
            nameLabel.bottomAnchor.constraint(equalTo: clipView.bottomAnchor, constant: -8),
            
            // Active badge: bottom-right corner, 8pt from edges
            activeBadge.trailingAnchor.constraint(equalTo: clipView.trailingAnchor, constant: -8),
            activeBadge.bottomAnchor.constraint(equalTo: clipView.bottomAnchor, constant: -8),
            
            // Active badge label inside badge with pill padding
            activeBadgeLabel.topAnchor.constraint(equalTo: activeBadge.topAnchor, constant: 2),
            activeBadgeLabel.bottomAnchor.constraint(equalTo: activeBadge.bottomAnchor, constant: -2),
            activeBadgeLabel.leadingAnchor.constraint(equalTo: activeBadge.leadingAnchor, constant: 6),
            activeBadgeLabel.trailingAnchor.constraint(equalTo: activeBadge.trailingAnchor, constant: -6),
        ])
    }
    
    private func setupTrackingArea() {
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .activeInActiveApp, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        view.addTrackingArea(area)
        trackingArea = area
    }
    
    // MARK: - Layout
    
    override func viewDidLayout() {
        super.viewDidLayout()
        
        // Update pill corner radius for the active badge after layout
        let badgeHeight = activeBadge.bounds.height
        if badgeHeight > 0 {
            activeBadge.layer?.cornerRadius = badgeHeight / 2
        }
        
    }
    
    // MARK: - Configuration
    
    /// Configures the card with theme descriptor data and active state.
    /// - Parameters:
    ///   - descriptor: The theme descriptor to display.
    ///   - isActive: Whether this theme is currently active.
    func configure(with descriptor: ThemeDescriptor, isActive: Bool) {
        currentDescriptor = descriptor
        
        // Swatch bar colors
        swatchBar.colors = descriptor.previewColors
        
        // Card background: use the theme's own background color
        let bgColor = descriptor.previewColors.count > 0
            ? descriptor.previewColors[0]
            : NSColor.controlBackgroundColor
        cardView.layer?.backgroundColor = bgColor.cgColor
        
        // Mini preview text
        miniPreviewField.attributedStringValue = buildMiniPreview(from: descriptor)
        
        // Theme name in the theme's own text color
        let textColor = descriptor.previewColors.count > 1
            ? descriptor.previewColors[1]
            : NSColor.labelColor
        nameLabel.stringValue = descriptor.name
        nameLabel.textColor = textColor
        
        // Active badge
        activeBadge.isHidden = !isActive
        activeBadge.layer?.backgroundColor = NSColor.controlAccentColor.cgColor
        
        // Selection border
        if isActive {
            cardView.layer?.borderWidth = 2
            cardView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else {
            cardView.layer?.borderWidth = 1
            cardView.layer?.borderColor = NSColor.separatorColor.cgColor
        }
        
        updateAccessibility()
    }
    
    // MARK: - Mini Preview Builder
    
    /// Builds a miniature attributed string preview showing heading, body, and code
    /// in the theme's own colors.
    private func buildMiniPreview(from descriptor: ThemeDescriptor) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let colors = descriptor.previewColors
        
        // previewColors order: [background, text, heading, link, codeBg, blockquote]
        let headingColor = colors.count > 2 ? colors[2] : NSColor.labelColor
        let textColor = colors.count > 1 ? colors[1] : NSColor.secondaryLabelColor
        let blockquoteColor = colors.count > 5 ? colors[5] : NSColor.tertiaryLabelColor
        
        let tightParagraph = NSMutableParagraphStyle()
        tightParagraph.lineSpacing = 1
        tightParagraph.paragraphSpacing = 0
        
        // Line 1: "# Heading" in heading color, bold, ~9pt
        result.append(NSAttributedString(string: "# Heading\n", attributes: [
            .font: NSFont.boldSystemFont(ofSize: 9),
            .foregroundColor: headingColor,
            .paragraphStyle: tightParagraph,
        ]))
        
        // Line 2: "Body text preview" in text color, ~7.5pt
        result.append(NSAttributedString(string: "Body text preview\n", attributes: [
            .font: NSFont.systemFont(ofSize: 7.5),
            .foregroundColor: textColor,
            .paragraphStyle: tightParagraph,
        ]))
        
        // Line 3: "`code snippet`" in blockquote color, ~7pt mono
        result.append(NSAttributedString(string: "`code snippet`", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 7, weight: .regular),
            .foregroundColor: blockquoteColor,
            .paragraphStyle: tightParagraph,
        ]))
        
        return result
    }
    
    // MARK: - Selection
    
    override var isSelected: Bool {
        didSet {
            updateSelectionAppearance()
        }
    }
    
    private func updateSelectionAppearance() {
        if isSelected {
            cardView.layer?.borderWidth = 2
            cardView.layer?.borderColor = NSColor.controlAccentColor.cgColor
        } else if activeBadge.isHidden {
            cardView.layer?.borderWidth = 1
            cardView.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }
    
    // MARK: - Hover
    
    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        isHovered = true
        
        // Lighten the border on hover
        if !isSelected && activeBadge.isHidden {
            let hoverBorderColor = NSColor.separatorColor.withAlphaComponent(0.6)
            cardView.layer?.borderColor = hoverBorderColor.cgColor
        }
        
        // Bring hovered card to front so shadow doesn't go behind neighbors
        cardView.layer?.zPosition = 1
        
        // Subtle shadow on hover (no scale transform to prevent overlap)
        cardView.layer?.shadowColor = NSColor.black.cgColor
        cardView.layer?.shadowOpacity = 0.12
        cardView.layer?.shadowOffset = NSSize(width: 0, height: -1)
        cardView.layer?.shadowRadius = 3
        
        // Notify parent to update live preview
        if let descriptor = currentDescriptor {
            NotificationCenter.default.post(
                name: .themeCardDidHover,
                object: self,
                userInfo: ["descriptorID": descriptor.id]
            )
        }
    }
    
    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        isHovered = false
        
        // Restore normal border
        updateSelectionAppearance()
        
        // Reset z-position and remove shadow
        cardView.layer?.zPosition = 0
        cardView.layer?.shadowOpacity = 0
    }
    
    // MARK: - Context Menu
    
    override func rightMouseDown(with event: NSEvent) {
        guard let descriptor = currentDescriptor else {
            super.rightMouseDown(with: event)
            return
        }
        let menu = buildContextMenu(for: descriptor)
        NSMenu.popUpContextMenu(menu, with: event, for: view)
    }
    
    private func buildContextMenu(for descriptor: ThemeDescriptor) -> NSMenu {
        let menu = NSMenu()
        
        // Apply Theme
        let applyItem = NSMenuItem(title: "Apply Theme", action: #selector(contextApplyTheme(_:)), keyEquivalent: "")
        applyItem.target = self
        applyItem.representedObject = descriptor
        menu.addItem(applyItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Export Theme… (user themes only)
        let exportItem = NSMenuItem(title: "Export Theme…", action: #selector(contextExportTheme(_:)), keyEquivalent: "")
        exportItem.target = self
        exportItem.representedObject = descriptor
        exportItem.isEnabled = !descriptor.isBundled
        menu.addItem(exportItem)
        
        // Reveal in Finder (user themes only)
        let revealItem = NSMenuItem(title: "Reveal in Finder", action: #selector(contextRevealInFinder(_:)), keyEquivalent: "")
        revealItem.target = self
        revealItem.representedObject = descriptor
        revealItem.isEnabled = !descriptor.isBundled
        menu.addItem(revealItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Duplicate
        let duplicateItem = NSMenuItem(title: "Duplicate", action: #selector(contextDuplicateTheme(_:)), keyEquivalent: "")
        duplicateItem.target = self
        duplicateItem.representedObject = descriptor
        menu.addItem(duplicateItem)
        
        menu.addItem(NSMenuItem.separator())
        
        // Delete (user themes only)
        let deleteItem = NSMenuItem(title: "Delete", action: #selector(contextDeleteTheme(_:)), keyEquivalent: "")
        deleteItem.target = self
        deleteItem.representedObject = descriptor
        deleteItem.isEnabled = !descriptor.isBundled
        menu.addItem(deleteItem)
        
        return menu
    }
    
    // MARK: - Context Menu Actions
    
    @objc private func contextApplyTheme(_ sender: NSMenuItem) {
        guard let descriptor = sender.representedObject as? ThemeDescriptor else { return }
        ThemeManager.shared.applyTheme(descriptorID: descriptor.id)
    }
    
    @objc private func contextExportTheme(_ sender: NSMenuItem) {
        guard let descriptor = sender.representedObject as? ThemeDescriptor else { return }
        // Hermetic-test guard: never present NSSavePanel under XCTest.
        guard !AppEnvironment.isRunningTests else { return }
        
        let savePanel = NSSavePanel()
        savePanel.nameFieldStringValue = "\(descriptor.name).editorio-theme"
        savePanel.prompt = "Export"
        
        savePanel.beginSheetModal(for: view.window ?? NSApp.keyWindow ?? NSApp.mainWindow!) { response in
            guard response == .OK, let url = savePanel.url else { return }
            try? ThemeManager.shared.exportTheme(descriptorID: descriptor.id, to: url)
        }
    }
    
    @objc private func contextRevealInFinder(_ sender: NSMenuItem) {
        guard let descriptor = sender.representedObject as? ThemeDescriptor else { return }
        NSWorkspace.shared.selectFile(descriptor.cssFileURL.path, inFileViewerRootedAtPath: descriptor.cssFileURL.deletingLastPathComponent().path)
    }
    
    @objc private func contextDuplicateTheme(_ sender: NSMenuItem) {
        guard let descriptor = sender.representedObject as? ThemeDescriptor else { return }
        _ = try? ThemeManager.shared.duplicateTheme(descriptorID: descriptor.id)
    }
    
    @objc private func contextDeleteTheme(_ sender: NSMenuItem) {
        guard let descriptor = sender.representedObject as? ThemeDescriptor else { return }
        guard !descriptor.isBundled else { return }
        // Hermetic-test guard: never present a confirm modal under XCTest.
        guard !AppEnvironment.isRunningTests else { return }
        
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Delete \"\(descriptor.name)\"?"
        alert.informativeText = "This will permanently remove this theme. This action cannot be undone."
        alert.addButton(withTitle: "Delete")
        alert.addButton(withTitle: "Cancel")
        
        // Style the Delete button as destructive
        if let deleteButton = alert.buttons.first {
            deleteButton.hasDestructiveAction = true
        }
        
        let response = alert.runModal()
        if response == .alertFirstButtonReturn {
            try? ThemeManager.shared.deleteTheme(descriptorID: descriptor.id)
        }
    }
    
    // MARK: - Focus
    
    override var acceptsFirstResponder: Bool { true }
    
    // MARK: - Accessibility
    
    private func updateAccessibility() {
        guard let descriptor = currentDescriptor else { return }
        let activeText = activeBadge.isHidden ? "" : ", currently active"
        let originText = descriptor.isBundled ? "bundled" : "custom"
        view.setAccessibilityLabel("\(descriptor.name) by \(descriptor.author), \(originText) theme\(activeText)")
        view.setAccessibilityRole(.button)
    }
}
