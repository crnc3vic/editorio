// EditorioCore — FFI module
//
// C-compatible FFI functions for Swift integration.
// This module is the ONLY place where `unsafe` is allowed for FFI purposes.
//
// Design principles:
// - Per-keystroke path is allocation-free (uses pre-allocated buffers)
// - All returned strings are caller-owned (must be freed via editorio_free_string)
// - Document handles are opaque u64 values
// - Error handling via nullable returns or status codes

use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::Path;

use crate::document::{self, DocumentHandle};
use crate::highlighter::global_highlighter;
use crate::tree;
use crate::viewport;

// ============================================================
// Document lifecycle
// ============================================================

/// Opens a document from a file path. Returns a handle (>0) on success, 0 on failure.
///
/// # Safety
/// `path` must be a valid null-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn editorio_open(path: *const c_char) -> u64 {
    if path.is_null() {
        return 0;
    }
    let c_str = unsafe { CStr::from_ptr(path) };
    let path_str = match c_str.to_str() {
        Ok(s) => s,
        Err(_) => return 0,
    };

    match document::open_document(Path::new(path_str)) {
        Ok(handle) => handle.0,
        Err(_) => 0,
    }
}

/// Closes a document and frees its resources. Returns 1 on success, 0 if not found.
#[no_mangle]
pub extern "C" fn editorio_close(handle: u64) -> u8 {
    if document::close_document(DocumentHandle(handle)) {
        1
    } else {
        0
    }
}

/// Builds the block-offset index for a document.
/// This should be called on a background thread after open.
#[no_mangle]
pub extern "C" fn editorio_build_block_index(handle: u64) {
    if let Some(doc) = document::get_document(DocumentHandle(handle)) {
        doc.build_block_index();
    }
}

// ============================================================
// Document properties
// ============================================================

/// Returns the total byte length of the document.
#[no_mangle]
pub extern "C" fn editorio_byte_len(handle: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.byte_len() as u64)
        .unwrap_or(0)
}

/// Returns the total line count.
#[no_mangle]
pub extern "C" fn editorio_line_count(handle: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.line_count() as u64)
        .unwrap_or(0)
}

/// Returns the total character count.
#[no_mangle]
pub extern "C" fn editorio_char_count(handle: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.char_count() as u64)
        .unwrap_or(0)
}

/// Returns the total number of blocks (0 if index not built yet).
#[no_mangle]
pub extern "C" fn editorio_block_count(handle: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.block_count() as u64)
        .unwrap_or(0)
}

/// Returns whether the document has unsaved changes.
#[no_mangle]
pub extern "C" fn editorio_is_dirty(handle: u64) -> u8 {
    document::get_document(DocumentHandle(handle))
        .map(|d| if d.is_dirty() { 1u8 } else { 0u8 })
        .unwrap_or(0)
}

// ============================================================
// Text extraction (viewport-scoped — never full document)
// ============================================================

/// Extracts text for the given byte range. Returns a newly allocated C string.
/// Caller must free with `editorio_free_string`.
///
/// # Safety
/// The returned pointer must be freed by the caller via `editorio_free_string`.
#[no_mangle]
pub extern "C" fn editorio_text_in_byte_range(handle: u64, start: u64, end: u64) -> *mut c_char {
    let doc = match document::get_document(DocumentHandle(handle)) {
        Some(d) => d,
        None => return std::ptr::null_mut(),
    };

    match doc.text_in_byte_range(start as usize, end as usize) {
        Ok(text) => match CString::new(text) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        },
        Err(_) => std::ptr::null_mut(),
    }
}

/// Extracts text for the given line range (0-based, half-open).
/// Caller must free with `editorio_free_string`.
#[no_mangle]
pub extern "C" fn editorio_text_in_line_range(
    handle: u64,
    start_line: u64,
    end_line: u64,
) -> *mut c_char {
    let doc = match document::get_document(DocumentHandle(handle)) {
        Some(d) => d,
        None => return std::ptr::null_mut(),
    };

    match doc.text_in_line_range(start_line as usize, end_line as usize) {
        Ok(text) => match CString::new(text) {
            Ok(c) => c.into_raw(),
            Err(_) => std::ptr::null_mut(),
        },
        Err(_) => std::ptr::null_mut(),
    }
}

/// Frees a string previously returned by editorio_text_* functions.
///
/// # Safety
/// `ptr` must be a pointer previously returned by a editorio function,
/// or null (in which case this is a no-op).
#[no_mangle]
pub unsafe extern "C" fn editorio_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        let _ = unsafe { CString::from_raw(ptr) };
    }
}

// ============================================================
// Editing
// ============================================================

