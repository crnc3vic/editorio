// EditorioCoreFFI — Safe Swift wrapper for the EditorioCore Rust engine
//
// This module provides a type-safe, memory-safe Swift API over the C FFI
// surface of the EditorioCore Rust library. All resource management (string
// freeing, buffer freeing, handle lifecycle) is encapsulated here.
//
// Usage:
//   let doc = try EditorioDocument(path: "/path/to/file.md")
//   doc.buildBlockIndex()  // Background
//   let text = doc.textInByteRange(0..<4096)
//   let highlights = doc.highlights(byteRange: 0..<4096)
//   doc.close()

import Foundation
import CEditorioCore

// MARK: - Document Handle

/// Represents an open document backed by the EditorioCore Rust engine.
/// Uses mmap for O(1) open and rope for O(log n) edits.
public final class EditorioDocument: @unchecked Sendable {
    /// The opaque handle to the Rust-side document.
    private var handle: UInt64
    /// Whether this document has been closed.
    private var isClosed = false
    
    /// Opens a document from a file path.
    /// The file is memory-mapped — this is O(1), no file content is read into RAM.
    public init(path: String) throws {
        let h = path.withCString { cPath in
            editorio_open(cPath)
        }
        guard h != 0 else {
            throw EditorioError.openFailed(path: path)
        }
        self.handle = h
    }
    
    deinit {
        if !isClosed {
            editorio_close(handle)
        }
    }
    
    /// Closes the document and frees all Rust-side resources.
    public func close() {
        guard !isClosed else { return }
        editorio_close(handle)
        isClosed = true
    }
    
    // MARK: - Properties
    
    /// Total byte length of the document.
    public var byteLength: Int {
        Int(editorio_byte_len(handle))
    }
    
    /// Total number of lines.
    public var lineCount: Int {
        Int(editorio_line_count(handle))
    }
    
    /// Total number of characters (Unicode scalar values).
    public var characterCount: Int {
        Int(editorio_char_count(handle))
    }
    
    /// Number of blocks in the index (0 if not built yet).
    public var blockCount: Int {
        Int(editorio_block_count(handle))
    }
    
    /// Whether the document has unsaved changes.
    public var isDirty: Bool {
        editorio_is_dirty(handle) != 0
    }
    
    // MARK: - Block Index
    
    /// Builds the block-offset index. Call on a background thread after open.
    /// Once built, block queries and preview viewport queries become available.
    public func buildBlockIndex() {
        editorio_build_block_index(handle)
    }
    
    // MARK: - Text Extraction (viewport-scoped)
    
    /// Extracts text for the given byte range.
    /// Only the requested range is materialized — never the full document.
    public func textInByteRange(_ range: Range<Int>) -> String? {
        let ptr = editorio_text_in_byte_range(handle, UInt64(range.lowerBound), UInt64(range.upperBound))
        guard let ptr = ptr else { return nil }
        defer { editorio_free_string(ptr) }
        return String(cString: ptr)
    }
    
    /// Extracts text for the given line range (0-based, half-open).
    public func textInLineRange(_ range: Range<Int>) -> String? {
        let ptr = editorio_text_in_line_range(handle, UInt64(range.lowerBound), UInt64(range.upperBound))
        guard let ptr = ptr else { return nil }
        defer { editorio_free_string(ptr) }
        return String(cString: ptr)
    }
    
    // MARK: - Editing
    
    /// Applies an edit to the document. This is O(log n) in document size.
    /// - Parameters:
    ///   - byteRange: The byte range to replace.
    ///   - newText: The replacement text.
    /// - Returns: Whether the edit succeeded.
    @discardableResult
    public func edit(byteRange: Range<Int>, newText: String) -> Bool {
        newText.withCString { cText in
            editorio_edit(handle, UInt64(byteRange.lowerBound), UInt64(byteRange.upperBound), cText) != 0
        }
    }
    
    /// Inserts text at the given byte offset.
    @discardableResult
    public func insert(at byteOffset: Int, text: String) -> Bool {
        edit(byteRange: byteOffset..<byteOffset, newText: text)
    }
    
    /// Deletes text in the given byte range.
    @discardableResult
    public func delete(byteRange: Range<Int>) -> Bool {
        edit(byteRange: byteRange, newText: "")
    }
    
    // MARK: - Line/Byte Conversions
    
    /// Converts a line number (0-based) to byte offset.
    public func lineToByte(_ line: Int) -> Int {
        Int(editorio_line_to_byte(handle, UInt64(line)))
    }
    
