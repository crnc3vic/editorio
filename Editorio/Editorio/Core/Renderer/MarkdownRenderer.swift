//
//  MarkdownRenderer.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import CryptoKit

// MARK: - Custom Attribute Key for Links

/// Custom attribute key used instead of `.link` to avoid NSTextView's
/// heavy internal link handling (cursor tracking, tracking areas, Services
/// integration, accessibility announcements) which degrades selection performance.
/// Link clicks are handled manually in PreviewViewController via `mouseUp`.
extension NSAttributedString.Key {
    static let editorioLinkURL = NSAttributedString.Key("EditorioLinkURL")

    /// Marks the first character of every top-level rendered heading with
    /// its title text, so content-anchored split-view scroll sync can
    /// recover heading positions in *rendered* coordinates without
    /// re-parsing the attributed string or re-walking the AST.
    ///
    /// Why an attribute rather than a side table returned from `render`:
    /// the rendered string is passed through `MarkdownDocument`,
    /// `updatePreviewContent`, `displayContent`'s trailing-newline trim
    /// and `applyZoom` before reaching the pane, and each of those either
    /// copies it or substrings it. An attribute survives all of them with
    /// its offsets automatically corrected; a parallel array would have to
    /// be threaded through five signatures (three of them in files already
    /// over their structural cap) and would silently desync the moment any
    /// of those steps changed a length. `NSAttributedString` keeps
    /// attributes in a run array, so one entry per heading is negligible
    /// next to the per-character font/colour runs already present.
    static let editorioHeadingAnchor = NSAttributedString.Key("EditorioHeadingAnchor")
}

/// Renders a MarkdownAST to NSAttributedString.
/// Performance optimizations:
/// - Caching of rendered content with theme/settings versioning
/// - Pre-allocated mutable attributed strings
/// - Lazy font creation with caching
/// - Efficient paragraph style reuse
class MarkdownRenderer {
    
    // MARK: - Configuration
    
    private static var theme: Theme {
        ThemeManager.shared.currentTheme
    }
    
    private static var baseFontSize: CGFloat {
        PreferencesManager.shared.fontSize
    }
    
    private static var lineSpacing: CGFloat {
        PreferencesManager.shared.lineSpacing
    }
    
    // MARK: - Syntax Highlighting
    
    /// Shared syntax highlighter instance for code blocks.
    private static let syntaxHighlighter = SyntaxHighlighter()
    
    // MARK: - Caching
    
    /// Cache for rendered content with limits.
    private static let renderCache: NSCache<NSString, CachedRender> = {
        let cache = NSCache<NSString, CachedRender>()
        cache.countLimit = 50
        cache.totalCostLimit = 50 * 1024 * 1024  // ~50MB
        return cache
    }()
    
    /// Wrapper class for caching rendered content.
    private class CachedRender {
        let attributedString: NSAttributedString
        let astHash: String
        let themeVersion: Int
        let fontSize: CGFloat
        let lineSpacing: CGFloat
        /// Part of the cache key: flipping this changes every soft break in
        /// the output, so a cached render made under the other setting is stale.
        let softBreakAsLineBreak: Bool
        
        init(attributedString: NSAttributedString, astHash: String, themeVersion: Int, fontSize: CGFloat, lineSpacing: CGFloat, softBreakAsLineBreak: Bool) {
            self.attributedString = attributedString
            self.astHash = astHash
            self.themeVersion = themeVersion
            self.fontSize = fontSize
            self.lineSpacing = lineSpacing
            self.softBreakAsLineBreak = softBreakAsLineBreak
        }
    }
    
    /// Current theme version for cache invalidation.
    private static var themeVersion: Int = 0
    
    /// Increment when theme changes to invalidate cache.
    static func invalidateCache() {
        themeVersion += 1
        renderCache.removeAllObjects()
        fontCacheLock.lock()
        fontCache.removeAll()
        fontCacheLock.unlock()
        paragraphStyleCacheLock.lock()
        paragraphStyleCache.removeAll()
        paragraphStyleCacheLock.unlock()
        syntaxHighlighter.updateTheme()
    }
    
    // MARK: - Font Caching
    
    /// Cache for frequently used fonts.
    private static var fontCache: [FontCacheKey: NSFont] = [:]
    private static let fontCacheLock = NSLock()
    
