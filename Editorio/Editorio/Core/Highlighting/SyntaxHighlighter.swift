//
//  SyntaxHighlighter.swift
//  Editorio
//
//  Created on 2026-02-01.
//  Rewritten 2026-05-21: Highlightr removed, all highlighting via EditorioCore Rust engine.
//

import Cocoa

// MARK: - NSColor CSS Hex Extension

extension NSColor {
    /// Returns the color as a CSS hex string (e.g., "#FF0080").
    /// Converts to sRGB color space first for accurate representation.
    var cssHex: String {
        guard let rgb = usingColorSpace(.sRGB) else {
            return "#000000"
        }
        let r = Int(rgb.redComponent * 255)
        let g = Int(rgb.greenComponent * 255)
        let b = Int(rgb.blueComponent * 255)
        return String(format: "#%02X%02X%02X", r, g, b)
    }
    
    /// Returns the perceived brightness (0.0 = black, 1.0 = white).
    /// Uses sRGB color space for accurate measurement.
    var brightnessComponent: CGFloat {
        guard let rgb = usingColorSpace(.sRGB) else { return 0.5 }
        // Weighted luminance formula (ITU-R BT.709)
        return 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
    }
}

/// Provides syntax highlighting for code blocks and source view.
/// All highlighting is powered by EditorioCore (Rust engine).
/// Highlightr (JavaScriptCore) has been completely removed.
///
/// Performance optimizations:
/// - Caching of highlighted content by content hash
/// - NSCache for automatic memory management
/// - Viewport-scoped highlighting via Rust core
class SyntaxHighlighter {
    
    // MARK: - Properties
    
    /// Rust-powered highlighter (shared across instances).
    private static let rustEngine = RustSyntaxHighlighter()
    
    /// Cache for highlighted content.
    private let highlightCache = NSCache<NSString, NSAttributedString>()
    
    /// Current theme version for cache invalidation.
    private var themeVersion: Int = 0

    /// Read-only view of the current theme version. Bumped by
    /// `updateTheme()` on every theme switch. Consumers cache
    /// highlight results keyed on this value so a theme change
    /// transparently invalidates them.
    var currentThemeVersion: Int { themeVersion }
    
    // MARK: - Initialization
    
    init() {
        highlightCache.countLimit = 50
        highlightCache.totalCostLimit = 10 * 1024 * 1024  // 10MB limit
    }
    
    // MARK: - Theme Updates
    
    /// Updates the syntax highlighting theme. Called when the app theme changes.
    func updateTheme() {
        themeVersion += 1
        highlightCache.removeAllObjects()
        Self.rustEngine.updateTheme()
    }
    
    // MARK: - Highlighting
    
    /// Highlights code with the specified language.
    /// All highlighting is served by the EditorioCore Rust engine.
    /// - Parameters:
    ///   - code: The code to highlight.
    ///   - language: The programming language (optional).
    ///   - defaultForeground: Fallback color for unmapped scopes.
    ///   - theme: The theme to colour with, read on main; nil reads the current one.
    /// - Returns: Highlighted attributed string with theme-appropriate colors.
    func highlight(_ code: String,
                   language: String?,
                   defaultForeground: NSColor? = nil,
                   theme: Theme? = nil) -> NSAttributedString {
        guard !code.isEmpty else {
            return NSAttributedString(string: "")
        }
        
        return Self.rustEngine.highlight(code, language: language, defaultForeground: defaultForeground, theme: theme)
    }
    
    /// Highlights code asynchronously for large content.
    func highlightAsync(_ code: String,
                        language: String?,
                        defaultForeground: NSColor? = nil,
                        completion: @escaping (NSAttributedString) -> Void) {
        if code.count < 5000 {
            completion(highlight(code, language: language, defaultForeground: defaultForeground))
            return
        }
        
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            guard let self = self else {
                completion(NSAttributedString(string: code))
                return
            }
            
            let result = self.highlight(code, language: language, defaultForeground: defaultForeground)
            
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
    
    /// Clears the highlighting cache.
    func clearCache() {
        highlightCache.removeAllObjects()
    }
    
    // MARK: - Available Languages
    
    /// Returns a list of supported language identifiers.
    var supportedLanguages: [String] {
        return ["markdown", "rust", "swift", "javascript", "typescript",
                "python", "c", "cpp", "java", "go", "bash", "shell",
                "json", "yaml", "toml", "html", "css", "sql"]
    }
}
