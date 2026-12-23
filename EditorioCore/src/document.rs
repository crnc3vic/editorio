// EditorioCore — Document module
//
// The Document is the central handle for an opened file. It owns:
// - The mmap'd file (via MmapStorage)
// - The editable rope (via ropey::Rope)
// - The block-offset index
// - State for incremental highlighting
//
// Documents are identified by opaque handles on the FFI boundary.

use ropey::Rope;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, RwLock};

use crate::block_index::{BlockEntry, BlockIndex};
use crate::storage::MmapStorage;

/// Opaque handle for a document, used across the FFI boundary.
/// Monotonically increasing, never reused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(transparent)]
pub struct DocumentHandle(pub u64);

static NEXT_HANDLE: AtomicU64 = AtomicU64::new(1);

impl DocumentHandle {
    fn next() -> Self {
        Self(NEXT_HANDLE.fetch_add(1, Ordering::Relaxed))
    }
}

/// Represents an open document with mmap storage, rope buffer, and block index.
pub struct Document {
    /// The opaque handle for FFI reference.
    pub handle: DocumentHandle,
    /// Path to the source file.
    pub path: PathBuf,
    /// Memory-mapped file storage (read-only reference baseline).
    storage: MmapStorage,
    /// Editable rope text buffer. Initialized from the mmap'd content
    /// without copying the entire file into a single contiguous String.
    rope: RwLock<Rope>,
    /// Block-offset index. Built once on open, rebuilt on structural edits.
    block_index: RwLock<Option<BlockIndex>>,
    /// Whether the document has unsaved edits (rope differs from mmap).
    dirty: RwLock<bool>,
}

/// Error type for document operations.
#[derive(Debug)]
pub enum DocumentError {
    IoError(std::io::Error),
    Utf8Error(String),
    InvalidRange,
    HandleNotFound,
}

impl From<std::io::Error> for DocumentError {
    fn from(e: std::io::Error) -> Self {
        DocumentError::IoError(e)
    }
}

impl std::fmt::Display for DocumentError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            DocumentError::IoError(e) => write!(f, "IO error: {}", e),
            DocumentError::Utf8Error(msg) => write!(f, "UTF-8 error: {}", msg),
            DocumentError::InvalidRange => write!(f, "Invalid range"),
            DocumentError::HandleNotFound => write!(f, "Document handle not found"),
        }
    }
}

impl Document {
    /// Opens a document from a file path.
    ///
    /// This is designed to be fast:
    /// 1. Memory-maps the file (O(1), no physical read)
    /// 2. Builds a rope by streaming chunks from the mapped data
    ///    (avoids constructing a single huge String)
    /// 3. Block index building can be deferred to a background task
    pub fn open(path: &Path) -> Result<Self, DocumentError> {
        let storage = MmapStorage::open(path)?;
        let bytes = storage.as_bytes();

        // Validate UTF-8 (or handle gracefully)
        // We build the rope by feeding chunks, not by creating one giant String
        let rope = Self::build_rope_from_bytes(bytes)?;

        let handle = DocumentHandle::next();

        Ok(Self {
            handle,
            path: path.to_path_buf(),
            storage,
            rope: RwLock::new(rope),
            block_index: RwLock::new(None),
            dirty: RwLock::new(false),
        })
    }

    /// Builds a Rope from raw bytes by streaming UTF-8 validated chunks.
    /// This avoids creating a single contiguous String of the full file.
    ///
    /// For files that are valid UTF-8, this is efficient because Rope
    /// accepts &str slices and builds its internal tree structure directly.
    fn build_rope_from_bytes(bytes: &[u8]) -> Result<Rope, DocumentError> {
        if bytes.is_empty() {
            return Ok(Rope::new());
        }

        // Validate the entire content is UTF-8
        // For large files, we validate in chunks to provide better error messages
        let text = std::str::from_utf8(bytes).map_err(|e| {
            DocumentError::Utf8Error(format!(
                "Invalid UTF-8 at byte offset {}: {}",
                e.valid_up_to(),
                e
            ))
        })?;

        // Rope::from_str is efficient — it builds the B-tree structure
        // directly from the input without unnecessary copies
        Ok(Rope::from_str(text))
    }

    /// Builds the block-offset index. Call this on a background thread after open.
    /// The index enables viewport-scoped block queries.
    pub fn build_block_index(&self) {
        let rope = self.rope.read().unwrap();
        // We need the full text for pulldown-cmark. For very large files,
        // this creates a temporary String — but only once on open (background thread).
        // The rope's internal structure doesn't allow direct &str access to the full content.
        let text: String = rope.chunks().collect();
        let index = BlockIndex::build(&text);
        *self.block_index.write().unwrap() = Some(index);
    }

    /// Returns the total byte length of the document.
    #[inline]
    pub fn byte_len(&self) -> usize {
        let rope = self.rope.read().unwrap();
        rope.len_bytes()
    }

    /// Returns the total number of lines.
    #[inline]
    pub fn line_count(&self) -> usize {
        let rope = self.rope.read().unwrap();
        rope.len_lines()
    }

