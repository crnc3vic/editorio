//
//  EditorioFindBar.swift
//  Editorio
//
//  Defect §1.
//  Custom find bar that lives at the ContentContainerViewController level,
//  sibling of (and rendered above) the gutter / editor / minimap so it is
//  never occluded by the line-number column.
//
//  Layout per spec:
//    [search ── flexes] [◀] [▶] [Aa] [W] [.*] [↻] ["3 of 27"] [✕]
//  Padding: 12 pt left/right, 6 pt top/bottom. Height: 30 pt.
//

import Cocoa
import os.log

extension Notification.Name {
    /// Posted by `EditorioFindBar` when the replace row is shown / hidden
    /// so the host controller can re-size the editor's top inset.
    static let editorioFindBarHeightDidChange = Notification.Name("EditorioFindBarHeightDidChange")
}

/// Search options surfaced by the find bar.
struct EditorioFindBarOptions: Equatable {
    var caseSensitive: Bool = false
    var wholeWord: Bool = false
    var regex: Bool = false
    var wrap: Bool = true
}

/// Delegate called by `EditorioFindBar` for query / navigation events.
protocol EditorioFindBarDelegate: AnyObject {
    func findBar(_ findBar: EditorioFindBar, didChangeQuery query: String, options: EditorioFindBarOptions)
    func findBarDidRequestNext(_ findBar: EditorioFindBar)
    func findBarDidRequestPrevious(_ findBar: EditorioFindBar)
    func findBarDidRequestClose(_ findBar: EditorioFindBar)

    /// User clicked "Replace" (or pressed Return in the replace field) —
    /// replace the **current** match with `replacement`, then advance to
    /// the next match. Implementations may no-op when the active editor
    /// is read-only.
    func findBar(_ findBar: EditorioFindBar, didRequestReplaceWith replacement: String)

    /// User clicked "Replace All" — replace every match with
    /// `replacement` in a single undoable batch.
    func findBar(_ findBar: EditorioFindBar, didRequestReplaceAllWith replacement: String)
}

extension EditorioFindBarDelegate {
    // Defaults so existing tests / older delegate implementations keep
    // compiling while replace is being adopted incrementally.
    func findBar(_ findBar: EditorioFindBar, didRequestReplaceWith replacement: String) {}
    func findBar(_ findBar: EditorioFindBar, didRequestReplaceAllWith replacement: String) {}
}

/// Theme-aware horizontal find bar. Always positioned by its parent so that
/// its frame spans the full editor pane (sidebar trailing → minimap leading)
/// and sits on top of every editor child view.
final class EditorioFindBar: NSView {

    // MARK: - Public

    /// Spec-defined intrinsic height of a single (find-only) row.
    static let preferredHeight: CGFloat = 30

    /// Total height when the replace row is expanded — find row + replace row.
    static let preferredHeightWithReplace: CGFloat = 60

    /// Delegate notified of query / navigation events.
    weak var delegate: EditorioFindBarDelegate?

    /// Current text in the search field.
    var query: String { searchField.stringValue }

    /// Current text in the replace field. Empty when replace row is collapsed.
    var replacement: String { replaceField.stringValue }

    /// Whether the replace row is currently visible.
    private(set) var isReplaceVisible: Bool = false

    /// Returns the height the bar should currently occupy given replace
    /// visibility. Used by the host to size the editor inset.
    var currentPreferredHeight: CGFloat {
        isReplaceVisible ? Self.preferredHeightWithReplace : Self.preferredHeight
    }

    /// Current option toggles.
    var options: EditorioFindBarOptions {
        EditorioFindBarOptions(
            caseSensitive: caseButton.state == .on,
            wholeWord: wordButton.state == .on,
            regex: regexButton.state == .on,
            wrap: wrapButton.state == .on
        )
    }