/// Applies an edit to the document. Returns 1 on success, 0 on failure.
///
/// # Safety
/// `new_text` must be a valid null-terminated UTF-8 C string.
#[no_mangle]
pub unsafe extern "C" fn editorio_edit(
    handle: u64,
    byte_start: u64,
    byte_end: u64,
    new_text: *const c_char,
) -> u8 {
    let doc = match document::get_document(DocumentHandle(handle)) {
        Some(d) => d,
        None => return 0,
    };

    let text = if new_text.is_null() {
        ""
    } else {
        match unsafe { CStr::from_ptr(new_text) }.to_str() {
            Ok(s) => s,
            Err(_) => return 0,
        }
    };

    match doc.edit(byte_start as usize, byte_end as usize, text) {
        Ok(()) => 1,
        Err(_) => 0,
    }
}

// ============================================================
// Line/byte conversions
// ============================================================

/// Converts a line number to byte offset.
#[no_mangle]
pub extern "C" fn editorio_line_to_byte(handle: u64, line: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.line_to_byte(line as usize) as u64)
        .unwrap_or(0)
}

/// Converts a byte offset to line number.
#[no_mangle]
pub extern "C" fn editorio_byte_to_line(handle: u64, byte_offset: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| d.byte_to_line(byte_offset as usize) as u64)
        .unwrap_or(0)
}

// ============================================================
// Highlighting (viewport-scoped)
// ============================================================

/// A single highlight span for FFI transfer.
#[repr(C)]
pub struct FFIHighlightSpan {
    pub byte_start: u64,
    pub byte_end: u64,
    pub kind: u8,
}

/// Result buffer for highlight queries.
#[repr(C)]
pub struct FFIHighlightResult {
    pub spans: *mut FFIHighlightSpan,
    pub count: u64,
}

/// Requests highlights for the given byte range.
/// Returns a buffer of spans that must be freed with `editorio_free_highlights`.
///
/// # Safety
/// `language` may be null (defaults to "markdown").
/// The returned `FFIHighlightResult.spans` must be freed via `editorio_free_highlights`.
#[no_mangle]
pub unsafe extern "C" fn editorio_highlights(
    handle: u64,
    byte_start: u64,
    byte_end: u64,
    language: *const c_char,
) -> FFIHighlightResult {
    let empty = FFIHighlightResult {
        spans: std::ptr::null_mut(),
        count: 0,
    };

    let doc = match document::get_document(DocumentHandle(handle)) {
        Some(d) => d,
        None => return empty,
    };

    let lang = if language.is_null() {
        None
    } else {
        unsafe { CStr::from_ptr(language) }.to_str().ok()
    };

    // Get the text for the range
    let text = match doc.text_in_byte_range(byte_start as usize, byte_end as usize) {
        Ok(t) => t,
        Err(_) => return empty,
    };

    let spans = global_highlighter().highlight(&text, lang);

    if spans.is_empty() {
        return empty;
    }

    // Convert to FFI spans
    let mut ffi_spans: Vec<FFIHighlightSpan> = spans
        .iter()
        .map(|s| FFIHighlightSpan {
            byte_start: (s.byte_start as u64) + byte_start,
            byte_end: (s.byte_end as u64) + byte_start,
            kind: s.kind as u8,
        })
        .collect();

    let count = ffi_spans.len() as u64;
    let ptr = ffi_spans.as_mut_ptr();
    std::mem::forget(ffi_spans); // Transfer ownership to caller

    FFIHighlightResult { spans: ptr, count }
}

/// Frees a highlight result buffer.
///
/// # Safety
/// `result.spans` must be a pointer previously returned by `editorio_highlights`,
/// or null.
#[no_mangle]
pub unsafe extern "C" fn editorio_free_highlights(result: FFIHighlightResult) {
    if !result.spans.is_null() && result.count > 0 {
        let _ = unsafe {
            Vec::from_raw_parts(result.spans, result.count as usize, result.count as usize)
        };
    }
}

// ============================================================
// Block index queries
// ============================================================

/// A single block entry for FFI transfer.
#[repr(C)]
pub struct FFIBlockEntry {
    pub byte_offset: u64,
    pub byte_len: u64,
    pub kind: u8,
}

/// Result buffer for block queries.
#[repr(C)]
pub struct FFIBlockResult {
    pub entries: *mut FFIBlockEntry,
    pub count: u64,
}

