//
//  Theme.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Represents a fully resolved visual theme for the application.
/// All colors are concrete NSColor values, resolved from CSS custom properties.
struct Theme {
    
    // ──────────────────────────────────────────────────────
    // MARK: Metadata
    // ──────────────────────────────────────────────────────
    
    /// Theme identifier matching ThemeDescriptor.id.
    let id: String
    
    // ──────────────────────────────────────────────────────
    // MARK: Core Document Colors (existing — names unchanged)
    // ──────────────────────────────────────────────────────
    
    /// Theme display name. Existing property, backward-compatible.
    let name: String
    
    /// Document background color. Maps from `--bn-background`.
    let backgroundColor: NSColor
    
    /// Body text color. Maps from `--bn-text`.
    let textColor: NSColor
    
    /// Heading color (H1-H6). Maps from `--bn-heading`.
    let headingColor: NSColor
    
    /// Hyperlink color. Maps from `--bn-link`.
    let linkColor: NSColor
    
    /// Code block background. Maps from `--bn-code-bg`.
    let codeBackgroundColor: NSColor
    
    /// Code block text. Maps from `--bn-code-text`.
    let codeTextColor: NSColor
    
    /// Blockquote text/indicator. Maps from `--bn-blockquote`.
    let blockquoteColor: NSColor
    
    /// Horizontal rules, borders. Maps from `--bn-separator`.
    let separatorColor: NSColor
    
    // ──────────────────────────────────────────────────────
    // MARK: UI Chrome Colors (optional CSS tokens)
    // ──────────────────────────────────────────────────────
    
    /// Selection highlight. Maps from `--bn-selection-bg`.
    /// Falls back to `linkColor.withAlphaComponent(0.3)`.
    let selectionBackgroundColor: NSColor
    
    /// Toolbar/title bar tint. Maps from `--bn-toolbar-bg`.
    /// Falls back to `backgroundColor`.
    let toolbarBackgroundColor: NSColor
    
    /// Sidebar background. Maps from `--bn-sidebar-bg`.
    /// Falls back to `backgroundColor` darkened/lightened 5%.
    let sidebarBackgroundColor: NSColor
    
    /// Minimap background. Maps from `--bn-minimap-bg`.
    /// Falls back to `backgroundColor.withAlphaComponent(0.9)`.
    let minimapBackgroundColor: NSColor
    
    /// Line number color. Maps from `--bn-line-number-color`.
    /// Falls back to `textColor.withAlphaComponent(0.35)`.
    let lineNumberColor: NSColor
    
    // ──────────────────────────────────────────────────────
    // MARK: Syntax Highlighting Colors (stored property)
    // ──────────────────────────────────────────────────────
    
    /// Syntax colors for code highlighting.
    let syntaxColors: SyntaxColors
}

// MARK: - Derived UI Colors

extension Theme {

    /// Subtle background tint for the current-line highlight.
    /// Derived from `selectionBackgroundColor` at low alpha so the user's
    /// active line stands out without competing with selection rendering.
    ///
    /// **Note:** This is the legacy strong tint kept only for compatibility
    /// with existing callers that opted into the now-removed full-row paint.
    /// The Sublime-parity body tint lives in `currentLineTintColor` and is
    /// intentionally far more subtle.
    var currentLineHighlightColor: NSColor {
        return selectionBackgroundColor.withAlphaComponent(0.15)
    }

    /// Sublime-parity subtle row tint for the current line (spec §2 / §16).
    /// Targets ≤4% luminance delta vs. `editor.background` so glyphs remain
    /// the dominant visual element. Used **only** when
    /// `editor.highlightCurrentLine` is `"line"` or `"both"`.
    var currentLineTintColor: NSColor {
        // 4% luminance delta — direction depends on theme polarity:
        // dark themes shift toward white, light themes toward black.
        let delta: CGFloat = 0.04
        let target: NSColor = backgroundColor.isDark ? .white : .black
        guard let bg = backgroundColor.usingColorSpace(.sRGB),
              let tg = target.usingColorSpace(.sRGB) else {
            return backgroundColor
        }
        let r = bg.redComponent + (tg.redComponent - bg.redComponent) * delta
        let g = bg.greenComponent + (tg.greenComponent - bg.greenComponent) * delta
        let b = bg.blueComponent + (tg.blueComponent - bg.blueComponent) * delta
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }

    /// Bright line-number color for the line(s) containing the active caret.
    /// Sublime-parity: gutter background never changes, but the line-number
    /// glyph itself becomes 100% opacity (default line numbers are 35%).
    var lineNumberColorActive: NSColor {
        return lineNumberColor.withAlphaComponent(1.0)
    }

    // MARK: - Find Bar Palette

