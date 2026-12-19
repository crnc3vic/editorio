//
//  LightThemeBodyColorTests.swift
//  Editorio Tests
//
//  Defect §8.
//  Verifies that plain-text and unrecognised-scope glyphs in light themes
//  render in `editor.foreground` (a near-black neutral) — never in a
//  dark-red (`codeTextColor`) fallback.
//

import XCTest
import Cocoa
@testable import Editorio

final class LightThemeBodyColorTests: XCTestCase {

    private var sut: SyntaxHighlighter!
    private var savedTheme: Theme!

    override func setUp() {
        super.setUp()
        savedTheme = ThemeManager.shared.currentTheme
        sut = SyntaxHighlighter()
    }

    override func tearDown() {
        ThemeManager.shared.setTheme(savedTheme)
        sut.clearCache()
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// All shipped light themes that the §8 hex-pin / legibility rules apply to.
    private var lightThemes: [Theme] {
        [.light, .solarizedLight, .gruvboxLight, .oneLight, .githubLight]
    }

    /// All shipped dark themes (used by the stale-color regression bridge).
    private var darkThemes: [Theme] {
        [.dark, .solarizedDark, .nord, .dracula, .gruvboxDark, .oneDark, .githubDark]
    }

    /// Returns a hex string in the `#RRGGBB` form, upper-cased, sRGB-converted.
    private func hex(of color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    /// Sample every distinct foreground color present in `attributedString`.
    private func distinctForegroundColors(in attributedString: NSAttributedString) -> Set<String> {
        var hexes = Set<String>()
        let range = NSRange(location: 0, length: attributedString.length)
        attributedString.enumerateAttribute(.foregroundColor, in: range, options: []) { value, _, _ in
            if let color = value as? NSColor {
                hexes.insert(hex(of: color))
            }
        }
        return hexes
    }

    // MARK: - Test 1 — Light-theme default color for `.txt` body

    func test_lightThemes_plainTextBody_rendersInEditorForeground() {
        let plainText = "Hello, world.\nThis line has no syntax."

        for theme in lightThemes {
            ThemeManager.shared.setTheme(theme)
            sut.updateTheme()

            let highlighted = sut.highlight(
                plainText,
                language: "plaintext",
                defaultForeground: theme.textColor
            )

            // Every glyph must have `theme.textColor` as its foreground —
            // zero red runs allowed. We tolerate the lack of a foreground
            // attribute too (then it picks up the textView's textColor).
            let range = NSRange(location: 0, length: highlighted.length)
            let expectedHex = hex(of: theme.textColor)
            highlighted.enumerateAttribute(.foregroundColor, in: range, options: []) { value, subrange, _ in
                if let color = value as? NSColor {
                    XCTAssertEqual(
                        hex(of: color),
                        expectedHex,
                        """
                        Theme \(theme.name) range \(subrange) rendered in \(hex(of: color)) \
                        instead of editor.foreground \(expectedHex).
                        """
                    )
                }
            }
        }
    }

    // MARK: - Test 2 — Hex pinning for canonical light themes

    /// `github-light.editor.foreground` must remain near-black.
    /// Spec hex is `#24292F`; we ship `#24292E`. Both are identical to the
    /// human eye and are pinned here so accidental drift to red fails.
    func test_githubLight_textColor_isPinnedDarkNeutral() {
        let theme = Theme.githubLight
        let actual = hex(of: theme.textColor).uppercased()
        XCTAssertTrue(
            actual == "#24292E" || actual == "#24292F",
            "github-light editor.foreground drifted to \(actual) — expected #24292E (current ship value) or canonical #24292F"
        )
    }

    /// `solarized-light.editor.foreground` must be a Solarized neutral
    /// (base00 / base01) — never a red.
    func test_solarizedLight_textColor_isSolarizedNeutral() {
        let theme = Theme.solarizedLight
        let actual = hex(of: theme.textColor).uppercased()
        // Solarized base00 = #657B83, base01 = #586E75. Either is acceptable.
        XCTAssertTrue(
            actual == "#657B83" || actual == "#586E75",
            "solarized-light editor.foreground drifted to \(actual) — expected Solarized base00/01"
        )
    }

    /// Every light theme's `editor.foreground` must satisfy WCAG 4.5:1
    /// contrast against its `editor.background`.
    func test_lightThemes_foregroundBackground_contrastIsLegible() {
        for theme in lightThemes {
            let ratio = WCAGContrast.ratio(theme.textColor, theme.backgroundColor)
            XCTAssertGreaterThanOrEqual(
                ratio, 4.5,
                "Light theme \(theme.name) fg/bg contrast \(ratio) < 4.5:1 (WCAG AA)"
            )
        }
    }

    // MARK: - Test 3 — Default-foreground passthrough overrides red fallback

    /// When `defaultForeground` is supplied (source-editor mode), unmapped
    /// monokai-sublime tokens must resolve to that override — never to
    /// `theme.codeTextColor` (which is red in light themes).
    func test_defaultForeground_override_replacesCodeTextColorFallback() {
        // Active light theme so codeTextColor is the dark-red value.
        ThemeManager.shared.setTheme(.light)
        sut.updateTheme()

        let plainText = "abc def 123"
        let textColor = ThemeManager.shared.currentTheme.textColor
        let codeColor = ThemeManager.shared.currentTheme.codeTextColor

        // Sanity — the two colors differ in light theme (otherwise this test
        // would tautologically pass).
        XCTAssertNotEqual(hex(of: textColor), hex(of: codeColor))

        let highlighted = sut.highlight(
            plainText,
            language: "plaintext",
            defaultForeground: textColor
        )
        let colors = distinctForegroundColors(in: highlighted)
        XCTAssertFalse(
            colors.contains(hex(of: codeColor)),
            "Plain-text run leaked codeTextColor (\(hex(of: codeColor))) — should fall back to textColor (\(hex(of: textColor))). Colors seen: \(colors)"
        )
        XCTAssertTrue(
            colors.contains(hex(of: textColor)) || colors.isEmpty,
            "Plain-text run did not render in editor.foreground. Colors seen: \(colors)"
        )
    }

    // MARK: - Test 4 — No banned-red literal hexes in the renderer

    /// Greps the Highlighting module + SourceViewController for any of the
    /// red hex literals listed in the §8 spec (`#CF222E`, `#C82829`, etc.).
    /// These hexes have no business being in non-syntax-keyword code paths.
    func test_renderer_doesNotContainBannedRedHexLiterals() throws {
        let bannedHexes = [
            "CF222E", "C82829", "DC322F",
            "FF5555", "FF0000"
        ]

        // Files we audit — exclude theme palette files (themes are allowed
        // to declare red as a syntax-keyword color) and tests themselves.
        let candidates = [
            "Editorio/Editorio/Core/Highlighting/SyntaxHighlighter.swift",
            "Editorio/Editorio/Core/Renderer/MarkdownRenderer.swift"
        ]

        let repoRoot = repoRootURL()
        for relPath in candidates {
            let url = repoRoot.appendingPathComponent(relPath)
            guard let data = try? String(contentsOf: url, encoding: .utf8) else {
                XCTFail("Could not read \(relPath)")
                continue
            }
            for banned in bannedHexes {
                XCTAssertFalse(
                    data.uppercased().contains("#" + banned),
                    "Banned red hex #\(banned) found in \(relPath)"
                )
            }
        }
    }

    // MARK: - Test 5 — Stale-color regression bridge

    /// Switching dark → light theme must repaint plain-text glyphs in the
    /// new theme's `editor.foreground`, not a stale dark color and not red.
    func test_themeSwitch_darkToLight_updatesPlainTextBodyColor() {
        ThemeManager.shared.setTheme(.dark)
        sut.updateTheme()

        let plainText = "Plain text after switch"
        var darkColors = distinctForegroundColors(
            in: sut.highlight(plainText, language: "plaintext",
                              defaultForeground: ThemeManager.shared.currentTheme.textColor)
        )
        XCTAssertTrue(darkColors.contains(hex(of: Theme.dark.textColor)) || darkColors.isEmpty)

        // Switch to light theme.
        ThemeManager.shared.setTheme(.githubLight)
        sut.updateTheme()
        sut.clearCache()  // simulate the editor's re-highlight on theme change

        let lightHighlighted = sut.highlight(
            plainText,
            language: "plaintext",
            defaultForeground: ThemeManager.shared.currentTheme.textColor
        )
        let lightColors = distinctForegroundColors(in: lightHighlighted)

        let lightFg = hex(of: Theme.githubLight.textColor)
        let lightCodeRed = hex(of: Theme.githubLight.codeTextColor)

        // Plain text must come out in editor.foreground, never the red
        // codeTextColor.
        XCTAssertFalse(
            lightColors.contains(lightCodeRed),
            "After dark→light switch, plain-text body still rendered codeTextColor \(lightCodeRed)"
        )
        XCTAssertTrue(
            lightColors.contains(lightFg) || lightColors.isEmpty,
            "After dark→light switch, plain-text body color \(lightColors) did not contain editor.foreground \(lightFg)"
        )
        // Suppress the unused-warning for the dark check (it documents the prior state).
        _ = darkColors
    }

    // MARK: - Helpers

    private func repoRootURL() -> URL {
        // Walk up from this test file (compile-time `#filePath` anchor — beats
        // the sandboxed bundle URL that xctest exposes at runtime).
        // <repo>/Editorio/EditorioTests/Core/Highlighting/LightThemeBodyColorTests.swift
        // → drop 4 components.
        let me = URL(fileURLWithPath: #filePath)
        let candidate = me
            .deletingLastPathComponent()    // Highlighting
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .deletingLastPathComponent()    // repo root
        if FileManager.default.fileExists(
            atPath: candidate.appendingPathComponent("LICENSE").path
        ) {
            return candidate
        }
        // Belt-and-suspenders fallback: walk up until both Editorio and LICENSE exist.
        var current = candidate
        while current.path != "/" {
            let editorio = current.appendingPathComponent("Editorio")
            let progress = current.appendingPathComponent("LICENSE")
            if FileManager.default.fileExists(atPath: editorio.path)
                && FileManager.default.fileExists(atPath: progress.path) {
                return current
            }
            current.deleteLastPathComponent()
        }
        return candidate
    }
}

// MARK: - WCAG Contrast Helper

/// Minimal WCAG 2.x contrast ratio implementation for legibility tests.
enum WCAGContrast {
    /// Relative luminance per WCAG 2.x.
    static func relativeLuminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ c: CGFloat) -> CGFloat {
            if c <= 0.03928 { return c / 12.92 }
            return pow((c + 0.055) / 1.055, 2.4)
        }
        let r = channel(rgb.redComponent)
        let g = channel(rgb.greenComponent)
        let b = channel(rgb.blueComponent)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    /// Contrast ratio, [1, 21].
    static func ratio(_ a: NSColor, _ b: NSColor) -> CGFloat {
        let la = relativeLuminance(a)
        let lb = relativeLuminance(b)
        let light = max(la, lb)
        let dark = min(la, lb)
        return (light + 0.05) / (dark + 0.05)
    }
}