    private struct FontCacheKey: Hashable {
        let size: CGFloat
        let isItalic: Bool
        let isBold: Bool
        let isMonospace: Bool
    }
    
    private static func cachedFont(size: CGFloat, italic: Bool = false, bold: Bool = false, monospace: Bool = false) -> NSFont {
        let key = FontCacheKey(size: size, isItalic: italic, isBold: bold, isMonospace: monospace)
        
        fontCacheLock.lock()
        defer { fontCacheLock.unlock() }
        
        if let cached = fontCache[key] {
            return cached
        }
        
        let font: NSFont
        if monospace {
            font = NSFont.monospacedSystemFont(ofSize: size, weight: bold ? .bold : .regular)
        } else {
            var traits: NSFontDescriptor.SymbolicTraits = []
            if italic { traits.insert(.italic) }
            if bold { traits.insert(.bold) }
            
            let baseFont = NSFont.systemFont(ofSize: size)
            if !traits.isEmpty {
                let descriptor = baseFont.fontDescriptor.withSymbolicTraits(traits)
                font = NSFont(descriptor: descriptor, size: size) ?? baseFont
            } else {
                font = baseFont
            }
        }
        
        fontCache[key] = font
        return font
    }
    
    // MARK: - Paragraph Style Caching
    
    /// Cache for paragraph styles with thread-safe access.
    private static var paragraphStyleCache: [ParagraphStyleKey: NSParagraphStyle] = [:]
    private static let paragraphStyleCacheLock = NSLock()
    
    private struct ParagraphStyleKey: Hashable {
        let lineSpacing: CGFloat
        let headIndent: CGFloat
        let firstLineHeadIndent: CGFloat
    }
    
    private static func cachedParagraphStyle(lineSpacing: CGFloat, headIndent: CGFloat = 0, firstLineHeadIndent: CGFloat = 0) -> NSParagraphStyle {
        let key = ParagraphStyleKey(lineSpacing: lineSpacing, headIndent: headIndent, firstLineHeadIndent: firstLineHeadIndent)
        
        paragraphStyleCacheLock.lock()
        defer { paragraphStyleCacheLock.unlock() }
        
        if let cached = paragraphStyleCache[key] {
            return cached
        }
        
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.headIndent = headIndent
        style.firstLineHeadIndent = firstLineHeadIndent
        
        let immutableStyle = style.copy() as! NSParagraphStyle
        paragraphStyleCache[key] = immutableStyle
        return immutableStyle
    }
    
    // MARK: - Public API
    
    /// Renders the AST to an attributed string with caching.
    static func render(_ ast: MarkdownAST) -> NSAttributedString {
        // Generate cache key from deterministic AST hash and current settings.
        // Hashing lives in `MarkdownRenderCacheKey` (extracted 2026-08-25).
        let astHash = MarkdownRenderCacheKey.stableKey(for: ast)
        let cacheKey = NSString(string: astHash)

        // Read render-affecting preferences ONCE per render. `render` runs on
        // a background queue via `renderAsync`, and a `UserDefaults` read per
        // AST node would be a measurable cost on multi-MB documents — the
        // value is threaded through `RenderContext` instead.
        let softBreakAsLineBreak = PreferencesManager.shared.renderSoftBreaksAsLineBreaks
        
        // Check cache
        if let cached = renderCache.object(forKey: cacheKey),
           cached.astHash == astHash,
           cached.themeVersion == themeVersion,
           cached.fontSize == baseFontSize,
           cached.lineSpacing == lineSpacing,
           cached.softBreakAsLineBreak == softBreakAsLineBreak {
            return cached.attributedString
        }
        
        // Create result string (capacity estimation removed - NSMutableString doesn't support reserveCapacity)
        var result = NSMutableAttributedString()
        
        renderNode(ast, to: result, context: RenderContext(softBreakAsLineBreak: softBreakAsLineBreak), depth: 0)

        // `:shortcode:` → emoji glyphs (files from earlier versions; UX-12).
        EmojiShortcodeMap.replaceShortcodesPreservingAttributes(in: result)
        // Large-file preview is TextKit 2, which cannot lay out NSTextTable (#66).
        if PreviewTextBackend.usesTextKit2(for: result) { result = TextKit2TableLayout.applying(to: result) }

        // Cache the result
        let cachedRender = CachedRender(
            attributedString: result.copy() as! NSAttributedString,
            astHash: astHash,
            themeVersion: themeVersion,
            fontSize: baseFontSize,
            lineSpacing: lineSpacing,
            softBreakAsLineBreak: softBreakAsLineBreak
        )
        renderCache.setObject(cachedRender, forKey: cacheKey)
        
        return result
    }
    