    /// Returns the total number of characters (Unicode scalar values).
    #[inline]
    pub fn char_count(&self) -> usize {
        let rope = self.rope.read().unwrap();
        rope.len_chars()
    }

    /// Extracts text for the given byte range. Only the requested range
    /// is materialized as a String — never the full document.
    pub fn text_in_byte_range(&self, start: usize, end: usize) -> Result<String, DocumentError> {
        let rope = self.rope.read().unwrap();
        let len = rope.len_bytes();
        let s = start.min(len);
        let e = end.min(len);
        if s > e {
            return Err(DocumentError::InvalidRange);
        }

        let start_char = rope.byte_to_char(s);
        let end_char = rope.byte_to_char(e);
        Ok(rope.slice(start_char..end_char).to_string())
    }

    /// The start of the character that holds this byte: `text_in_byte_range` begins there.
    pub fn char_start(&self, byte_offset: usize) -> usize {
        let rope = self.rope.read().unwrap();
        rope.char_to_byte(rope.byte_to_char(byte_offset.min(rope.len_bytes())))
    }

    /// Extracts text for the given line range (0-based, half-open).
    pub fn text_in_line_range(
        &self,
        start_line: usize,
        end_line: usize,
    ) -> Result<String, DocumentError> {
        let rope = self.rope.read().unwrap();
        let total_lines = rope.len_lines();
        let s = start_line.min(total_lines);
        let e = end_line.min(total_lines);
        if s > e {
            return Err(DocumentError::InvalidRange);
        }

        let start_char = rope.line_to_char(s);
        let end_char = if e >= total_lines {
            rope.len_chars()
        } else {
            rope.line_to_char(e)
        };
        Ok(rope.slice(start_char..end_char).to_string())
    }

    /// Returns the byte offset for a given line number (0-based).
    pub fn line_to_byte(&self, line: usize) -> usize {
        let rope = self.rope.read().unwrap();
        let line = line.min(rope.len_lines().saturating_sub(1));
        let char_idx = rope.line_to_char(line);
        rope.char_to_byte(char_idx)
    }

    /// Returns the line number for a given byte offset.
    pub fn byte_to_line(&self, byte_offset: usize) -> usize {
        let rope = self.rope.read().unwrap();
        let byte_offset = byte_offset.min(rope.len_bytes());
        let char_idx = rope.byte_to_char(byte_offset);
        rope.char_to_line(char_idx)
    }

    /// Applies an edit to the rope. Returns the byte range that was affected.
    /// This is O(log n) in document size.
    pub fn edit(
        &self,
        byte_start: usize,
        byte_end: usize,
        new_text: &str,
    ) -> Result<(), DocumentError> {
        let mut rope = self.rope.write().unwrap();
        let len = rope.len_bytes();
        let s = byte_start.min(len);
        let e = byte_end.min(len);

        let start_char = rope.byte_to_char(s);
        let end_char = rope.byte_to_char(e);

        // Remove the old range
        if start_char < end_char {
            rope.remove(start_char..end_char);
        }

        // Insert new text
        if !new_text.is_empty() {
            rope.insert(start_char, new_text);
        }

        *self.dirty.write().unwrap() = true;
        Ok(())
    }

    /// Returns whether the document has unsaved changes.
    pub fn is_dirty(&self) -> bool {
        *self.dirty.read().unwrap()
    }

    /// Returns a reference to the block index, if built.
    pub fn block_index(&self) -> Option<std::sync::RwLockReadGuard<'_, Option<BlockIndex>>> {
        let guard = self.block_index.read().unwrap();
        if guard.is_some() {
            Some(guard)
        } else {
            None
        }
    }

    /// Returns block entries for the given byte range.
    pub fn blocks_in_range(&self, start: usize, end: usize) -> Vec<BlockEntry> {
        let guard = self.block_index.read().unwrap();
        match guard.as_ref() {
            Some(index) => index.blocks_in_range(start, end).to_vec(),
            None => Vec::new(),
        }
    }

    /// Returns the total number of blocks (0 if index not built yet).
    pub fn block_count(&self) -> usize {
        let guard = self.block_index.read().unwrap();
        match guard.as_ref() {
            Some(index) => index.len(),
            None => 0,
        }
    }

    /// Returns the mmap'd file size (original, before edits).
    pub fn original_file_size(&self) -> usize {
        self.storage.file_size()
    }

    /// Provides read access to the rope for iteration.
    /// Used by the highlighter to get text chunks without full materialization.
    pub fn with_rope<F, R>(&self, f: F) -> R
    where
        F: FnOnce(&Rope) -> R,
    {
        let rope = self.rope.read().unwrap();
        f(&rope)
    }
}

// Document registry — manages all open documents
use std::collections::HashMap;
use std::sync::Mutex;

lazy_static::lazy_static! {
    static ref DOCUMENTS: Mutex<HashMap<u64, Arc<Document>>> = Mutex::new(HashMap::new());
}

/// Opens a document and registers it. Returns the handle.
pub fn open_document(path: &Path) -> Result<DocumentHandle, DocumentError> {
    let doc = Document::open(path)?;
    let handle = doc.handle;
    let arc = Arc::new(doc);
    DOCUMENTS.lock().unwrap().insert(handle.0, arc);
    Ok(handle)
}

