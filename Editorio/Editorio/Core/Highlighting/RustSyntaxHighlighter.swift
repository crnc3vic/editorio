// RustSyntaxHighlighter.swift
// Editorio
//
// Syntax highlighting via the EditorioCore Rust engine.
// This replaces the Highlightr (JavaScriptCore) based highlighter.
// Provides the same external API so call sites can switch transparently.
//
// Key differences from the Highlightr path:
// - No JavaScriptCore overhead
// - Viewport-scoped (only highlights visible text)
// - Incremental (only re-highlights dirty ranges on edit)
// - Theme-agnostic on the Rust side (emits semantic kinds, not colors)

import Cocoa
import EditorioCoreFFI

/// Provides syntax highlighting using the EditorioCore Rust engine.
/// Drop-in replacement for the legacy `SyntaxHighlighter` that used Highlightr.
///
/// Usage:
///   let highlighter = RustSyntaxHighlighter()
///   let attributed = highlighter.highlight(code, language: "swift")
final class RustSyntaxHighlighter {
    
    // MARK: - Properties
    
    /// Cache for highlighted content (same pattern as legacy SyntaxHighlighter).
    private let highlightCache = NSCache<NSString, NSAttributedString>()
    
    /// Current theme version for cache invalidation.
    private(set) var themeVersion: Int = 0
    
    /// The shared EditorioDocument used for highlighting standalone strings.
    /// For viewport-based highlighting (source editor), use the document's
    /// own RustCoreAdapter directly instead.
    private var standaloneDocument: EditorioDocument?
    
    // MARK: - Init
    
    init() {
        highlightCache.countLimit = 100
        highlightCache.totalCostLimit = 20 * 1024 * 1024  // 20 MB
    }
    
    // MARK: - Theme Updates
    
    /// Updates the theme version, invalidating the cache.
    func updateTheme() {
        themeVersion += 1
        highlightCache.removeAllObjects()
    }
    
    // MARK: - Highlighting
    
    /// Highlights code and returns an NSAttributedString with theme-appropriate colors.
    /// This is API-compatible with the legacy `SyntaxHighlighter.highlight()`.
    ///
    /// For the source editor viewport, prefer `highlightSpans(in:language:)` which
    /// returns raw spans without materializing an attributed string.
    /// `theme`: pass the theme read on main when calling from a background task
    /// (the theme manager resolves the system appearance, which is main-only).
    func highlight(_ code: String,
                   language: String?,
                   defaultForeground: NSColor? = nil,
                   theme: Theme? = nil) -> NSAttributedString {
        guard !code.isEmpty else {
            return NSAttributedString(string: "")
        }
        
        let lang = language ?? "markdown"
        let fgFingerprint = defaultForeground?.cssHex ?? "code"
        let cacheKey = NSString(string: "\(code.hashValue)_\(lang)_\(themeVersion)_\(fgFingerprint)")
        
        if let cached = highlightCache.object(forKey: cacheKey) {
            return cached
        }
        
        let theme = theme ?? ThemeManager.shared.currentTheme
        let baseForeground = defaultForeground ?? theme.codeTextColor
        // The editor font preference must be honoured HERE, not only at the
        // SourceViewController call sites: `displayContent` applies this
        // string via `setAttributedString` and then only overrides `.font`
        // on the *non-Latin* runs (via FontSubstitution). Latin text
        // therefore renders in whatever font this line bakes in, so leaving
        // it hardcoded made the preference invisible on the main open path.
        //
        // Size stays 13 (unchanged): the caller rescales via
        // `applyZoomFont` / `applyAttributesFromHighlight` for the active
        // zoom level. Only the family is preference-driven here.
        //
        // Cache correctness: results are memoised below with the font baked
        // in, so `PreferencesManager.editorFontName`'s setter clears this
        // cache (through `MarkdownRenderer.invalidateCache()` →
        // `updateTheme()`). Without that clear a cache hit would serve the
        // previous font forever on already-visited documents.
        let font = EditorFontProvider.editorFont(size: 13, weight: .regular)
        
        // Get highlight spans from the Rust core
        let spans = highlightSpans(in: code, language: lang)
        
        // Build attributed string
        let result = NSMutableAttributedString(string: code, attributes: [
            .font: font,
            .foregroundColor: baseForeground
        ])
        
        result.beginEditing()
        for span in spans {
            let utf8 = code.utf8
            guard span.byteRange.lowerBound < utf8.count,
                  span.byteRange.upperBound <= utf8.count else { continue }
            
            let startIdx = utf8.index(utf8.startIndex, offsetBy: span.byteRange.lowerBound)
            let endIdx = utf8.index(utf8.startIndex, offsetBy: span.byteRange.upperBound)
            let nsRange = NSRange(startIdx..<endIdx, in: code)
            
            guard nsRange.length > 0 else { continue }
            
            let color = self.color(for: span.kind, theme: theme, defaultForeground: baseForeground)
            if color != baseForeground {
                result.addAttribute(.foregroundColor, value: color, range: nsRange)
            }
        }
        result.endEditing()
        
        let cost = code.utf8.count * 2
        highlightCache.setObject(result, forKey: cacheKey, cost: cost)
        return result
    }
    
    /// Returns raw highlight spans for a code string.
    /// This is the lower-level API used by the viewport-scoped editor path.
    func highlightSpans(in code: String, language: String?) -> [HighlightSpan] {
        // Create a temporary document for standalone highlighting
        // (the Rust FFI requires a document handle for highlight queries)
        // For the source editor, the document's own adapter is used directly.
        
        // Use the global FFI directly for standalone strings
        let tempFile = createTempFile(content: code)
        defer { try? FileManager.default.removeItem(at: tempFile) }
        
        guard let doc = try? EditorioDocument(path: tempFile.path) else {
            return []
        }
        defer { doc.close() }
        
        return doc.highlights(byteRange: 0..<doc.byteLength, language: language)
    }
    
    /// Highlights code asynchronously. API-compatible with legacy.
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
    
    // MARK: - Private
    
    private func createTempFile(content: String) -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let url = tempDir.appendingPathComponent(UUID().uuidString + ".tmp")
        try? content.data(using: .utf8)?.write(to: url)
        return url
    }
    
    /// Maps a HighlightKind to a theme-appropriate NSColor.
    private func color(for kind: HighlightKind, theme: Theme, defaultForeground: NSColor) -> NSColor {
        let sc = theme.syntaxColors
        switch kind {
        case .keyword:           return sc.keyword
        case .string:            return sc.string
        case .comment:           return sc.comment
        case .number:            return sc.number
        case .function:          return sc.function
        case .type:              return sc.type
        case .operator:          return sc.keyword  // Operators share keyword color
        case .punctuation:       return defaultForeground
        case .variable:          return defaultForeground
        case .constant:          return sc.number
        case .builtin:           return sc.function
        case .attribute:         return sc.type
        case .tag:               return sc.keyword
        case .property:          return sc.function
        case .markdownHeading:   return sc.keyword
        case .markdownBold:      return defaultForeground
        case .markdownItalic:    return defaultForeground
        case .markdownLink:      return sc.string
        case .markdownCode:      return sc.function
        case .markdownListMarker: return sc.comment
        case .markdownBlockquote: return sc.comment
        case .text:              return defaultForeground
        }
    }
}
