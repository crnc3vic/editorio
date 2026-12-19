// RustCoreAdapter.swift
// Editorio
//
// Bridge between the existing MarkdownDocument and EditorioCoreFFI.
// This adapter provides the Rust core's capabilities to the existing
// view layer without requiring a full rewrite of the document lifecycle.
//
// Integration strategy:
// - MarkdownDocument gains a `rustDocument: EditorioDocument?` property
// - On file open, we open via Rust core in parallel with the existing path
// - Views query the Rust core for viewport text + highlights
// - Legacy Highlightr/cmark paths are bypassed when rustDocument is available

import Foundation
import EditorioCoreFFI

/// Manages the lifecycle of a Rust-backed document alongside the existing MarkdownDocument.
/// This is the single integration point between the legacy Swift stack and the new Rust core.
final class RustCoreAdapter {
    
    // MARK: - Properties
    
    /// The Rust-backed document. Set when a file is opened via the Rust path.
    private(set) var document: EditorioDocument?
    
    /// Whether the block index has been built.
    private(set) var isBlockIndexReady = false
    
    /// Background queue for Rust core operations (block index, backfill).
    private let backgroundQueue = DispatchQueue(label: "com.editorio.rust-core", qos: .userInitiated)
    
    /// Callback invoked on main thread when block index is ready.
    var onBlockIndexReady: (() -> Void)?
    
    // MARK: - Lifecycle
    
    /// Opens a document via the Rust core. This is O(1) for mmap + fast rope construction.
    /// Call this from MarkdownDocument.read(from:ofType:) on the file URL.
    func open(url: URL) -> Bool {
        do {
            let doc = try EditorioDocument(path: url.path)
            self.document = doc
            self.isBlockIndexReady = false
            
            // Build block index on background thread
            backgroundQueue.async { [weak self] in
                doc.buildBlockIndex()
                DispatchQueue.main.async {
                    self?.isBlockIndexReady = true
                    self?.onBlockIndexReady?()
                }
            }
            
            return true
        } catch {
            NSLog("[RustCore] Failed to open via Rust core: %@", error.localizedDescription)
            return false
        }
    }
    
    /// Closes the Rust document and releases resources.
    func close() {
        document?.close()
        document = nil
        isBlockIndexReady = false
    }
    
    // MARK: - Document Properties
    
    /// Total byte length of the document.
    var byteLength: Int {
        document?.byteLength ?? 0
    }
    
    /// Total line count.
    var lineCount: Int {
        document?.lineCount ?? 0
    }
    
    /// Total character count.
    var characterCount: Int {
        document?.characterCount ?? 0
    }
    
    /// Number of blocks (0 if index not built yet).
    var blockCount: Int {
        document?.blockCount ?? 0
    }
    
    // MARK: - Viewport Text
    
    /// Returns text for the given byte range.
    /// This is the primary viewport query — returns only the requested slice.
    func textInByteRange(_ range: Range<Int>) -> String? {
        document?.textInByteRange(range)
    }
    
    /// Returns text for the given line range (0-based, half-open).
    func textInLineRange(_ range: Range<Int>) -> String? {
        document?.textInLineRange(range)
    }
    
    // MARK: - Highlighting
    
    /// Returns highlight spans for the given byte range.
    /// Highlight kinds are mapped to theme colors by the caller.
    func highlights(byteRange: Range<Int>, language: String? = nil) -> [HighlightSpan] {
        document?.highlights(byteRange: byteRange, language: language) ?? []
    }
    
    // MARK: - Editing
    
    /// Applies an edit via the Rust rope. O(log n).
    @discardableResult
    func edit(byteRange: Range<Int>, newText: String) -> Bool {
        document?.edit(byteRange: byteRange, newText: newText) ?? false
    }
    
    // MARK: - Block Index
    
    /// Returns blocks overlapping with the given byte range.
    func blocksInRange(_ range: Range<Int>) -> [BlockEntry] {
        document?.blocksInRange(range) ?? []
    }
    
    // MARK: - Line/Byte Conversions
    
    /// Line number to byte offset.
    func lineToByte(_ line: Int) -> Int {
        document?.lineToByte(line) ?? 0
    }
    
    /// Byte offset to line number.
    func byteToLine(_ byteOffset: Int) -> Int {
        document?.byteToLine(byteOffset) ?? 0
    }
    
    // MARK: - Scroll Sync
    
    /// Byte offset to block index (for source→preview scroll sync).
    func byteToBlockIndex(_ byteOffset: Int) -> Int {
        document?.byteToBlockIndex(byteOffset) ?? 0
    }
    
    /// Block index to byte offset (for preview→source scroll sync).
    func blockIndexToByte(_ blockIndex: Int) -> Int {
        document?.blockIndexToByte(blockIndex) ?? 0
    }
}
