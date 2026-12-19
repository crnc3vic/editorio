//
//  GeneralTabViewController.swift
//  Editorio
//
//  Created on 2026-08-23.
//

import Cocoa

/// "General" tab in the Preferences window — hosts rendering behaviour
/// toggles that are not visual styling.
///
/// Why a new tab instead of a row in the Appearance tab: this setting is a
/// *markdown semantics* choice, not a theme/colour choice, and
/// `AppearanceTabViewController` is at 380 code lines — over the CONTRIBUTING.md, "File size limits"
/// budget and therefore frozen from growing. This file is the legit seam.
class GeneralTabViewController: NSViewController {

    // MARK: - Subviews

    private var renderingSectionLabel: NSTextField!
    private var softBreakCheckbox: NSButton!
    private var softBreakDescriptionLabel: NSTextField!
    private var editorSectionLabel: NSTextField!
    private var fontLabel: NSTextField!
    private var fontPopUp: NSPopUpButton!
    private var fontDescriptionLabel: NSTextField!
    private var startupSectionLabel: NSTextField!
    private var reopenSessionCheckbox: NSButton!
    private var reopenSessionDescriptionLabel: NSTextField!

    /// Font family names backing `fontPopUp`, parallel to its item indices
    /// **after** the "System Default" item. Kept as a separate array rather
    /// than read back off the menu titles so a font whose name collides with
    /// the sentinel title can never be misread.
    private var fontMenuNames: [String] = []

    /// Title of the sentinel first item. Selecting it clears the preference.
    private static let systemDefaultTitle = "System Default (SF Mono)"

    // MARK: - Constants

    /// Matches `AppearanceTabViewController.contentInset` so the tabs align.
    private let contentInset: CGFloat = 24

    // MARK: - View Lifecycle