    /// Updates the right-hand "<n> of <total>" text. Pass total == 0 to clear.
    func setMatchCount(currentIndex: Int, total: Int) {
        if total == 0 {
            matchCounterLabel.stringValue = ""
        } else {
            matchCounterLabel.stringValue = "\(currentIndex) of \(total)"
        }
    }

    /// Focuses the search field and selects any pre-filled text.
    func focusSearchField() {
        window?.makeFirstResponder(searchField)
        searchField.currentEditor()?.selectAll(nil)
    }

    /// Pre-fills the search field without firing the change delegate.
    func setQuerySilently(_ text: String) {
        suppressDelegate = true
        searchField.stringValue = text
        suppressDelegate = false
    }

    /// Show or hide the replace row. Idempotent. The host controller
    /// must call `notifyHeightChanged` (or rely on the delegate's
    /// `findBarDidRequestHeightChange`) so the editor inset re-syncs.
    func setReplaceVisible(_ visible: Bool) {
        guard isReplaceVisible != visible else { return }
        isReplaceVisible = visible
        replaceRowHeightConstraint?.constant = visible ? Self.preferredHeight : 0
        replaceField.isHidden = !visible
        replaceButton.isHidden = !visible
        replaceAllButton.isHidden = !visible
        replaceFieldLeadingConstraint?.constant = visible ? 12 : 0
        toggleReplaceButton.state = visible ? .on : .off
        applyTheme()
        invalidateIntrinsicContentSize()
        if visible {
            // Toggling to visible without focusing replace would feel
            // odd — but the user's primary action is still finding, so
            // we keep search-field focus. Replace gets focus only when
            // the user clicks into it.
        }
    }

    /// Focuses the replace field (used when entering replace mode via
    /// a menu item that explicitly wants the user typing replacements).
    func focusReplaceField() {
        if !isReplaceVisible { setReplaceVisible(true) }
        window?.makeFirstResponder(replaceField)
        replaceField.currentEditor()?.selectAll(nil)
    }