    /// Renders asynchronously on a background queue.
    static func renderAsync(_ ast: MarkdownAST, completion: @escaping (NSAttributedString) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = render(ast)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
    
    // MARK: - Render Context
    
    private struct RenderContext {
        var isFirstParagraph: Bool = true
        var listDepth: Int = 0
        var listItemIndex: Int = 0
        var isOrdered: Bool = false
        var listStart: Int = 1
        var inBlockquote: Bool = false
        var inEmphasis: Bool = false
        var inStrong: Bool = false
        var inStrikethrough: Bool = false
        /// Snapshot of `PreferencesManager.renderSoftBreaksAsLineBreaks`, read
        /// once in `render` so no node touches `UserDefaults` off-main.
        var softBreakAsLineBreak: Bool = false
    }
    
    // MARK: - Rendering
    
    /// Maximum recursion depth to prevent stack overflow from malicious input.
    private static let maxRenderDepth = 100
    
    private static func renderNode(_ node: MarkdownAST, to result: NSMutableAttributedString, context: RenderContext, depth: Int = 0) {
        // Guard against excessive nesting (stack overflow protection)
        guard depth < maxRenderDepth else { return }
        
        var context = context
        
        switch node.type {
        case .document:
            renderChildren(node.children, to: result, context: context, depth: depth)
            
        case .paragraph:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false
            
            let paragraphStyle = cachedParagraphStyle(lineSpacing: (lineSpacing - 1.0) * baseFontSize)
            
            let startIndex = result.length
            renderChildren(node.children, to: result, context: context, depth: depth)
            
            if result.length > startIndex {
                result.addAttribute(.paragraphStyle, value: paragraphStyle, range: NSRange(location: startIndex, length: result.length - startIndex))
            }
            
        case .heading:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false
            
            let level = node.content.level ?? 1
            let fontSize = headingFontSize(for: level)
            let font = cachedFont(size: fontSize, bold: true)
            
            let paragraphStyle = cachedParagraphStyle(lineSpacing: 4)
            
            let heading = NSMutableAttributedString()
            renderChildren(node.children, to: heading, context: context, depth: depth)
            if heading.length > 0 {
                // Overlaid run by run: one `addAttribute(.font…)` across a heading of
                // many runs merges them one at a time (04: 4.8 MB heading, 13 s).
                let startIndex = result.length
                result.append(AttributedRuns.overlay([.font: font, .foregroundColor: theme.headingColor,
                                                      .paragraphStyle: paragraphStyle], on: heading))
                let range = NSRange(location: startIndex, length: heading.length)
                // Split-sync anchor: tag ONLY the first character, so the
                // attribute's location is the heading's start offset and the
                // run cannot be coalesced with a neighbouring heading's.
                //
                // `depth <= 1` restricts this to TOP-LEVEL headings (the
                // document's own children land at depth 1; anything inside a
                // blockquote or list item is deeper). That is not an
                // optimisation — it is what keeps the anchor count equal to
                // `MarkdownHeadingScan`'s, which deliberately ignores `> #`
                // and list-nested headings. Tagging them here would make the
                // two lists differ in length on any document containing one,
                // and `SplitAnchorMap.paired` would then reject the whole
                // table and drop the reader back to proportional sync.
                if depth <= 1 {
                    result.addAttribute(.editorioHeadingAnchor,
                                        value: result.attributedSubstring(from: range).string,
                                        range: NSRange(location: startIndex, length: 1))
                }
            }
            
        case .blockquote:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false
            context.inBlockquote = true
            
            let paragraphStyle = cachedParagraphStyle(
                lineSpacing: (lineSpacing - 1.0) * baseFontSize,
                headIndent: 20,
                firstLineHeadIndent: 20
            )
            
            let startIndex = result.length
            result.append(NSAttributedString(string: "│ ", attributes: [
                .foregroundColor: theme.blockquoteColor,
                .font: cachedFont(size: baseFontSize)
            ]))
            
            context.isFirstParagraph = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
            if result.length > startIndex {
                result.addAttribute(.foregroundColor, value: theme.blockquoteColor, range: NSRange(location: startIndex, length: result.length - startIndex))
            }
            
        case .list:
            if !context.isFirstParagraph && context.listDepth == 0 {
                result.append(NSAttributedString(string: "\n"))
            }
            context.isFirstParagraph = false
            context.listDepth += 1
            context.isOrdered = node.content.listType == .ordered
            context.listStart = node.content.listStart ?? 1
            context.listItemIndex = 0
            
            // Explicit loop to fix value-type index propagation for ordered lists
            for (index, child) in node.children.enumerated() {
                var childContext = context
                childContext.listItemIndex = index
                renderNode(child, to: result, context: childContext, depth: depth + 1)
            }
            
        case .listItem:
            let baseIndent: CGFloat = 24
            let indentLevel = CGFloat(max(context.listDepth, 1))
            let currentIndent = baseIndent * indentLevel
            
            let bullet: String
            if context.isOrdered {
                let number = context.listStart + context.listItemIndex
                bullet = "\(number). "
            } else {
                bullet = "•  "
            }
            
            let listStyle = NSMutableParagraphStyle()
            listStyle.lineSpacing = (lineSpacing - 1.0) * baseFontSize
            listStyle.firstLineHeadIndent = currentIndent - 16  // Bullet hangs left of text
            listStyle.headIndent = currentIndent  // Wrapped lines align with text after bullet
            
            result.append(NSAttributedString(string: "\n", attributes: [
                .font: cachedFont(size: baseFontSize)
            ]))
            
            let startIndex = result.length
            result.append(NSAttributedString(string: bullet, attributes: [
                .font: cachedFont(size: baseFontSize),
                .foregroundColor: theme.textColor.withAlphaComponent(0.6)
            ]))
            
            context.isFirstParagraph = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
            if result.length > startIndex {
                result.addAttribute(.paragraphStyle, value: listStyle,
                                  range: NSRange(location: startIndex, length: result.length - startIndex))
            }
            
        case .codeBlock:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false
            
            let code = node.content.literal ?? ""
            let language = node.content.info?.isEmpty == false ? node.content.info : nil
            let font = cachedFont(size: baseFontSize - 1, monospace: true)
            
            let codeStyle = NSMutableParagraphStyle()
            codeStyle.lineSpacing = 3
            codeStyle.headIndent = 16
            codeStyle.firstLineHeadIndent = 16
            codeStyle.tailIndent = -16
            // NOTE: `\n` inside the highlighted code starts a NEW paragraph
            // in NSAttributedString/CoreText terms. With non-zero
            // `paragraphSpacing` / `paragraphSpacingBefore`, AppKit inserted
            // a 12pt blank line between every two source lines of the
            // code block (e.g. each `let foo = …` line gained an empty
            // line above and below it in the preview). Outer spacing
            // around the whole code block is already provided by the
            // 0.3×-font spacer lines that bracket the block (below) plus
            // the `\n\n` separators emitted between sibling block-level
            // children. Keep these zeroed; rely on `lineSpacing` for the
            // tight inter-line breathing room within the block.
            codeStyle.paragraphSpacingBefore = 0
            codeStyle.paragraphSpacing = 0
            
            // Top spacing
            result.append(NSAttributedString(string: "\n", attributes: [
                .font: cachedFont(size: baseFontSize * 0.3),
                .backgroundColor: theme.codeBackgroundColor
            ]))
            
            // Try syntax highlighting via SyntaxHighlighter
            let highlighted = syntaxHighlighter.highlight(code, language: language)
            let codeString = NSMutableAttributedString(attributedString: highlighted)
            
            // Ensure monospace font and code background across the full range
            let fullRange = NSRange(location: 0, length: codeString.length)
            codeString.addAttribute(.font, value: font, range: fullRange)
            codeString.addAttribute(.backgroundColor, value: theme.codeBackgroundColor, range: fullRange)
            codeString.addAttribute(.paragraphStyle, value: codeStyle, range: fullRange)
            
            result.append(codeString)
            
            // Bottom spacing
            result.append(NSAttributedString(string: "\n", attributes: [
                .font: cachedFont(size: baseFontSize * 0.3),
                .backgroundColor: theme.codeBackgroundColor
            ]))
            
        case .thematicBreak:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false

            // Monospaced font is required, not cosmetic: it is what keeps the
            // rule inside the printable page width. See `ThematicBreakRule`
            // for the measured PDF-overflow defect this encodes.
            result.append(ThematicBreakRule.attributedString(
                color: theme.separatorColor,
                font: cachedFont(size: baseFontSize, monospace: true)
            ))
            
        case .text:
            let text = node.content.literal ?? ""
            var attributes: [NSAttributedString.Key: Any] = [
                .font: fontForContext(context),
                .foregroundColor: context.inBlockquote ? theme.blockquoteColor : theme.textColor
            ]
            
            if context.inStrikethrough {
                attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
            }
            
            result.append(NSAttributedString(string: text, attributes: attributes))
            
        case .softBreak:
            // CommonMark: a soft break (single newline inside a paragraph)
            // renders as a space, so paragraphs reflow to the pane width.
            // Rendering it as "\n" — the pre-5.3 behavior — made every
            // authored newline a visible break, which is not CommonMark and
            // broke reflow for anyone who hard-wraps their source.
            // `renderSoftBreaksAsLineBreaks` opts back into the old output.
            result.append(NSAttributedString(string: context.softBreakAsLineBreak ? "\n" : " "))
            
        case .lineBreak:
            // Hard break (two trailing spaces or a trailing backslash) —
            // always a real break, independent of the soft-break preference.
            result.append(NSAttributedString(string: "\n"))
            
        case .code:
            let code = node.content.literal ?? ""
            let font = cachedFont(size: baseFontSize - 1, monospace: true)
            
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: theme.codeTextColor,
                .backgroundColor: theme.codeBackgroundColor
            ]
            
            result.append(NSAttributedString(string: " \(code) ", attributes: attributes))
            
        case .emphasis:
            context.inEmphasis = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
        case .strong:
            context.inStrong = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
        case .strikethrough:
            context.inStrikethrough = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
        case .link:
            let url = node.content.url ?? ""
            let startIndex = result.length
            
            renderChildren(node.children, to: result, context: context, depth: depth)
            
            if result.length > startIndex {
                let range = NSRange(location: startIndex, length: result.length - startIndex)
                // Use custom attribute instead of .link to avoid NSTextView's
                // heavy internal link handling that degrades selection performance.
                result.addAttribute(.editorioLinkURL, value: url, range: range)
                result.addAttribute(.foregroundColor, value: theme.linkColor, range: range)
                result.addAttribute(.underlineStyle, value: NSUnderlineStyle.single.rawValue, range: range)
            }
            
        case .image:
            // Placeholder link; `InlineImages.apply` swaps in the picture per document folder.
            let url = node.content.url ?? ""
            result.append(InlineImages.placeholder(url: url, title: node.content.title ?? url,
                                                   font: cachedFont(size: baseFontSize), color: theme.linkColor))
            
        case .table:
            if !context.isFirstParagraph {
                result.append(NSAttributedString(string: "\n\n"))
            }
            context.isFirstParagraph = false

            renderTable(node, to: result, context: context, depth: depth)

        case .tableHeader, .tableRow, .tableCell:
            // These are only encountered as descendants of `case .table`,
            // which routes them through `renderTable`. The
            // standalone branches are kept as a defensive no-op so a
            // malformed AST cannot leak unstyled cell text into the
            // output.
            break
            
        case .htmlBlock, .htmlInline:
            // Strip HTML for safety in MVP
            break
            
        case .taskListItem:
            let baseIndent: CGFloat = 24
            let indentLevel = CGFloat(max(context.listDepth, 1))
            let currentIndent = baseIndent * indentLevel
            
            let isChecked = node.content.isChecked ?? false
            let checkbox = isChecked ? "☑  " : "☐  "
            
            let taskListStyle = NSMutableParagraphStyle()
            taskListStyle.lineSpacing = (lineSpacing - 1.0) * baseFontSize
            taskListStyle.firstLineHeadIndent = currentIndent - 16
            taskListStyle.headIndent = currentIndent
            
            result.append(NSAttributedString(string: "\n", attributes: [
                .font: cachedFont(size: baseFontSize)
            ]))
            
            let startIndex = result.length
            result.append(NSAttributedString(string: checkbox, attributes: [
                .font: cachedFont(size: baseFontSize),
                .foregroundColor: theme.textColor.withAlphaComponent(0.6)
            ]))
            
            context.isFirstParagraph = true
            renderChildren(node.children, to: result, context: context, depth: depth)
            
            if result.length > startIndex {
                result.addAttribute(.paragraphStyle, value: taskListStyle,
                                  range: NSRange(location: startIndex, length: result.length - startIndex))
            }
            
        case .unknown:
            renderChildren(node.children, to: result, context: context, depth: depth)
        }
    }
    
