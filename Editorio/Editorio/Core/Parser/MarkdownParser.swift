//
//  MarkdownParser.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Foundation
import CryptoKit
import cmark_gfm
import cmark_gfm_extensions
import EditorioCoreFFI

/// Parses markdown text into an AST using cmark-gfm by default, with an
/// opt-in fast path through the Rust core (`EditorioCoreFFI`,
/// pulldown-cmark backend) gated on the `EDITORIO_RUST_PARSER`
/// environment variable / `UserDefaults` key.
///
/// Performance optimizations:
/// - Content hash caching to avoid re-parsing unchanged content
/// - Thread-safe parsing with actor isolation
/// - Efficient memory management with proper cleanup
class MarkdownParser {

    // MARK: - Backend selection

    /// Whether to route the on-edit parse through the Rust pulldown-cmark
    /// backend. **Defaults to ON** — the Rust path produces structurally
    /// identical ASTs (verified by the 38-sample parity corpus in
    /// `MarkdownParserRustBackendTests`) and is materially faster on
    /// large documents (viewport-scoped event stream + LTO release
    /// build). Flip OFF only for triage:
    ///   • `defaults write com.editorio.app rustParserDisabled -bool YES`
    ///   • `EDITORIO_RUST_PARSER=0` env var (perf harness convenience).
    /// A failure inside the Rust path silently falls back to cmark-gfm
    /// at runtime — this flag exists for forcing the legacy backend
    /// outright (e.g. to bisect a parity regression in the field).
    static var rustParserEnabled: Bool {
        rustParserFlag.value
    }

    /// Allows tests to flip the backend without touching UserDefaults.
    static func setRustParserEnabledForTesting(_ enabled: Bool) {
        rustParserFlag.override(enabled)
    }

    /// Resets the cached backend decision so the next read re-resolves
    /// from env / UserDefaults. Tests use this between cases.
    static func resetRustParserFlagForTesting() {
        rustParserFlag.reset()
    }

    private static let rustParserFlag = ParserBackendFlag()
    
    // MARK: - Parsing Options
    
    /// Default parsing options for GFM compatibility.
    private static let defaultOptions: Int32 = {
        var options: Int32 = 0
        options |= CMARK_OPT_SMART           // Smart quotes, dashes
        options |= CMARK_OPT_FOOTNOTES       // Enable footnotes
        return options
    }()
    
    // MARK: - Caching
    
    /// Cache for parsed ASTs keyed by content hash.
    /// Using NSCache for automatic memory management under pressure.
    private static let astCache = NSCache<NSString, CachedAST>()
    
    /// Wrapper class for caching AST (NSCache requires class types).
    private class CachedAST {
        let ast: MarkdownAST
        let contentHash: String
        
        init(ast: MarkdownAST, contentHash: String) {
            self.ast = ast
            self.contentHash = contentHash
        }
    }
    
    /// Configuration for cache behavior.
    private static let cacheConfig: Void = {
        astCache.countLimit = 10  // Keep last 10 parsed documents
        astCache.totalCostLimit = 50 * 1024 * 1024  // 50MB limit
    }()
    
    /// Computes a deterministic SHA-256 cache key for content.
    /// Unlike `hashValue`, this is stable across process launches and has negligible collision probability.
    private static func stableCacheKey(for content: String) -> String {
        let data = Data(content.utf8)
        let digest = SHA256.hash(data: data)
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }
    
    /// Flag to ensure extensions are registered only once.
    private static var extensionsRegistered = false
    private static let extensionsLock = NSLock()
    
    // MARK: - Input Limits
    
    /// Maximum input size (250 MB) to prevent OOM from pathological
    /// inputs while still permitting realistic large markdown files
    /// (30–100 MB log dumps / docs). Matches the
    /// `previewParseCeiling` in `MarkdownDocument`. The previous
    /// 10 MB cap silently returned an empty AST for any larger input,
    /// which manifested to users as "Preview is empty / loader
    /// disappears immediately" on 30 MB+ files (2026-05-21 user
    /// report). cmark-gfm itself handles this size range fine on
    /// modern Macs; the parse runs on the document's background
    /// `parseQueue`, so the main thread stays responsive while the
    /// preview's loading indicator is visible.
    static let maxInputSize = 250 * 1024 * 1024
    
    // MARK: - Public API
    
