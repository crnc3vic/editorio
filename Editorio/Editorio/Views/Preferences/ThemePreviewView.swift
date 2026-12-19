//
//  ThemePreviewView.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa
import os.log

/// Renders a miniature markdown preview using a theme's colors.
/// Used in the Preferences → Appearance tab to show a live preview
/// of how markdown content will look with the selected/hovered theme.
///
/// **Architecture:**
///
/// 1. The pane loads the demo Markdown from `Resources/Settings/AppearancePreview.md`
///    once at construction. The file ships in the bundle's `Settings/` folder.
/// 2. The pane uses the **same renderer pipeline** as `PreviewViewController`'s
///    live preview: `MarkdownParser.parse(_:)` → `MarkdownRenderer.render(_:)`.
///    Class identity is asserted by `AppearancePreviewTests.testRendererClassIdentity`.
/// 3. The text view + scroll view are configured exactly like
///    `PreviewViewController.setupTextView()` so glyphs lay out into a
///    non-zero rect (the previous build used `NSTextView()` with no frame
///    or container sizing, producing a zero-size text container that
///    rendered nothing).
/// 4. Theme commits and hover-previews go through `configure(with:)`, which
///    re-renders via the same pipeline against the new theme.
final class ThemePreviewView: NSView {

    // MARK: - Logger

    private static let logger = Logger(subsystem: "app.editorio", category: "ThemePreview")

    // MARK: - Properties

    /// The theme currently being previewed. Setting via `configure(with:)`
    /// triggers a re-render through the shared `MarkdownRenderer` pipeline.
    private(set) var previewTheme: Theme?

    /// The scrolling text view used to render the preview.
    private var scrollView: NSScrollView!
    private var textView: NSTextView!

    /// "Showing: Theme Name" label below the preview.
    private var showingLabel: NSTextField!

    /// Inner shadow overlay view for depth effect.
    private var innerShadowView: InnerShadowView!

    // MARK: - Demo content

    /// The Markdown content rendered in the pane.
    /// Loaded once from `Resources/Settings/AppearancePreview.md` at view
    /// construction. If the file is missing the bundle is malformed; we
    /// fall back to a hardcoded snippet so the pane is still non-empty
    /// (an `os.Logger.error` is emitted, and `AppDelegate` performs a
    /// stricter startup-time presence check).
    private static let demoMarkdown: String = {
        if let url = Bundle.main.url(forResource: "AppearancePreview",
                                     withExtension: "md",
                                     subdirectory: "Settings") {
            if let data = try? Data(contentsOf: url),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
        }
        if let url = Bundle.main.url(forResource: "AppearancePreview",
                                     withExtension: "md") {
            if let data = try? Data(contentsOf: url),
               let text = String(data: data, encoding: .utf8) {
                return text
            }
        }
        logger.error("Resources/Settings/AppearancePreview.md missing from bundle — falling back to embedded sample")
        return """
        # Welcome to Editorio

        This is a **preview** sample. The bundled demo file
        was not found.

        ```swift
        let greeting = "Hello"
        ```

        - Bullet
        - List
        """
    }()

    // MARK: - Initialization

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupView()
        observeThemeNotifications()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupView()
        observeThemeNotifications()
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Setup