/// Returns blocks in the given byte range.
/// Must be freed with `editorio_free_blocks`.
#[no_mangle]
pub extern "C" fn editorio_blocks_in_range(handle: u64, start: u64, end: u64) -> FFIBlockResult {
    let empty = FFIBlockResult {
        entries: std::ptr::null_mut(),
        count: 0,
    };

    let doc = match document::get_document(DocumentHandle(handle)) {
        Some(d) => d,
        None => return empty,
    };

    let blocks = doc.blocks_in_range(start as usize, end as usize);
    if blocks.is_empty() {
        return empty;
    }

    let mut ffi_entries: Vec<FFIBlockEntry> = blocks
        .iter()
        .map(|b| FFIBlockEntry {
            byte_offset: b.byte_offset as u64,
            byte_len: b.byte_len as u64,
            kind: b.kind as u8,
        })
        .collect();

    let count = ffi_entries.len() as u64;
    let ptr = ffi_entries.as_mut_ptr();
    std::mem::forget(ffi_entries);

    FFIBlockResult {
        entries: ptr,
        count,
    }
}

/// Frees a block result buffer.
///
/// # Safety
/// `result.entries` must be a pointer previously returned by `editorio_blocks_in_range`,
/// or null.
#[no_mangle]
pub unsafe extern "C" fn editorio_free_blocks(result: FFIBlockResult) {
    if !result.entries.is_null() && result.count > 0 {
        let _ = unsafe {
            Vec::from_raw_parts(result.entries, result.count as usize, result.count as usize)
        };
    }
}

// ============================================================
// Scroll position translation
// ============================================================

/// Converts a byte offset to a block index (for source→preview scroll sync).
#[no_mangle]
pub extern "C" fn editorio_byte_to_block_index(handle: u64, byte_offset: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| viewport::byte_offset_to_block_index(&d, byte_offset as usize) as u64)
        .unwrap_or(0)
}

/// Converts a block index to a byte offset (for preview→source scroll sync).
#[no_mangle]
pub extern "C" fn editorio_block_index_to_byte(handle: u64, block_index: u64) -> u64 {
    document::get_document(DocumentHandle(handle))
        .map(|d| viewport::block_index_to_byte_offset(&d, block_index as usize) as u64)
        .unwrap_or(0)
}

// ============================================================
// Tree parsing (full-document AST)
// ============================================================

/// FFI-safe blob carrying a serialized markdown AST tree.
/// The layout of `bytes` is documented in `tree.rs`.
#[repr(C)]
pub struct FFITreeBlob {
    pub bytes: *mut u8,
    pub len: u64,
    /// Capacity is needed by the Rust allocator on the free side; opaque to
    /// the Swift consumer.
    pub capacity: u64,
}

/// Parses a UTF-8 markdown source string into a serialized AST blob.
///
/// On success the returned blob has `bytes != NULL` and `len > 0`. The
/// caller MUST call `editorio_free_tree` exactly once. On failure (NULL
/// input or invalid UTF-8) all three fields are zero / null.
///
/// # Safety
/// `source` must be a valid null-terminated UTF-8 C string, or NULL.
#[no_mangle]
pub unsafe extern "C" fn editorio_parse_tree(source: *const c_char) -> FFITreeBlob {
    if source.is_null() {
        return FFITreeBlob {
            bytes: std::ptr::null_mut(),
            len: 0,
            capacity: 0,
        };
    }
    let c_str = unsafe { CStr::from_ptr(source) };
    let s = match c_str.to_str() {
        Ok(s) => s,
        Err(_) => {
            return FFITreeBlob {
                bytes: std::ptr::null_mut(),
                len: 0,
                capacity: 0,
            }
        }
    };

    let mut buf = tree::parse_and_serialize(s);
    let len = buf.len() as u64;
    let capacity = buf.capacity() as u64;
    let ptr = buf.as_mut_ptr();
    std::mem::forget(buf);
    FFITreeBlob {
        bytes: ptr,
        len,
        capacity,
    }
}

/// Frees a tree blob previously returned by `editorio_parse_tree`.
/// Calling this on a zero-initialized blob (NULL bytes) is a no-op and safe.
///
/// # Safety
/// The blob's `bytes` / `len` / `capacity` MUST originate from a single
/// `editorio_parse_tree` call; do not split the buffer or reuse it.
#[no_mangle]
pub unsafe extern "C" fn editorio_free_tree(blob: FFITreeBlob) {
    if blob.bytes.is_null() || blob.len == 0 {
        return;
    }
    // Reconstitute the Vec so its allocator drop runs correctly.
    let _ = unsafe { Vec::from_raw_parts(blob.bytes, blob.len as usize, blob.capacity as usize) };
}