    /// Parses markdown text into an AST with caching.
    /// - Parameter markdown: The markdown text to parse.
    /// - Returns: The parsed AST, or nil if parsing failed.
    static func parse(_ markdown: String) -> MarkdownAST? {
        // A NUL (U+0000) in the source used to end the parse where it stood,
        // so the preview stopped mid-document (issue #1). Parse a copy whose
        // NULs are spaces instead.
        if markdown.utf8.contains(0) {
            return parse(nullsAsSpaces(markdown))
        }

        // Early return for empty content
        guard !markdown.isEmpty else {
            return MarkdownAST(type: .document, content: MarkdownContent(), children: [])
        }
        
        // Reject oversized input to prevent OOM
        guard markdown.utf8.count <= maxInputSize else {
            return MarkdownAST(type: .document, content: MarkdownContent(), children: [])
        }
        
        // Check cache first using deterministic SHA-256 hash
        let contentHash = stableCacheKey(for: markdown)
        let cacheKey = NSString(string: contentHash)
        
        if let cached = astCache.object(forKey: cacheKey), cached.contentHash == contentHash {
            return cached.ast
        }

        // ── Fast path: Rust pulldown-cmark backend (opt-in) ────────────
        // Routes through `EditorioCoreFFI.MarkdownTreeParser`. On any
        // failure we transparently fall back to the cmark-gfm path so a
        // single bad blob never breaks the editor.
        if rustParserEnabled,
           let rustNode = try? MarkdownTreeParser.parse(markdown),
           let ast = convertRustNode(rustNode) {
            let cachedAST = CachedAST(ast: ast, contentHash: contentHash)
            astCache.setObject(cachedAST, forKey: cacheKey, cost: markdown.utf8.count * 2)
            return ast
        }

        // Ensure extensions are registered (thread-safe, once)
        ensureExtensionsRegistered()
        
        // Create parser with extensions
        guard let parser = cmark_parser_new(defaultOptions) else {
            return nil
        }
        defer { cmark_parser_free(parser) }
        
        // Attach GFM extensions
        attachExtensions(to: parser)
        
        // Parse the markdown - use utf8CString for better performance
        markdown.withCString { cString in
            cmark_parser_feed(parser, cString, strlen(cString))
        }
        
        guard let document = cmark_parser_finish(parser) else {
            return nil
        }
        defer { cmark_node_free(document) }
        
        // Convert to our AST representation
        guard let ast = convertToAST(document) else {
            return nil
        }
        
        // Cache the result
        let cachedAST = CachedAST(ast: ast, contentHash: contentHash)
        let estimatedSize = markdown.utf8.count * 2  // Rough estimate
        astCache.setObject(cachedAST, forKey: cacheKey, cost: estimatedSize)
        
        return ast
    }
    
    /// `markdown` with every NUL (U+0000) replaced by a space.
    ///
    /// Both backends read the source as a C string — `CStr::from_ptr` in the
    /// Rust core, `strlen` for cmark-gfm — so a NUL byte ended the parse at
    /// that point and the preview rendered only the text before it, while the
    /// editor still showed the whole document (issue #1).
    ///
    /// A space is one UTF-8 byte, exactly like the NUL it replaces, so every
    /// byte and character offset the parse reports still points at the same
    /// place in the document's own text: scroll sync, the fence index and the
    /// anchor map need no shift. Replacing with U+FFFD, which CommonMark asks
    /// for, would take three bytes and move every offset after it.
    static func nullsAsSpaces(_ markdown: String) -> String {
        markdown.replacingOccurrences(of: "\0", with: " ")
    }

