//
//  CSSThemeParserTests.swift
//  EditorioTests
//
//  Created on 2026-02-09.
//

import XCTest
@testable import Editorio

final class CSSThemeParserTests: XCTestCase {
    
    // MARK: - Helpers
    
    /// Tolerance for comparing CGFloat color components.
    private let colorTolerance: CGFloat = 0.01
    
    /// Asserts two NSColors have matching RGBA components within tolerance.
    private func assertColorsEqual(
        _ actual: NSColor,
        _ expected: NSColor,
        accuracy: CGFloat = 0.01,
        _ message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let a = actual.usingColorSpace(.sRGB) ?? actual
        let e = expected.usingColorSpace(.sRGB) ?? expected
        
        var ar: CGFloat = 0, ag: CGFloat = 0, ab: CGFloat = 0, aa: CGFloat = 0
        a.getRed(&ar, green: &ag, blue: &ab, alpha: &aa)
        
        var er: CGFloat = 0, eg: CGFloat = 0, eb: CGFloat = 0, ea: CGFloat = 0
        e.getRed(&er, green: &eg, blue: &eb, alpha: &ea)
        
        let prefix = message.isEmpty ? "" : "\(message) — "
        XCTAssertEqual(ar, er, accuracy: accuracy, "\(prefix)red mismatch", file: file, line: line)
        XCTAssertEqual(ag, eg, accuracy: accuracy, "\(prefix)green mismatch", file: file, line: line)
        XCTAssertEqual(ab, eb, accuracy: accuracy, "\(prefix)blue mismatch", file: file, line: line)
        XCTAssertEqual(aa, ea, accuracy: accuracy, "\(prefix)alpha mismatch", file: file, line: line)
    }
    
    /// Builds a minimal valid CSS header.
    private func makeHeader(
        name: String = "Test Theme",
        author: String? = nil,
        version: String? = nil,
        appearance: String = "dark",
        pair: String? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("/* Editorio Theme: \(name) */")
        if let author = author { lines.append("/* Author: \(author) */") }
        if let version = version { lines.append("/* Version: \(version) */") }
        lines.append("/* Appearance: \(appearance) */")
        if let pair = pair { lines.append("/* Pair: \(pair) */") }
        return lines.joined(separator: "\n")
    }
    
    /// Builds the 8 required CSS tokens with default Monokai-ish colors.
    private func makeRequiredTokens(overrides: [String: String] = [:]) -> String {
        let defaults: [(String, String)] = [
            ("--bn-background",  "#272822"),
            ("--bn-text",        "#F8F8F2"),
            ("--bn-heading",     "#F9C74F"),
            ("--bn-link",        "#66D9EF"),
            ("--bn-code-bg",     "#3E3D32"),
            ("--bn-code-text",   "#E6DB74"),
            ("--bn-blockquote",  "#A6A6A6"),
            ("--bn-separator",   "#464741"),
        ]
        
        var lines: [String] = []
        for (token, defaultValue) in defaults {
            let value = overrides[token] ?? defaultValue
            lines.append("    \(token): \(value);")
        }
        return lines.joined(separator: "\n")
    }
    
    /// Builds a complete, valid CSS theme string.
    private func makeCSS(
        name: String = "Test Theme",
        author: String? = nil,
        version: String? = nil,
        appearance: String = "dark",
        pair: String? = nil,
        requiredOverrides: [String: String] = [:],
        extraTokens: [String: String] = [:],
        extraContent: String = ""
    ) -> String {
        let header = makeHeader(
            name: name,
            author: author,
            version: version,
            appearance: appearance,
            pair: pair
        )
        
        let requiredCSS = makeRequiredTokens(overrides: requiredOverrides)
        
        var extraLines: [String] = []
        for (token, value) in extraTokens.sorted(by: { $0.key < $1.key }) {
            extraLines.append("    \(token): \(value);")
        }
        let extraCSS = extraLines.joined(separator: "\n")
        
        return """
        \(header)
        
        :root {
        \(requiredCSS)
        \(extraCSS)
        \(extraContent)
        }
        """
    }
    
    // MARK: - 1. Full Parse — Valid Input
    
    func test_parse_completeCSS_allRequiredAndOptional_producesCorrectTheme() {
        // Given
        let css = makeCSS(
            name: "Complete Theme",
            author: "Test Author",
            version: "2.0",
            appearance: "dark",
            pair: "complete-light",
            extraTokens: [
                "--bn-selection-bg":      "#66D9EF4D",
                "--bn-toolbar-bg":        "#1E1F1C",
                "--bn-sidebar-bg":        "#2D2E28",
                "--bn-minimap-bg":        "#272822E6",
                "--bn-line-number-color": "#8F908A",
                "--bn-syntax-keyword":    "#F92672",
                "--bn-syntax-string":     "#E6DB74",
                "--bn-syntax-comment":    "#75715E",
                "--bn-syntax-function":   "#A6E22E",
                "--bn-syntax-type":       "#66D9EF",
                "--bn-syntax-number":     "#AE81FF",
            ]
        )
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "complete-dark")
        