    /// Width of the host-imposed bar — used internally so we never
    /// rely on `bounds.width` during constraint setup.
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: currentPreferredHeight)
    }

    // MARK: - Subviews

    private let searchField: NSSearchField
    private let prevButton: NSButton
    private let nextButton: NSButton
    private let caseButton: NSButton
    private let wordButton: NSButton
    private let regexButton: NSButton
    private let wrapButton: NSButton
    private let toggleReplaceButton: NSButton
    private let matchCounterLabel: NSTextField
    private let closeButton: NSButton

    // Replace row.
    private let replaceField: NSSearchField
    private let replaceButton: NSButton
    private let replaceAllButton: NSButton

    private var replaceRowHeightConstraint: NSLayoutConstraint?
    private var replaceFieldLeadingConstraint: NSLayoutConstraint?

    private var suppressDelegate = false

    // MARK: - Init

    override init(frame frameRect: NSRect) {
        searchField = NSSearchField()
        prevButton = Self.makeIconButton(symbol: "chevron.left", fallback: "◀")
        nextButton = Self.makeIconButton(symbol: "chevron.right", fallback: "▶")
        caseButton = Self.makeToggleButton(title: "Aa", tooltip: "Match case")
        wordButton = Self.makeToggleButton(title: "W", tooltip: "Whole word")
        regexButton = Self.makeToggleButton(title: ".*", tooltip: "Regular expression")
        wrapButton = Self.makeToggleButton(title: "↻", tooltip: "Wrap around")
        wrapButton.state = .on // wrap defaults to on per spec
        toggleReplaceButton = Self.makeToggleButton(title: "⇄", tooltip: "Toggle Replace")
        matchCounterLabel = NSTextField(labelWithString: "")
        closeButton = Self.makeIconButton(symbol: "xmark", fallback: "✕")

        replaceField = NSSearchField()
        replaceField.translatesAutoresizingMaskIntoConstraints = false
        replaceField.placeholderString = "Replace"; replaceField.setAccessibilityLabel("Replace with")
        replaceField.font = .systemFont(ofSize: 12)
        replaceField.isHidden = true
        replaceField.sendsWholeSearchString = false
        replaceField.sendsSearchStringImmediately = false
        // Hide the magnifying-glass search icon and cancel button so it
        // looks like a plain rounded text input that visually matches the
        // Find field's bezel style.
        if let cell = replaceField.cell as? NSSearchFieldCell {
            cell.searchButtonCell = nil
            cell.cancelButtonCell = nil
        }
        replaceField.identifier = NSUserInterfaceItemIdentifier("EditorioFindBar.ReplaceField")

        replaceButton = NSButton(title: "Replace", target: nil, action: nil)
        replaceButton.translatesAutoresizingMaskIntoConstraints = false
        replaceButton.bezelStyle = .rounded
        replaceButton.controlSize = .small
        replaceButton.font = .systemFont(ofSize: 11, weight: .medium)
        replaceButton.isHidden = true
        replaceButton.identifier = NSUserInterfaceItemIdentifier("EditorioFindBar.ReplaceButton")

        replaceAllButton = NSButton(title: "All", target: nil, action: nil)
        replaceAllButton.translatesAutoresizingMaskIntoConstraints = false
        replaceAllButton.bezelStyle = .rounded
        replaceAllButton.controlSize = .small
        replaceAllButton.font = .systemFont(ofSize: 11, weight: .medium)
        replaceAllButton.isHidden = true
        replaceAllButton.identifier = NSUserInterfaceItemIdentifier("EditorioFindBar.ReplaceAllButton")

        super.init(frame: frameRect)

        setIdentifier()
        wantsLayer = true
        translatesAutoresizingMaskIntoConstraints = false

        configureSearchField()
        configureReplaceField()
        layoutSubviews()
        wireActions()
        applyTheme()
        observeThemeChanges()

        configureAccessibility()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Identifier

    private func setIdentifier() {
        identifier = NSUserInterfaceItemIdentifier("EditorioFindBar")
    }

    private func configureAccessibility() {
        setAccessibilityLabel("Find Bar")
        setAccessibilityRole(.toolbar)
    }

    // MARK: - Configuration

    private func configureSearchField() {
        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.placeholderString = "Find"; searchField.setAccessibilityLabel("Find")
        // **D-043: no `target`/`action` here on purpose.**
        // `searchField.action` AND `controlTextDidChange` both fired for every
        // keystroke, so the whole-file scan and the full highlight pass ran
        // TWICE per character — visible as paired identical rows throughout
        // profiling traces.
        //
        // `controlTextDidChange` is the survivor because it is not optional: the
        // delegate is required anyway for Enter / Esc / Tab handling below, and
        // it reports every text mutation including paste and dictation.
        // `NSSearchField.action` additionally fires on Enter, which would have
        // made the "immediate on Enter" path run a redundant second pass.
        //
        // If a future change needs `searchField.action`, it must remove
        // `controlTextDidChange`'s forwarding in the same edit — never add a
        // second trigger alongside it.
        searchField.sendsWholeSearchString = false
        searchField.sendsSearchStringImmediately = true
        // Forward Enter/Shift-Enter and Esc through the searchField's editor
        searchField.delegate = self
        searchField.identifier = NSUserInterfaceItemIdentifier("EditorioFindBar.SearchField")
    }

    private func configureReplaceField() {
        // Same delegate so Esc / Return inside the replace field has
        // the same close / commit semantics as the search field.
        replaceField.delegate = self
    }

    private func layoutSubviews() {
        addSubview(searchField)
        addSubview(prevButton)
        addSubview(nextButton)
        addSubview(caseButton)
        addSubview(wordButton)
        addSubview(regexButton)
        addSubview(wrapButton)
        addSubview(toggleReplaceButton)
        addSubview(matchCounterLabel)
        addSubview(closeButton)
        addSubview(replaceField)
        addSubview(replaceButton)
        addSubview(replaceAllButton)

        matchCounterLabel.translatesAutoresizingMaskIntoConstraints = false
        matchCounterLabel.font = .systemFont(ofSize: 11)
        // textColor is set by applyTheme() — no hardcoded NSColor here per §1a.
        matchCounterLabel.lineBreakMode = .byClipping
        matchCounterLabel.setContentHuggingPriority(.required, for: .horizontal)

        let spacing: CGFloat = 6
        let topPadding: CGFloat = 6
        let leftPadding: CGFloat = 12
        let rightPadding: CGFloat = 12
        let rowHeight: CGFloat = Self.preferredHeight - (topPadding * 2) // 18 pt content per row
        let findRowHeight: CGFloat = Self.preferredHeight

        // Find row: anchored to the top of the bar with a fixed
        // 30 pt height. Replace row sits beneath it with a 0/30 pt
        // height controlled by `replaceRowHeightConstraint`.
        let replaceRowHeight = replaceField.heightAnchor.constraint(equalToConstant: 0)
        replaceRowHeightConstraint = replaceRowHeight

        let replaceLeading = replaceField.leadingAnchor.constraint(
            equalTo: leadingAnchor,
            constant: 0
        )
        replaceFieldLeadingConstraint = replaceLeading

        // Order (right-to-left for trailing chain):
        //   close ← matchCounter ← toggleReplace ← wrap ← regex ← word ← case ← next ← prev
        // Search field flexes between leading and prev.

        NSLayoutConstraint.activate([
            // Find row top — flush with top of bar.
            searchField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: leftPadding),
            searchField.topAnchor.constraint(equalTo: topAnchor, constant: topPadding),
            searchField.heightAnchor.constraint(equalToConstant: rowHeight),
            searchField.trailingAnchor.constraint(equalTo: prevButton.leadingAnchor, constant: -spacing),

            prevButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            prevButton.trailingAnchor.constraint(equalTo: nextButton.leadingAnchor, constant: -2),

            nextButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            nextButton.trailingAnchor.constraint(equalTo: caseButton.leadingAnchor, constant: -spacing),

            caseButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            caseButton.trailingAnchor.constraint(equalTo: wordButton.leadingAnchor, constant: -2),

            wordButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            wordButton.trailingAnchor.constraint(equalTo: regexButton.leadingAnchor, constant: -2),

            regexButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            regexButton.trailingAnchor.constraint(equalTo: wrapButton.leadingAnchor, constant: -2),

            wrapButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            wrapButton.trailingAnchor.constraint(equalTo: toggleReplaceButton.leadingAnchor, constant: -2),

            toggleReplaceButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            toggleReplaceButton.trailingAnchor.constraint(equalTo: matchCounterLabel.leadingAnchor, constant: -spacing),

            matchCounterLabel.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            matchCounterLabel.trailingAnchor.constraint(equalTo: closeButton.leadingAnchor, constant: -spacing),

            closeButton.centerYAnchor.constraint(equalTo: searchField.centerYAnchor),
            closeButton.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -rightPadding),

            // Replace row — pinned beneath the find row. Heights are
            // animatable via `replaceRowHeightConstraint`.
            replaceLeading,
            replaceField.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: topPadding),
            replaceRowHeight,

            replaceField.trailingAnchor.constraint(equalTo: replaceButton.leadingAnchor, constant: -spacing),
            replaceButton.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceButton.trailingAnchor.constraint(equalTo: replaceAllButton.leadingAnchor, constant: -spacing),
            replaceAllButton.centerYAnchor.constraint(equalTo: replaceField.centerYAnchor),
            replaceAllButton.trailingAnchor.constraint(equalTo: closeButton.trailingAnchor),
        ])

        _ = findRowHeight   // explicit doc anchor; consumed via container's height constant.
    }

    private func wireActions() {
        prevButton.target = self
        prevButton.action = #selector(previousTapped)

        nextButton.target = self
        nextButton.action = #selector(nextTapped)

        caseButton.target = self
        caseButton.action = #selector(toggleChanged)

        wordButton.target = self
        wordButton.action = #selector(toggleChanged)

        regexButton.target = self
        regexButton.action = #selector(toggleChanged)

        wrapButton.target = self
        wrapButton.action = #selector(toggleChanged)

        toggleReplaceButton.target = self
        toggleReplaceButton.action = #selector(toggleReplaceTapped)

        closeButton.target = self
        closeButton.action = #selector(closeTapped)

        replaceButton.target = self
        replaceButton.action = #selector(replaceTapped)

        replaceAllButton.target = self
        replaceAllButton.action = #selector(replaceAllTapped)
    }

    // MARK: - Actions

    @objc private func searchFieldChanged() {
        guard !suppressDelegate else { return }
        delegate?.findBar(self, didChangeQuery: searchField.stringValue, options: options)
    }

    @objc private func previousTapped() {
        delegate?.findBarDidRequestPrevious(self)
    }

    @objc private func nextTapped() {
        delegate?.findBarDidRequestNext(self)
    }

    @objc private func toggleChanged() {
        // re-apply the theme palette so a freshly-toggled
        // button immediately picks up `toggleActiveFg/Bg` (or reverts to
        // `iconTint`). Without this the only repaint is on the next theme
        // notification, leaving stale tints between clicks.
        applyTheme()
        delegate?.findBar(self, didChangeQuery: searchField.stringValue, options: options)
    }

    @objc private func toggleReplaceTapped() {
        setReplaceVisible(!isReplaceVisible)
        // Notify host so the editor inset re-syncs.
        NotificationCenter.default.post(name: .editorioFindBarHeightDidChange, object: self)
    }

    @objc private func replaceTapped() {
        delegate?.findBar(self, didRequestReplaceWith: replaceField.stringValue)
    }

    @objc private func replaceAllTapped() {
        delegate?.findBar(self, didRequestReplaceAllWith: replaceField.stringValue)
    }

    @objc private func closeTapped() {
        delegate?.findBarDidRequestClose(self)
    }

    // MARK: - Theme

    private func observeThemeChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeChanged),
            name: .themeDidChange,
            object: nil
        )
    }

    @objc private func themeChanged() { applyTheme() }

    /// every color the find bar paints is read from the
    /// active theme's `FindBarPalette`. Zero hardcoded NSColors live in
    /// this view; even the system-drawn search field bezel inherits the
    /// theme polarity through `appearance`.
    private func applyTheme() {
        let theme = ThemeManager.shared.currentTheme
        let palette = theme.findBarPalette

        // Match the system-drawn NSSearchField / button bezels to the theme
        // polarity so they don't blow out white text on a light bar (or vice
        // versa) when the user runs the app in macOS dark mode but picks a
        // light theme (or the inverse).
        //
        // Trade-off: focus rings, the search-field magnifying-glass / clear
        // glyphs, and hover states are also drawn against the forced
        // appearance. They follow the theme polarity, not the user's macOS
        // setting. Accepted vs. the alternative (white text on a light bar
        // when macOS dark mode + light theme).
        appearance = NSAppearance(named: palette.isDark ? .darkAqua : .aqua)

        layer?.backgroundColor = palette.background.cgColor

        // 1 px bottom border for visual separation — themed.
        let border = layer?.sublayers?.first(where: { $0.name == "EditorioFindBar.border" })
            ?? {
                let b = CALayer()
                b.name = "EditorioFindBar.border"
                layer?.addSublayer(b)
                return b
            }()
        border.backgroundColor = palette.border.cgColor

        // Search field — explicit text + placeholder colors so the system
        // doesn't fall back to NSColor.labelColor (which can be white in
        // dark NSAppearance even when the active *theme* is light).
        applySearchFieldColors(palette: palette)
        applyReplaceFieldColors(palette: palette)

        // Match counter label — themed (was a hardcoded system color).
        matchCounterLabel.textColor = palette.matchCounter

        // Icon-only chevrons + close button: tint with `findBar.iconTint`.
        for btn in [prevButton, nextButton, closeButton] {
            btn.contentTintColor = palette.iconTint
        }

        // Replace push-buttons inherit the standard system bezel; we only
        // tint the title color via the cell's attributedTitle so it
        // legibly contrasts the bar's own background.
        for btn in [replaceButton, replaceAllButton] {
            applyReplaceButtonTitle(btn, palette: palette)
        }

        // Toggle buttons (case / word / regex / wrap / replace toggle):
        // off → iconTint, on → toggleActiveFg with a subtle
        // toggleActiveBg layer.
        for btn in [caseButton, wordButton, regexButton, wrapButton, toggleReplaceButton] {
            applyToggleColors(button: btn, palette: palette)
        }
    }

    /// Applies the palette to the search field's text + placeholder colors.
    /// we do NOT mutate `searchField.currentEditor()`
    /// directly. AppKit shares one field editor per window across every
    /// NSTextField; setting its `textColor`/`insertionPointColor` here would
    /// leak find-bar palette colors into other text fields (e.g. Preferences
    /// sheets) until they reattached the editor. Setting `searchField.textColor`
    /// (which forwards to the cell) is sufficient — NSSearchField re-applies
    /// the cell's text color to the field editor on next focus.
    private func applySearchFieldColors(palette: FindBarPalette) {
        searchField.textColor = palette.foreground
        // Placeholder — assemble an attributed string so we can pin the
        // color (NSSearchField's default placeholderString uses
        // `placeholderTextColor`, which ignores our theme).
        let placeholder = NSAttributedString(
            string: searchField.placeholderString ?? "Find",
            attributes: [.foregroundColor: palette.placeholder]
        )
        searchField.placeholderAttributedString = placeholder
    }

    private func applyReplaceFieldColors(palette: FindBarPalette) {
        replaceField.textColor = palette.foreground
        let placeholder = NSAttributedString(
            string: replaceField.placeholderString ?? "Replace",
            attributes: [.foregroundColor: palette.placeholder]
        )
        replaceField.placeholderAttributedString = placeholder
    }

    private func applyReplaceButtonTitle(_ button: NSButton, palette: FindBarPalette) {
        let attributed = NSAttributedString(
            string: button.title,
            attributes: [
                .foregroundColor: palette.foreground,
                .font: NSFont.systemFont(ofSize: 11, weight: .medium)
            ]
        )
        button.attributedTitle = attributed
    }

    /// Applies on/off color states to a toggle button per the §1a spec.
    private func applyToggleColors(button: NSButton, palette: FindBarPalette) {
        let isActive = (button.state == .on)
        button.contentTintColor = isActive ? palette.toggleActiveFg : palette.iconTint
        // Render a discreet rounded-rect background when active. We use a
        // CALayer hosted on the button so the active fill never bleeds into
        // hover/system bezels.
        button.wantsLayer = true
        let layerName = "EditorioFindBar.toggleActiveBg"
        if isActive {
            let bgLayer: CALayer
            if let existing = button.layer?.sublayers?.first(where: { $0.name == layerName }) {
                bgLayer = existing
            } else {
                bgLayer = CALayer()
                bgLayer.name = layerName
                bgLayer.zPosition = -1
                bgLayer.cornerRadius = 4
                button.layer?.insertSublayer(bgLayer, at: 0)
            }
            bgLayer.frame = button.bounds.insetBy(dx: 1, dy: 1)
            bgLayer.backgroundColor = palette.toggleActiveBg.cgColor
        } else {
            button.layer?.sublayers?
                .first(where: { $0.name == layerName })?
                .removeFromSuperlayer()
        }
    }

    override func layout() {
        super.layout()
        if let border = layer?.sublayers?.first(where: { $0.name == "EditorioFindBar.border" }) {
            border.frame = CGRect(x: 0, y: 0, width: bounds.width, height: 1)
        }
        // Keep the toggle-active background layer pinned to its host button
        // through window resizes / live layout passes.
        for btn in [caseButton, wordButton, regexButton, wrapButton, toggleReplaceButton] {
            if let bg = btn.layer?.sublayers?.first(where: { $0.name == "EditorioFindBar.toggleActiveBg" }) {
                bg.frame = btn.bounds.insetBy(dx: 1, dy: 1)
            }
        }
    }

    // MARK: - Factory helpers

    private static func makeIconButton(symbol: String, fallback: String) -> NSButton {
        let btn: NSButton
        if let image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) {
            btn = NSButton(image: image, target: nil, action: nil)
        } else {
            btn = NSButton(title: fallback, target: nil, action: nil)
        }
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.bezelStyle = .inline
        btn.isBordered = false
        btn.imageScaling = .scaleProportionallyDown
        btn.setButtonType(.momentaryPushIn)
        btn.widthAnchor.constraint(equalToConstant: 22).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return btn
    }

    private static func makeToggleButton(title: String, tooltip: String) -> NSButton {
        let btn = NSButton(title: title, target: nil, action: nil)
        btn.translatesAutoresizingMaskIntoConstraints = false
        btn.setButtonType(.toggle)
        btn.bezelStyle = .recessed
        btn.toolTip = tooltip
        btn.font = .systemFont(ofSize: 11, weight: .medium)
        btn.widthAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        btn.heightAnchor.constraint(equalToConstant: 22).isActive = true
        return btn
    }
}