    /// Theme-aware colors consumed by `EditorioFindBar`. Spec §1a mandates
    /// every find-bar surface read from the theme — no hardcoded NSColors.
    /// All eight values resolve via documented fallbacks; none of them
    /// require the JSON theme files to declare new keys, so adding the
    /// palette is fully backward-compatible.
    var findBarPalette: FindBarPalette {
        return FindBarPalette(theme: self)
    }

    // MARK: - Tab Bar Palette

    /// Theme-aware colors consumed by `TabBarView`. All values resolve
    /// via documented fallbacks against existing theme tokens so the
    /// shipped JSON themes never need to declare new keys to support
    /// the persistent tab bar. Spec §7 enumerates the eight tokens.
    var tabBarPalette: TabBarPalette {
        return TabBarPalette(theme: self)
    }
}

/// The eight find-bar colors §1a requires the renderer to consume.
/// Computed lazily from a `Theme` via `theme.findBarPalette`.
struct FindBarPalette {

    /// `findBar.background` — `editor.background` blended 6% toward foreground.
    let background: NSColor

    /// `findBar.foreground` — `editor.foreground`.
    let foreground: NSColor

    /// `findBar.placeholder` — `editor.foreground` at 50% alpha.
    let placeholder: NSColor

    /// `findBar.border` — theme separator color.
    let border: NSColor

    /// `findBar.iconTint` — `editor.foreground` at 70% alpha.
    let iconTint: NSColor

    /// `findBar.toggleActiveBg` — `editor.caret` (we use `textColor` as the
    /// caret color in this codebase) at 20% alpha.
    let toggleActiveBg: NSColor

    /// `findBar.toggleActiveFg` — `editor.caret` (= `textColor`) full alpha.
    let toggleActiveFg: NSColor

    /// `findBar.matchCounter` — `editor.foreground` at 70% alpha.
    let matchCounter: NSColor

    /// Whether the underlying theme is dark — used to pick the matching
    /// `NSAppearance` for system-drawn controls (NSSearchField bezel etc.).
    let isDark: Bool

    init(theme: Theme) {
        // Blend formulas mirror the spec fallbacks verbatim.
        let bg = theme.backgroundColor

        // Spec mandates ≥ 4.5:1 contrast. Some themes (Solarized Dark) ship
        // an editor body that is intrinsically below this threshold for
        // stylistic reasons. The find bar is a UI-chrome surface where
        // legibility cannot be compromised — if `editor.foreground` doesn't
        // clear 4.5:1 against the editor background, escalate to a brighter
        // candidate (`headingColor`, then white/black) so the find bar text
        // is always readable.
        let foreground = FindBarPalette.legibleForeground(
            preferred: theme.textColor,
            on: bg,
            escalation: [theme.headingColor, theme.linkColor, .white, .black]
        )

        self.foreground = foreground
        self.placeholder = foreground.withAlphaComponent(0.5)
        self.border = theme.separatorColor
        self.iconTint = foreground.withAlphaComponent(0.7)
        // Editor caret color is `theme.textColor` in this codebase (see
        // SourceViewController.updateTheme) — the spec's `editor.caret`
        // alias resolves to the same color.
        self.toggleActiveFg = foreground
        self.toggleActiveBg = foreground.withAlphaComponent(0.2)
        self.matchCounter = foreground.withAlphaComponent(0.7)

        // Spec fallback: `editor.background` blended 6% toward foreground.
        // Some themes have foreground/background contrast close to the
        // WCAG 4.5:1 floor; blending 6% toward foreground would drop
        // below the floor. Fall back to the unblended editor background
        // when the blend would breach 4.5:1 — the bar is still
        // distinguishable from editor body via its border line.
        let blended = FindBarPalette.blend(bg, toward: foreground, amount: 0.06)
        if FindBarPalette.contrastRatio(foreground, blended) >= 4.5 {
            self.background = blended
        } else {
            self.background = bg
        }
        self.isDark = (bg.usingColorSpace(.sRGB)?.brightnessComponent ?? 1.0) < 0.5
    }

    /// Returns the first color from `[preferred] + escalation` that achieves
    /// ≥ 4.5:1 contrast against `background`. Falls back to the last
    /// escalation candidate if none clear the threshold (which guarantees
    /// black/white as a last resort).
    ///
    /// Escalation chain rationale: callers pass `[headingColor, linkColor,
    /// .white, .black]` so the find bar prefers theme-native colors before
    /// reaching for raw black/white. `headingColor` is typically a brighter
    /// variant of `editor.foreground` (e.g. Solarized Dark base2 vs base0)
    /// — the natural escalation target. `linkColor` is the second-best
    /// theme-native option. `.white` / `.black` are hard fallbacks that
    /// trigger only for misconfigured themes (none of the 12 shipped themes
    /// reach them today). Future refinement: nudge `editor.foreground`
    /// along the contrast axis (preserving hue) instead of swapping to a
    /// different palette color.
    private static func legibleForeground(
        preferred: NSColor,
        on background: NSColor,
        escalation: [NSColor]
    ) -> NSColor {
        let candidates = [preferred] + escalation
        for candidate in candidates where contrastRatio(candidate, background) >= 4.5 {
            return candidate
        }
        return candidates.last ?? preferred
    }

