//
//  EditorMinimapPalette.swift
//  Editorio
//
//  Per-line-class colours for `EditorMinimapView`, moved out of that
//  over-budget file (size ratchet, CONTRIBUTING.md, "File size limits").
//

import Cocoa

extension EditorMinimapView {
    /// Per-line-class palette derived from the active theme. Wrapped
    /// in a struct so the bitmap renderer can resolve colours in O(1)
    /// without touching `ThemeManager.shared` (which is main-thread)
    /// from inside the off-main bitmap pass.
    struct CellPalette {
        let body: CGColor
        let heading: CGColor
        let code: CGColor
        let list: CGColor
        let quote: CGColor
        let emphasis: CGColor
        let link: CGColor
    }
}

extension EditorMinimapView.CellPalette {

    /// Initial fallback palette used before any theme has been applied.
    /// Single greyscale token at body opacity — produces a recognisable
    /// minimap even if the theme manager isn't initialised yet.
    static func makeDefault(textColor: NSColor) -> Self {
        let cg = textColor.withAlphaComponent(0.55).cgColor
        return Self(body: cg, heading: cg, code: cg, list: cg, quote: cg, emphasis: cg, link: cg)
    }

    /// Build the per-class colour table from the active editor theme.
    /// Each class gets its semantic theme colour at a class-specific
    /// opacity — see the `bodyOpacity` / `headingOpacity` /
    /// `codeOpacity` / `emphasisOpacity` constants on
    /// `EditorMinimapView` for the design rationale.
    static func make(from theme: Theme, fallbackTextColor: NSColor) -> Self {
        // Extract each color via `cgColor` once so the bitmap renderer
        // doesn't re-bridge them on every fill (10K+ fills/dense file).
        // Use sRGB-converted concrete RGB values so the CGColor we
        // hand to the bitmap context (which is `.deviceRGB`) lands in
        // a matching colour space — `theme.headingColor` is parsed
        // from CSS as `NSColor(srgbRed:...)`, but `withAlphaComponent`
        // returns an `NSColor` whose `cgColor` may end up in a
        // calibrated-RGB space depending on the OS version. The
        // bitmap context then silently re-maps the colour to its
        // device-RGB profile — we observed an aggressive desaturation
        // that ate every theme accent (yellow heading rendered as
        // grey, blue link as grey). Forcing each input through
        // `usingColorSpace(.sRGB)` first keeps the channels intact.
        func resolve(_ color: NSColor, alpha: CGFloat) -> CGColor {
            let srgb = color.usingColorSpace(.sRGB) ?? color
            return srgb.withAlphaComponent(alpha).cgColor
        }
        let body     = resolve(theme.textColor,        alpha: 0.55)
        let heading  = resolve(theme.headingColor,     alpha: 0.95)
        let code     = resolve(theme.codeTextColor,    alpha: 0.50)
        // List markers don't have a dedicated theme colour, so use a
        // tinted body — slightly desaturated link colour produces a
        // distinct accent that reads well in both light and dark
        // themes.
        let listBlend = theme.linkColor.blended(withFraction: 0.35, of: theme.textColor) ?? theme.textColor
        let list     = resolve(listBlend,              alpha: 0.65)
        let quote    = resolve(theme.blockquoteColor,  alpha: 0.65)
        let emphasis = resolve(theme.textColor,        alpha: 0.75)
        let link     = resolve(theme.linkColor,        alpha: 0.85)
        return Self(
            body:     body,
            heading:  heading,
            code:     code,
            list:     list,
            quote:    quote,
            emphasis: emphasis,
            link:     link
        )
    }

    /// The colour for a line class: the editor's colour for that token class,
    /// so the minimap reads as a zoomed-out source (2026-05-21 design directive).
    func color(for cls: EditorMinimapView.LineClass) -> CGColor {
        switch cls {
        case .body:     return body
        case .heading:  return heading
        case .code:     return code
        case .list:     return list
        case .quote:    return quote
        case .emphasis: return emphasis
        case .link:     return link
        }
    }
}
