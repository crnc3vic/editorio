//
//  AppearanceTabViewController.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

/// Main Appearance tab in the Preferences window.
/// Hosts the Follow System checkbox, theme grid, live preview, and custom background section.
class AppearanceTabViewController: NSViewController,
    NSCollectionViewDataSource, NSCollectionViewDelegate {
    
    // MARK: - Subviews
    
    private var followSystemCheckbox: NSButton!
    private var descriptionLabel: NSTextField!
    private var themesHeaderLabel: NSTextField!
    private var previewHeaderLabel: NSTextField!
    private var collectionView: NSCollectionView!
    private var scrollView: NSScrollView!
    private var previewView: ThemePreviewView!
    private var dividerView: NSView!
    
    // Custom background section
    private var customSectionLabel: NSTextField!
    private var customColorWell: NSColorWell!
    private var customColorLabel: NSTextField!
    private var textModeSegmented: NSSegmentedControl!
    private var textModeLabel: NSTextField!

    // Default mode section
    private var defaultModeSectionLabel: NSTextField!
    private var defaultModeSegmented: NSSegmentedControl!
    private var defaultModeLabel: NSTextField!
    
    // MARK: - State
    
    private var descriptors: [ThemeDescriptor] = []
    
    // MARK: - Constants
    
    /// Outer padding around the appearance tab content (Part II: 24 pt).
    private let contentInset: CGFloat = 24

    /// Gutter between the themes column and the preview column.
    /// Part II §"Layout" — 20 pt.
    private let columnGutter: CGFloat = 20

    /// Themes column width fraction of the inner pane (Part II:
    /// 55 / 45 split). Used as an Auto Layout multiplier so the
    /// columns reflow proportionally on resize.
    private let themesColumnFraction: CGFloat = 0.55

    private let cardSize = NSSize(width: 168, height: 120)
    private let gridSpacing: CGFloat = 12
    
    // MARK: - View Lifecycle
    
    override func loadView() {
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        containerView.wantsLayer = true
        self.view = containerView
        
        setupFollowSystemCheckbox()
        setupThemeGrid()
        setupDivider()
        setupPreviewPane()
        setupCustomBackgroundSection()
        setupDefaultModeSection()
        setupConstraints()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Clean up user themes directory (we only use bundled themes + custom now)
        let userDir = ThemeManager.shared.userThemesDirectoryURL()
        if let files = try? FileManager.default.contentsOfDirectory(at: userDir, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension == "editorio-theme" {
                try? FileManager.default.removeItem(at: file)
            }
        }
        
        // Load theme data
        reloadThemes()
        
        // Show active theme's preview initially
        let effectiveID = ThemeManager.shared.effectiveThemeID
        if let theme = ThemeManager.shared.loadTheme(for: effectiveID) {
            previewView.configure(with: theme)
        } else {
            previewView.configure(with: ThemeManager.shared.currentTheme)
        }
        
        // Restore custom background controls from persisted state
        restoreCustomBackgroundState()

        // Restore default mode control from persisted state
        restoreDefaultModeState()
        
        // Observe notifications
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeRegistryDidChange),
            name: .themeRegistryDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeCardDidHover(_:)),
            name: .themeCardDidHover,
            object: nil
        )
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Setup: Follow System Checkbox
    
    private func setupFollowSystemCheckbox() {
        followSystemCheckbox = NSButton(checkboxWithTitle: "Follow System Appearance", target: self, action: #selector(followSystemToggled(_:)))
        followSystemCheckbox.translatesAutoresizingMaskIntoConstraints = false
        followSystemCheckbox.state = ThemeManager.shared.isFollowingSystemAppearance ? .on : .off
        followSystemCheckbox.font = NSFont.systemFont(ofSize: 13)
        view.addSubview(followSystemCheckbox)
        
        descriptionLabel = NSTextField(wrappingLabelWithString: "When enabled, Editorio automatically uses the light variant of your theme in Light Mode and the dark variant in Dark Mode.")
        descriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        descriptionLabel.font = NSFont.systemFont(ofSize: 11)
        descriptionLabel.textColor = .secondaryLabelColor
        descriptionLabel.maximumNumberOfLines = 2
        view.addSubview(descriptionLabel)
    }
    
    // MARK: - Setup: Theme Grid
    
    private func setupThemeGrid() {
        // Section header
        themesHeaderLabel = makeSectionHeader("THEMES")
        view.addSubview(themesHeaderLabel)
        
        // Collection view
        let layout = NSCollectionViewFlowLayout()
        layout.itemSize = cardSize
        layout.minimumInteritemSpacing = gridSpacing
        layout.minimumLineSpacing = gridSpacing
        layout.sectionInset = NSEdgeInsets(top: 4, left: 0, bottom: gridSpacing, right: 0)
        
        collectionView = NSCollectionView()
        collectionView.collectionViewLayout = layout
        collectionView.isSelectable = true
        collectionView.allowsMultipleSelection = false
        collectionView.backgroundColors = [.clear]
        collectionView.dataSource = self
        collectionView.delegate = self
        
        // CRITICAL: Set autoresizing mask so the collection view's width
        // tracks the clip view's width. Without this, reloadData() can cause
        // the layout to collapse because the collection view's bounds.width stays 0.
        collectionView.autoresizingMask = [.width]
        
        // Register ThemeCardItem
        collectionView.register(
            ThemeCardItem.self,
            forItemWithIdentifier: NSUserInterfaceItemIdentifier("ThemeCard")
        )
        
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.documentView = collectionView
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = false
        
        view.addSubview(scrollView)
    }
    
    // MARK: - Setup: Divider
    
    private func setupDivider() {
        dividerView = NSView()
        dividerView.translatesAutoresizingMaskIntoConstraints = false
        dividerView.wantsLayer = true
        dividerView.layer?.backgroundColor = NSColor.separatorColor.cgColor
        view.addSubview(dividerView)
    }
    
    // MARK: - Setup: Preview Pane
    
    private func setupPreviewPane() {
        previewHeaderLabel = makeSectionHeader("PREVIEW")
        view.addSubview(previewHeaderLabel)
        
        previewView = ThemePreviewView(frame: .zero)
        previewView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(previewView)
    }
    
    // MARK: - Setup: Custom Theme Section
    
    private func setupCustomBackgroundSection() {
        // Section header — Part II rename: "CUSTOM BACKGROUND" → "CUSTOM THEME".
        // Storage keys (`appearance.customBackground.*`) are unchanged.
        customSectionLabel = makeSectionHeader("CUSTOM THEME")
        view.addSubview(customSectionLabel)
        
        // Color well
        customColorWell = NSColorWell(frame: .zero)
        customColorWell.translatesAutoresizingMaskIntoConstraints = false
        customColorWell.target = self
        customColorWell.action = #selector(customColorChanged(_:))
        customColorWell.color = .windowBackgroundColor
        
        // Use expanded style on macOS 13+
        if #available(macOS 13.0, *) {
            customColorWell.colorWellStyle = .expanded
        }
        
        view.addSubview(customColorWell)
        
        // Color label
        customColorLabel = NSTextField(labelWithString: "Background Color")
        customColorLabel.translatesAutoresizingMaskIntoConstraints = false
        customColorLabel.font = NSFont.systemFont(ofSize: 12)
        customColorLabel.textColor = .labelColor
        view.addSubview(customColorLabel)
        
        // Text mode label
        textModeLabel = NSTextField(labelWithString: "Text Style")
        textModeLabel.translatesAutoresizingMaskIntoConstraints = false
        textModeLabel.font = NSFont.systemFont(ofSize: 12)
        textModeLabel.textColor = .labelColor
        view.addSubview(textModeLabel)
        
        // Segmented control
        textModeSegmented = NSSegmentedControl(labels: ["Auto", "Light Text", "Dark Text"], trackingMode: .selectOne, target: self, action: #selector(textModeChanged(_:)))
        textModeSegmented.translatesAutoresizingMaskIntoConstraints = false
        textModeSegmented.selectedSegment = 0
        textModeSegmented.controlSize = .regular
        view.addSubview(textModeSegmented)
    }
    
    // MARK: - Setup: Default Mode Section

    private func setupDefaultModeSection() {
        defaultModeSectionLabel = makeSectionHeader("DEFAULT MODE")
        view.addSubview(defaultModeSectionLabel)

        defaultModeLabel = NSTextField(labelWithString: "Open markdown files in")
        defaultModeLabel.translatesAutoresizingMaskIntoConstraints = false
        defaultModeLabel.font = NSFont.systemFont(ofSize: 12)
        defaultModeLabel.textColor = .labelColor
        view.addSubview(defaultModeLabel)

        defaultModeSegmented = NSSegmentedControl(
            labels: ["Preview", "Source"],
            trackingMode: .selectOne,
            target: self,
            action: #selector(defaultModeChanged(_:))
        )
        defaultModeSegmented.translatesAutoresizingMaskIntoConstraints = false
        defaultModeSegmented.selectedSegment = 0
        defaultModeSegmented.controlSize = .regular
        view.addSubview(defaultModeSegmented)
    }

    private func restoreDefaultModeState() {
        let raw = SettingsStore.shared.current.defaultDisplayMode ?? "preview"
        defaultModeSegmented.selectedSegment = (raw == "source") ? 1 : 0
    }

    // MARK: - Restore Custom Background State
    
    private func restoreCustomBackgroundState() {
        // Restore color well from persisted hex
        if let hexString = PreferencesManager.shared.customBackgroundColorHex,
           let bgColor = NSColor(hex: hexString) {
            customColorWell.color = bgColor
        }
        
        // Restore segmented control from persisted text mode
        let textMode = PreferencesManager.shared.customTextMode
        switch textMode {
        case "light":
            textModeSegmented.selectedSegment = 1
        case "dark":
            textModeSegmented.selectedSegment = 2
        default:
            textModeSegmented.selectedSegment = 0
        }
    }
    
    // MARK: - Constraints
    
    private func setupConstraints() {
        let toggleAreaHeight: CGFloat = 52
        let headerHeight: CGFloat = 24

        // Part II §"Layout" — 55 / 45 column split. Express the divider's
        // centre X as a fraction of the **view's full width** so the
        // columns reflow on resize. We pair `.centerX` with `.trailing`
        // (both X-coordinate attributes — Auto Layout requires the same
        // axis on both sides). With view's leading at x=0 and trailing
        // at x=view.width, multiplier 0.55 places the divider centre at
        // 55 % of the pane width.
        let dividerProportional = NSLayoutConstraint(
            item: dividerView!, attribute: .centerX,
            relatedBy: .equal,
            toItem: view, attribute: .trailing,
            multiplier: themesColumnFraction, constant: 0
        )

        NSLayoutConstraint.activate([
            // Follow System checkbox
            followSystemCheckbox.topAnchor.constraint(equalTo: view.topAnchor, constant: contentInset),
            followSystemCheckbox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            followSystemCheckbox.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset),
            
            // Description label
            descriptionLabel.topAnchor.constraint(equalTo: followSystemCheckbox.bottomAnchor, constant: 4),
            descriptionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset + 18), // Indent past checkbox
            descriptionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset),
            
            // THEMES header
            themesHeaderLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: contentInset + toggleAreaHeight + 16),
            themesHeaderLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            themesHeaderLabel.heightAnchor.constraint(equalToConstant: headerHeight),
            
            // Grid scroll view — Part II: 55 / 45 column split with a
            // 20 pt gutter. The leading edge tracks the content
            // inset, the trailing edge tracks the divider's leading
            // (which is anchored proportionally relative to the
            // pane's full width).
            scrollView.topAnchor.constraint(equalTo: themesHeaderLabel.bottomAnchor, constant: 8),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            scrollView.trailingAnchor.constraint(equalTo: dividerView.leadingAnchor, constant: -columnGutter / 2),
            scrollView.bottomAnchor.constraint(equalTo: customSectionLabel.topAnchor, constant: -12),

            // Divider — Part II §"Layout": positioned at the 55 % mark
            // of the inner pane. The proportional constraint is
            // declared above (`dividerProportional`).
            dividerView.topAnchor.constraint(equalTo: themesHeaderLabel.topAnchor),
            dividerView.bottomAnchor.constraint(equalTo: customSectionLabel.topAnchor, constant: -12),
            dividerView.widthAnchor.constraint(equalToConstant: 1),
            
            // PREVIEW header
            previewHeaderLabel.topAnchor.constraint(equalTo: themesHeaderLabel.topAnchor),
            previewHeaderLabel.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: 16),
            previewHeaderLabel.heightAnchor.constraint(equalToConstant: headerHeight),
            
            // Preview view
            previewView.topAnchor.constraint(equalTo: previewHeaderLabel.bottomAnchor, constant: 8),
            previewView.leadingAnchor.constraint(equalTo: dividerView.trailingAnchor, constant: 16),
            previewView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset),
            previewView.bottomAnchor.constraint(equalTo: customSectionLabel.topAnchor, constant: -12),
            
            // CUSTOM BACKGROUND section header
            customSectionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            customSectionLabel.heightAnchor.constraint(equalToConstant: headerHeight),
            customSectionLabel.bottomAnchor.constraint(equalTo: customColorLabel.topAnchor, constant: -8),
            
            // Background Color label
            customColorLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            customColorLabel.bottomAnchor.constraint(equalTo: defaultModeSectionLabel.topAnchor, constant: -16),
            
            // Color well — next to label
            customColorWell.leadingAnchor.constraint(equalTo: customColorLabel.trailingAnchor, constant: 8),
            customColorWell.centerYAnchor.constraint(equalTo: customColorLabel.centerYAnchor),
            customColorWell.widthAnchor.constraint(equalToConstant: 44),
            customColorWell.heightAnchor.constraint(equalToConstant: 28),
            
            // Text Style label
            textModeLabel.leadingAnchor.constraint(equalTo: customColorWell.trailingAnchor, constant: 32),
            textModeLabel.centerYAnchor.constraint(equalTo: customColorLabel.centerYAnchor),
            
            // Segmented control — next to text mode label
            textModeSegmented.leadingAnchor.constraint(equalTo: textModeLabel.trailingAnchor, constant: 8),
            textModeSegmented.centerYAnchor.constraint(equalTo: customColorLabel.centerYAnchor),

            // DEFAULT MODE section header
            defaultModeSectionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            defaultModeSectionLabel.heightAnchor.constraint(equalToConstant: headerHeight),
            defaultModeSectionLabel.bottomAnchor.constraint(equalTo: defaultModeLabel.topAnchor, constant: -8),

            // Default mode label
            defaultModeLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            defaultModeLabel.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -18),

            // Default mode segmented control — next to label
            defaultModeSegmented.leadingAnchor.constraint(equalTo: defaultModeLabel.trailingAnchor, constant: 8),
            defaultModeSegmented.centerYAnchor.constraint(equalTo: defaultModeLabel.centerYAnchor),
        ])
        // Activate the proportional divider constraint separately —
        // NSLayoutConstraint.activate(_:) accepts only the array form
        // above, but a single hand-built constraint can also be
        // activated directly.
        dividerProportional.isActive = true
    }
    
    // MARK: - Helpers
    
    private func makeSectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        label.textColor = .secondaryLabelColor
        // Approximate letter-spacing with attributed string
        let attrStr = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .kern: 0.5
        ])
        label.attributedStringValue = attrStr
        return label
    }
    
    // MARK: - Preview Crossfade Animation
    
    /// Animates a crossfade transition when updating the preview to a new theme.
    /// Respects the user's reduced motion accessibility preference.
    private func animatePreviewChange(to theme: Theme) {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            previewView.configure(with: theme)
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.15
            context.allowsImplicitAnimation = true
            self.previewView.animator().alphaValue = 0.3
        } completionHandler: { [weak self] in
            self?.previewView.configure(with: theme)
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.allowsImplicitAnimation = true
                self?.previewView.animator().alphaValue = 1.0
            }
        }
    }
    
    // MARK: - Data
    
    private func reloadThemes() {
        descriptors = ThemeManager.shared.orderedDescriptors
        // Ensure the collection view's frame matches the clip view before reloading
        if let clipBounds = scrollView.contentView.bounds as NSRect? {
            var frame = collectionView.frame
            frame.size.width = clipBounds.width
            collectionView.frame = frame
        }
        collectionView.reloadData()
        collectionView.collectionViewLayout?.invalidateLayout()
    }
    
    /// Updates active badge state on all visible cards without calling reloadData().
    /// Use this after theme selection to avoid NSCollectionView layout invalidation.
    private func updateActiveBadges() {
        for indexPath in collectionView.indexPathsForVisibleItems() {
            guard indexPath.item < descriptors.count,
                  let cardItem = collectionView.item(at: indexPath) as? ThemeCardItem else { continue }
            let descriptor = descriptors[indexPath.item]
            let isActive = descriptor.id == ThemeManager.shared.effectiveThemeID
            cardItem.configure(with: descriptor, isActive: isActive)
        }
    }
    
    // MARK: - NSCollectionViewDataSource
    
    func collectionView(_ collectionView: NSCollectionView, numberOfItemsInSection section: Int) -> Int {
        return descriptors.count
    }
    
    func collectionView(_ collectionView: NSCollectionView, itemForRepresentedObjectAt indexPath: IndexPath) -> NSCollectionViewItem {
        let item = collectionView.makeItem(
            withIdentifier: NSUserInterfaceItemIdentifier("ThemeCard"),
            for: indexPath
        )
        
        if let cardItem = item as? ThemeCardItem, indexPath.item < descriptors.count {
            let descriptor = descriptors[indexPath.item]
            let isActive = descriptor.id == ThemeManager.shared.effectiveThemeID
            cardItem.configure(with: descriptor, isActive: isActive)
        }
        
        return item
    }
    
    // MARK: - NSCollectionViewDelegate
    
    func collectionView(_ collectionView: NSCollectionView, didSelectItemsAt indexPaths: Set<IndexPath>) {
        guard let indexPath = indexPaths.first, indexPath.item < descriptors.count else { return }
        let descriptor = descriptors[indexPath.item]
        
        // Apply the theme
        ThemeManager.shared.applyTheme(descriptorID: descriptor.id)
        
        // Update preview with crossfade
        if let theme = ThemeManager.shared.loadTheme(for: descriptor.id) {
            animatePreviewChange(to: theme)
        }
        
        // Update active badges on visible cards without full reload
        updateActiveBadges()
    }
    
    // MARK: - Actions
    
    @objc private func followSystemToggled(_ sender: NSButton) {
        let isOn = sender.state == .on
        ThemeManager.shared.isFollowingSystemAppearance = isOn
    }
    
    @objc private func customColorChanged(_ sender: NSColorWell) {
        let color = sender.color
        let textMode = textModeFromSegmented()
        ThemeManager.shared.applyCustomTheme(backgroundColor: color, textMode: textMode)
        
        // Update preview
        animatePreviewChange(to: ThemeManager.shared.currentTheme)
        
        // Update active badges (custom is now active, not a grid theme)
        updateActiveBadges()
    }
    
    @objc private func textModeChanged(_ sender: NSSegmentedControl) {
        guard let hexString = PreferencesManager.shared.customBackgroundColorHex,
              let bgColor = NSColor(hex: hexString) else { return }
        let textMode = textModeFromSegmented()
        ThemeManager.shared.applyCustomTheme(backgroundColor: bgColor, textMode: textMode)
        
        // Update preview
        animatePreviewChange(to: ThemeManager.shared.currentTheme)
        updateActiveBadges()
    }

    @objc private func defaultModeChanged(_ sender: NSSegmentedControl) {
        let mode = sender.selectedSegment == 1 ? "source" : "preview"
        do {
            try SettingsStore.shared.update { s in
                s.defaultDisplayMode = mode
                // The legacy per-URL `tabBarDisplayModeByURL` field is
                // cleared by the canonical migration in
                // `SettingsStore.load`. We do NOT touch it here — that
                // would create a second hidden write site, which is
                // exactly the regression class
                // `HiddenStateBannedAPITests` forbids.
            }
        } catch {
            #if DEBUG
            NSLog("[Settings] Failed to persist defaultDisplayMode change: %@", error.localizedDescription)
            #endif
        }
    }
    
    private func textModeFromSegmented() -> String {
        switch textModeSegmented.selectedSegment {
        case 0: return "auto"
        case 1: return "light"
        case 2: return "dark"
        default: return "auto"
        }
    }
    
    // MARK: - Notification Handlers
    
    @objc private func themeRegistryDidChange() {
        reloadThemes()
    }
    
    @objc private func themeDidChange() {
        // Update active badges on visible cards without full reload
        updateActiveBadges()
        // Update preview to show the new active theme with crossfade
        animatePreviewChange(to: ThemeManager.shared.currentTheme)
    }
    
    @objc private func themeCardDidHover(_ notification: Notification) {
        guard let descriptorID = notification.userInfo?["descriptorID"] as? String else { return }
        
        // Load the hovered theme and show it in the preview with crossfade
        if let theme = ThemeManager.shared.loadTheme(for: descriptorID) {
            animatePreviewChange(to: theme)
        }
    }
    
}
