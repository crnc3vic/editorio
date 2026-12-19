//
//  CSSThemeParser.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

// MARK: - Error Types

/// Structured error for theme parsing failures.
enum ThemeParseError: Error, CustomStringConvertible {
    /// A required CSS custom property is missing.
    case missingRequiredToken(String)
    
    /// A CSS value could not be parsed as a color.
    case invalidColorValue(token: String, rawValue: String)
    
    /// The :root block is missing or malformed.
    case missingRootBlock
    
    /// The theme name header comment is missing.
    case missingThemeName
    
    /// The appearance header comment is missing or invalid.
    case missingAppearance
    
    /// A general syntax error in the CSS.
    case syntaxError(line: Int, description: String)
    
    var description: String {
        switch self {
        case .missingRequiredToken(let token):
            return "Missing required CSS token: \(token)"
        case .invalidColorValue(let token, let rawValue):
            return "Invalid color value '\(rawValue)' for token '\(token)'"
        case .missingRootBlock:
            return "Missing :root { ... } block in CSS"
        case .missingThemeName:
            return "Missing /* Editorio Theme: ... */ header comment"
        case .missingAppearance:
            return "Missing or invalid /* Appearance: light|dark */ header comment"
        case .syntaxError(let line, let desc):
            return "Syntax error at line \(line): \(desc)"
        }
    }
}

/// Wraps an array of parse errors for use with `Result`.
struct ThemeParseFailure: Error {
    let errors: [ThemeParseError]
}

/// Metadata extracted from CSS header comments.
struct ThemeHeaderMetadata {
    let name: String?
    let author: String?
    let version: String?
    let appearance: String?
    let pairedThemeID: String?
}

// MARK: - CSSThemeParser

/// Pure parser that transforms CSS custom property declarations into a Theme.
/// Thread-safe: no mutable state, no singletons.
enum CSSThemeParser {
    
    // MARK: - Required Token Names
    
    private static let requiredTokens: [String] = [
        "--bn-background",
        "--bn-text",
        "--bn-heading",
        "--bn-link",
        "--bn-code-bg",
        "--bn-code-text",
        "--bn-blockquote",
        "--bn-separator"
    ]
    
    // MARK: - Named CSS Colors (17 basic)
    