    override func loadView() {
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))
        containerView.wantsLayer = true
        self.view = containerView

        setupRenderingSection()
        setupEditorFontSection()
        setupStartupSection()
        setupConstraints()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        // Re-read on every appearance rather than only at load: the window
        // controller is a singleton that is never torn down, so a value
        // changed elsewhere (or by a defaults write) would otherwise leave
        // this checkbox showing stale state for the rest of the session.
        softBreakCheckbox.state = PreferencesManager.shared.renderSoftBreaksAsLineBreaks ? .on : .off
        reopenSessionCheckbox.state = PreferencesManager.shared.reopenLastSessionOnLaunch ? .on : .off
        // Rebuild rather than just re-select: the user may have installed or
        // removed a font since the window was last shown.
        reloadFontMenu()
    }

    // MARK: - Setup

    private func setupRenderingSection() {
        renderingSectionLabel = makeSectionHeader("RENDERING")
        view.addSubview(renderingSectionLabel)

        softBreakCheckbox = NSButton(
            checkboxWithTitle: "Render line breaks inside paragraphs",
            target: self,
            action: #selector(softBreakToggled(_:))
        )
        softBreakCheckbox.translatesAutoresizingMaskIntoConstraints = false
        softBreakCheckbox.font = NSFont.systemFont(ofSize: 13)
        softBreakCheckbox.state = PreferencesManager.shared.renderSoftBreaksAsLineBreaks ? .on : .off
        view.addSubview(softBreakCheckbox)

        softBreakDescriptionLabel = NSTextField(labelWithString:
            "When off (recommended), a single newline inside a paragraph flows as a space and "
            + "text reflows to the window width, as CommonMark specifies. Turn on to show every "
            + "newline as a visible break. Hard breaks — two spaces at the end of a line — always "
            + "break either way."
        )
        softBreakDescriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        softBreakDescriptionLabel.font = NSFont.systemFont(ofSize: 11)
        softBreakDescriptionLabel.textColor = .secondaryLabelColor
        softBreakDescriptionLabel.lineBreakMode = .byWordWrapping
        softBreakDescriptionLabel.maximumNumberOfLines = 0
        view.addSubview(softBreakDescriptionLabel)
    }

    private func setupEditorFontSection() {
        editorSectionLabel = makeSectionHeader("EDITOR")
        view.addSubview(editorSectionLabel)

        fontLabel = NSTextField(labelWithString: "Editor font:")
        fontLabel.translatesAutoresizingMaskIntoConstraints = false
        fontLabel.font = NSFont.systemFont(ofSize: 13)
        view.addSubview(fontLabel)

        fontPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
        fontPopUp.translatesAutoresizingMaskIntoConstraints = false
        fontPopUp.target = self
        fontPopUp.action = #selector(editorFontChanged(_:))
        fontPopUp.setAccessibilityLabel("Editor font")
        view.addSubview(fontPopUp)

        fontDescriptionLabel = NSTextField(labelWithString:
            "Applies to the source editor only. The preview pane's typography is "
            + "theme-driven and is not affected. Only monospaced fonts are listed, since "
            + "the editor relies on a fixed character width for its gutter and alignment."
        )
        fontDescriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        fontDescriptionLabel.font = NSFont.systemFont(ofSize: 11)
        fontDescriptionLabel.textColor = .secondaryLabelColor
        fontDescriptionLabel.lineBreakMode = .byWordWrapping
        fontDescriptionLabel.maximumNumberOfLines = 0
        view.addSubview(fontDescriptionLabel)

        reloadFontMenu()
    }

    private func setupStartupSection() {
        startupSectionLabel = makeSectionHeader("STARTUP")
        view.addSubview(startupSectionLabel)

        reopenSessionCheckbox = NSButton(
            checkboxWithTitle: "Reopen documents from last session",
            target: self,
            action: #selector(reopenSessionToggled(_:))
        )
        reopenSessionCheckbox.translatesAutoresizingMaskIntoConstraints = false
        reopenSessionCheckbox.font = NSFont.systemFont(ofSize: 13)
        reopenSessionCheckbox.state = PreferencesManager.shared.reopenLastSessionOnLaunch ? .on : .off
        view.addSubview(reopenSessionCheckbox)

        reopenSessionDescriptionLabel = NSTextField(labelWithString:
            "When on, starting Editorio after you quit it reopens the documents that were open. "
            + "Opening a file from Finder always shows just that file."
        )
        reopenSessionDescriptionLabel.translatesAutoresizingMaskIntoConstraints = false
        reopenSessionDescriptionLabel.font = NSFont.systemFont(ofSize: 11)
        reopenSessionDescriptionLabel.textColor = .secondaryLabelColor
        reopenSessionDescriptionLabel.lineBreakMode = .byWordWrapping
        reopenSessionDescriptionLabel.maximumNumberOfLines = 0
        view.addSubview(reopenSessionDescriptionLabel)
    }

    /// Rebuilds the popup's items from the installed monospaced families and
    /// restores the current selection.
    ///
    /// A previously-chosen font that is no longer installed is re-inserted as
    /// a disabled "(missing)" entry and left selected, rather than silently
    /// snapping to System Default. Snapping would discard the user's choice
    /// on the next interaction even though the font might come back (e.g. a
    /// font-manager app was temporarily disabled).
    private func reloadFontMenu() {
        let current = PreferencesManager.shared.editorFontName
        fontMenuNames = EditorFontProvider.availableMonospacedFontNames()

        fontPopUp.removeAllItems()
        fontPopUp.addItem(withTitle: Self.systemDefaultTitle)
        fontPopUp.menu?.addItem(.separator())
        for name in fontMenuNames {
            fontPopUp.addItem(withTitle: name)
        }

        guard let current = current, !current.isEmpty else {
            fontPopUp.selectItem(at: 0)
            return
        }
        if let idx = fontMenuNames.firstIndex(of: current) {
            // +2 skips the sentinel and the separator.
            fontPopUp.selectItem(at: idx + 2)
            return
        }
        // Chosen font is installed but not reported as monospaced (a family
        // whose base face lacks the trait), or is missing entirely. Either
        // way, show it so the selection is truthful.
        let title = EditorFontProvider.isResolvable(current) ? current : "\(current) (missing)"
        fontPopUp.addItem(withTitle: title)
        fontMenuNames.append(current)
        fontPopUp.selectItem(at: fontPopUp.numberOfItems - 1)
    }

    private func setupConstraints() {
        let headerHeight: CGFloat = 24

        NSLayoutConstraint.activate([
            renderingSectionLabel.topAnchor.constraint(equalTo: view.topAnchor, constant: contentInset),
            renderingSectionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            renderingSectionLabel.heightAnchor.constraint(equalToConstant: headerHeight),

            softBreakCheckbox.topAnchor.constraint(equalTo: renderingSectionLabel.bottomAnchor, constant: 8),
            softBreakCheckbox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            softBreakCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -contentInset),

            // Indent past the checkbox glyph, matching the Appearance tab's
            // "Follow System Appearance" description offset (contentInset + 18).
            softBreakDescriptionLabel.topAnchor.constraint(equalTo: softBreakCheckbox.bottomAnchor, constant: 4),
            softBreakDescriptionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset + 18),
            softBreakDescriptionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset),

            editorSectionLabel.topAnchor.constraint(equalTo: softBreakDescriptionLabel.bottomAnchor, constant: 24),
            editorSectionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            editorSectionLabel.heightAnchor.constraint(equalToConstant: headerHeight),

            fontLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            fontLabel.centerYAnchor.constraint(equalTo: fontPopUp.centerYAnchor),

            fontPopUp.topAnchor.constraint(equalTo: editorSectionLabel.bottomAnchor, constant: 8),
            fontPopUp.leadingAnchor.constraint(equalTo: fontLabel.trailingAnchor, constant: 8),
            // Bounded width: the font list contains long family names and an
            // unconstrained popup would stretch to the window edge.
            fontPopUp.widthAnchor.constraint(equalToConstant: 260),
            fontPopUp.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -contentInset),

            fontDescriptionLabel.topAnchor.constraint(equalTo: fontPopUp.bottomAnchor, constant: 6),
            fontDescriptionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            fontDescriptionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset),

            startupSectionLabel.topAnchor.constraint(equalTo: fontDescriptionLabel.bottomAnchor, constant: 24),
            startupSectionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            startupSectionLabel.heightAnchor.constraint(equalToConstant: headerHeight),

            reopenSessionCheckbox.topAnchor.constraint(equalTo: startupSectionLabel.bottomAnchor, constant: 8),
            reopenSessionCheckbox.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset),
            reopenSessionCheckbox.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor, constant: -contentInset),

            reopenSessionDescriptionLabel.topAnchor.constraint(equalTo: reopenSessionCheckbox.bottomAnchor, constant: 4),
            reopenSessionDescriptionLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: contentInset + 18),
            reopenSessionDescriptionLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -contentInset)
        ])
    }

    // MARK: - Helpers

    private func makeSectionHeader(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.attributedStringValue = NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 11, weight: .medium),
            .foregroundColor: NSColor.secondaryLabelColor,
            .kern: 0.5
        ])
        return label
    }

    // MARK: - Actions

    @objc private func softBreakToggled(_ sender: NSButton) {
        // The setter invalidates the render cache and posts the re-render
        // broadcast, so open previews update live — no extra work here.
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = (sender.state == .on)
    }

    @objc private func reopenSessionToggled(_ sender: NSButton) {
        // Takes effect at the next quit and launch; only the quit path changes now.
        PreferencesManager.shared.reopenLastSessionOnLaunch = (sender.state == .on)
        LaunchSessionRestore.shared.syncSuddenTermination()
    }

    @objc private func editorFontChanged(_ sender: NSPopUpButton) {
        let idx = sender.indexOfSelectedItem
        // Item 0 is the sentinel, item 1 the separator (unselectable).
        // Everything after maps into `fontMenuNames` at idx - 2.
        let nameIndex = idx - 2
        let newName: String? = (nameIndex >= 0 && nameIndex < fontMenuNames.count)
            ? fontMenuNames[nameIndex]
            : nil
        // The setter invalidates the font provider's cache and the
        // highlighter's baked-font cache, then posts the re-render
        // broadcast — open editors re-font live. No extra work here.
        PreferencesManager.shared.editorFontName = newName
    }
}