    /// Linear sRGB blend, identical to `Theme.blendColor` but inlined here so
    /// the Find Bar palette has no dependency on the private helper.
    private static func blend(_ a: NSColor, toward b: NSColor, amount: CGFloat) -> NSColor {
        guard let ca = a.usingColorSpace(.sRGB),
              let cb = b.usingColorSpace(.sRGB) else { return a }
        let r = ca.redComponent + (cb.redComponent - ca.redComponent) * amount
        let g = ca.greenComponent + (cb.greenComponent - ca.greenComponent) * amount
        let bl = ca.blueComponent + (cb.blueComponent - ca.blueComponent) * amount
        return NSColor(srgbRed: r, green: g, blue: bl, alpha: 1.0)
    }

    /// Compute the WCAG 2.x contrast ratio between two colors. Used to
    /// guard the find-bar background against insufficient legibility.
    private static func contrastRatio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func relativeLuminance(_ c: NSColor) -> CGFloat {
            guard let rgb = c.usingColorSpace(.sRGB) else { return 0 }
            func channel(_ x: CGFloat) -> CGFloat {
                if x <= 0.03928 { return x / 12.92 }
                return pow((x + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * channel(rgb.redComponent)
                 + 0.7152 * channel(rgb.greenComponent)
                 + 0.0722 * channel(rgb.blueComponent)
        }
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        let light = max(la, lb)
        let dark = min(la, lb)
        return (light + 0.05) / (dark + 0.05)
    }
}

// MARK: - Tab Bar Palette

/// The eight tab-bar colors consumed by `TabBarView`. Each value derives
/// from existing theme tokens via documented fallbacks so the shipped
/// JSON themes don't need new keys. Recompute lazily through
/// `theme.tabBarPalette` — never cached, so theme switches propagate in
/// the same frame as the editor's repaint (acceptance test 10).
struct TabBarPalette {

    /// `tabBar.background` — `editor.background` blended 12% toward
    /// black. Subtly darker than the editor body so the bar reads as
    /// chrome (Safari-like).
    let background: NSColor

    /// `tabBar.separator` — theme separator color; renders as the 1pt
    /// hairline at the bottom of the bar. The bar has no top hairline.
    let separator: NSColor

    /// `tab.activeBackground` — the body of the currently focused tab.
    /// Safari-style: matches `editor.background` exactly so the active
    /// cell reads as "lifted" from the bar and merges with the editor
    /// pane below (once the bar's bottom hairline is cut out under it).
    let activeBackground: NSColor

    /// `tab.inactiveBackground` — the body of every other tab. Slightly
    /// darker than the bar surface so each inactive tab is
    /// distinguishable from the bar background (Safari-like).
    let inactiveBackground: NSColor

    /// `tab.hoverBackground` — midpoint of inactive and active. The
    /// pill view paints this when the cell is hovered without being
    /// active, providing a faint preview of the lifted state.
    let hoverBackground: NSColor

    /// `tab.activeForeground` — text/icon color for the active tab.
    let activeForeground: NSColor

    /// `tab.inactiveForeground` — base text/icon color for inactive
    /// tabs. Per the Safari-style spec the inactive title is rendered
    /// at 60% alpha against this color.
    let inactiveForeground: NSColor

    /// `tab.activeAccent` — retained for binary-compat with existing
    /// callers; the Safari-style design no longer paints an accent
    /// strip on the active cell. Falls back to `editor.caret`.
    let activeAccent: NSColor

    /// `tab.cellSeparator` — 1 pt vertical hairline drawn between
    /// adjacent inactive cells (never adjacent to the active cell).
    /// Per spec: `editor.foreground` at 8% alpha.
    let cellSeparator: NSColor

    /// `tab.barBottomHairline` — 1 pt horizontal hairline at the bar's
    /// bottom edge, with a hole cut out under the active tab so the
    /// active cell merges visually with the editor pane below.
    /// Per spec: `editor.foreground` at 8% alpha.
    let barBottomHairline: NSColor

    /// `tab.dirtyIndicator` — fill color of the 8pt dirty dot. Falls
    /// back to `tab.activeForeground`.
    let dirtyIndicator: NSColor

    /// Whether the underlying theme is dark — used to pick an
    /// `NSAppearance` for the system-drawn segmented control bezel.
    let isDark: Bool

    init(theme: Theme) {
        let bg = theme.backgroundColor
        let fg = theme.textColor

        // Tab-bar surfaces are intentionally a touch darker than the
        // editor body — Safari-like — so the strip reads as discrete
        // chrome rather than dissolving into the editor.
        let darkenTarget = NSColor.black

        // Bar surface — 12% toward black (spec).
        self.background = TabBarPalette.blend(bg, toward: darkenTarget, amount: 0.12)
        self.separator = theme.separatorColor

        // Active tab body — matches the editor's editor.background
        // exactly so it reads as a "lifted" cell against the darker
        // bar (the same pattern macOS Safari uses for the active tab).
        self.activeBackground = bg

        // Inactive tab body — 22% toward black (spec); reads as part
        // of the same chrome as the bar but distinguishable.
        let inactive = TabBarPalette.blend(bg, toward: darkenTarget, amount: 0.22)
        self.inactiveBackground = inactive

        // Hover background — midpoint of inactive and active.
        self.hoverBackground = TabBarPalette.blend(inactive, toward: bg, amount: 0.5)

        self.activeForeground = fg
        self.inactiveForeground = fg
        self.activeAccent = fg                       // editor.caret == theme.textColor in this codebase
        self.dirtyIndicator = fg

        // Hairlines — editor.foreground at 8% alpha (spec).
        let hairline = fg.withAlphaComponent(0.08)
        self.cellSeparator = hairline
        self.barBottomHairline = hairline

        self.isDark = (bg.usingColorSpace(.sRGB)?.brightnessComponent ?? 1.0) < 0.5
    }

    /// Linear sRGB blend, identical to the helper in `FindBarPalette`.
    private static func blend(_ a: NSColor, toward b: NSColor, amount: CGFloat) -> NSColor {
        guard let ca = a.usingColorSpace(.sRGB),
              let cb = b.usingColorSpace(.sRGB) else { return a }
        let r = ca.redComponent + (cb.redComponent - ca.redComponent) * amount
        let g = ca.greenComponent + (cb.greenComponent - ca.greenComponent) * amount
        let bl = ca.blueComponent + (cb.blueComponent - ca.blueComponent) * amount
        return NSColor(srgbRed: r, green: g, blue: bl, alpha: 1.0)
    }
}

// MARK: - Built-in Themes

extension Theme {

    /// Catalogue of all built-in themes. Indexed by id.
    /// Spec §10 mandates ≥10 light + dark themes.
    static var builtInThemes: [Theme] {
        return [
            .light,
            .dark,
            .solarizedLight,
            .solarizedDark,
            .nord,
            .dracula,
            .gruvboxLight,
            .gruvboxDark,
            .oneLight,
            .oneDark,
            .githubLight,
            .githubDark,
        ]
    }

    /// Returns a theme by id, or `.dark` as fallback.
    static func builtIn(byId id: String) -> Theme {
        return builtInThemes.first { $0.id == id } ?? .dark
    }
    
    /// Light theme (Sublime-inspired).
    /// Colors are identical to the original hardcoded values.
    static let light = Theme(
        id: "default-light",
        name: "light",
        backgroundColor: NSColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0),
        textColor: NSColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 1.0),
        headingColor: NSColor(red: 0.10, green: 0.10, blue: 0.10, alpha: 1.0),
        linkColor: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1.0),
        codeBackgroundColor: NSColor(red: 0.91, green: 0.91, blue: 0.93, alpha: 1.0),
        codeTextColor: NSColor(red: 0.70, green: 0.30, blue: 0.25, alpha: 1.0),
        blockquoteColor: NSColor(red: 0.40, green: 0.40, blue: 0.40, alpha: 1.0),
        separatorColor: NSColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1.0),
        selectionBackgroundColor: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 0.3),
        toolbarBackgroundColor: NSColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0),
        sidebarBackgroundColor: NSColor(red: 0.93, green: 0.93, blue: 0.93, alpha: 1.0),
        minimapBackgroundColor: NSColor(red: 0.98, green: 0.98, blue: 0.98, alpha: 1.0),
        lineNumberColor: NSColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 0.35),
        syntaxColors: SyntaxColors(
            keyword: NSColor(red: 0.60, green: 0.20, blue: 0.70, alpha: 1.0),
            string: NSColor(red: 0.20, green: 0.55, blue: 0.20, alpha: 1.0),
            comment: NSColor(red: 0.45, green: 0.50, blue: 0.55, alpha: 1.0),
            heading: NSColor(red: 0.75, green: 0.45, blue: 0.10, alpha: 1.0),
            link: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1.0),
            code: NSColor(red: 0.70, green: 0.30, blue: 0.25, alpha: 1.0),
            emphasis: NSColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 1.0),
            function: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1.0),
            type: NSColor(red: 0.75, green: 0.45, blue: 0.10, alpha: 1.0),
            number: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1.0)
        )
    )
    
    /// Dark theme (Monokai-inspired).
    /// Colors are identical to the original hardcoded values.
    static let dark = Theme(
        id: "default-dark",
        name: "dark",
        backgroundColor: NSColor(red: 0.15, green: 0.16, blue: 0.17, alpha: 1.0),
        textColor: NSColor(red: 0.90, green: 0.90, blue: 0.90, alpha: 1.0),
        headingColor: NSColor(red: 0.95, green: 0.77, blue: 0.36, alpha: 1.0),
        linkColor: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 1.0),
        codeBackgroundColor: NSColor(red: 0.12, green: 0.13, blue: 0.13, alpha: 1.0),
        codeTextColor: NSColor(red: 0.90, green: 0.60, blue: 0.50, alpha: 1.0),
        blockquoteColor: NSColor(red: 0.65, green: 0.65, blue: 0.65, alpha: 1.0),
        separatorColor: NSColor(red: 0.30, green: 0.30, blue: 0.30, alpha: 1.0),
        selectionBackgroundColor: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 0.3),
        toolbarBackgroundColor: NSColor(red: 0.15, green: 0.16, blue: 0.17, alpha: 1.0),
        sidebarBackgroundColor: NSColor(red: 0.12, green: 0.13, blue: 0.14, alpha: 1.0),
        minimapBackgroundColor: NSColor(red: 0.15, green: 0.16, blue: 0.17, alpha: 1.0),
        lineNumberColor: NSColor(red: 0.90, green: 0.90, blue: 0.90, alpha: 0.35),
        syntaxColors: SyntaxColors(
            keyword: NSColor(red: 0.78, green: 0.42, blue: 0.84, alpha: 1.0),
            string: NSColor(red: 0.58, green: 0.79, blue: 0.54, alpha: 1.0),
            comment: NSColor(red: 0.45, green: 0.50, blue: 0.55, alpha: 1.0),
            heading: NSColor(red: 0.95, green: 0.77, blue: 0.36, alpha: 1.0),
            link: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 1.0),
            code: NSColor(red: 0.90, green: 0.60, blue: 0.50, alpha: 1.0),
            emphasis: NSColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1.0),
            function: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 1.0),
            type: NSColor(red: 0.95, green: 0.77, blue: 0.36, alpha: 1.0),
            number: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 1.0)
        )
    )

    // MARK: Solarized Light

    static let solarizedLight = makeBuiltIn(
        id: "solarized-light",
        name: "Solarized Light",
        bg:  hex("FDF6E3"),
        fg:  hex("586E75"),
        heading: hex("002B36"),
        link: hex("268BD2"),
        codeBg: hex("EEE8D5"),
        codeFg: hex("D33682"),
        keyword: hex("859900"),
        string: hex("2AA198"),
        comment: hex("93A1A1")
    )

    // MARK: Solarized Dark

    static let solarizedDark = makeBuiltIn(
        id: "solarized-dark",
        name: "Solarized Dark",
        bg:  hex("002B36"),
        fg:  hex("839496"),
        heading: hex("EEE8D5"),
        link: hex("268BD2"),
        codeBg: hex("073642"),
        codeFg: hex("D33682"),
        keyword: hex("859900"),
        string: hex("2AA198"),
        comment: hex("586E75")
    )

    // MARK: Nord

    static let nord = makeBuiltIn(
        id: "nord",
        name: "Nord",
        bg:  hex("2E3440"),
        fg:  hex("D8DEE9"),
        heading: hex("88C0D0"),
        link: hex("88C0D0"),
        codeBg: hex("3B4252"),
        codeFg: hex("BF616A"),
        keyword: hex("81A1C1"),
        string: hex("A3BE8C"),
        comment: hex("4C566A")
    )

    // MARK: Dracula

    static let dracula = makeBuiltIn(
        id: "dracula",
        name: "Dracula",
        bg:  hex("282A36"),
        fg:  hex("F8F8F2"),
        heading: hex("FF79C6"),
        link: hex("8BE9FD"),
        codeBg: hex("44475A"),
        codeFg: hex("FFB86C"),
        keyword: hex("FF79C6"),
        string: hex("F1FA8C"),
        comment: hex("6272A4")
    )

    // MARK: Gruvbox Light

    static let gruvboxLight = makeBuiltIn(
        id: "gruvbox-light",
        name: "Gruvbox Light",
        bg:  hex("FBF1C7"),
        fg:  hex("3C3836"),
        heading: hex("9D0006"),
        link: hex("076678"),
        codeBg: hex("EBDBB2"),
        codeFg: hex("AF3A03"),
        keyword: hex("8F3F71"),
        string: hex("79740E"),
        comment: hex("928374")
    )

    // MARK: Gruvbox Dark

    static let gruvboxDark = makeBuiltIn(
        id: "gruvbox-dark",
        name: "Gruvbox Dark",
        bg:  hex("282828"),
        fg:  hex("EBDBB2"),
        heading: hex("FB4934"),
        link: hex("83A598"),
        codeBg: hex("3C3836"),
        codeFg: hex("FE8019"),
        keyword: hex("D3869B"),
        string: hex("B8BB26"),
        comment: hex("928374")
    )

    // MARK: One Light

    static let oneLight = makeBuiltIn(
        id: "one-light",
        name: "One Light",
        bg:  hex("FAFAFA"),
        fg:  hex("383A42"),
        heading: hex("A626A4"),
        link: hex("4078F2"),
        codeBg: hex("F0F0F0"),
        codeFg: hex("E45649"),
        keyword: hex("A626A4"),
        string: hex("50A14F"),
        comment: hex("A0A1A7")
    )

    // MARK: One Dark

    static let oneDark = makeBuiltIn(
        id: "one-dark",
        name: "One Dark",
        bg:  hex("282C34"),
        fg:  hex("ABB2BF"),
        heading: hex("E06C75"),
        link: hex("61AFEF"),
        codeBg: hex("21252B"),
        codeFg: hex("D19A66"),
        keyword: hex("C678DD"),
        string: hex("98C379"),
        comment: hex("5C6370")
    )

    // MARK: GitHub Light

    static let githubLight = makeBuiltIn(
        id: "github-light",
        name: "GitHub Light",
        bg:  hex("FFFFFF"),
        fg:  hex("24292E"),
        heading: hex("24292E"),
        link: hex("0366D6"),
        codeBg: hex("F6F8FA"),
        codeFg: hex("D73A49"),
        keyword: hex("D73A49"),
        string: hex("032F62"),
        comment: hex("6A737D")
    )

    // MARK: GitHub Dark

    static let githubDark = makeBuiltIn(
        id: "github-dark",
        name: "GitHub Dark",
        bg:  hex("0D1117"),
        fg:  hex("C9D1D9"),
        heading: hex("F0F6FC"),
        link: hex("58A6FF"),
        codeBg: hex("161B22"),
        codeFg: hex("FF7B72"),
        keyword: hex("FF7B72"),
        string: hex("A5D6FF"),
        comment: hex("8B949E")
    )

    // MARK: Builder

    /// Hex helper used by built-in palettes (forced unwrap is safe since the
    /// inputs are compile-time constants and `NSColor(hex:)` only fails on
    /// malformed strings).
    private static func hex(_ s: String) -> NSColor {
        return NSColor(hex: s) ?? .gray
    }

    /// Build a Theme from a minimal palette by deriving secondary colors.
    /// Used by all built-in themes beyond the original `light` / `dark`.
    private static func makeBuiltIn(
        id: String,
        name: String,
        bg: NSColor,
        fg: NSColor,
        heading: NSColor,
        link: NSColor,
        codeBg: NSColor,
        codeFg: NSColor,
        keyword: NSColor,
        string: NSColor,
        comment: NSColor
    ) -> Theme {
        let isDark = (bg.usingColorSpace(.sRGB)?.brightnessComponent ?? 1.0) < 0.5
        return Theme(
            id: id,
            name: name,
            backgroundColor: bg,
            textColor: fg,
            headingColor: heading,
            linkColor: link,
            codeBackgroundColor: codeBg,
            codeTextColor: codeFg,
            blockquoteColor: fg.withAlphaComponent(0.7),
            separatorColor: isDark
                ? blendColor(bg, toward: .white, amount: 0.15)
                : blendColor(bg, toward: .black, amount: 0.12),
            selectionBackgroundColor: link.withAlphaComponent(0.3),
            toolbarBackgroundColor: bg,
            sidebarBackgroundColor: isDark
                ? blendColor(bg, toward: .black, amount: 0.05)
                : blendColor(bg, toward: .black, amount: 0.04),
            minimapBackgroundColor: bg,
            lineNumberColor: fg.withAlphaComponent(0.35),
            syntaxColors: SyntaxColors(
                keyword: keyword,
                string: string,
                comment: comment,
                heading: heading,
                link: link,
                code: codeFg,
                emphasis: fg,
                function: link,
                type: heading,
                number: link
            )
        )
    }
}

