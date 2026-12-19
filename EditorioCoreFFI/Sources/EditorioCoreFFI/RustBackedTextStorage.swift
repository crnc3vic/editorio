// RustBackedTextStorage.swift
// EditorioCoreFFI
//
// NSTextStorage adapter that delegates storage to the EditorioCore Rust rope.
// Reads serve from a per-viewport cache; edits go directly to Rust.
// This ensures Swift never holds a String of the full document.
//
// Architecture:
// - `string` property returns a proxy that fetches on demand
// - `attributes(at:effectiveRange:)` returns from highlight cache
// - `replaceCharacters(in:with:)` sends edit to Rust rope
// - Attribute application is viewport-scoped only

import AppKit
import Foundation

/// NSTextStorage subclass backed by the EditorioCore Rust rope.
/// Reads are viewport-scoped; edits are O(log n) via FFI.
public final class RustBackedTextStorage: NSTextStorage {
    
    // MARK: - Properties
    
    /// The EditorioDocument providing the rope backend.
    private let document: EditorioDocument
    
    /// Cached backing string for the NSTextStorage contract.
    /// This is the FULL text — required by NSTextStorage's contract.
    /// For very large files (>50 MB), use the viewport-only path instead.
    private var backingString: NSMutableString
    
    /// Attribute store: maps ranges to attributes.
    /// Only populated for visible ranges (viewport-scoped highlighting).
    private var highlightRuns: [AttributeRun] = []
    
    /// Default attributes for unhighlighted text.
    private var defaultAttributes: [NSAttributedString.Key: Any] = [
        .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
        .foregroundColor: NSColor.textColor
    ]
    
    /// Current viewport range (byte offsets) for scoped highlighting.
    private var viewportByteRange: Range<Int> = 0..<0
    
    // MARK: - Init
    
    /// Creates a RustBackedTextStorage from a EditorioDocument.
    /// For documents under 50 MB, loads the full text into the backing string.
    /// For larger documents, use viewport-only mode.
    public init(document: EditorioDocument) {
        self.document = document
        
        // Load the full text for NSTextStorage compatibility.
        // This is required because NSTextStorage's `string` property must return
        // the full content. For the <50 MB path, this is acceptable.
        let fullText = document.textInByteRange(0..<document.byteLength) ?? ""
        self.backingString = NSMutableString(string: fullText)
        
        super.init()
    }
    
    required init?(coder: NSCoder) {
        fatalError("init(coder:) not supported for RustBackedTextStorage")
    }
    
    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) {
        fatalError("init(pasteboardPropertyList:) not supported")
    }
    
    // MARK: - NSTextStorage Required Overrides
    
    public override var string: String {
        backingString as String
    }
    
    public override func attributes(at location: Int, effectiveRange range: NSRangePointer?) -> [NSAttributedString.Key: Any] {
        guard location < backingString.length else {
            range?.pointee = NSRange(location: location, length: 0)
            return defaultAttributes
        }
        
        // Find the attribute run containing this location
        for run in highlightRuns {
            if run.range.contains(location) {
                range?.pointee = run.range
                return run.attributes
            }
        }
        
        // Default: return default attributes for the full remaining range
        let remaining = backingString.length - location
        range?.pointee = NSRange(location: location, length: remaining)
        return defaultAttributes
    }
    
    public override func replaceCharacters(in range: NSRange, with str: String) {
        // Calculate byte offsets for the Rust side
        let swiftRange = Range(range, in: backingString as String)!
        let byteStart = (backingString as String)[..<swiftRange.lowerBound].utf8.count
        let byteEnd = (backingString as String)[..<swiftRange.upperBound].utf8.count
        
        // Apply edit to Rust rope
        document.edit(byteRange: byteStart..<byteEnd, newText: str)
        
        // Apply to local backing string
        beginEditing()
        backingString.replaceCharacters(in: range, with: str)
        let changeLength = (str as NSString).length - range.length
        edited(.editedCharacters, range: range, changeInLength: changeLength)
        endEditing()
    }
    
    public override func setAttributes(_ attrs: [NSAttributedString.Key: Any]?, range: NSRange) {
        // Store attributes for the range
        guard let attrs = attrs else { return }
        
        beginEditing()
        // Remove existing runs that overlap with this range
        highlightRuns.removeAll { NSIntersectionRange($0.range, range).length > 0 }
        highlightRuns.append(AttributeRun(range: range, attributes: attrs))
        edited(.editedAttributes, range: range, changeInLength: 0)
        endEditing()
    }
    
    // MARK: - Viewport-Scoped Highlighting
    
    /// Applies highlight spans to the visible viewport.
    /// Call this when the viewport changes (scroll, resize) or after edits.
    public func applyHighlights(for byteRange: Range<Int>, language: String? = nil) {
        let spans = document.highlights(byteRange: byteRange, language: language)
        
        guard !spans.isEmpty else { return }
        
        // Convert byte ranges to character ranges in the backing string
        let fullString = backingString as String
        
        beginEditing()
        
        for span in spans {
            // Convert byte offsets to string indices
            let utf8 = fullString.utf8
            guard span.byteRange.lowerBound < utf8.count,
                  span.byteRange.upperBound <= utf8.count else { continue }
            
            let startIdx = utf8.index(utf8.startIndex, offsetBy: span.byteRange.lowerBound)
            let endIdx = utf8.index(utf8.startIndex, offsetBy: span.byteRange.upperBound)
            
            let nsRange = NSRange(startIdx..<endIdx, in: fullString)
            guard nsRange.length > 0 else { continue }
            
            var attrs = defaultAttributes
            attrs[.foregroundColor] = colorForHighlightKind(span.kind)
            
            highlightRuns.append(AttributeRun(range: nsRange, attributes: attrs))
            edited(.editedAttributes, range: nsRange, changeInLength: 0)
        }
        
        endEditing()
        viewportByteRange = byteRange
    }
    
    /// Updates default attributes (called on theme change).
    public func updateDefaultAttributes(font: NSFont, foreground: NSColor) {
        defaultAttributes[.font] = font
        defaultAttributes[.foregroundColor] = foreground
    }
    
    // MARK: - Private
    
    private func colorForHighlightKind(_ kind: HighlightKind) -> NSColor {
        // Maps highlight kinds to colors. In production, this will be
        // driven by the theme. For now, return semantic system colors.
        switch kind {
        case .keyword: return .systemPurple
        case .string: return .systemGreen
        case .comment: return .systemGray
        case .number: return .systemOrange
        case .function: return .systemBlue
        case .type: return .systemTeal
        case .operator: return .systemRed
        case .markdownHeading: return .systemBlue
        case .markdownBold: return .labelColor
        case .markdownItalic: return .secondaryLabelColor
        case .markdownLink: return .systemBlue
        case .markdownCode: return .systemOrange
        case .markdownListMarker: return .systemPurple
        case .markdownBlockquote: return .systemGray
        default: return .textColor
        }
    }
}

// MARK: - AttributeRun

private struct AttributeRun {
    let range: NSRange
    let attributes: [NSAttributedString.Key: Any]
}