    private static func renderChildren(_ children: [MarkdownAST], to result: NSMutableAttributedString, context: RenderContext, depth: Int = 0) {
        var context = context
        for (index, child) in children.enumerated() {
            if index > 0 {
                context.isFirstParagraph = false
            }
            renderNode(child, to: result, context: context, depth: depth + 1)
        }
    }

    // MARK: - Table renderer
    //
    // Cell layout lives in `TableRenderer` (extracted 2026-09-16 — this file
    // is over its structural cap per CONTRIBUTING.md, "File size limits"). This function's only job
    // is to walk the AST into rows of rendered cells; the grid geometry,
    // borders, and — the point of the change — per-cell wrapping are TextKit's
    // via `NSTextTable`. See TableRenderer.swift for the defect this fixed
    // (rows used to be one physical line each, so a table wider than the
    // window could not be read without enlarging the window).
    //
    // Per-column alignment (the `|:---|---:|` delimiter row) is deliberately
    // NOT applied: `MarkdownContent` (MarkdownAST.swift:55) carries no
    // alignment field, so that information never reaches the renderer. Cells
    // stay leading-aligned, exactly as the previous implementation did.
    // Logged as D-068 rather than invented here.
    private static func renderTable(_ tableNode: MarkdownAST,
                                    to result: NSMutableAttributedString,
                                    context: RenderContext,
                                    depth: Int) {
        var headerRow: [NSAttributedString]?
        var bodyRows: [[NSAttributedString]] = []

        for child in tableNode.children {
            switch child.type {
            case .tableHeader:
                headerRow = renderTableRowCells(child.children, context: context, depth: depth, isHeader: true)
            case .tableRow:
                bodyRows.append(renderTableRowCells(child.children, context: context, depth: depth, isHeader: false))
            default:
                continue
            }
        }

        TableRenderer.render(headerRow: headerRow,
                             bodyRows: bodyRows,
                             to: result,
                             textColor: theme.textColor,
                             headerColor: theme.headingColor,
                             headerFont: cachedFont(size: baseFontSize, bold: true),
                             // Same subdued hairline the box-drawing glyphs
                             // used, so the grid's visual weight is unchanged.
                             borderColor: theme.textColor.withAlphaComponent(0.75),
                             lineSpacing: (lineSpacing - 1.0) * baseFontSize)
    }