// MARK: - Backward-Compatible Initializer

extension Theme {
    
    /// Creates a Theme with only the original 9 parameters.
    /// New UI chrome colors and syntax colors are derived automatically.
    /// This preserves backward compatibility with existing code.
    init(
        name: String,
        backgroundColor: NSColor,
        textColor: NSColor,
        headingColor: NSColor,
        linkColor: NSColor,
        codeBackgroundColor: NSColor,
        codeTextColor: NSColor,
        blockquoteColor: NSColor,
        separatorColor: NSColor
    ) {
        self.id = "custom"
        self.name = name
        self.backgroundColor = backgroundColor
        self.textColor = textColor
        self.headingColor = headingColor
        self.linkColor = linkColor
        self.codeBackgroundColor = codeBackgroundColor
        self.codeTextColor = codeTextColor
        self.blockquoteColor = blockquoteColor
        self.separatorColor = separatorColor
        
        // Derive UI chrome colors from core colors
        self.selectionBackgroundColor = linkColor.withAlphaComponent(0.3)
        self.toolbarBackgroundColor = backgroundColor
        self.sidebarBackgroundColor = backgroundColor
        self.minimapBackgroundColor = backgroundColor
        self.lineNumberColor = textColor.withAlphaComponent(0.35)
        
        // Derive syntax colors matching the original computed property behavior
        switch name {
        case "dark":
            self.syntaxColors = SyntaxColors(
                keyword: NSColor(red: 0.78, green: 0.42, blue: 0.84, alpha: 1.0),
                string: NSColor(red: 0.58, green: 0.79, blue: 0.54, alpha: 1.0),
                comment: NSColor(red: 0.45, green: 0.50, blue: 0.55, alpha: 1.0),
                heading: NSColor(red: 0.95, green: 0.77, blue: 0.36, alpha: 1.0),
                link: NSColor(red: 0.40, green: 0.68, blue: 0.90, alpha: 1.0),
                code: NSColor(red: 0.90, green: 0.60, blue: 0.50, alpha: 1.0),
                emphasis: NSColor(red: 0.85, green: 0.85, blue: 0.85, alpha: 1.0),
                function: linkColor,
                type: headingColor,
                number: linkColor
            )
        default:
            self.syntaxColors = SyntaxColors(
                keyword: NSColor(red: 0.60, green: 0.20, blue: 0.70, alpha: 1.0),
                string: NSColor(red: 0.20, green: 0.55, blue: 0.20, alpha: 1.0),
                comment: NSColor(red: 0.45, green: 0.50, blue: 0.55, alpha: 1.0),
                heading: NSColor(red: 0.75, green: 0.45, blue: 0.10, alpha: 1.0),
                link: NSColor(red: 0.20, green: 0.45, blue: 0.75, alpha: 1.0),
                code: NSColor(red: 0.70, green: 0.30, blue: 0.25, alpha: 1.0),
                emphasis: NSColor(red: 0.15, green: 0.15, blue: 0.15, alpha: 1.0),
                function: linkColor,
                type: headingColor,
                number: linkColor
            )
        }
    }
}

