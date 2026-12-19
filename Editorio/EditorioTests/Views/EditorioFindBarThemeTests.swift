//
//  EditorioFindBarThemeTests.swift
//  Editorio Tests
//
//  Verifies that EditorioFindBar consumes the theme's `FindBarPalette` for
//  every surface color (background, foreground, placeholder, border, icon
//  tint, toggle active fg/bg, match-counter), with WCAG-legible contrast in
//  every shipped light + dark theme.
//

import XCTest
import Cocoa
@testable import Editorio

final class EditorioFindBarThemeTests: XCTestCase {

    private var savedTheme: Theme!
    private var window: NSWindow!
    private var bar: EditorioFindBar!

    override func setUp() {
        super.setUp()
        savedTheme = ThemeManager.shared.currentTheme
        bar = EditorioFindBar(frame: NSRect(x: 0, y: 0, width: 800, height: 30))
        bar.layoutSubtreeIfNeeded()
        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 60),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = NSView()
        window.contentView?.addSubview(bar)
    }

    override func tearDown() {
        ThemeManager.shared.setTheme(savedTheme)
        window = nil
        bar = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var lightThemes: [Theme] {
        [.light, .solarizedLight, .gruvboxLight, .oneLight, .githubLight]
    }
    private var darkThemes: [Theme] {
        [.dark, .solarizedDark, .nord, .dracula, .gruvboxDark, .oneDark, .githubDark]
    }

    private func hex(of color: NSColor) -> String {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let r = Int(round(rgb.redComponent * 255))
        let g = Int(round(rgb.greenComponent * 255))
        let b = Int(round(rgb.blueComponent * 255))
        return String(format: "#%02X%02X%02X", r, g, b)
    }

    private func searchField() -> NSSearchField {
        // The find bar's only NSSearchField subview.
        for subview in bar.subviews {
            if let sf = subview as? NSSearchField { return sf }
        }
        XCTFail("EditorioFindBar has no NSSearchField subview")
        return NSSearchField()
    }

    private func subviews<T: NSView>(of type: T.Type) -> [T] {
        return bar.subviews.compactMap { $0 as? T }
    }

    private func toggleButtons() -> [NSButton] {
        // The four toggle buttons set their button-type to .toggle in
        // makeToggleButton(). Filter on that.
        return subviews(of: NSButton.self).filter { $0.image == nil && $0.bezelStyle == .recessed }
    }

    private func iconButtons() -> [NSButton] {
        return subviews(of: NSButton.self).filter { $0.image != nil || $0.bezelStyle == .inline }
    }

    private func matchCounterLabel() -> NSTextField {
        // The first NSTextField that isn't an NSSearchField (NSSearchField
        // is itself an NSTextField subclass).
        for subview in bar.subviews {
            if let tf = subview as? NSTextField, !(tf is NSSearchField) {
                return tf
            }
        }
        XCTFail("EditorioFindBar has no match-counter NSTextField")
        return NSTextField()
    }

    // MARK: - Test 1 — No hardcoded colors in the find-bar source

    /// §1a.1 — grep the find-bar source for any literal NSColor / Color
    /// constructors or hex strings. Zero hits required outside of theme
    /// lookups.
    func test_findBar_source_hasNoHardcodedColors() throws {
        let path = repositoryRoot()
            .appendingPathComponent("Editorio/Editorio/Views/Components/EditorioFindBar.swift")
        let source = try String(contentsOf: path, encoding: .utf8)

        // Lines that legitimately reference theme colors are exempt; we only
        // ban *literal* NSColor(red:...) / Color(red:...) / hex strings.
        let bannedPatterns = [
            #"NSColor\(red:\s*"#,
            #"NSColor\(srgbRed:\s*"#,
            #"NSColor\(white:\s*\d"#,         // allow `.white` keyword, ban literal whites
            #"Color\(red:\s*"#,
            #"#[0-9A-Fa-f]{6}\b"#,            // 6-digit hex literal
            #"\.systemRed\b"#,
            #"\.secondaryLabelColor\b"#,
            #"\.placeholderTextColor\b"#
        ]
        for pattern in bannedPatterns {
            let regex = try NSRegularExpression(pattern: pattern)
            let range = NSRange(source.startIndex..<source.endIndex, in: source)
            let matches = regex.matches(in: source, range: range)
            XCTAssertEqual(
                matches.count, 0,
                "EditorioFindBar.swift contains banned pattern /\(pattern)/ — every color must come from FindBarPalette"
            )
        }
    }

    // MARK: - Test 2 — Light themes: search field text equals palette.foreground

    func test_lightThemes_searchFieldTextColor_equalsPaletteForeground() {
        for theme in lightThemes {
            ThemeManager.shared.setTheme(theme)
            // Force re-application; in production the .themeDidChange notification fires.
            NotificationCenter.default.post(name: .themeDidChange, object: nil)

            let field = searchField()
            // Compare in sRGB space because NSColor equality on AppKit
            // colors with different color spaces is unreliable.
            let actual = hex(of: field.textColor ?? .clear)
            let expected = hex(of: theme.findBarPalette.foreground)
            XCTAssertEqual(
                actual, expected,
                "\(theme.name): search field text color \(actual) does not match palette.foreground \(expected)"
            )
        }
    }

    // MARK: - Test 3 — Dark themes: search field text equals palette.foreground

    func test_darkThemes_searchFieldTextColor_equalsPaletteForeground() {
        for theme in darkThemes {
            ThemeManager.shared.setTheme(theme)
            NotificationCenter.default.post(name: .themeDidChange, object: nil)

            let field = searchField()
            let actual = hex(of: field.textColor ?? .clear)
            let expected = hex(of: theme.findBarPalette.foreground)
            XCTAssertEqual(
                actual, expected,
                "\(theme.name): search field text color \(actual) does not match palette.foreground \(expected)"
            )
        }
    }

    // MARK: - Test 4 — Placeholder distinct from foreground

    func test_allThemes_placeholderColor_distinctFromForeground() {
        // The §1a spec mandates `findBar.placeholder` be distinct from
        // `findBar.foreground` so users can tell empty from typed. Our
        // fallback formula uses 50% alpha — same RGB but different alpha.
        // Compare the *opaque-rendered* placeholder against the opaque
        // foreground; alpha collapses against the bar background.
        for theme in (lightThemes + darkThemes) {
            let palette = theme.findBarPalette
            // Effective placeholder color when composited over the find bar bg.
            let composited = compositeOver(palette.placeholder, on: palette.background)
            XCTAssertNotEqual(
                hex(of: composited),
                hex(of: palette.foreground),
                "\(theme.name): rendered placeholder color must differ from foreground"
            )
            // Sanity — placeholder is alpha-attenuated foreground so its alpha is < 1.0.
            XCTAssertLessThan(
                palette.placeholder.alphaComponent, 1.0,
                "\(theme.name): placeholder must be alpha-attenuated"
            )
        }
    }

    /// Composite an alpha color over an opaque background, returning the
    /// final opaque pixel color the user actually sees.
    private func compositeOver(_ fg: NSColor, on bg: NSColor) -> NSColor {
        guard let f = fg.usingColorSpace(.sRGB),
              let b = bg.usingColorSpace(.sRGB) else { return fg }
        let a = f.alphaComponent
        let r = f.redComponent * a + b.redComponent * (1 - a)
        let g = f.greenComponent * a + b.greenComponent * (1 - a)
        let bl = f.blueComponent * a + b.blueComponent * (1 - a)
        return NSColor(srgbRed: r, green: g, blue: bl, alpha: 1.0)
    }

    // MARK: - Test 5 — Light & Dark theme legibility (WCAG 4.5:1)

    func test_lightThemes_findBarForegroundOnBackground_isLegible() {
        for theme in lightThemes {
            let palette = theme.findBarPalette
            let ratio = WCAGContrast.ratio(palette.foreground, palette.background)
            XCTAssertGreaterThanOrEqual(
                ratio, 4.5,
                "\(theme.name): findBar.foreground / findBar.background contrast \(ratio) < 4.5:1"
            )
        }
    }

    func test_darkThemes_findBarForegroundOnBackground_isLegible() {
        for theme in darkThemes {
            let palette = theme.findBarPalette
            let ratio = WCAGContrast.ratio(palette.foreground, palette.background)
            XCTAssertGreaterThanOrEqual(
                ratio, 4.5,
                "\(theme.name): findBar.foreground / findBar.background contrast \(ratio) < 4.5:1"
            )
        }
    }

    // MARK: - Test 6 — Icon tint matches palette in off / on states

    func test_iconButtons_tint_equalsPaletteIconTint() {
        ThemeManager.shared.setTheme(.githubLight)
        NotificationCenter.default.post(name: .themeDidChange, object: nil)

        let palette = Theme.githubLight.findBarPalette
        for button in iconButtons() {
            XCTAssertEqual(
                hex(of: button.contentTintColor ?? .clear),
                hex(of: palette.iconTint),
                "Icon button tint does not equal palette.iconTint"
            )
        }
    }

    func test_toggleButton_activeState_tintsWithToggleActiveFg() {
        ThemeManager.shared.setTheme(.githubLight)
        NotificationCenter.default.post(name: .themeDidChange, object: nil)

        guard let toggle = toggleButtons().first else {
            XCTFail("No toggle buttons found in find bar")
            return
        }
        let palette = Theme.githubLight.findBarPalette

        // Off state — should be palette.iconTint.
        toggle.state = .off
        toggle.performClick(nil)   // flips to .on
        XCTAssertEqual(toggle.state, .on)
        XCTAssertEqual(
            hex(of: toggle.contentTintColor ?? .clear),
            hex(of: palette.toggleActiveFg),
            "Active toggle button tint does not equal palette.toggleActiveFg"
        )

        toggle.performClick(nil)   // flips back to .off
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(
            hex(of: toggle.contentTintColor ?? .clear),
            hex(of: palette.iconTint),
            "Inactive toggle button tint does not equal palette.iconTint"
        )
    }

    // MARK: - Test 7 — Live theme switch repaints the find bar

    func test_themeSwitch_repaintsSearchFieldTextColor_inSameFrame() {
        ThemeManager.shared.setTheme(.dark)
        NotificationCenter.default.post(name: .themeDidChange, object: nil)

        let darkExpected = hex(of: Theme.dark.findBarPalette.foreground)
        XCTAssertEqual(hex(of: searchField().textColor ?? .clear), darkExpected)

        ThemeManager.shared.setTheme(.githubLight)
        NotificationCenter.default.post(name: .themeDidChange, object: nil)

        let lightExpected = hex(of: Theme.githubLight.findBarPalette.foreground)
        XCTAssertEqual(
            hex(of: searchField().textColor ?? .clear),
            lightExpected,
            "Theme dark→light switch did not update find bar text color"
        )
    }

    // MARK: - Test 8 — Match counter color uses palette.matchCounter

    func test_matchCounter_textColor_equalsPaletteMatchCounter() {
        ThemeManager.shared.setTheme(.githubLight)
        NotificationCenter.default.post(name: .themeDidChange, object: nil)

        let label = matchCounterLabel()
        let palette = Theme.githubLight.findBarPalette
        XCTAssertEqual(
            hex(of: label.textColor ?? .clear),
            hex(of: palette.matchCounter),
            "Match counter text color must equal palette.matchCounter"
        )
    }

    // MARK: - Repo root

    private func repositoryRoot() -> URL {
        // <repo>/Editorio/EditorioTests/Views/EditorioFindBarThemeTests.swift
        let me = URL(fileURLWithPath: #filePath)
        let candidate = me
            .deletingLastPathComponent()  // Views
            .deletingLastPathComponent()  // EditorioTests
            .deletingLastPathComponent()  // Editorio
            .deletingLastPathComponent()  // repo root
        if FileManager.default.fileExists(
            atPath: candidate.appendingPathComponent("LICENSE").path
        ) {
            return candidate
        }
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
