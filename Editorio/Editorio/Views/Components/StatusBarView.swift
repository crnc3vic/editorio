//
//  StatusBarView.swift
//  Editorio
//
//  Clean status bar with no empty placeholder segments,
//  spec-mandated order, conditional selection info, and 1pt vertical
//  dividers between segments.
//

import Cocoa

/// Compact 22pt-tall bottom status bar. Segments are added/removed from
/// the view hierarchy based on relevance — there are no empty placeholder
/// spaces. Order (left → right):
///   `Ln N, Col N` → selection info* → indentation → EOL → encoding → language
/// * Selection appears only when the user has a non-zero selection.
class StatusBarView: NSView {
    
    // MARK: - Public Closures
    
    var onZoomIn: (() -> Void)?
    var onZoomOut: (() -> Void)?
    
    // MARK: - Selection info format
    
    /// Format used for the selection segment, pinned in a single constant
    /// per spec so it can be tested deterministically. `count` is character
    /// count, `lines` is line count of the selection (≥ 1).
    static func selectionString(chars: Int, lines: Int) -> String {
        // English-only for the moment; localisable via NSLocalizedString later.
        let charNoun = (chars == 1) ? "char" : "chars"
        let lineNoun = (lines == 1) ? "line" : "lines"
        return "\(chars) \(charNoun), \(lines) \(lineNoun)"
    }
    
    // MARK: - Subviews
    
    private var lineLabel: NSTextField!
    private var positionText = "Ln 1, Col 1"
    private var selectionLabel: NSTextField?
    private var indentLabel: NSTextField?
    private var eolLabel: NSTextField?
    private var encodingLabel: NSTextField?
    private var documentTypeLabel: NSTextField?
    private var wordCountLabel: NSTextField?
    private(set) lazy var wordCounter = WordCounter(self)
    private var zoomOutButton: NSButton!
    private var zoomPercentLabel: NSTextField!
    private var zoomInButton: NSButton!
    private var topBorder: NSView!
    
    /// 1pt-wide divider lines positioned between segments. Owned/managed
    /// dynamically as segments are added/removed.
    private var dividers: [NSView] = []
    
    /// Stack view that owns the conditional segment chain on the left.
    /// Using a stack view means hidden segments are removed cleanly with
    /// no reserved space — exactly per spec.
    private var leftStack: NSStackView!
    
    /// Stack view for the right side (zoom controls).
    private var rightStack: NSStackView!
    
    // MARK: - Initialization
    
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        setupThemeObserver()
        applyTheme()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
        setupThemeObserver()
        applyTheme()
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Setup
    
    private func setupView() {
        wantsLayer = true
        
        // Top 1px border
        let border = NSView()
        border.translatesAutoresizingMaskIntoConstraints = false
        border.wantsLayer = true
        addSubview(border)
        topBorder = border
        
        // Left stack — line label + conditional segments + dividers.
        leftStack = NSStackView()
        leftStack.translatesAutoresizingMaskIntoConstraints = false
        leftStack.orientation = .horizontal
        leftStack.alignment = .centerY
        leftStack.spacing = 8
        leftStack.distribution = .fill
        addSubview(leftStack)
        
        // Right stack — zoom controls (always present).
        rightStack = NSStackView()
        rightStack.translatesAutoresizingMaskIntoConstraints = false
        rightStack.orientation = .horizontal
        rightStack.alignment = .centerY
        rightStack.spacing = 2
        rightStack.distribution = .fill
        addSubview(rightStack)
        
        // Build the line label (always present, never truncated).
        lineLabel = makeLabel(positionText)
        // Line label is the always-on left anchor — keep its compression
        // resistance high so other segments yield first.
        lineLabel.setContentCompressionResistancePriority(.required, for: .horizontal)
        leftStack.addArrangedSubview(lineLabel)
        
        // Conditional segments are added on first update and removed when
        // their value goes empty. They are NOT added at construction.
        
        // Right side: zoom controls (always present, never empty).
        zoomOutButton = makeZoomButton(
            symbolName: "minus.magnifyingglass", fallback: "minus",
            action: #selector(zoomOutTapped)
        )
        zoomPercentLabel = NSTextField(labelWithString: "100%")
        zoomPercentLabel.translatesAutoresizingMaskIntoConstraints = false
        zoomPercentLabel.font = NSFont.systemFont(ofSize: 11, weight: .medium)
        zoomPercentLabel.alignment = .center
        zoomPercentLabel.isEditable = false
        zoomPercentLabel.isBordered = false
        zoomPercentLabel.drawsBackground = false
        zoomPercentLabel.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        zoomInButton = makeZoomButton(
            symbolName: "plus.magnifyingglass", fallback: "plus",
            action: #selector(zoomInTapped)
        )
        rightStack.addArrangedSubview(zoomOutButton)
        rightStack.addArrangedSubview(zoomPercentLabel)
        rightStack.addArrangedSubview(zoomInButton)
        
        setupConstraints()
    }
    