        // Then
        switch result {
        case .success(let theme):
            XCTAssertEqual(theme.id, "complete-dark")
            XCTAssertEqual(theme.name, "Complete Theme")
            
            // Core colors
            assertColorsEqual(theme.backgroundColor,
                              NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 1.0),
                              "backgroundColor")
            assertColorsEqual(theme.textColor,
                              NSColor(red: 0xF8/255.0, green: 0xF8/255.0, blue: 0xF2/255.0, alpha: 1.0),
                              "textColor")
            assertColorsEqual(theme.headingColor,
                              NSColor(red: 0xF9/255.0, green: 0xC7/255.0, blue: 0x4F/255.0, alpha: 1.0),
                              "headingColor")
            assertColorsEqual(theme.linkColor,
                              NSColor(red: 0x66/255.0, green: 0xD9/255.0, blue: 0xEF/255.0, alpha: 1.0),
                              "linkColor")
            assertColorsEqual(theme.codeBackgroundColor,
                              NSColor(red: 0x3E/255.0, green: 0x3D/255.0, blue: 0x32/255.0, alpha: 1.0),
                              "codeBackgroundColor")
            assertColorsEqual(theme.codeTextColor,
                              NSColor(red: 0xE6/255.0, green: 0xDB/255.0, blue: 0x74/255.0, alpha: 1.0),
                              "codeTextColor")
            assertColorsEqual(theme.blockquoteColor,
                              NSColor(red: 0xA6/255.0, green: 0xA6/255.0, blue: 0xA6/255.0, alpha: 1.0),
                              "blockquoteColor")
            assertColorsEqual(theme.separatorColor,
                              NSColor(red: 0x46/255.0, green: 0x47/255.0, blue: 0x41/255.0, alpha: 1.0),
                              "separatorColor")
            