    private func setupView() {
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.separatorColor.cgColor

        // Build the same NSTextView + NSScrollView geometry that
        // PreviewViewController.setupTextView() uses. Without these
        // properties the text view's bounds remain 0×0 and glyphs
        // never appear.
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        let textContainer = NSTextContainer(containerSize: NSSize(
            width: 200,
            height: CGFloat.greatestFiniteMagnitude
        ))
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false

        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)
        layoutManager.allowsNonContiguousLayout = false

        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)

        textView = PlainTextCopyTextView(frame: .zero, textContainer: textContainer)
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = true
        textView.drawsBackground = true
        textView.allowsUndo = false
        textView.usesFindBar = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.linkTextAttributes = [:]

        textView.textContainerInset = NSSize(width: 12, height: 12)
        textView.textContainer?.lineFragmentPadding = 4

        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]

        scrollView.documentView = textView
        addSubview(scrollView)

        // Inner shadow overlay for subtle depth
        innerShadowView = InnerShadowView(frame: .zero)
        innerShadowView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(innerShadowView)

        // "Showing" label
        showingLabel = NSTextField(labelWithString: "")
        showingLabel.translatesAutoresizingMaskIntoConstraints = false
        showingLabel.font = NSFont.systemFont(ofSize: 11)
        showingLabel.textColor = .tertiaryLabelColor
        showingLabel.lineBreakMode = .byTruncatingTail
        addSubview(showingLabel)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: showingLabel.topAnchor, constant: -8),

            innerShadowView.topAnchor.constraint(equalTo: topAnchor),
            innerShadowView.leadingAnchor.constraint(equalTo: leadingAnchor),
            innerShadowView.trailingAnchor.constraint(equalTo: trailingAnchor),
            innerShadowView.bottomAnchor.constraint(equalTo: showingLabel.topAnchor, constant: -8),

            showingLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
            showingLabel.trailingAnchor.constraint(equalTo: trailingAnchor),
            showingLabel.bottomAnchor.constraint(equalTo: bottomAnchor),
            showingLabel.heightAnchor.constraint(equalToConstant: 16)
        ])
    }

    private func observeThemeNotifications() {
        // Theme changes (commit + hover) feed through configure(with:)
        // from AppearanceTabViewController. We additionally observe the
        // active-theme notification so the pane stays in sync if a theme
        // is swapped via any other code path (e.g. system-appearance flip).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(activeThemeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }

    @objc private func activeThemeDidChange() {
        // If we're not currently being driven by hover/selection, fall
        // back to the active theme. AppearanceTabViewController will
        // call configure(with:) for explicit selections.
        guard previewTheme == nil else { return }
        configure(with: ThemeManager.shared.currentTheme)
    }

    // MARK: - Public API

    /// Configures the preview with the given theme.
    /// - Parameter theme: The theme to preview.
    func configure(with theme: Theme) {
        previewTheme = theme
        renderPreview(theme: theme)
        showingLabel.stringValue = "Showing: \"\(theme.name)\""
    }

    /// Updates just the "Showing" label text without re-rendering.
    func updateShowingLabel(_ themeName: String) {
        showingLabel.stringValue = "Showing: \"\(themeName)\""
    }

    /// Test hook — exposes the live rendering view's class so identity tests
    /// can compare it against `PreviewViewController`'s text view class.
    var renderingViewClass: AnyClass { type(of: textView) }

    /// Test hook — returns the `NSTextStorage` currently displayed in the
    /// pane so tests can assert the demo content rendered as expected.
    var displayedAttributedString: NSAttributedString? {
        return textView.textStorage
    }

    // MARK: - Rendering

    /// Renders the demo Markdown using the same `MarkdownParser` +
    /// `MarkdownRenderer` pipeline as `PreviewViewController`, so the
    /// pane always reflects exactly what the live preview produces.
    private func renderPreview(theme: Theme) {
        // Background tracks the active theme.
        textView.backgroundColor = theme.backgroundColor
        layer?.backgroundColor = theme.backgroundColor.cgColor
        scrollView.backgroundColor = theme.backgroundColor

        // Theme switching at the renderer is global (MarkdownRenderer reads
        // `ThemeManager.shared.currentTheme` directly). The Settings pane
        // shows hover-previews, so we temporarily install the previewed
        // theme during render. Tested live by AppearanceTabViewController
        // which calls applyTheme/applyCustomTheme before configure(with:).
        let attributed = renderUsingSharedPipeline(markdown: Self.demoMarkdown,
                                                   theme: theme)

        textView.textStorage?.beginEditing()
        textView.textStorage?.setAttributedString(attributed)
        textView.textStorage?.endEditing()

        // Force a layout pass so glyphs are present at the moment the
        // window appears, not after the next runloop tick. Without this
        // the very first reveal of the Settings window can flash empty.
        textView.needsLayout = true
        textView.layoutSubtreeIfNeeded()
    }

    /// Renders Markdown via the same parser + renderer pipeline used by
    /// `PreviewViewController`. The pipeline pulls colors from
    /// `ThemeManager.shared.currentTheme`; when the previewed theme is
    /// not the active theme (hover preview), we post-process the result
    /// to remap role colors. The pipeline (parser, renderer, layout) is
    /// otherwise identical to live preview.
    private func renderUsingSharedPipeline(markdown: String,
                                           theme: Theme) -> NSAttributedString {
        let activeTheme = ThemeManager.shared.currentTheme
        guard let ast = MarkdownParser.parse(markdown) else {
            return NSAttributedString(string: markdown, attributes: [
                .font: NSFont.systemFont(ofSize: 12),
                .foregroundColor: theme.textColor
            ])
        }
        let rendered: NSAttributedString
        if theme.id == activeTheme.id {
            rendered = MarkdownRenderer.render(ast)
        } else {
            let active = MarkdownRenderer.render(ast)
            rendered = remapColors(in: active, from: activeTheme, to: theme)
        }
        return scaleFonts(in: rendered, by: 0.78)
    }

    /// Walk a renderer-produced attributed string and remap any
    /// `foreground`/`background` color that matches a known role color
    /// in `src` theme to the equivalent role color in `dst`. Comparison
    /// is by sRGB hex to sidestep `NSColor` color-space mismatches.
    private func remapColors(in attributed: NSAttributedString,
                             from src: Theme,
                             to dst: Theme) -> NSAttributedString {
        let mapping = Self.buildColorMapping(from: src, to: dst)
        let result = NSMutableAttributedString(attributedString: attributed)
        let fullRange = NSRange(location: 0, length: result.length)

        result.enumerateAttribute(.foregroundColor, in: fullRange, options: []) { value, range, _ in
            guard let color = value as? NSColor,
                  let mapped = mapping[color.cssHex.uppercased()] else { return }
            result.addAttribute(.foregroundColor, value: mapped, range: range)
        }
        result.enumerateAttribute(.backgroundColor, in: fullRange, options: []) { value, range, _ in
            guard let color = value as? NSColor,
                  let mapped = mapping[color.cssHex.uppercased()] else { return }
            result.addAttribute(.backgroundColor, value: mapped, range: range)
        }
        return result
    }

    private static func buildColorMapping(from src: Theme, to dst: Theme) -> [String: NSColor] {
        let pairs: [(NSColor, NSColor)] = [
            (src.textColor, dst.textColor),
            (src.headingColor, dst.headingColor),
            (src.linkColor, dst.linkColor),
            (src.codeTextColor, dst.codeTextColor),
            (src.codeBackgroundColor, dst.codeBackgroundColor),
            (src.blockquoteColor, dst.blockquoteColor),
            (src.separatorColor, dst.separatorColor),
            (src.backgroundColor, dst.backgroundColor),
            (src.syntaxColors.keyword, dst.syntaxColors.keyword),
            (src.syntaxColors.string, dst.syntaxColors.string),
            (src.syntaxColors.comment, dst.syntaxColors.comment),
            (src.syntaxColors.number, dst.syntaxColors.number),
            (src.syntaxColors.function, dst.syntaxColors.function),
            (src.syntaxColors.type, dst.syntaxColors.type)
        ]
        var map: [String: NSColor] = [:]
        for (s, d) in pairs {
            map[s.cssHex.uppercased()] = d
        }
        return map
    }

    /// Scale every `.font` attribute uniformly without touching colors,
    /// paragraph styles, or any other attribute the renderer set.
    private func scaleFonts(in attributed: NSAttributedString,
                            by scale: CGFloat) -> NSAttributedString {
        guard scale != 1.0, attributed.length > 0 else { return attributed }
        let result = NSMutableAttributedString(attributedString: attributed)
        let fullRange = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.font, in: fullRange, options: []) { value, range, _ in
            if let font = value as? NSFont {
                let scaled = NSFontManager.shared.convert(font, toSize: max(8, font.pointSize * scale))
                result.addAttribute(.font, value: scaled, range: range)
            }
        }
        return result
    }

    // MARK: - Accessibility

    override func isAccessibilityElement() -> Bool {
        return true
    }

    override func accessibilityRole() -> NSAccessibility.Role? {
        return .group
    }

    override func accessibilityLabel() -> String? {
        if let theme = previewTheme {
            return "Theme preview showing \(theme.name)"
        }
        return "Theme preview"
    }
}

// MARK: - InnerShadowView

/// A transparent overlay view that draws a subtle inner shadow for depth.
/// Uses a layer shadow with negative offset and inverted path to create the inset effect.
private final class InnerShadowView: NSView {

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        commonInit()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        commonInit()
    }

    private func commonInit() {
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 10
    }

    override var isOpaque: Bool { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        // Pass through all mouse events to views beneath
        return nil
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }

        let rect = bounds
        let cornerRadius: CGFloat = 10

        let roundedPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

        let outerRect = rect.insetBy(dx: -20, dy: -20)
        let outerPath = CGPath(rect: outerRect, transform: nil)

        let combinedPath = CGMutablePath()
        combinedPath.addPath(outerPath)
        combinedPath.addPath(roundedPath)

        context.saveGState()

        context.addPath(roundedPath)
        context.clip()

        context.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: NSColor.black.withAlphaComponent(0.12).cgColor)
        context.setFillColor(NSColor.black.cgColor)

        context.addPath(combinedPath)
        context.fillPath(using: .evenOdd)

        context.restoreGState()
    }
}