    /// Parses markdown asynchronously on a background queue.
    /// - Parameters:
    ///   - markdown: The markdown text to parse.
    ///   - completion: Completion handler called on main thread with the result.
    static func parseAsync(_ markdown: String, completion: @escaping (MarkdownAST?) -> Void) {
        DispatchQueue.global(qos: .userInitiated).async {
            let result = parse(markdown)
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }
    
    /// Clears the AST cache. Call when memory warning is received.
    static func clearCache() {
        astCache.removeAllObjects()
    }
    
    // MARK: - Private Methods
    
    /// Ensures GFM extensions are registered exactly once.
    private static func ensureExtensionsRegistered() {
        extensionsLock.lock()
        defer { extensionsLock.unlock() }
        
        guard !extensionsRegistered else { return }
        cmark_gfm_core_extensions_ensure_registered()
        extensionsRegistered = true
    }
    
    private static func attachExtensions(to parser: UnsafeMutablePointer<cmark_parser>) {
        let extensionNames = ["table", "strikethrough", "autolink", "tagfilter", "tasklist"]
        
        for name in extensionNames {
            if let ext = cmark_find_syntax_extension(name) {
                cmark_parser_attach_syntax_extension(parser, ext)
            }
        }
    }
    
    private static func convertToAST(_ node: UnsafeMutablePointer<cmark_node>) -> MarkdownAST? {
        var children: [MarkdownAST] = []
        
        // Pre-count children for array capacity hint
        var childCount = 0
        var countChild = cmark_node_first_child(node)
        while countChild != nil {
            childCount += 1
            countChild = cmark_node_next(countChild)
        }
        children.reserveCapacity(childCount)
        
        // Iterate through children
        var child = cmark_node_first_child(node)
        while let currentChild = child {
            if let childAST = convertNode(currentChild) {
                children.append(childAST)
            }
            child = cmark_node_next(currentChild)
        }
        
        let nodeType = cmark_node_get_type(node)
        let astType = mapNodeType(nodeType, node: node)
        let content = getNodeContent(node)
        
        return MarkdownAST(type: astType, content: content, children: children)
    }
    
    private static func convertNode(_ node: UnsafeMutablePointer<cmark_node>) -> MarkdownAST? {
        let nodeType = cmark_node_get_type(node)
        let astType = mapNodeType(nodeType, node: node)
        let content = getNodeContent(node)
        
        var children: [MarkdownAST] = []
        
        // Pre-count children for array capacity hint
        var childCount = 0
        var countChild = cmark_node_first_child(node)
        while countChild != nil {
            childCount += 1
            countChild = cmark_node_next(countChild)
        }
        
        if childCount > 0 {
            children.reserveCapacity(childCount)
            
            // Recursively convert children
            var child = cmark_node_first_child(node)
            while let currentChild = child {
                if let childAST = convertNode(currentChild) {
                    children.append(childAST)
                }
                child = cmark_node_next(currentChild)
            }
        }
        
        return MarkdownAST(type: astType, content: content, children: children)
    }
    
    private static func mapNodeType(_ cmarkType: cmark_node_type, node: UnsafeMutablePointer<cmark_node>) -> MarkdownNodeType {
        switch cmarkType {
        case CMARK_NODE_DOCUMENT:
            return .document
        case CMARK_NODE_BLOCK_QUOTE:
            return .blockquote
        case CMARK_NODE_LIST:
            return .list
        case CMARK_NODE_ITEM:
            // Check if this item is actually a task list item (GFM extension)
            if let typeName = cmark_node_get_type_string(node) {
                let name = String(cString: typeName)
                if name == "tasklist" {
                    return .taskListItem
                }
            }
            return .listItem
        case CMARK_NODE_CODE_BLOCK:
            return .codeBlock
        case CMARK_NODE_HTML_BLOCK:
            return .htmlBlock
        case CMARK_NODE_PARAGRAPH:
            return .paragraph
        case CMARK_NODE_HEADING:
            return .heading
        case CMARK_NODE_THEMATIC_BREAK:
            return .thematicBreak
        case CMARK_NODE_TEXT:
            return .text
        case CMARK_NODE_SOFTBREAK:
            return .softBreak
        case CMARK_NODE_LINEBREAK:
            return .lineBreak
        case CMARK_NODE_CODE:
            return .code
        case CMARK_NODE_HTML_INLINE:
            return .htmlInline
        case CMARK_NODE_EMPH:
            return .emphasis
        case CMARK_NODE_STRONG:
            return .strong
        case CMARK_NODE_LINK:
            return .link
        case CMARK_NODE_IMAGE:
            return .image
        default:
            // Check for extensions
            if let typeName = cmark_node_get_type_string(node) {
                let name = String(cString: typeName)
                switch name {
                case "table":
                    return .table
                case "table_header":
                    return .tableHeader
                case "table_row":
                    return .tableRow
                case "table_cell":
                    return .tableCell
                case "strikethrough":
                    return .strikethrough
                case "tasklist":
                    return .taskListItem
                default:
                    break
                }
            }
            return .unknown
        }
    }
    
    private static func getNodeContent(_ node: UnsafeMutablePointer<cmark_node>) -> MarkdownContent {
        var content = MarkdownContent()
        
        // Get literal content (for text, code, etc.)
        if let literal = cmark_node_get_literal(node) {
            content.literal = String(cString: literal)
        }
        
        // Get URL (for links, images)
        if let url = cmark_node_get_url(node) {
            content.url = String(cString: url)
        }
        
        // Get title (for links, images)
        if let title = cmark_node_get_title(node) {
            content.title = String(cString: title)
        }
        
        // Get heading level
        let headingLevel = cmark_node_get_heading_level(node)
        if headingLevel > 0 {
            content.level = Int(headingLevel)
        }
        
        // Get fence info (for code blocks)
        if let fenceInfo = cmark_node_get_fence_info(node) {
            content.info = String(cString: fenceInfo)
        }
        
        // Get list type
        let listType = cmark_node_get_list_type(node)
        if listType == CMARK_ORDERED_LIST {
            content.listType = .ordered
            content.listStart = Int(cmark_node_get_list_start(node))
        } else if listType == CMARK_BULLET_LIST {
            content.listType = .bullet
        }
        
        // Check for task list item using cmark-gfm extension API
        if let typeName = cmark_node_get_type_string(node) {
            let name = String(cString: typeName)
            if name == "tasklist" {
                content.isChecked = cmark_gfm_extensions_get_tasklist_item_checked(node)
            }
        }
        
        return content
    }

    // MARK: - Rust → Swift AST conversion

    /// Maps a `MarkdownTreeNode` returned by `EditorioCoreFFI` into the
    /// app's existing `MarkdownAST` so the rest of the rendering pipeline
    /// (`MarkdownRenderer` etc.) is untouched. Returns nil if the node
    /// kind is something neither side knows how to render — caller should
    /// fall back to the cmark path in that case.
    private static func convertRustNode(_ node: MarkdownTreeNode) -> MarkdownAST? {
        let astType: MarkdownNodeType
        switch node.kind {
        case .document:        astType = .document
        case .paragraph:       astType = .paragraph
        case .heading:         astType = .heading
        case .blockquote:      astType = .blockquote
        case .list:            astType = .list
        case .listItem:        astType = .listItem
        case .codeBlock:       astType = .codeBlock
        case .htmlBlock:       astType = .htmlBlock
        case .thematicBreak:   astType = .thematicBreak
        case .text:            astType = .text
        case .softBreak:       astType = .softBreak
        case .lineBreak:       astType = .lineBreak
        case .code:            astType = .code
        case .htmlInline:      astType = .htmlInline
        case .emphasis:        astType = .emphasis
        case .strong:          astType = .strong
        case .link:            astType = .link
        case .image:           astType = .image
        case .strikethrough:   astType = .strikethrough
        case .table:           astType = .table
        case .tableHeader:     astType = .tableHeader
        case .tableRow:        astType = .tableRow
        case .tableCell:       astType = .tableCell
        case .taskListItem:    astType = .taskListItem
        case .unknown:         astType = .unknown
        }

        var content = MarkdownContent()
        content.literal = node.literal
        content.url = node.url
        content.title = node.title
        content.level = node.headingLevel
        content.info = node.info
        if let ordered = node.listOrdered {
            content.listType = ordered ? .ordered : .bullet
            if ordered {
                content.listStart = node.listStart ?? 1
            }
        }
        if let checked = node.taskChecked {
            content.isChecked = checked
        }

        var children: [MarkdownAST] = []
        children.reserveCapacity(node.children.count)
        for child in node.children {
            if let converted = convertRustNode(child) {
                children.append(converted)
            }
        }

        return MarkdownAST(type: astType, content: content, children: children)
    }
}

// MARK: - Backend flag

/// Tiny container that resolves the backend choice once and caches it.
///
/// Resolution order (highest priority first):
///   1. Test override set via `MarkdownParser.setRustParserEnabledForTesting`.
///   2. Env var `EDITORIO_RUST_PARSER` — accepts `1`/`0`/`true`/`false`/`yes`/`no`.
///   3. UserDefaults key `rustParserDisabled` — set to `YES` to force the
///      legacy cmark backend. Absent or `NO` means the Rust backend runs.
///
/// Default is **enabled** (Rust on). The opt-out flag is named
/// `…Disabled` deliberately so the absence of the key resolves to "use
/// the modern path" without a per-install migration.
final class ParserBackendFlag {
    private let lock = NSLock()
    private var resolved: Bool?

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        if let r = resolved { return r }

        // 1. Env var (highest priority — perf harness / CI uses this)
        if let raw = ProcessInfo.processInfo.environment["EDITORIO_RUST_PARSER"] {
            let truthy = ["1", "true", "yes", "on", "YES", "TRUE", "Yes", "On"].contains(raw)
            let falsy = ["0", "false", "no", "off", "NO", "FALSE", "No", "Off"].contains(raw)
            if truthy {
                resolved = true
                return true
            }
            if falsy {
                resolved = false
                return false
            }
            // Anything else: ignore the env var and fall through.
        }
        // 2. Explicit opt-out via UserDefaults (`rustParserDisabled = YES`).
        //    Absence of the key resolves to "Rust enabled" by design.
        if UserDefaults.standard.bool(forKey: "rustParserDisabled") {
            resolved = false
            return false
        }
        // 3. Default: Rust on.
        resolved = true
        return true
    }

    func override(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        resolved = enabled
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        resolved = nil
    }
}