            // UI chrome (explicit)
            assertColorsEqual(theme.selectionBackgroundColor,
                              NSColor(red: 0x66/255.0, green: 0xD9/255.0, blue: 0xEF/255.0, alpha: 0x4D/255.0),
                              "selectionBackgroundColor")
            assertColorsEqual(theme.toolbarBackgroundColor,
                              NSColor(red: 0x1E/255.0, green: 0x1F/255.0, blue: 0x1C/255.0, alpha: 1.0),
                              "toolbarBackgroundColor")
            assertColorsEqual(theme.sidebarBackgroundColor,
                              NSColor(red: 0x2D/255.0, green: 0x2E/255.0, blue: 0x28/255.0, alpha: 1.0),
                              "sidebarBackgroundColor")
            assertColorsEqual(theme.minimapBackgroundColor,
                              NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 0xE6/255.0),
                              "minimapBackgroundColor")
            assertColorsEqual(theme.lineNumberColor,
                              NSColor(red: 0x8F/255.0, green: 0x90/255.0, blue: 0x8A/255.0, alpha: 1.0),
                              "lineNumberColor")
            
            // Syntax colors
            assertColorsEqual(theme.syntaxColors.keyword,
                              NSColor(red: 0xF9/255.0, green: 0x26/255.0, blue: 0x72/255.0, alpha: 1.0),
                              "syntax keyword")
            assertColorsEqual(theme.syntaxColors.string,
                              NSColor(red: 0xE6/255.0, green: 0xDB/255.0, blue: 0x74/255.0, alpha: 1.0),
                              "syntax string")
            assertColorsEqual(theme.syntaxColors.comment,
                              NSColor(red: 0x75/255.0, green: 0x71/255.0, blue: 0x5E/255.0, alpha: 1.0),
                              "syntax comment")
            assertColorsEqual(theme.syntaxColors.function,
                              NSColor(red: 0xA6/255.0, green: 0xE2/255.0, blue: 0x2E/255.0, alpha: 1.0),
                              "syntax function")
            assertColorsEqual(theme.syntaxColors.type,
                              NSColor(red: 0x66/255.0, green: 0xD9/255.0, blue: 0xEF/255.0, alpha: 1.0),
                              "syntax type")
            assertColorsEqual(theme.syntaxColors.number,
                              NSColor(red: 0xAE/255.0, green: 0x81/255.0, blue: 0xFF/255.0, alpha: 1.0),
                              "syntax number")
            
        case .failure(let failure):
            XCTFail("Expected success but got errors: \(failure.errors)")
        }
    }
    
    func test_parse_minimalCSS_onlyRequired_fallbacksApplied() {
        // Given
        let css = makeCSS(appearance: "dark")
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "minimal")
        
        // Then
        switch result {
        case .success(let theme):
            XCTAssertEqual(theme.id, "minimal")
            XCTAssertEqual(theme.name, "Test Theme")
            
            // All 8 core colors
            XCTAssertNotNil(theme.backgroundColor)
            XCTAssertNotNil(theme.textColor)
            XCTAssertNotNil(theme.headingColor)
            XCTAssertNotNil(theme.linkColor)
            XCTAssertNotNil(theme.codeBackgroundColor)
            XCTAssertNotNil(theme.codeTextColor)
            XCTAssertNotNil(theme.blockquoteColor)
            XCTAssertNotNil(theme.separatorColor)
            
            // UI chrome fallbacks derived
            XCTAssertNotNil(theme.selectionBackgroundColor)
            XCTAssertNotNil(theme.toolbarBackgroundColor)
            XCTAssertNotNil(theme.sidebarBackgroundColor)
            XCTAssertNotNil(theme.minimapBackgroundColor)
            XCTAssertNotNil(theme.lineNumberColor)
            
            // Syntax fallbacks derived
            XCTAssertNotNil(theme.syntaxColors.keyword)
            XCTAssertNotNil(theme.syntaxColors.string)
            XCTAssertNotNil(theme.syntaxColors.comment)
            XCTAssertNotNil(theme.syntaxColors.function)
            XCTAssertNotNil(theme.syntaxColors.type)
            XCTAssertNotNil(theme.syntaxColors.number)
            
        case .failure(let failure):
            XCTFail("Expected success but got errors: \(failure.errors)")
        }
    }
    
    func test_parse_withDifferentThemeIDs_idMatchesArgument() {
        // Given
        let css = makeCSS()
        
        // When
        let result1 = CSSThemeParser.parse(cssString: css, themeID: "alpha-theme")
        let result2 = CSSThemeParser.parse(cssString: css, themeID: "beta-theme")
        
        // Then
        if case .success(let theme1) = result1 {
            XCTAssertEqual(theme1.id, "alpha-theme")
        } else { XCTFail("Parse 1 failed") }
        
        if case .success(let theme2) = result2 {
            XCTAssertEqual(theme2.id, "beta-theme")
        } else { XCTFail("Parse 2 failed") }
    }
    
    // MARK: - 2. Color Format Parsing
    
    func test_parseColor_hex6_RRGGBB_correctRGB() {
        // Given
        let hex = "#272822"
        
        // When
        let color = CSSThemeParser.parseColor(hex)
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 1.0))
    }
    
    func test_parseColor_hex3_RGB_expandedCorrectly() {
        // Given — #F00 should expand to #FF0000
        let color = CSSThemeParser.parseColor("#F00")
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0), "short hex red")
    }
    
    func test_parseColor_hex3_ABC_expandedCorrectly() {
        // Given — #ABC should expand to #AABBCC
        let color = CSSThemeParser.parseColor("#ABC")
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 0xAA/255.0, green: 0xBB/255.0, blue: 0xCC/255.0, alpha: 1.0))
    }
    
    func test_parseColor_hex8_RRGGBBAA_correctRGBA() {
        // Given — #27282280 → alpha = 0x80/255 ≈ 0.502
        let color = CSSThemeParser.parseColor("#27282280")
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 0x80/255.0))
    }
    
    func test_parseColor_rgb_correctValues() {
        // Given
        let color = CSSThemeParser.parseColor("rgb(39, 40, 34)")
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 39.0/255.0, green: 40.0/255.0, blue: 34.0/255.0, alpha: 1.0))
    }
    
    func test_parseColor_rgba_correctAlpha() {
        // Given
        let color = CSSThemeParser.parseColor("rgba(102, 217, 239, 0.5)")
        
        // Then
        XCTAssertNotNil(color)
        assertColorsEqual(color!, NSColor(red: 102.0/255.0, green: 217.0/255.0, blue: 239.0/255.0, alpha: 0.5))
    }
    
    func test_parseColor_namedColors_allResolve() {
        // Given — all 17 named colors
        let expectedColors: [(String, NSColor)] = [
            ("white",   NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)),
            ("black",   NSColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0)),
            ("red",     NSColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)),
            ("green",   NSColor(red: 0.0, green: 128.0/255.0, blue: 0.0, alpha: 1.0)),
            ("blue",    NSColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0)),
            ("yellow",  NSColor(red: 1.0, green: 1.0, blue: 0.0, alpha: 1.0)),
            ("cyan",    NSColor(red: 0.0, green: 1.0, blue: 1.0, alpha: 1.0)),
            ("magenta", NSColor(red: 1.0, green: 0.0, blue: 1.0, alpha: 1.0)),
            ("orange",  NSColor(red: 1.0, green: 165.0/255.0, blue: 0.0, alpha: 1.0)),
            ("purple",  NSColor(red: 128.0/255.0, green: 0.0, blue: 128.0/255.0, alpha: 1.0)),
            ("pink",    NSColor(red: 1.0, green: 192.0/255.0, blue: 203.0/255.0, alpha: 1.0)),
            ("brown",   NSColor(red: 165.0/255.0, green: 42.0/255.0, blue: 42.0/255.0, alpha: 1.0)),
            ("gray",    NSColor(red: 128.0/255.0, green: 128.0/255.0, blue: 128.0/255.0, alpha: 1.0)),
            ("grey",    NSColor(red: 128.0/255.0, green: 128.0/255.0, blue: 128.0/255.0, alpha: 1.0)),
            ("silver",  NSColor(red: 192.0/255.0, green: 192.0/255.0, blue: 192.0/255.0, alpha: 1.0)),
            ("maroon",  NSColor(red: 128.0/255.0, green: 0.0, blue: 0.0, alpha: 1.0)),
            ("navy",    NSColor(red: 0.0, green: 0.0, blue: 128.0/255.0, alpha: 1.0)),
        ]
        
        for (name, expected) in expectedColors {
            let color = CSSThemeParser.parseColor(name)
            XCTAssertNotNil(color, "Named color '\(name)' should resolve")
            if let color = color {
                assertColorsEqual(color, expected, "named color '\(name)'")
            }
        }
    }
    
    func test_parseColor_mixedFormatsInSameTheme_allResolve() {
        // Given — CSS mixing hex, rgb, rgba, and named colors
        let css = makeCSS(
            requiredOverrides: [
                "--bn-background":  "#272822",
                "--bn-text":        "rgb(248, 248, 242)",
                "--bn-heading":     "rgba(249, 199, 79, 1.0)",
                "--bn-link":        "#66D9EF",
                "--bn-code-bg":     "gray",
                "--bn-code-text":   "#E6DB74",
                "--bn-blockquote":  "rgb(166, 166, 166)",
                "--bn-separator":   "#464741",
            ]
        )
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "mixed")
        
        // Then
        switch result {
        case .success(let theme):
            assertColorsEqual(theme.textColor,
                              NSColor(red: 248.0/255.0, green: 248.0/255.0, blue: 242.0/255.0, alpha: 1.0),
                              "rgb() text")
            assertColorsEqual(theme.codeBackgroundColor,
                              NSColor(red: 128.0/255.0, green: 128.0/255.0, blue: 128.0/255.0, alpha: 1.0),
                              "named 'gray' code bg")
        case .failure(let f):
            XCTFail("Parse failed: \(f.errors)")
        }
    }
    
    func test_parseColor_caseInsensitiveHex_sameResult() {
        // Given
        let colorLower = CSSThemeParser.parseColor("#aabbcc")
        let colorUpper = CSSThemeParser.parseColor("#AABBCC")
        let colorMixed = CSSThemeParser.parseColor("#aaBBcc")
        
        // Then
        XCTAssertNotNil(colorLower)
        XCTAssertNotNil(colorUpper)
        XCTAssertNotNil(colorMixed)
        assertColorsEqual(colorLower!, colorUpper!, "lower vs upper")
        assertColorsEqual(colorLower!, colorMixed!, "lower vs mixed")
    }
    
    func test_parseColor_invalidValue_returnsNil() {
        XCTAssertNil(CSSThemeParser.parseColor("not-a-color"))
        XCTAssertNil(CSSThemeParser.parseColor(""))
        XCTAssertNil(CSSThemeParser.parseColor("#GG0000"))
        XCTAssertNil(CSSThemeParser.parseColor("#12345"))
        XCTAssertNil(CSSThemeParser.parseColor("rgb(999, 0, 0)"))
    }
    
    // MARK: - 3. Error Cases
    
    func test_parse_missingRootBlock_returnsMissingRootBlockError() {
        // Given
        let css = """
        /* Editorio Theme: No Root */
        /* Appearance: dark */
        
        body { color: white; }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "no-root")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail when :root is missing")
        case .failure(let failure):
            let hasRootError = failure.errors.contains { error in
                if case .missingRootBlock = error { return true }
                return false
            }
            XCTAssertTrue(hasRootError, "Should contain missingRootBlock error")
        }
    }
    
    func test_parse_missingRequiredToken_reportsToken() {
        // Given — missing --bn-background
        let css = """
        /* Editorio Theme: Missing BG */
        /* Appearance: dark */
        
        :root {
            --bn-text:        #F8F8F2;
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "missing-bg")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail when required token is missing")
        case .failure(let failure):
            let hasMissingBg = failure.errors.contains { error in
                if case .missingRequiredToken(let token) = error {
                    return token == "--bn-background"
                }
                return false
            }
            XCTAssertTrue(hasMissingBg, "Should report missing --bn-background token")
        }
    }
    
    func test_parse_missingMultipleRequiredTokens_allReported() {
        // Given — only 2 of 8 required tokens
        let css = """
        /* Editorio Theme: Sparse */
        /* Appearance: dark */
        
        :root {
            --bn-background: #272822;
            --bn-text:       #F8F8F2;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "sparse")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail with missing tokens")
        case .failure(let failure):
            let missingTokens = failure.errors.compactMap { error -> String? in
                if case .missingRequiredToken(let token) = error { return token }
                return nil
            }
            XCTAssertEqual(missingTokens.count, 6, "Should report 6 missing required tokens")
            XCTAssertTrue(missingTokens.contains("--bn-heading"))
            XCTAssertTrue(missingTokens.contains("--bn-link"))
            XCTAssertTrue(missingTokens.contains("--bn-code-bg"))
            XCTAssertTrue(missingTokens.contains("--bn-code-text"))
            XCTAssertTrue(missingTokens.contains("--bn-blockquote"))
            XCTAssertTrue(missingTokens.contains("--bn-separator"))
        }
    }
    
    func test_parse_invalidColorValue_reportsInvalidColor() {
        // Given
        let css = """
        /* Editorio Theme: Bad Color */
        /* Appearance: dark */
        
        :root {
            --bn-background:  not-a-color;
            --bn-text:        #F8F8F2;
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "bad-color")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail with invalid color")
        case .failure(let failure):
            let hasInvalidColor = failure.errors.contains { error in
                if case .invalidColorValue(let token, _) = error {
                    return token == "--bn-background"
                }
                return false
            }
            XCTAssertTrue(hasInvalidColor, "Should contain invalidColorValue error for --bn-background")
        }
    }
    
    func test_parse_missingThemeName_returnsError() {
        // Given
        let css = """
        /* Appearance: dark */
        
        :root {
        \(makeRequiredTokens())
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "no-name")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail when theme name is missing")
        case .failure(let failure):
            let hasMissingName = failure.errors.contains { error in
                if case .missingThemeName = error { return true }
                return false
            }
            XCTAssertTrue(hasMissingName, "Should contain missingThemeName error")
        }
    }
    
    func test_parse_missingAppearance_returnsError() {
        // Given
        let css = """
        /* Editorio Theme: No Appearance */
        
        :root {
        \(makeRequiredTokens())
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "no-appearance")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail when appearance is missing")
        case .failure(let failure):
            let hasMissingAppearance = failure.errors.contains { error in
                if case .missingAppearance = error { return true }
                return false
            }
            XCTAssertTrue(hasMissingAppearance, "Should contain missingAppearance error")
        }
    }
    
    func test_parse_invalidAppearanceValue_returnsError() {
        // Given — Appearance is "neon" (not light or dark)
        let css = """
        /* Editorio Theme: Bad Appearance */
        /* Appearance: neon */
        
        :root {
        \(makeRequiredTokens())
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "bad-appearance")
        
        // Then
        switch result {
        case .success:
            XCTFail("Should fail with invalid appearance")
        case .failure(let failure):
            let hasMissingAppearance = failure.errors.contains { error in
                if case .missingAppearance = error { return true }
                return false
            }
            XCTAssertTrue(hasMissingAppearance)
        }
    }
    
    func test_parse_emptyString_returnsErrors() {
        // Given / When
        let result = CSSThemeParser.parse(cssString: "", themeID: "empty")
        
        // Then
        switch result {
        case .success:
            XCTFail("Empty CSS should fail to parse")
        case .failure(let failure):
            XCTAssertFalse(failure.errors.isEmpty, "Should have at least one error")
        }
    }
    
    // MARK: - 4. Header Parsing (parseHeader)
    
    func test_parseHeader_fullHeader_allFieldsExtracted() {
        // Given
        let css = """
        /* Editorio Theme: Monokai Pro */
        /* Author: Monokai */
        /* Version: 3.1 */
        /* Appearance: dark */
        /* Pair: monokai-light */
        
        :root { }
        """
        
        // When
        let header = CSSThemeParser.parseHeader(cssString: css)
        
        // Then
        XCTAssertEqual(header.name, "Monokai Pro")
        XCTAssertEqual(header.author, "Monokai")
        XCTAssertEqual(header.version, "3.1")
        XCTAssertEqual(header.appearance, "dark")
        XCTAssertEqual(header.pairedThemeID, "monokai-light")
    }
    
    func test_parseHeader_partialHeader_onlyNameAndAppearance() {
        // Given
        let css = """
        /* Editorio Theme: Simple */
        /* Appearance: light */
        
        :root { }
        """
        
        // When
        let header = CSSThemeParser.parseHeader(cssString: css)
        
        // Then
        XCTAssertEqual(header.name, "Simple")
        XCTAssertNil(header.author)
        XCTAssertNil(header.version)
        XCTAssertEqual(header.appearance, "light")
        XCTAssertNil(header.pairedThemeID)
    }
    
    func test_parseHeader_noHeader_allNil() {
        // Given
        let css = ":root { --bn-background: #FFF; }"
        
        // When
        let header = CSSThemeParser.parseHeader(cssString: css)
        
        // Then
        XCTAssertNil(header.name)
        XCTAssertNil(header.author)
        XCTAssertNil(header.version)
        XCTAssertNil(header.appearance)
        XCTAssertNil(header.pairedThemeID)
    }
    
    func test_parseHeader_withExtraWhitespace_trimmedCorrectly() {
        // Given
        let css = """
        /*   Editorio Theme:    Spacious Theme    */
        /*   Author:     Space Author   */
        /*   Appearance:    dark   */
        
        :root { }
        """
        
        // When
        let header = CSSThemeParser.parseHeader(cssString: css)
        
        // Then
        XCTAssertEqual(header.name, "Spacious Theme")
        XCTAssertEqual(header.author, "Space Author")
        XCTAssertEqual(header.appearance, "dark")
    }
    
    func test_parseHeader_appearanceIsCaseInsensitive() {
        // Given
        let css = """
        /* Editorio Theme: UpperCase */
        /* Appearance: Dark */
        
        :root { }
        """
        
        // When
        let header = CSSThemeParser.parseHeader(cssString: css)
        
        // Then
        XCTAssertEqual(header.appearance, "dark")
    }
    
    // MARK: - 5. Preview Colors (extractPreviewColors)
    
    func test_extractPreviewColors_validCSS_returns6Colors() {
        // Given
        let css = makeCSS()
        
        // When
        let colors = CSSThemeParser.extractPreviewColors(cssString: css)
        
        // Then
        XCTAssertNotNil(colors)
        XCTAssertEqual(colors?.count, 6, "Should return exactly 6 preview colors")
        
        if let colors = colors {
            // Order: [background, text, heading, link, codeBg, blockquote]
            assertColorsEqual(colors[0],
                              NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 1.0),
                              "preview[0]=background")
            assertColorsEqual(colors[1],
                              NSColor(red: 0xF8/255.0, green: 0xF8/255.0, blue: 0xF2/255.0, alpha: 1.0),
                              "preview[1]=text")
            assertColorsEqual(colors[2],
                              NSColor(red: 0xF9/255.0, green: 0xC7/255.0, blue: 0x4F/255.0, alpha: 1.0),
                              "preview[2]=heading")
            assertColorsEqual(colors[3],
                              NSColor(red: 0x66/255.0, green: 0xD9/255.0, blue: 0xEF/255.0, alpha: 1.0),
                              "preview[3]=link")
            assertColorsEqual(colors[4],
                              NSColor(red: 0x3E/255.0, green: 0x3D/255.0, blue: 0x32/255.0, alpha: 1.0),
                              "preview[4]=codeBg")
            assertColorsEqual(colors[5],
                              NSColor(red: 0xA6/255.0, green: 0xA6/255.0, blue: 0xA6/255.0, alpha: 1.0),
                              "preview[5]=blockquote")
        }
    }
    
    func test_extractPreviewColors_missingRequiredTokens_returnsNil() {
        // Given
        let css = """
        :root {
            --bn-background: #272822;
            --bn-text: #F8F8F2;
        }
        """
        
        // When
        let colors = CSSThemeParser.extractPreviewColors(cssString: css)
        
        // Then
        XCTAssertNil(colors, "Should return nil when required tokens are missing")
    }
    
    func test_extractPreviewColors_noRootBlock_returnsNil() {
        // Given / When
        let colors = CSSThemeParser.extractPreviewColors(cssString: "body { color: white; }")
        
        // Then
        XCTAssertNil(colors, "Should return nil when :root block is missing")
    }
    
    func test_extractPreviewColors_partialTokens_returnsNil() {
        // Given — has bg, text, heading, link but missing code-bg and blockquote
        let css = """
        :root {
            --bn-background: #272822;
            --bn-text:       #F8F8F2;
            --bn-heading:    #F9C74F;
            --bn-link:       #66D9EF;
        }
        """
        
        // When
        let colors = CSSThemeParser.extractPreviewColors(cssString: css)
        
        // Then
        XCTAssertNil(colors, "Should return nil when only partial tokens present")
    }
    
    // MARK: - 6. Fallback Derivation
    
    func test_fallback_selectionBg_derivedFromLinkColorAlpha30() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-sel") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        var sR: CGFloat = 0, sG: CGFloat = 0, sB: CGFloat = 0, sA: CGFloat = 0
        let selColor = theme.selectionBackgroundColor.usingColorSpace(.sRGB) ?? theme.selectionBackgroundColor
        selColor.getRed(&sR, green: &sG, blue: &sB, alpha: &sA)
        
        var lR: CGFloat = 0, lG: CGFloat = 0, lB: CGFloat = 0
        let linkColor = theme.linkColor.usingColorSpace(.sRGB) ?? theme.linkColor
        linkColor.getRed(&lR, green: &lG, blue: &lB, alpha: nil)
        
        XCTAssertEqual(sR, lR, accuracy: colorTolerance, "Selection R should match link R")
        XCTAssertEqual(sG, lG, accuracy: colorTolerance, "Selection G should match link G")
        XCTAssertEqual(sB, lB, accuracy: colorTolerance, "Selection B should match link B")
        XCTAssertEqual(sA, 0.3, accuracy: colorTolerance, "Selection alpha should be 0.3")
    }
    
    func test_fallback_toolbarBg_equalsBackgroundColor() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-toolbar") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        assertColorsEqual(theme.toolbarBackgroundColor, theme.backgroundColor, "toolbar fallback")
    }
    
    func test_fallback_minimapBg_matchesBackgroundColor() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-minimap") else {
            XCTFail("Parse failed"); return
        }
        
        // Then — minimap fallback is now opaque backgroundColor (matches editor)
        var mA: CGFloat = 0
        let minimapColor = theme.minimapBackgroundColor.usingColorSpace(.sRGB) ?? theme.minimapBackgroundColor
        minimapColor.getRed(nil, green: nil, blue: nil, alpha: &mA)
        XCTAssertEqual(mA, 1.0, accuracy: colorTolerance, "Minimap alpha should be 1.0 (matches editor background)")
    }
    
    func test_fallback_lineNumberColor_textColorAlpha35() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-ln") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        var lnR: CGFloat = 0, lnG: CGFloat = 0, lnB: CGFloat = 0, lnA: CGFloat = 0
        let lnColor = theme.lineNumberColor.usingColorSpace(.sRGB) ?? theme.lineNumberColor
        lnColor.getRed(&lnR, green: &lnG, blue: &lnB, alpha: &lnA)
        
        var tR: CGFloat = 0, tG: CGFloat = 0, tB: CGFloat = 0
        let textColor = theme.textColor.usingColorSpace(.sRGB) ?? theme.textColor
        textColor.getRed(&tR, green: &tG, blue: &tB, alpha: nil)
        
        XCTAssertEqual(lnA, 0.35, accuracy: colorTolerance, "Line number alpha should be 0.35")
        XCTAssertEqual(lnR, tR, accuracy: colorTolerance, "Line number R should match text R")
        XCTAssertEqual(lnG, tG, accuracy: colorTolerance, "Line number G should match text G")
        XCTAssertEqual(lnB, tB, accuracy: colorTolerance, "Line number B should match text B")
    }
    
    func test_fallback_syntaxFunction_equalsLinkColor() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-func") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        assertColorsEqual(theme.syntaxColors.function, theme.linkColor,
                          "syntax function should fallback to link color")
    }
    
    func test_fallback_syntaxComment_textColorAlpha50() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-comment") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        var cA: CGFloat = 0
        let commentColor = theme.syntaxColors.comment.usingColorSpace(.sRGB) ?? theme.syntaxColors.comment
        commentColor.getRed(nil, green: nil, blue: nil, alpha: &cA)
        XCTAssertEqual(cA, 0.5, accuracy: colorTolerance, "Comment alpha should be 0.5")
    }
    
    func test_fallback_syntaxKeyword_derivedFromHeading_isValid() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-kw") else {
            XCTFail("Parse failed"); return
        }
        
        // Then — derivation is hue-shifted, just verify valid color
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        let kwColor = theme.syntaxColors.keyword.usingColorSpace(.sRGB) ?? theme.syntaxColors.keyword
        kwColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        
        XCTAssertGreaterThanOrEqual(r, 0.0)
        XCTAssertLessThanOrEqual(r, 1.0)
        XCTAssertEqual(a, 1.0, accuracy: colorTolerance, "Keyword should be fully opaque")
    }
    
    func test_fallback_syntaxType_derivedFromHeading_isValid() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-type") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        var a: CGFloat = 0
        let typeColor = theme.syntaxColors.type.usingColorSpace(.sRGB) ?? theme.syntaxColors.type
        typeColor.getRed(nil, green: nil, blue: nil, alpha: &a)
        XCTAssertEqual(a, 1.0, accuracy: colorTolerance, "Type color should be fully opaque")
    }
    
    func test_fallback_syntaxNumber_derivedFromLink_isValid() {
        // Given
        let css = makeCSS()
        
        // When
        guard case .success(let theme) = CSSThemeParser.parse(cssString: css, themeID: "fb-num") else {
            XCTFail("Parse failed"); return
        }
        
        // Then
        var a: CGFloat = 0
        let numColor = theme.syntaxColors.number.usingColorSpace(.sRGB) ?? theme.syntaxColors.number
        numColor.getRed(nil, green: nil, blue: nil, alpha: &a)
        XCTAssertEqual(a, 1.0, accuracy: colorTolerance, "Number color should be fully opaque")
    }
    
    // MARK: - 7. Edge Cases
    
    func test_parse_cssWithCommentsInsideRoot_parsesSuccessfully() {
        // Given
        let css = """
        /* Editorio Theme: Commented */
        /* Appearance: dark */
        
        :root {
            /* This is a comment about background */
            --bn-background:  #272822;
            --bn-text:        #F8F8F2;
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "commented")
        
        // Then
        if case .success(let theme) = result {
            XCTAssertEqual(theme.id, "commented")
        } else {
            XCTFail("CSS with comments inside :root should parse")
        }
    }
    
    func test_parse_extraWhitespace_handledGracefully() {
        // Given
        let css = """
        /* Editorio Theme: Whitespace */
        /* Appearance: dark */
        
        :root {
            --bn-background:    #272822   ;
            --bn-text:   #F8F8F2  ;
            --bn-heading:  #F9C74F  ;
            --bn-link:  #66D9EF  ;
            --bn-code-bg:  #3E3D32  ;
            --bn-code-text:  #E6DB74  ;
            --bn-blockquote:  #A6A6A6  ;
            --bn-separator:  #464741  ;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "whitespace")
        
        // Then
        switch result {
        case .success(let theme):
            XCTAssertEqual(theme.name, "Whitespace")
            assertColorsEqual(theme.backgroundColor,
                              NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 1.0))
        case .failure(let f):
            XCTFail("Extra whitespace should be handled: \(f.errors)")
        }
    }
    
    func test_parse_trailingCommentsOnValues_extractedCorrectly() {
        // Given
        let css = """
        /* Editorio Theme: Trailing Comments */
        /* Appearance: dark */
        
        :root {
            --bn-background:  #272822; /* dark bg */
            --bn-text:        #F8F8F2; /* light text */
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "trailing")
        
        // Then
        switch result {
        case .success(let theme):
            assertColorsEqual(theme.backgroundColor,
                              NSColor(red: 0x27/255.0, green: 0x28/255.0, blue: 0x22/255.0, alpha: 1.0),
                              "trailing comment should be stripped from value")
        case .failure(let f):
            XCTFail("Trailing comments should not break parsing: \(f.errors)")
        }
    }
    
    func test_parse_duplicateProperties_lastValueWins() {
        // Given
        let css = """
        /* Editorio Theme: Duplicate */
        /* Appearance: dark */
        
        :root {
            --bn-background:  #FF0000;
            --bn-background:  #00FF00;
            --bn-text:        #F8F8F2;
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "dup")
        
        // Then
        switch result {
        case .success(let theme):
            assertColorsEqual(theme.backgroundColor,
                              NSColor(red: 0.0, green: 1.0, blue: 0.0, alpha: 1.0),
                              "last value should win for duplicate properties")
        case .failure(let f):
            XCTFail("Duplicate properties should still parse: \(f.errors)")
        }
    }
    
    func test_parse_nonBnProperties_ignoredSilently() {
        // Given
        let css = """
        /* Editorio Theme: Extra Props */
        /* Appearance: dark */
        
        :root {
            --custom-prop: #FF0000;
            --other-thing: blue;
            --bn-background:  #272822;
            --bn-text:        #F8F8F2;
            --bn-heading:     #F9C74F;
            --bn-link:        #66D9EF;
            --bn-code-bg:     #3E3D32;
            --bn-code-text:   #E6DB74;
            --bn-blockquote:  #A6A6A6;
            --bn-separator:   #464741;
        }
        """
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "extra")
        
        // Then
        switch result {
        case .success(let theme):
            XCTAssertEqual(theme.id, "extra")
        case .failure(let f):
            XCTFail("Non --bn- properties should be ignored: \(f.errors)")
        }
    }
    
    func test_parse_lightAppearance_parsesSuccessfully() {
        // Given
        let css = makeCSS(appearance: "light")
        
        // When
        let result = CSSThemeParser.parse(cssString: css, themeID: "light-theme")
        
        // Then
        if case .success(let theme) = result {
            XCTAssertEqual(theme.id, "light-theme")
            XCTAssertNotNil(theme.sidebarBackgroundColor)
        } else {
            XCTFail("Light appearance should parse successfully")
        }
    }
    
    // MARK: - ThemeParseError Description Tests
    
    func test_themeParseError_missingRequiredToken_description() {
        let error = ThemeParseError.missingRequiredToken("--bn-background")
        XCTAssertTrue(error.description.contains("--bn-background"))
    }
    
    func test_themeParseError_invalidColorValue_description() {
        let error = ThemeParseError.invalidColorValue(token: "--bn-text", rawValue: "nope")
        XCTAssertTrue(error.description.contains("nope"))
        XCTAssertTrue(error.description.contains("--bn-text"))
    }
    
    func test_themeParseError_missingRootBlock_description() {
        let error = ThemeParseError.missingRootBlock
        XCTAssertTrue(error.description.contains(":root"))
    }
    
    func test_themeParseError_missingThemeName_description() {
        let error = ThemeParseError.missingThemeName
        XCTAssertTrue(error.description.contains("Editorio Theme"))
    }
    
    func test_themeParseError_missingAppearance_description() {
        let error = ThemeParseError.missingAppearance
        XCTAssertTrue(error.description.contains("Appearance"))
    }
    
    func test_themeParseError_syntaxError_description() {
        let error = ThemeParseError.syntaxError(line: 42, description: "unexpected token")
        XCTAssertTrue(error.description.contains("42"))
        XCTAssertTrue(error.description.contains("unexpected token"))
    }
    
    // MARK: - ThemeParseFailure Tests
    
    func test_themeParseFailure_containsErrors() {
        let failure = ThemeParseFailure(errors: [.missingThemeName, .missingRootBlock])
        XCTAssertEqual(failure.errors.count, 2)
    }
    
    // MARK: - ThemeHeaderMetadata Tests
    
    func test_themeHeaderMetadata_allFieldsPopulated() {
        let metadata = ThemeHeaderMetadata(
            name: "Test", author: "Author", version: "1.0",
            appearance: "dark", pairedThemeID: "test-light"
        )
        XCTAssertEqual(metadata.name, "Test")
        XCTAssertEqual(metadata.author, "Author")
        XCTAssertEqual(metadata.version, "1.0")
        XCTAssertEqual(metadata.appearance, "dark")
        XCTAssertEqual(metadata.pairedThemeID, "test-light")
    }
    
    func test_themeHeaderMetadata_allNilFields() {
        let metadata = ThemeHeaderMetadata(
            name: nil, author: nil, version: nil,
            appearance: nil, pairedThemeID: nil
        )
        XCTAssertNil(metadata.name)
        XCTAssertNil(metadata.author)
        XCTAssertNil(metadata.version)
        XCTAssertNil(metadata.appearance)
        XCTAssertNil(metadata.pairedThemeID)
    }
    
    // MARK: - deriveColor Tests
    
    func test_deriveColor_zeroHueShift_preservesColor() {
        // Given
        let base = NSColor(red: 0.5, green: 0.3, blue: 0.8, alpha: 1.0)
        
        // When
        let derived = CSSThemeParser.deriveColor(from: base, hueShift: 0.0)
        
        // Then
        var bH: CGFloat = 0, bS: CGFloat = 0, bB: CGFloat = 0
        (base.usingColorSpace(.sRGB) ?? base).getHue(&bH, saturation: &bS, brightness: &bB, alpha: nil)
        
        var dH: CGFloat = 0, dS: CGFloat = 0, dB: CGFloat = 0
        (derived.usingColorSpace(.sRGB) ?? derived).getHue(&dH, saturation: &dS, brightness: &dB, alpha: nil)
        
        XCTAssertEqual(bH, dH, accuracy: colorTolerance)
        XCTAssertEqual(bS, dS, accuracy: colorTolerance)
        XCTAssertEqual(bB, dB, accuracy: colorTolerance)
    }
    
    func test_deriveColor_hueShiftWrapsAround() {
        // Given — hue 0.9 + shift 0.2 → wraps to 0.1
        let base = NSColor(hue: 0.9, saturation: 0.5, brightness: 0.8, alpha: 1.0)
        
        // When
        let derived = CSSThemeParser.deriveColor(from: base, hueShift: 0.2)
        
        // Then
        var dH: CGFloat = 0
        (derived.usingColorSpace(.sRGB) ?? derived).getHue(&dH, saturation: nil, brightness: nil, alpha: nil)
        XCTAssertEqual(dH, 0.1, accuracy: 0.02, "Hue should wrap around past 1.0")
    }
    
    func test_deriveColor_preservesAlpha() {
        // Given
        let base = NSColor(red: 0.5, green: 0.3, blue: 0.8, alpha: 0.7)
        
        // When
        let derived = CSSThemeParser.deriveColor(from: base, hueShift: 0.1)
        
        // Then
        var a: CGFloat = 0
        (derived.usingColorSpace(.sRGB) ?? derived).getRed(nil, green: nil, blue: nil, alpha: &a)
        XCTAssertEqual(a, 0.7, accuracy: colorTolerance, "Alpha should be preserved")
    }
    
    func test_deriveColor_saturationScaleClamps() {
        // Given
        let base = NSColor(hue: 0.5, saturation: 0.8, brightness: 0.8, alpha: 1.0)
        
        // When — scale by 2.0 → should clamp to 1.0
        let derived = CSSThemeParser.deriveColor(from: base, hueShift: 0.0, saturationScale: 2.0)
        
        // Then
        var s: CGFloat = 0
        (derived.usingColorSpace(.sRGB) ?? derived).getHue(nil, saturation: &s, brightness: nil, alpha: nil)
        XCTAssertEqual(s, 1.0, accuracy: colorTolerance, "Saturation should clamp to 1.0")
    }
    
    func test_deriveColor_brightnessScaleClamps() {
        // Given
        let base = NSColor(hue: 0.5, saturation: 0.5, brightness: 0.8, alpha: 1.0)
        
        // When — scale by 2.0 → should clamp to 1.0
        let derived = CSSThemeParser.deriveColor(from: base, hueShift: 0.0, brightnessScale: 2.0)
        
        // Then
        var b: CGFloat = 0
        (derived.usingColorSpace(.sRGB) ?? derived).getHue(nil, saturation: nil, brightness: &b, alpha: nil)
        XCTAssertEqual(b, 1.0, accuracy: colorTolerance, "Brightness should clamp to 1.0")
    }
}