    /// Converts a byte offset to line number.
    public func byteToLine(_ byteOffset: Int) -> Int {
        Int(editorio_byte_to_line(handle, UInt64(byteOffset)))
    }
    
    // MARK: - Highlighting
    
    /// Requests syntax highlights for the given byte range.
    /// Returns an array of highlight spans with byte offsets and kinds.
    public func highlights(byteRange: Range<Int>, language: String? = nil) -> [HighlightSpan] {
        let result: EditorioHighlightResult
        if let language = language {
            result = language.withCString { cLang in
                editorio_highlights(handle, UInt64(byteRange.lowerBound), UInt64(byteRange.upperBound), cLang)
            }
        } else {
            result = editorio_highlights(handle, UInt64(byteRange.lowerBound), UInt64(byteRange.upperBound), nil)
        }
        
        guard result.count > 0, let spans = result.spans else {
            return []
        }
        
        defer { editorio_free_highlights(result) }
        
        let buffer = UnsafeBufferPointer(start: spans, count: Int(result.count))
        return buffer.map { span in
            HighlightSpan(
                byteRange: Int(span.byte_start)..<Int(span.byte_end),
                kind: HighlightKind(rawValue: span.kind) ?? .text
            )
        }
    }
    
    // MARK: - Block Queries
    
    /// Returns blocks overlapping with the given byte range.
    public func blocksInRange(_ range: Range<Int>) -> [BlockEntry] {
        let result = editorio_blocks_in_range(handle, UInt64(range.lowerBound), UInt64(range.upperBound))
        guard result.count > 0, let entries = result.entries else {
            return []
        }
        
        defer { editorio_free_blocks(result) }
        
        let buffer = UnsafeBufferPointer(start: entries, count: Int(result.count))
        return buffer.map { entry in
            BlockEntry(
                byteOffset: Int(entry.byte_offset),
                byteLength: Int(entry.byte_len),
                kind: BlockKind(rawValue: entry.kind) ?? .paragraph
            )
        }
    }
    
    // MARK: - Scroll Position Translation
    
    /// Converts a byte offset to a block index (for source→preview scroll sync).
    public func byteToBlockIndex(_ byteOffset: Int) -> Int {
        Int(editorio_byte_to_block_index(handle, UInt64(byteOffset)))
    }
    
    /// Converts a block index to a byte offset (for preview→source scroll sync).
    public func blockIndexToByte(_ blockIndex: Int) -> Int {
        Int(editorio_block_index_to_byte(handle, UInt64(blockIndex)))
    }
}

// MARK: - Supporting Types

/// Error types for EditorioCore operations.
public enum EditorioError: Error, LocalizedError {
    case openFailed(path: String)
    case invalidRange
    case editFailed
    
    public var errorDescription: String? {
        switch self {
        case .openFailed(let path):
            return "Failed to open document: \(path)"
        case .invalidRange:
            return "Invalid byte/line range"
        case .editFailed:
            return "Edit operation failed"
        }
    }
}

/// A syntax highlight span.
public struct HighlightSpan: Equatable, Sendable {
    /// The byte range this span covers in the document.
    public let byteRange: Range<Int>
    /// The kind of highlight.
    public let kind: HighlightKind
}

/// Highlight kind — maps to semantic token categories.
/// Swift maps these to theme colors; Rust has no theme knowledge.
public enum HighlightKind: UInt8, Sendable {
    case keyword = 0
    case string = 1
    case comment = 2
    case number = 3
    case function = 4
    case type = 5
    case `operator` = 6
    case punctuation = 7
    case variable = 8
    case constant = 9
    case builtin = 10
    case attribute = 11
    case tag = 12
    case property = 13
    case markdownHeading = 14
    case markdownBold = 15
    case markdownItalic = 16
    case markdownLink = 17
    case markdownCode = 18
    case markdownListMarker = 19
    case markdownBlockquote = 20
    case text = 255
}

/// A block entry from the block-offset index.
public struct BlockEntry: Equatable, Sendable {
    /// Byte offset of the block start.
    public let byteOffset: Int
    /// Byte length of the block.
    public let byteLength: Int
    /// Kind of block.
    public let kind: BlockKind
}

/// Block kind — the type of markdown block element.
public enum BlockKind: UInt8, Sendable {
    case paragraph = 0
    case heading1 = 1
    case heading2 = 2
    case heading3 = 3
    case heading4 = 4
    case heading5 = 5
    case heading6 = 6
    case codeBlock = 7
    case blockquote = 8
    case listItem = 9
    case table = 10
    case htmlBlock = 11
    case thematicBreak = 12
    case footnote = 13
}