// MARK: - Custom Theme Factory Methods

extension Theme {
    
    /// Creates a custom theme with light text (for dark backgrounds).
    /// Uses the default-dark syntax palette on the user's chosen background.
    static func customWithLightText(backgroundColor bg: NSColor) -> Theme {
        // Derive UI chrome colors from background
        let codeBg = blendColor(bg, toward: .white, amount: 0.08)
        let sidebarBg = blendColor(bg, toward: .black, amount: 0.05)
        let separatorColor = blendColor(bg, toward: .white, amount: 0.15)
        
        return Theme(
            id: "custom",
            name: "Custom",
            backgroundColor: bg,
            textColor: NSColor(hex: "#E6E6E6") ?? .white,
            headingColor: NSColor(hex: "#F2C45C") ?? .white,
            linkColor: NSColor(hex: "#66ADE6") ?? .systemBlue,
            codeBackgroundColor: codeBg,
            codeTextColor: NSColor(hex: "#E69980") ?? .orange,
            blockquoteColor: NSColor(hex: "#A6A6A6") ?? .gray,
            separatorColor: separatorColor,
            selectionBackgroundColor: (NSColor(hex: "#66ADE6") ?? .systemBlue).withAlphaComponent(0.3),
            toolbarBackgroundColor: bg,
            sidebarBackgroundColor: sidebarBg,
            minimapBackgroundColor: bg.withAlphaComponent(0.9),
            lineNumberColor: (NSColor(hex: "#E6E6E6") ?? .white).withAlphaComponent(0.35),
            syntaxColors: SyntaxColors(
                keyword: NSColor(hex: "#C76BD6") ?? .purple,
                string: NSColor(hex: "#94C98A") ?? .green,
                comment: NSColor(hex: "#73808C") ?? .gray,
                heading: NSColor(hex: "#F2C45C") ?? .yellow,
                link: NSColor(hex: "#66ADE6") ?? .blue,
                code: NSColor(hex: "#E69980") ?? .orange,
                emphasis: NSColor(hex: "#E6E6E6") ?? .white,
                function: NSColor(hex: "#66ADE6") ?? .blue,
                type: NSColor(hex: "#F2C45C") ?? .yellow,
                number: NSColor(hex: "#66ADE6") ?? .blue
            )
        )
    }
    