    /// Render every cell in a single table row to its own
    /// `NSAttributedString`. The cell still goes through the standard
    /// `renderChildren` pipeline so inline formatting (bold/italic/
    /// inline code/links) is preserved — `TableRenderer` needs each cell
    /// as a discrete unit so it can attach that cell's own
    /// `NSTextTableBlock` to it.
    ///
    /// `isHeader` is accepted but unused: header styling is applied by
    /// `TableRenderer`, which knows the row index and so does not need the
    /// caller to pre-mark it. Kept in the signature because the call sites
    /// read more clearly stating which row kind they are extracting.
    private static func renderTableRowCells(_ cellNodes: [MarkdownAST],
                                             context: RenderContext,
                                             depth: Int,
                                             isHeader: Bool) -> [NSAttributedString] {
        var cells: [NSAttributedString] = []
        for cellNode in cellNodes where cellNode.type == .tableCell {
            let cellOut = NSMutableAttributedString()
            renderChildren(cellNode.children, to: cellOut, context: context, depth: depth + 1)
            cells.append(cellOut)
        }
        return cells
    }
    
    // MARK: - Helpers
    
    private static func headingFontSize(for level: Int) -> CGFloat {
        switch level {
        case 1: return baseFontSize * 2.0
        case 2: return baseFontSize * 1.6
        case 3: return baseFontSize * 1.3
        case 4: return baseFontSize * 1.1
        case 5: return baseFontSize * 1.0
        case 6: return baseFontSize * 0.9
        default: return baseFontSize
        }
    }
    
    private static func fontForContext(_ context: RenderContext) -> NSFont {
        return cachedFont(size: baseFontSize, italic: context.inEmphasis, bold: context.inStrong)
    }
}
