//
//  PreferencesManager.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Foundation

/// Manages user preferences for the application.
class PreferencesManager {
    
    // MARK: - Singleton
    
    static let shared = PreferencesManager()
    
    // MARK: - Keys
    
    private enum Keys {
        static let fontSize = "EditorioTextFontSize"
        static let fontFamily = "EditorioTextFontFamily"
        static let lineSpacing = "EditorioTextLineSpacing"
        static let showLineNumbers = "EditorioTextShowLineNumbers"
        static let selectedThemeID = "EditorioTextSelectedThemeID"
        static let followSystemAppearance = "EditorioTextFollowSystemAppearance"
        static let customBackgroundColorHex = "EditorioTextCustomBackgroundColorHex"
        static let customTextMode = "EditorioTextCustomTextMode"
        static let renderSoftBreaksAsLineBreaks = "EditorioTextRenderSoftBreaksAsLineBreaks"
        static let editorFontName = "EditorioTextEditorFontName"
        static let reopenLastSession = "EditorioReopenLastSessionOnLaunch"
    }
    
    // MARK: - Defaults
    
    private let defaultFontSize: CGFloat = 15.4
    private let defaultFontFamily = "System"
    private let defaultLineSpacing: CGFloat = 1.4
    
    // MARK: - Initialization
    
    private init() {
        registerDefaults()
    }
    