    /// Creates a custom theme with dark text (for light backgrounds).
    /// Uses the default-light syntax palette on the user's chosen background.
    static func customWithDarkText(backgroundColor bg: NSColor) -> Theme {
        // Derive UI chrome colors from background
        let codeBg = blendColor(bg, toward: .black, amount: 0.06)
        let sidebarBg = blendColor(bg, toward: .black, amount: 0.04)
        let separatorColor = blendColor(bg, toward: .black, amount: 0.12)
        
        return Theme(
            id: "custom",
            name: "Custom",
            backgroundColor: bg,
            textColor: NSColor(hex: "#262626") ?? .black,
            headingColor: NSColor(hex: "#1A1A1A") ?? .black,
            linkColor: NSColor(hex: "#3373BF") ?? .systemBlue,
            codeBackgroundColor: codeBg,
            codeTextColor: NSColor(hex: "#B34D40") ?? .red,
            blockquoteColor: NSColor(hex: "#666666") ?? .gray,
            separatorColor: separatorColor,
            selectionBackgroundColor: (NSColor(hex: "#3373BF") ?? .systemBlue).withAlphaComponent(0.3),
            toolbarBackgroundColor: bg,
            sidebarBackgroundColor: sidebarBg,
            minimapBackgroundColor: bg.withAlphaComponent(0.9),
            lineNumberColor: (NSColor(hex: "#262626") ?? .black).withAlphaComponent(0.35),
            syntaxColors: SyntaxColors(
                keyword: NSColor(hex: "#9933B3") ?? .purple,
                string: NSColor(hex: "#338C33") ?? .green,
                comment: NSColor(hex: "#73808C") ?? .gray,
                heading: NSColor(hex: "#1A1A1A") ?? .black,
                link: NSColor(hex: "#3373BF") ?? .blue,
                code: NSColor(hex: "#B34D40") ?? .red,
                emphasis: NSColor(hex: "#262626") ?? .black,
                function: NSColor(hex: "#3373BF") ?? .blue,
                type: NSColor(hex: "#BF731A") ?? .orange,
                number: NSColor(hex: "#3373BF") ?? .blue
            )
        )
    }
    