    private static let namedColors: [String: NSColor] = [
        "white":   NSColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0),
        "black":   NSColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 1.0),
        "red":     NSColor(red: 1.0, green: 0.0, blue: 0.0, alpha: 1.0),
        "green":   NSColor(red: 0.0, green: 128.0 / 255.0, blue: 0.0, alpha: 1.0),
        "blue":    NSColor(red: 0.0, green: 0.0, blue: 1.0, alpha: 1.0),
        "yellow":  NSColor(red: 1.0, green: 1.0, blue: 0.0, alpha: 1.0),
        "cyan":    NSColor(red: 0.0, green: 1.0, blue: 1.0, alpha: 1.0),
        "magenta": NSColor(red: 1.0, green: 0.0, blue: 1.0, alpha: 1.0),
        "orange":  NSColor(red: 1.0, green: 165.0 / 255.0, blue: 0.0, alpha: 1.0),
        "purple":  NSColor(red: 128.0 / 255.0, green: 0.0, blue: 128.0 / 255.0, alpha: 1.0),
        "pink":    NSColor(red: 1.0, green: 192.0 / 255.0, blue: 203.0 / 255.0, alpha: 1.0),
        "brown":   NSColor(red: 165.0 / 255.0, green: 42.0 / 255.0, blue: 42.0 / 255.0, alpha: 1.0),
        "gray":    NSColor(red: 128.0 / 255.0, green: 128.0 / 255.0, blue: 128.0 / 255.0, alpha: 1.0),
        "grey":    NSColor(red: 128.0 / 255.0, green: 128.0 / 255.0, blue: 128.0 / 255.0, alpha: 1.0),
        "silver":  NSColor(red: 192.0 / 255.0, green: 192.0 / 255.0, blue: 192.0 / 255.0, alpha: 1.0),
        "maroon":  NSColor(red: 128.0 / 255.0, green: 0.0, blue: 0.0, alpha: 1.0),
        "navy":    NSColor(red: 0.0, green: 0.0, blue: 128.0 / 255.0, alpha: 1.0),
    ]
    
    // MARK: - Public API
    
    /// Parses a complete CSS theme file into a Theme.
    /// - Parameters:
    ///   - cssString: The full CSS file content.
    ///   - themeID: The identifier for the resulting theme (typically filename stem).
    /// - Returns: A Result with either the resolved Theme or a failure containing parse errors.
    static func parse(
        cssString: String,
        themeID: String
    ) -> Result<Theme, ThemeParseFailure> {
        var errors: [ThemeParseError] = []
        
        // Step 1: Parse header metadata
        let header = parseHeader(cssString: cssString)
        
        guard let themeName = header.name, !themeName.isEmpty else {
            errors.append(.missingThemeName)
            return .failure(ThemeParseFailure(errors: errors))
        }
        
        guard let appearanceString = header.appearance,
              appearanceString == "light" || appearanceString == "dark" else {
            errors.append(.missingAppearance)
            return .failure(ThemeParseFailure(errors: errors))
        }
        
        // Step 2: Extract :root block
        guard let rootContent = extractRootBlock(from: cssString) else {
            errors.append(.missingRootBlock)
            return .failure(ThemeParseFailure(errors: errors))
        }
        
        // Step 3: Parse properties
        let rawProperties = parseProperties(from: rootContent)
        
        // Step 4: Resolve colors
        var resolvedColors: [String: NSColor] = [:]
        for (token, rawValue) in rawProperties {
            if let color = parseColor(rawValue) {
                resolvedColors[token] = color
            } else {
                errors.append(.invalidColorValue(token: token, rawValue: rawValue))
            }
        }
        
        // Step 5: Validate required tokens
        let validationErrors = validateRequired(resolvedColors: resolvedColors)
        errors.append(contentsOf: validationErrors)
        
        // If we have errors at this point, bail
        guard errors.isEmpty else {
            return .failure(ThemeParseFailure(errors: errors))
        }
        
        // Step 6: Apply fallbacks for optional tokens
        let isDark = appearanceString == "dark"
        let allColors = applyFallbacks(resolvedColors: resolvedColors, isDark: isDark)
        
        // Step 7: Assemble theme
        let theme = assembleTheme(
            id: themeID,
            name: themeName,
            colors: allColors
        )
        
        return .success(theme)
    }
    
    /// Parses only the header comments for metadata (fast path for discovery).
    /// - Parameter cssString: The full CSS file content.
    /// - Returns: Extracted metadata fields.
    static func parseHeader(cssString: String) -> ThemeHeaderMetadata {
        let patterns: [(key: String, regex: String)] = [
            ("name",       #"/\*\s*Editorio Theme:\s*(.+?)\s*\*/"#),
            ("author",     #"/\*\s*Author:\s*(.+?)\s*\*/"#),
            ("version",    #"/\*\s*Version:\s*(.+?)\s*\*/"#),
            ("appearance", #"/\*\s*Appearance:\s*(.+?)\s*\*/"#),
            ("pair",       #"/\*\s*Pair:\s*(.+?)\s*\*/"#),
        ]
        
        var results: [String: String] = [:]
        
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern.regex, options: []),
               let match = regex.firstMatch(
                in: cssString,
                options: [],
                range: NSRange(cssString.startIndex..., in: cssString)
               ),
               match.numberOfRanges >= 2,
               let captureRange = Range(match.range(at: 1), in: cssString) {
                results[pattern.key] = String(cssString[captureRange])
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        
        return ThemeHeaderMetadata(
            name: results["name"],
            author: results["author"],
            version: results["version"],
            appearance: results["appearance"]?.lowercased(),
            pairedThemeID: results["pair"]
        )
    }
    
    /// Extracts preview colors by scanning for required --bn-* tokens (fast path).
    /// - Parameter cssString: The full CSS file content.
    /// - Returns: Array of 6 NSColors for the swatch bar, or nil if parsing fails.
    ///   Order: [background, text, heading, link, codeBg, blockquote]
    static func extractPreviewColors(cssString: String) -> [NSColor]? {
        guard let rootContent = extractRootBlock(from: cssString) else {
            return nil
        }
        
        let rawProperties = parseProperties(from: rootContent)
        
        let tokenOrder = [
            "--bn-background",
            "--bn-text",
            "--bn-heading",
            "--bn-link",
            "--bn-code-bg",
            "--bn-blockquote"
        ]
        
        var colors: [NSColor] = []
        for token in tokenOrder {
            guard let rawValue = rawProperties[token],
                  let color = parseColor(rawValue) else {
                return nil
            }
            colors.append(color)
        }
        
        return colors
    }
    
    // MARK: - Internal Pipeline
    
    // Step 2: Extract :root block content
    
    /// Finds and returns the content between `:root { ... }`.
    /// Only the first `:root` block is used if multiple exist.
    private static func extractRootBlock(from cssString: String) -> String? {
        let pattern = #":root\s*\{([^}]*)\}"#
        
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]),
              let match = regex.firstMatch(
                in: cssString,
                options: [],
                range: NSRange(cssString.startIndex..., in: cssString)
              ),
              match.numberOfRanges >= 2,
              let captureRange = Range(match.range(at: 1), in: cssString) else {
            return nil
        }
        
        return String(cssString[captureRange])
    }
    
    // Step 3: Parse properties into dictionary
    
    /// Extracts `--bn-*: value;` pairs from the root block content.
    private static func parseProperties(from rootContent: String) -> [String: String] {
        var properties: [String: String] = [:]
        
        let pattern = #"(--bn-[\w-]+)\s*:\s*([^;]+)\s*;"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return properties
        }
        
        let nsContent = rootContent as NSString
        let matches = regex.matches(
            in: rootContent,
            options: [],
            range: NSRange(location: 0, length: nsContent.length)
        )
        
        for match in matches where match.numberOfRanges >= 3 {
            let tokenRange = match.range(at: 1)
            let valueRange = match.range(at: 2)
            
            let token = nsContent.substring(with: tokenRange)
                .trimmingCharacters(in: .whitespaces)
            let value = nsContent.substring(with: valueRange)
                .trimmingCharacters(in: .whitespaces)
            
            properties[token] = value
        }
        
        return properties
    }
    
    // Step 4: Color parsing
    
    /// Parses a CSS color string into an NSColor.
    /// Supports: #RRGGBB, #RGB, #RRGGBBAA, rgb(), rgba(), and 17 named colors.
    static func parseColor(_ value: String) -> NSColor? {
        let trimmed = value.trimmingCharacters(in: .whitespaces).lowercased()
        
        // Try #RRGGBB first (most common)
        if trimmed.hasPrefix("#") && trimmed.count == 7 {
            return parseHex6(trimmed)
        }
        
        // Try #RGB (short form)
        if trimmed.hasPrefix("#") && trimmed.count == 4 {
            return parseHex3(trimmed)
        }
        
        // Try #RRGGBBAA (8-digit with alpha)
        if trimmed.hasPrefix("#") && trimmed.count == 9 {
            return parseHex8(trimmed)
        }
        
        // Try rgba() before rgb() since rgba starts with rgb
        if trimmed.hasPrefix("rgba(") {
            return parseRGBA(trimmed)
        }
        
        // Try rgb()
        if trimmed.hasPrefix("rgb(") {
            return parseRGB(trimmed)
        }
        
        // Try named colors
        if let named = namedColors[trimmed] {
            return named
        }
        
        return nil
    }
    
    // Step 5: Validate required tokens
    
    /// Checks that all 8 required tokens are present in the resolved colors.
    private static func validateRequired(
        resolvedColors: [String: NSColor]
    ) -> [ThemeParseError] {
        var errors: [ThemeParseError] = []
        
        for token in requiredTokens {
            if resolvedColors[token] == nil {
                errors.append(.missingRequiredToken(token))
            }
        }
        
        return errors
    }
    
    // Step 6: Apply fallbacks for optional tokens
    
    /// Derives missing optional tokens from required ones.
    private static func applyFallbacks(
        resolvedColors: [String: NSColor],
        isDark: Bool
    ) -> [String: NSColor] {
        var colors = resolvedColors
        
        // Required colors (guaranteed present after validation)
        let bgColor = colors["--bn-background"]!
        let textColor = colors["--bn-text"]!
        let headingColor = colors["--bn-heading"]!
        let linkColor = colors["--bn-link"]!
        
        // UI Chrome fallbacks
        if colors["--bn-selection-bg"] == nil {
            colors["--bn-selection-bg"] = linkColor.withAlphaComponent(0.3)
        }
        
        if colors["--bn-toolbar-bg"] == nil {
            colors["--bn-toolbar-bg"] = bgColor
        }
        
        if colors["--bn-sidebar-bg"] == nil {
            colors["--bn-sidebar-bg"] = adjustBrightness(
                of: bgColor,
                by: isDark ? -0.05 : 0.05
            )
        }
        
        if colors["--bn-minimap-bg"] == nil {
            colors["--bn-minimap-bg"] = bgColor
        }
        
        if colors["--bn-line-number-color"] == nil {
            colors["--bn-line-number-color"] = textColor.withAlphaComponent(0.35)
        }
        
        // Syntax fallbacks
        if colors["--bn-syntax-keyword"] == nil {
            colors["--bn-syntax-keyword"] = deriveColor(
                from: headingColor, hueShift: -0.1
            )
        }
        
        if colors["--bn-syntax-string"] == nil {
            colors["--bn-syntax-string"] = deriveColor(
                from: textColor, hueShift: 0.33
            )
        }
        
        if colors["--bn-syntax-comment"] == nil {
            colors["--bn-syntax-comment"] = textColor.withAlphaComponent(0.5)
        }
        
        if colors["--bn-syntax-function"] == nil {
            colors["--bn-syntax-function"] = linkColor
        }
        
        if colors["--bn-syntax-type"] == nil {
            colors["--bn-syntax-type"] = deriveColor(
                from: headingColor, hueShift: 0.05
            )
        }
        
        if colors["--bn-syntax-number"] == nil {
            colors["--bn-syntax-number"] = deriveColor(
                from: linkColor, hueShift: 0.05
            )
        }
        
        return colors
    }
    
    // Step 7: Assemble the final Theme
    
    /// Constructs a Theme from the fully resolved color dictionary.
    private static func assembleTheme(
        id: String,
        name: String,
        colors: [String: NSColor]
    ) -> Theme {
        let syntaxColors = SyntaxColors(
            keyword: colors["--bn-syntax-keyword"]!,
            string: colors["--bn-syntax-string"]!,
            comment: colors["--bn-syntax-comment"]!,
            heading: colors["--bn-heading"]!,
            link: colors["--bn-link"]!,
            code: colors["--bn-code-text"]!,
            emphasis: colors["--bn-text"]!,
            function: colors["--bn-syntax-function"]!,
            type: colors["--bn-syntax-type"]!,
            number: colors["--bn-syntax-number"]!
        )
        
        return Theme(
            id: id,
            name: name,
            backgroundColor: colors["--bn-background"]!,
            textColor: colors["--bn-text"]!,
            headingColor: colors["--bn-heading"]!,
            linkColor: colors["--bn-link"]!,
            codeBackgroundColor: colors["--bn-code-bg"]!,
            codeTextColor: colors["--bn-code-text"]!,
            blockquoteColor: colors["--bn-blockquote"]!,
            separatorColor: colors["--bn-separator"]!,
            selectionBackgroundColor: colors["--bn-selection-bg"]!,
            toolbarBackgroundColor: colors["--bn-toolbar-bg"]!,
            sidebarBackgroundColor: colors["--bn-sidebar-bg"]!,
            minimapBackgroundColor: colors["--bn-minimap-bg"]!,
            lineNumberColor: colors["--bn-line-number-color"]!,
            syntaxColors: syntaxColors
        )
    }
    
    // MARK: - Color Parsing Helpers
    
    /// Parses a 6-digit hex color: `#RRGGBB`
    private static func parseHex6(_ hex: String) -> NSColor? {
        let hexString = String(hex.dropFirst())
        guard hexString.count == 6 else { return nil }
        
        guard let value = UInt64(hexString, radix: 16) else { return nil }
        
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        
        return NSColor(red: r, green: g, blue: b, alpha: 1.0)
    }
    
    /// Parses a 3-digit hex color: `#RGB` → expands to `#RRGGBB`
    private static func parseHex3(_ hex: String) -> NSColor? {
        let hexString = String(hex.dropFirst())
        guard hexString.count == 3 else { return nil }
        
        let chars = Array(hexString)
        let expanded = String([chars[0], chars[0], chars[1], chars[1], chars[2], chars[2]])
        
        guard let value = UInt64(expanded, radix: 16) else { return nil }
        
        let r = CGFloat((value >> 16) & 0xFF) / 255.0
        let g = CGFloat((value >> 8) & 0xFF) / 255.0
        let b = CGFloat(value & 0xFF) / 255.0
        
        return NSColor(red: r, green: g, blue: b, alpha: 1.0)
    }
    
    /// Parses an 8-digit hex color with alpha: `#RRGGBBAA`
    private static func parseHex8(_ hex: String) -> NSColor? {
        let hexString = String(hex.dropFirst())
        guard hexString.count == 8 else { return nil }
        
        guard let value = UInt64(hexString, radix: 16) else { return nil }
        
        let r = CGFloat((value >> 24) & 0xFF) / 255.0
        let g = CGFloat((value >> 16) & 0xFF) / 255.0
        let b = CGFloat((value >> 8) & 0xFF) / 255.0
        let a = CGFloat(value & 0xFF) / 255.0
        
        return NSColor(red: r, green: g, blue: b, alpha: a)
    }
    
    /// Parses `rgb(R, G, B)` where R, G, B are 0–255.
    private static func parseRGB(_ value: String) -> NSColor? {
        let pattern = #"rgb\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(
                in: value, options: [],
                range: NSRange(value.startIndex..., in: value)
              ),
              match.numberOfRanges >= 4 else {
            return nil
        }
        
        guard let rRange = Range(match.range(at: 1), in: value),
              let gRange = Range(match.range(at: 2), in: value),
              let bRange = Range(match.range(at: 3), in: value),
              let r = Int(value[rRange]),
              let g = Int(value[gRange]),
              let b = Int(value[bRange]),
              (0...255).contains(r),
              (0...255).contains(g),
              (0...255).contains(b) else {
            return nil
        }
        
        return NSColor(
            red: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: 1.0
        )
    }
    
    /// Parses `rgba(R, G, B, A)` where R,G,B are 0–255 and A is 0.0–1.0.
    private static func parseRGBA(_ value: String) -> NSColor? {
        let pattern = #"rgba\(\s*(\d+)\s*,\s*(\d+)\s*,\s*(\d+)\s*,\s*([\d.]+)\s*\)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []),
              let match = regex.firstMatch(
                in: value, options: [],
                range: NSRange(value.startIndex..., in: value)
              ),
              match.numberOfRanges >= 5 else {
            return nil
        }
        
        guard let rRange = Range(match.range(at: 1), in: value),
              let gRange = Range(match.range(at: 2), in: value),
              let bRange = Range(match.range(at: 3), in: value),
              let aRange = Range(match.range(at: 4), in: value),
              let r = Int(value[rRange]),
              let g = Int(value[gRange]),
              let b = Int(value[bRange]),
              let a = Double(value[aRange]),
              (0...255).contains(r),
              (0...255).contains(g),
              (0...255).contains(b),
              (0.0...1.0).contains(a) else {
            return nil
        }
        
        return NSColor(
            red: CGFloat(r) / 255.0,
            green: CGFloat(g) / 255.0,
            blue: CGFloat(b) / 255.0,
            alpha: CGFloat(a)
        )
    }
    
    // MARK: - Color Derivation Helpers
    
    /// Derives a color by shifting hue from a base color in HSB space.
    /// - Parameters:
    ///   - base: The source color.
    ///   - hueShift: Amount to shift the hue (wraps around 0–1).
    ///   - saturationScale: Multiplier for saturation (default 1.0).
    ///   - brightnessScale: Multiplier for brightness (default 1.0).
    /// - Returns: A new color with the adjusted HSB values.
    static func deriveColor(
        from base: NSColor,
        hueShift: CGFloat,
        saturationScale: CGFloat = 1.0,
        brightnessScale: CGFloat = 1.0
    ) -> NSColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        
        let srgbColor = base.usingColorSpace(.sRGB) ?? base
        srgbColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        
        let newHue = ((h + hueShift).truncatingRemainder(dividingBy: 1.0) + 1.0)
            .truncatingRemainder(dividingBy: 1.0)
        let newSat = min(1.0, max(0.0, s * saturationScale))
        let newBri = min(1.0, max(0.0, b * brightnessScale))
        
        return NSColor(
            hue: newHue,
            saturation: newSat,
            brightness: newBri,
            alpha: a
        )
    }
    
    /// Adjusts the brightness of a color by the given delta.
    /// Positive values make lighter; negative values make darker.
    private static func adjustBrightness(of color: NSColor, by delta: CGFloat) -> NSColor {
        var h: CGFloat = 0
        var s: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        
        let srgbColor = color.usingColorSpace(.sRGB) ?? color
        srgbColor.getHue(&h, saturation: &s, brightness: &b, alpha: &a)
        
        let newBrightness = min(1.0, max(0.0, b + delta))
        
        return NSColor(
            hue: h,
            saturation: s,
            brightness: newBrightness,
            alpha: a
        )
    }
}