    private func setupConstraints() {
        NSLayoutConstraint.activate([
            // Top border
            topBorder.topAnchor.constraint(equalTo: topAnchor),
            topBorder.leadingAnchor.constraint(equalTo: leadingAnchor),
            topBorder.trailingAnchor.constraint(equalTo: trailingAnchor),
            topBorder.heightAnchor.constraint(equalToConstant: 1),
            
            // Left stack — leading 8pt, vertically centered.
            leftStack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 8),
            leftStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            // Right stack — trailing 6pt, vertically centered.
            rightStack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -6),
            rightStack.centerYAnchor.constraint(equalTo: centerYAnchor),
            
            // Guarantee left and right stacks never overlap.
            // The left stack must compress (truncating its labels) before
            // it bumps the zoom controls.
            leftStack.trailingAnchor.constraint(
                lessThanOrEqualTo: rightStack.leadingAnchor, constant: -8
            ),
            
            // Zoom button sizes.
            zoomInButton.widthAnchor.constraint(equalToConstant: 20),
            zoomInButton.heightAnchor.constraint(equalToConstant: 20),
            zoomOutButton.widthAnchor.constraint(equalToConstant: 20),
            zoomOutButton.heightAnchor.constraint(equalToConstant: 20),
            zoomPercentLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: 36)
        ])
    }
    
    // MARK: - Factory Helpers
    
    private func makeLabel(_ text: String) -> NSTextField {
        let label = NSTextField(labelWithString: text)
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        label.textColor = labelColor
        label.isEditable = false
        label.isBordered = false
        label.drawsBackground = false
        // When the bar is narrow, optional segments must
        // truncate with an ellipsis (tooltips supplied by their setters
        // so the user can hover to see the full value).
        label.lineBreakMode = .byTruncatingTail
        label.cell?.usesSingleLineMode = true
        // Hugging priority high so segments don't grow past their content,
        // compression resistance LOW so they shrink before the right side
        // (zoom controls) gets pushed off the edge.
        label.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }
    
    private func makeDivider() -> NSView {
        let divider = NSView()
        divider.translatesAutoresizingMaskIntoConstraints = false
        divider.wantsLayer = true
        divider.layer?.backgroundColor = dividerColor.cgColor
        divider.widthAnchor.constraint(equalToConstant: 1).isActive = true
        divider.heightAnchor.constraint(equalToConstant: 12).isActive = true
        return divider
    }
    
    private var labelColor: NSColor { ThemeManager.shared.currentTheme.textColor.withAlphaComponent(0.7) }

    private var dividerColor: NSColor {
        ThemeManager.shared.currentTheme.textColor.withAlphaComponent(0.2)
    }
    
    private func makeZoomButton(symbolName: String, fallback: String, action: Selector) -> NSButton {
        let button: NSButton
        if let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) {
            button = NSButton(image: image, target: self, action: action)
        } else if let image = NSImage(systemSymbolName: fallback, accessibilityDescription: nil) {
            button = NSButton(image: image, target: self, action: action)
        } else {
            let title = symbolName.contains("plus") ? "+" : "−"
            button = NSButton(title: title, target: self, action: action)
        }
        button.translatesAutoresizingMaskIntoConstraints = false
        button.bezelStyle = .inline
        button.isBordered = false
        button.imageScaling = .scaleProportionallyDown
        button.setButtonType(.momentaryPushIn)
        if let symbolImage = button.image {
            let config = NSImage.SymbolConfiguration(pointSize: 14, weight: .regular)
            button.image = symbolImage.withSymbolConfiguration(config)
        }
        return button
    }
    
    // MARK: - Actions
    
    @objc private func zoomInTapped() { onZoomIn?() }
    @objc private func zoomOutTapped() { onZoomOut?() }
    
    // MARK: - Public Update Methods
    
    /// Updates the line number (column unchanged at 1).
    func updateLineNumber(_ line: Int) {
        setPosition("Ln \(line)")
    }
    
    /// Updates the line + column display.
    func updateLineColumn(line: Int, column: Int) {
        setPosition("Ln \(line), Col \(column)")
    }

    /// A caret move during a flash message shows once the message has left.
    private func setPosition(_ text: String) {
        positionText = text
        if flashTimer == nil { lineLabel.stringValue = text }
    }
    
    /// Updates (or creates / removes) the selection segment.
    /// Pass `chars == 0` to remove the segment cleanly.
    func updateSelection(chars: Int, lines: Int) {
        wordCounter.selectionDidChange()
        if chars <= 0 {
            removeSegment(label: selectionLabel)
            selectionLabel = nil
            return
        }
        let text = Self.selectionString(chars: chars, lines: lines)
        if let existing = selectionLabel {
            existing.stringValue = text
            existing.toolTip = text
            return
        }
        let lbl = makeLabel(text)
        lbl.toolTip = text
        selectionLabel = lbl
        // Insert right after the line label (left-most variable segment).
        insertSegment(lbl, after: lineLabel)
    }
    
    /// Updates the indentation segment ("Spaces: 4" / "Tabs" / "Mixed").
    /// Pass an empty / nil string to remove the segment cleanly.
    func updateIndentation(_ description: String) {
        updateOptionalSegment(&indentLabel,
                              text: description,
                              insertAfter: sizeRestrictionLabel ?? selectionLabel ?? lineLabel)
    }
    
    /// Updates the line-ending segment ("LF" / "CRLF" / "CR").
    func updateLineEnding(_ name: String) {
        updateOptionalSegment(&eolLabel,
                              text: name,
                              insertAfter: indentLabel ?? sizeRestrictionLabel ?? selectionLabel ?? lineLabel)
    }
    
    /// Updates the encoding segment.
    func updateEncoding(_ name: String) {
        updateOptionalSegment(&encodingLabel,
                              text: name,
                              insertAfter: eolLabel ?? indentLabel ?? sizeRestrictionLabel ?? selectionLabel ?? lineLabel)
    }
    
    /// Updates the document type / language segment (right-most segment in
    /// the left stack, immediately before the right-side zoom controls).
    func updateDocumentType(_ typeName: String) {
        wordCounter.textDidChange()
        updateOptionalSegment(&documentTypeLabel,
                              text: typeName,
                              insertAfter: encodingLabel ?? eolLabel ?? indentLabel ?? sizeRestrictionLabel ?? selectionLabel ?? lineLabel)
    }
    
    /// The length of a Markdown text, after its type.
    func updateWordCount(_ text: String, tooltip: String) {
        updateOptionalSegment(&wordCountLabel, text: text, insertAfter: documentTypeLabel ?? lineLabel, tooltip: tooltip)
    }

    /// Updates the zoom percentage display.
    func updateZoomLevel(_ level: CGFloat) {
        let percentage = Int(round(level * 100))
        zoomPercentLabel.stringValue = "\(percentage)%"
    }

    // MARK: - Size-Restriction Mode Indicator (UX-05 / UX-07B)

    /// The restriction a document's size imposes on the editor. Both states are
    /// otherwise invisible to the user: ⌘U simply does nothing past the 10 MB
    /// preview ceiling, and past the 50 MB mmap threshold the editor silently
    /// refuses every keystroke. Naming the state — with the threshold that
    /// caused it — is the difference between "the app is broken" and "the app
    /// is protecting me".
    enum SizeRestriction {
        /// Markdown past `markdownPreviewSizeCeiling`: source-only, no preview.
        case previewDisabled
        /// File past `largeFileThreshold`: memory-mapped, read-only.
        case readOnlyMemoryMapped
        case none

        /// Derives the restriction from a document's size flags. Read-only wins
        /// when both apply — a >50 MB file is also >10 MB, and "you cannot edit
        /// this" is the more consequential fact. Lives here so the precedence
        /// rule sits next to the copy it selects, rather than being re-derived
        /// by each call site.
        init(isMemoryMapped: Bool, previewDisabledForSize: Bool) {
            if isMemoryMapped {
                self = .readOnlyMemoryMapped
            } else if previewDisabledForSize {
                self = .previewDisabled
            } else {
                self = .none
            }
        }

        /// Label text. Thresholds are stated in the copy because "Source only"
        /// alone reads like a bug report waiting to happen.
        var label: String {
            switch self {
            case .previewDisabled:      return "Source only (file > 10 MB)"
            case .readOnlyMemoryMapped: return "Read-only (file > 50 MB)"
            case .none:                 return ""
            }
        }

        /// Longer explanation shown on hover.
        var tooltip: String {
            switch self {
            case .previewDisabled:
                return "Preview is unavailable for Markdown files above 10 MB. "
                     + "The file opens in Source mode so it stays instant to open and scroll."
            case .readOnlyMemoryMapped:
                return "Files above 50 MB are memory-mapped and shown read-only, "
                     + "so only the visible portion is ever loaded."
            case .none:
                return ""
            }
        }
    }

    /// Current restriction, so a repeat call with the same value can no-op and
    /// a ⌘U beep can look up the right message without re-deriving it.
    private(set) var sizeRestriction: SizeRestriction = .none

    /// Shows / hides the restriction segment. Read-only wins when both apply:
    /// a >50 MB file is also >10 MB, and "you cannot edit this" is the more
    /// consequential fact.
    func updateSizeRestriction(_ restriction: SizeRestriction) {
        sizeRestriction = restriction
        updateOptionalSegment(&sizeRestrictionLabel,
                              text: restriction.label,
                              insertAfter: selectionLabel ?? lineLabel,
                              tooltip: restriction.tooltip)
    }

    private var sizeRestrictionLabel: NSTextField?

    /// What the plugins want to show.
    func updatePluginStatus(_ texts: [String]) {
        updateOptionalSegment(&pluginLabel, text: texts.joined(separator: "  ·  "),
                              insertAfter: sizeRestrictionLabel ?? selectionLabel ?? lineLabel, tooltip: "Shown by a plugin")
    }

    private var pluginLabel: NSTextField?
    
    /// Removes the segment associated with `label` from the stack and from
    /// the divider list.
    private func removeSegment(label: NSTextField?) {
        guard let label = label else { return }
        guard let index = leftStack.arrangedSubviews.firstIndex(of: label) else { return }
        // Remove the divider that precedes this label, if any.
        if index > 0 {
            let prev = leftStack.arrangedSubviews[index - 1]
            if dividers.contains(prev) {
                leftStack.removeArrangedSubview(prev)
                prev.removeFromSuperview()
                dividers.removeAll { $0 === prev }
            }
        }
        leftStack.removeArrangedSubview(label)
        label.removeFromSuperview()
    }
    
    /// Inserts a new segment after `anchor`, with a 1pt divider between them.
    private func insertSegment(_ segment: NSView, after anchor: NSView) {
        guard let anchorIndex = leftStack.arrangedSubviews.firstIndex(of: anchor) else {
            leftStack.addArrangedSubview(segment)
            return
        }
        let divider = makeDivider()
        dividers.append(divider)
        leftStack.insertArrangedSubview(divider, at: anchorIndex + 1)
        leftStack.insertArrangedSubview(segment, at: anchorIndex + 2)
    }
    
    /// Generic update for optional left-stack segments. If `text` is empty
    /// or whitespace-only, the segment is removed; otherwise inserted/updated.
    /// `tooltip` overrides the default (which is the text itself) for segments
    /// whose label is a summary needing explanation.
    private func updateOptionalSegment(_ slot: inout NSTextField?,
                                        text: String,
                                        insertAfter anchor: NSView,
                                        tooltip: String? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty {
            removeSegment(label: slot)
            slot = nil
            return
        }
        let hint = tooltip ?? trimmed
        if let existing = slot {
            existing.stringValue = trimmed
            // Tooltip — useful when narrow widths force the label to clip.
            existing.toolTip = hint
            return
        }
        let lbl = makeLabel(trimmed)
        lbl.toolTip = hint
        slot = lbl
        insertSegment(lbl, after: anchor)
    }
    
    // MARK: - Flash Message (Autosave indicator)
    
    /// Timer that clears the flash message after a brief delay.
    private var flashTimer: Timer?
    
    /// Temporarily replaces the line label text with a flash message
    /// (e.g. "Autosaved") that fades back to the normal display after
    /// `duration` seconds.
    func showFlashMessage(_ message: String, duration: TimeInterval = 2.0) {
        flashTimer?.invalidate()
        lineLabel.stringValue = message
        flashTimer = Timer.scheduledTimer(withTimeInterval: duration, repeats: false) { [weak self] _ in
            self?.flashTimer = nil
            self?.lineLabel.stringValue = self?.positionText ?? ""
        }
    }
    
    // MARK: - Theme
    
    private func setupThemeObserver() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }
    
    @objc private func themeDidChange() {
        applyTheme()
    }
    
    private func applyTheme() {
        let theme = ThemeManager.shared.currentTheme
        layer?.backgroundColor = theme.sidebarBackgroundColor.cgColor
        topBorder.layer?.backgroundColor = theme.separatorColor.cgColor
        
        let allLabels: [NSTextField?] = [
            lineLabel, sizeRestrictionLabel, selectionLabel, indentLabel, eolLabel,
            encodingLabel, documentTypeLabel, wordCountLabel, pluginLabel, zoomPercentLabel
        ]
        for label in allLabels {
            label?.textColor = labelColor
        }
        
        // Re-tint zoom buttons.
        zoomInButton?.contentTintColor = labelColor
        zoomOutButton?.contentTintColor = labelColor
        
        // Re-color dividers.
        let dividerColor = theme.textColor.withAlphaComponent(0.2).cgColor
        for divider in dividers {
            divider.layer?.backgroundColor = dividerColor
        }
    }
}