/// Retrieves a document by handle.
pub fn get_document(handle: DocumentHandle) -> Option<Arc<Document>> {
    DOCUMENTS.lock().unwrap().get(&handle.0).cloned()
}

/// Closes a document and removes it from the registry.
pub fn close_document(handle: DocumentHandle) -> bool {
    DOCUMENTS.lock().unwrap().remove(&handle.0).is_some()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tempfile::NamedTempFile;

    fn create_temp_md(content: &str) -> NamedTempFile {
        let mut f = NamedTempFile::new().unwrap();
        f.write_all(content.as_bytes()).unwrap();
        f.flush().unwrap();
        f
    }

    #[test]
    fn test_open_document() {
        let content = "# Hello\n\nWorld\n";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();
        assert_eq!(doc.byte_len(), content.len());
        assert_eq!(doc.line_count(), 4); // includes trailing newline
    }

    #[test]
    fn test_empty_document() {
        let f = create_temp_md("");
        let doc = Document::open(f.path()).unwrap();
        assert_eq!(doc.byte_len(), 0);
        assert_eq!(doc.line_count(), 1); // rope always has at least 1 line
    }

    #[test]
    fn test_text_in_byte_range() {
        let content = "Hello, World!";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();
        let text = doc.text_in_byte_range(0, 5).unwrap();
        assert_eq!(text, "Hello");
    }

    #[test]
    fn test_text_in_line_range() {
        let content = "Line 0\nLine 1\nLine 2\n";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();
        let text = doc.text_in_line_range(1, 2).unwrap();
        assert_eq!(text, "Line 1\n");
    }

    #[test]
    fn test_edit() {
        let content = "Hello World";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();
        assert!(!doc.is_dirty());

        // Replace "World" with "Rust"
        doc.edit(6, 11, "Rust").unwrap();
        assert!(doc.is_dirty());

        let text = doc.text_in_byte_range(0, doc.byte_len()).unwrap();
        assert_eq!(text, "Hello Rust");
    }

    #[test]
    fn test_insert() {
        let content = "HelloWorld";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();

        // Insert " " between Hello and World
        doc.edit(5, 5, " ").unwrap();
        let text = doc.text_in_byte_range(0, doc.byte_len()).unwrap();
        assert_eq!(text, "Hello World");
    }

    #[test]
    fn test_delete() {
        let content = "Hello World";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();

        // Delete " World"
        doc.edit(5, 11, "").unwrap();
        let text = doc.text_in_byte_range(0, doc.byte_len()).unwrap();
        assert_eq!(text, "Hello");
    }

    #[test]
    fn test_line_byte_conversions() {
        let content = "Line 0\nLine 1\nLine 2\n";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();

        assert_eq!(doc.line_to_byte(0), 0);
        assert_eq!(doc.line_to_byte(1), 7); // "Line 0\n" = 7 bytes
        assert_eq!(doc.line_to_byte(2), 14); // "Line 0\nLine 1\n" = 14 bytes

        assert_eq!(doc.byte_to_line(0), 0);
        assert_eq!(doc.byte_to_line(7), 1);
        assert_eq!(doc.byte_to_line(14), 2);
    }

    #[test]
    fn test_build_block_index() {
        let content = "# Title\n\nParagraph one.\n\n## Sub\n\nParagraph two.\n";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();

        assert_eq!(doc.block_count(), 0); // Not built yet
        doc.build_block_index();
        assert!(doc.block_count() > 0);

        let blocks = doc.blocks_in_range(0, content.len());
        assert!(!blocks.is_empty());
    }

    #[test]
    fn test_unicode_document() {
        let content = "# 你好世界\n\nこんにちは 🌍\n\nÜnicode text.\n";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();
        assert_eq!(doc.byte_len(), content.len());

        // Extract first line
        let first_line = doc.text_in_line_range(0, 1).unwrap();
        assert!(first_line.contains("你好世界"));
    }

    #[test]
    fn test_document_registry() {
        let content = "# Test\n";
        let f = create_temp_md(content);
        let handle = open_document(f.path()).unwrap();

        let doc = get_document(handle).unwrap();
        assert_eq!(doc.byte_len(), content.len());

        assert!(close_document(handle));
        assert!(get_document(handle).is_none());
    }

    #[test]
    fn test_invalid_utf8() {
        let mut f = NamedTempFile::new().unwrap();
        f.write_all(&[0xFF, 0xFE, 0x80, 0x81]).unwrap();
        f.flush().unwrap();
        let result = Document::open(f.path());
        assert!(result.is_err());
    }

    #[test]
    fn test_clamped_ranges() {
        let content = "Short";
        let f = create_temp_md(content);
        let doc = Document::open(f.path()).unwrap();

        // Request beyond document end — should clamp
        let text = doc.text_in_byte_range(0, 1000).unwrap();
        assert_eq!(text, "Short");

        let text = doc.text_in_line_range(0, 1000).unwrap();
        assert_eq!(text, "Short");
    }
}