    private func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Keys.fontSize: defaultFontSize,
            Keys.fontFamily: defaultFontFamily,
            Keys.lineSpacing: defaultLineSpacing,
            Keys.showLineNumbers: false,
            Keys.followSystemAppearance: true,
            // CommonMark-correct default: a single newline inside a
            // paragraph is a soft break and renders as a space. Opt-in
            // `true` renders every newline as a visible line break in
            // preview (matches Obsidian / Typora behavior). Users who prefer
            // strict CommonMark reflow can toggle off in Settings.
            Keys.renderSoftBreaksAsLineBreaks: true
            // Note: selectedThemeID has no default — nil triggers migration
        ])
    }
    
    // MARK: - Font Settings
    
    var fontSize: CGFloat {
        get { CGFloat(UserDefaults.standard.double(forKey: Keys.fontSize)) }
        set { UserDefaults.standard.set(Double(newValue), forKey: Keys.fontSize) }
    }
    
    var fontFamily: String {
        get { UserDefaults.standard.string(forKey: Keys.fontFamily) ?? defaultFontFamily }
        set { UserDefaults.standard.set(newValue, forKey: Keys.fontFamily) }
    }
    
    var lineSpacing: CGFloat {
        get { CGFloat(UserDefaults.standard.double(forKey: Keys.lineSpacing)) }
        set { UserDefaults.standard.set(Double(newValue), forKey: Keys.lineSpacing) }
    }

    /// PostScript / family name of the **source editor** font, or `nil` for
    /// the system monospaced default. Read through
    /// `EditorFontProvider.editorFont(size:weight:)`, never directly on a
    /// hot path — the provider memoises this value precisely so the
    /// per-keystroke highlight passes don't hit `UserDefaults`.
    ///
    /// Deliberately has **no** registered default: `nil` is a meaningful
    /// state ("follow the system monospaced font, whatever that becomes")
    /// and is distinct from any concrete font name. Registering a default
    /// string would make "System Default" unrepresentable.
    ///
    /// The setter must invalidate before it broadcasts, in this order:
    ///   1. `EditorFontProvider.invalidate()` — the memoised font.
    ///   2. `SyntaxHighlighter` caches, via `MarkdownRenderer.invalidateCache()`
    ///      → `syntaxHighlighter.updateTheme()`. Necessary because
    ///      `RustSyntaxHighlighter.highlight` **bakes the base font into its
    ///      cached attributed strings**; a cache hit would otherwise serve
    ///      the old font forever and the preference would appear to do
    ///      nothing on already-visited documents.
    ///   3. `.themeDidChange` — the app's existing "rendered output is
    ///      stale, re-render the active tab and mark the rest stale"
    ///      broadcast. Reused rather than adding a parallel notification
    ///      for the same reason Batch B reused it: the only two observers
    ///      that would need duplicating live in `DocumentWindowController`
    ///      (881 code lines) and `ContentContainerViewController` (1,416),
    ///      both over the CONTRIBUTING.md, "File size limits" budget and frozen from growing.
    ///      `SourceViewController.themeDidChange` re-runs `displayContent`,
    ///      which is exactly the re-font path we need, and the handlers
    ///      re-read current state and are idempotent, so the extra chrome
    ///      repaint is a no-op.
    var editorFontName: String? {
        get { UserDefaults.standard.string(forKey: Keys.editorFontName) }
        set {
            guard newValue != editorFontName else { return }
            if let newValue = newValue, !newValue.isEmpty {
                UserDefaults.standard.set(newValue, forKey: Keys.editorFontName)
            } else {
                // Remove rather than write "" so `string(forKey:)` reports
                // nil and the provider takes the system-default branch.
                UserDefaults.standard.removeObject(forKey: Keys.editorFontName)
            }
            EditorFontProvider.invalidate()
            MarkdownRenderer.invalidateCache()
            NotificationCenter.default.post(name: .themeDidChange, object: self)
        }
    }
    
    // MARK: - Display Settings
    
    var showLineNumbers: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.showLineNumbers) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.showLineNumbers) }
    }
    
    // MARK: - Theme Settings
    
    /// The ID of the user's selected theme. nil on first launch (triggers migration).
    var selectedThemeID: String? {
        get { UserDefaults.standard.string(forKey: Keys.selectedThemeID) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.selectedThemeID) }
    }
    
    /// Whether to auto-switch between light/dark variants based on system appearance.
    /// Defaults to true (matching the existing auto-switch behavior).
    var followSystemAppearance: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.followSystemAppearance) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.followSystemAppearance) }
    }
    
    // MARK: - Rendering Settings

    /// When `false` (default) a soft break — a single newline inside a
    /// paragraph — renders as a space, per CommonMark. When `true`, it
    /// renders as a visible line break. Hard breaks (two trailing spaces
    /// or a trailing `\`) are unaffected and always break.
    ///
    /// The setter must invalidate and re-render, not just persist: the
    /// renderer caches by this flag, so without it the toggle appears to do
    /// nothing until the document is reopened. It reuses `.themeDidChange`
    /// because that is already the app's "rendered output is stale,
    /// re-render the active tab and mark the rest stale" broadcast (see
    /// `DocumentWindowController.themeDidChange` → `MarkdownDocument.rerender`,
    /// which keeps the work on the document's background parse queue). A
    /// second, near-identical notification would need duplicate observers
    /// in `DocumentWindowController` (881 code lines) and
    /// `ContentContainerViewController` (1,416) — both over the CONTRIBUTING.md, "File size limits"
    /// budget and forbidden from growing. The handlers re-read current
    /// state and are idempotent, so the extra chrome repaint is a no-op.
    var renderSoftBreaksAsLineBreaks: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.renderSoftBreaksAsLineBreaks) }
        set {
            guard newValue != renderSoftBreaksAsLineBreaks else { return }
            UserDefaults.standard.set(newValue, forKey: Keys.renderSoftBreaksAsLineBreaks)
            MarkdownRenderer.invalidateCache()
            NotificationCenter.default.post(name: .themeDidChange, object: self)
        }
    }

    /// Defaults key of `reopenLastSessionOnLaunch`, for tests.
    static var reopenLastSessionKey: String { Keys.reopenLastSession }

    /// Ticket 437: reopen the documents of the last session on a bare launch
    /// after a clean quit. Deliberately unregistered, so it reads OFF until the
    /// user turns it on (D-076 stays the default). Only `LaunchSessionRestore`
    /// acts on it.
    var reopenLastSessionOnLaunch: Bool {
        get { UserDefaults.standard.bool(forKey: Keys.reopenLastSession) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.reopenLastSession) }
    }

    // MARK: - Custom Theme Settings
    
    /// Hex color string for the custom theme background (e.g. "#2E3440").
    /// nil means no custom background has been set yet.
    var customBackgroundColorHex: String? {
        get { UserDefaults.standard.string(forKey: Keys.customBackgroundColorHex) }
        set { UserDefaults.standard.set(newValue, forKey: Keys.customBackgroundColorHex) }
    }
    
    /// Text mode for the custom theme: "light" or "dark".
    /// "auto" means determine from background luminance.
    var customTextMode: String {
        get { UserDefaults.standard.string(forKey: Keys.customTextMode) ?? "auto" }
        set { UserDefaults.standard.set(newValue, forKey: Keys.customTextMode) }
    }
}