/// Returns the on-disk binary tree format version that this Rust build
/// produces. The Swift deserializer must reject blobs that don't match.
#[no_mangle]
pub extern "C" fn editorio_tree_format_version() -> u32 {
    tree::TREE_FORMAT_VERSION
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::ffi::CString;
    use std::io::Write;
    use tempfile::NamedTempFile;

    fn create_temp_file(content: &str) -> NamedTempFile {
        let mut f = NamedTempFile::new().unwrap();
        f.write_all(content.as_bytes()).unwrap();
        f.flush().unwrap();
        f
    }

    #[test]
    fn test_ffi_open_close() {
        let content = "# Test\n\nHello world.\n";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);

        assert_eq!(editorio_byte_len(handle), content.len() as u64);
        assert_eq!(editorio_close(handle), 1);
        assert_eq!(editorio_close(handle), 0); // Already closed
    }

    #[test]
    fn test_ffi_open_null_path() {
        let handle = unsafe { editorio_open(std::ptr::null()) };
        assert_eq!(handle, 0);
    }

    #[test]
    fn test_ffi_text_extraction() {
        let content = "Hello, World!";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);

        let text_ptr = editorio_text_in_byte_range(handle, 0, 5);
        assert!(!text_ptr.is_null());

        let text = unsafe { CStr::from_ptr(text_ptr) }.to_str().unwrap();
        assert_eq!(text, "Hello");

        unsafe { editorio_free_string(text_ptr) };
        editorio_close(handle);
    }

    #[test]
    fn test_ffi_edit() {
        let content = "Hello World";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);
        assert_eq!(editorio_is_dirty(handle), 0);

        let new_text = CString::new("Rust").unwrap();
        let result = unsafe { editorio_edit(handle, 6, 11, new_text.as_ptr()) };
        assert_eq!(result, 1);
        assert_eq!(editorio_is_dirty(handle), 1);

        let text_ptr = editorio_text_in_byte_range(handle, 0, editorio_byte_len(handle));
        let text = unsafe { CStr::from_ptr(text_ptr) }.to_str().unwrap();
        assert_eq!(text, "Hello Rust");

        unsafe { editorio_free_string(text_ptr) };
        editorio_close(handle);
    }

    #[test]
    fn test_ffi_highlights() {
        let content = "# Title\n\nSome text.\n";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);

        let result =
            unsafe { editorio_highlights(handle, 0, content.len() as u64, std::ptr::null()) };
        assert!(result.count > 0);

        unsafe { editorio_free_highlights(result) };
        editorio_close(handle);
    }

    #[test]
    fn test_ffi_block_index() {
        let content = "# Title\n\nParagraph.\n\n## Sub\n";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);

        // Before building index
        assert_eq!(editorio_block_count(handle), 0);

        // Build index
        editorio_build_block_index(handle);
        assert!(editorio_block_count(handle) > 0);

        // Query blocks
        let result = editorio_blocks_in_range(handle, 0, content.len() as u64);
        assert!(result.count > 0);

        unsafe { editorio_free_blocks(result) };
        editorio_close(handle);
    }

    #[test]
    fn test_ffi_line_conversions() {
        let content = "Line 0\nLine 1\nLine 2\n";
        let f = create_temp_file(content);
        let path = CString::new(f.path().to_str().unwrap()).unwrap();

        let handle = unsafe { editorio_open(path.as_ptr()) };
        assert_ne!(handle, 0);

        assert_eq!(editorio_line_to_byte(handle, 0), 0);
        assert_eq!(editorio_line_to_byte(handle, 1), 7);
        assert_eq!(editorio_byte_to_line(handle, 7), 1);

        editorio_close(handle);
    }

    // ---------------------------------------------------------------
    // Tree-parse FFI tests
    // ---------------------------------------------------------------

    #[test]
    fn test_parse_tree_round_trip() {
        let src = CString::new("# h1\n\nhello *world*\n").unwrap();
        let blob = unsafe { editorio_parse_tree(src.as_ptr()) };
        assert!(!blob.bytes.is_null());
        assert!(blob.len > 8);

        // Header sanity: version, payload_len.
        let header_slice = unsafe { std::slice::from_raw_parts(blob.bytes, 8) };
        let version = u32::from_le_bytes(header_slice[0..4].try_into().unwrap());
        assert_eq!(version, tree::TREE_FORMAT_VERSION);
        let payload_len = u32::from_le_bytes(header_slice[4..8].try_into().unwrap()) as usize;
        assert_eq!(payload_len, blob.len as usize - 8);

        unsafe { editorio_free_tree(blob) };
    }

    #[test]
    fn test_parse_tree_empty_input() {
        let src = CString::new("").unwrap();
        let blob = unsafe { editorio_parse_tree(src.as_ptr()) };
        assert!(!blob.bytes.is_null());
        unsafe { editorio_free_tree(blob) };
    }

    #[test]
    fn test_parse_tree_null_input() {
        let blob = unsafe { editorio_parse_tree(std::ptr::null()) };
        assert!(blob.bytes.is_null());
        assert_eq!(blob.len, 0);
        unsafe { editorio_free_tree(blob) };
    }
}