// MARK: - NSSearchFieldDelegate / NSTextFieldDelegate (Esc / Return / Shift-Return)

extension EditorioFindBar: NSSearchFieldDelegate {
    func control(_ control: NSControl,
                 textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.cancelOperation(_:)):
            delegate?.findBarDidRequestClose(self)
            return true
        case #selector(NSResponder.insertNewline(_:)):
            // Return inside the replace field commits a single replace
            // and advances; in the search field it's the next-match
            // affordance (parity with NSTextFinder).
            if control === replaceField {
                delegate?.findBar(self, didRequestReplaceWith: replaceField.stringValue)
            } else {
                delegate?.findBarDidRequestNext(self)
            }
            return true
        case #selector(NSResponder.insertTab(_:)):
            // Tab in the search field moves focus to the replace field
            // (when visible). Tab in the replace field cycles back to
            // the search field.
            if control === searchField && isReplaceVisible {
                window?.makeFirstResponder(replaceField)
                replaceField.currentEditor()?.selectAll(nil)
                return true
            } else if control === replaceField {
                window?.makeFirstResponder(searchField)
                searchField.currentEditor()?.selectAll(nil)
                return true
            }
            return false
        case #selector(NSResponder.insertBacktab(_:)):
            // Shift-Tab in the replace field returns to the search
            // field; in the search field it moves to the replace field
            // when visible (mirrors Tab direction for consistency).
            if control === replaceField {
                window?.makeFirstResponder(searchField)
                searchField.currentEditor()?.selectAll(nil)
                return true
            } else if control === searchField && isReplaceVisible {
                window?.makeFirstResponder(replaceField)
                replaceField.currentEditor()?.selectAll(nil)
                return true
            }
            return false
        case Selector(("noop:")):
            return false
        default:
            return false
        }
    }

    func controlTextDidChange(_ obj: Notification) {
        // Only the search field drives a fresh find pass; replace-field
        // edits do nothing until the user hits Replace / Replace All.
        if let field = obj.object as? NSControl, field === replaceField {
            return
        }
        searchFieldChanged()
    }
}