    /// Blends a color toward a target by the given amount (0.0–1.0).
    private static func blendColor(_ color: NSColor, toward target: NSColor, amount: CGFloat) -> NSColor {
        guard let c = color.usingColorSpace(.sRGB),
              let t = target.usingColorSpace(.sRGB) else { return color }
        let r = c.redComponent + (t.redComponent - c.redComponent) * amount
        let g = c.greenComponent + (t.greenComponent - c.greenComponent) * amount
        let b = c.blueComponent + (t.blueComponent - c.blueComponent) * amount
        return NSColor(srgbRed: r, green: g, blue: b, alpha: 1.0)
    }
}

// MARK: - Syntax Highlighting Colors

/// Syntax highlighting colors resolved from CSS or derived from theme colors.
struct SyntaxColors {
    
    // Existing properties (unchanged)
    
    /// Keyword color. Maps from `--bn-syntax-keyword`.
    let keyword: NSColor
    
    /// String literal color. Maps from `--bn-syntax-string`.
    let string: NSColor
    
    /// Comment color. Maps from `--bn-syntax-comment`.
    let comment: NSColor
    
    /// Heading color (derived from `theme.headingColor`).
    let heading: NSColor
    
    /// Link color (derived from `theme.linkColor`).
    let link: NSColor
    
    /// Code color (derived from `theme.codeTextColor`).
    let code: NSColor
    
    /// Emphasis color (derived from `theme.textColor`).
    let emphasis: NSColor
    
    // New properties
    
    /// Function name color. Maps from `--bn-syntax-function`.
    let function: NSColor
    
    /// Type name color. Maps from `--bn-syntax-type`.
    let type: NSColor
    
    /// Number literal color. Maps from `--bn-syntax-number`.
    let number: NSColor
}
