// EditorioCore — Viewport module
//
// Viewport queries combine the block-offset index with parsing and highlighting
// to serve exactly the content needed for the visible portion of the document.
// This is the primary Swift-facing API for rendering.

use crate::block_index::BlockEntry;
use crate::document::Document;
use crate::highlighter::{global_highlighter, HighlightSpan};
use crate::parser::{parse_events_for_range, MarkdownEvent};

/// A viewport query specifying what byte range is visible.
#[derive(Debug, Clone)]
pub struct ViewportQuery {
    /// Start byte of the visible area.
    pub start_byte: usize,
    /// End byte of the visible area.
    pub end_byte: usize,
    /// Overscan in bytes (extra content to pre-render above/below viewport).
    pub overscan: usize,
}

impl ViewportQuery {
    pub fn new(start: usize, end: usize) -> Self {
        Self {
            start_byte: start,
            end_byte: end,
            overscan: 4096, // 4 KB default overscan
        }
    }

    pub fn with_overscan(mut self, overscan: usize) -> Self {
        self.overscan = overscan;
        self
    }

    /// Returns the effective range including overscan.
    pub fn effective_range(&self, max_bytes: usize) -> (usize, usize) {
        let start = self.start_byte.saturating_sub(self.overscan);
        let end = (self.end_byte + self.overscan).min(max_bytes);
        (start, end)
    }
}

/// Result of a viewport source-mode query: text + highlight spans.
#[derive(Debug)]
pub struct SourceViewportResult {
    /// The text content for the visible range.
    pub text: String,
    /// Byte offset of this text within the full document.
    pub offset_in_document: usize,
    /// Highlight spans (byte offsets relative to `text`).
    pub highlights: Vec<HighlightSpan>,
    /// Total document byte length (for scroll calculations).
    pub total_bytes: usize,
    /// Total document line count.
    pub total_lines: usize,
}

/// Result of a viewport preview-mode query: blocks + events.
#[derive(Debug)]
pub struct PreviewViewportResult {
    /// The blocks visible in the viewport.
    pub blocks: Vec<PreviewBlock>,
    /// Total number of blocks in the document.
    pub total_blocks: usize,
    /// Index of the first block in this result within the full document.
    pub first_block_index: usize,
}

/// A single block ready for preview rendering.
#[derive(Debug)]
pub struct PreviewBlock {
    /// The block entry from the index.
    pub entry: BlockEntry,
    /// Parsed markdown events for this block.
    pub events: Vec<MarkdownEvent>,
    /// The raw source text of this block.
    pub source: String,
    /// Index of this block in the full document's block list.
    pub block_index: usize,
}

/// Queries the document for source-mode viewport content.
/// Returns only the text and highlights needed for the visible area.
pub fn query_source_viewport(doc: &Document, query: &ViewportQuery) -> SourceViewportResult {
    let total_bytes = doc.byte_len();
    let total_lines = doc.line_count();
    let (start, end) = query.effective_range(total_bytes);
    let start = doc.char_start(start);

    let text = doc.text_in_byte_range(start, end).unwrap_or_default();

    // Highlight the visible text
    // For source mode, we highlight as markdown
    let highlights = global_highlighter().highlight(&text, Some("markdown"));

    SourceViewportResult {
        text,
        offset_in_document: start,
        highlights,
        total_bytes,
        total_lines,
    }
}

/// Queries the document for source-mode viewport content with a specific language.
/// Used for code-fence highlighting.
pub fn query_source_viewport_with_language(
    doc: &Document,
    query: &ViewportQuery,
    language: &str,
) -> SourceViewportResult {
    let total_bytes = doc.byte_len();
    let total_lines = doc.line_count();
    let (start, end) = query.effective_range(total_bytes);
    let start = doc.char_start(start);

    let text = doc.text_in_byte_range(start, end).unwrap_or_default();
    let highlights = global_highlighter().highlight(&text, Some(language));

    SourceViewportResult {
        text,
        offset_in_document: start,
        highlights,
        total_bytes,
        total_lines,
    }
}

/// Queries the document for preview-mode viewport content.
/// Returns the blocks visible in the viewport with their parsed events.
pub fn query_preview_viewport(doc: &Document, query: &ViewportQuery) -> PreviewViewportResult {
    let total_bytes = doc.byte_len();
    let (start, end) = query.effective_range(total_bytes);

    let visible_blocks = doc.blocks_in_range(start, end);
    let total_blocks = doc.block_count();

    let mut blocks = Vec::with_capacity(visible_blocks.len());

    // Determine the first block index
    let first_block_index = if let Some(first) = visible_blocks.first() {
        // Find this block's index in the full list
        let guard = doc.block_index();
        guard
            .as_ref()
            .and_then(|g| g.as_ref())
            .and_then(|idx| idx.first_block_at_or_after(first.byte_offset))
            .unwrap_or(0)
    } else {
        0
    };

    for (i, entry) in visible_blocks.iter().enumerate() {
        // Extract the source text for this block
        let block_text = doc
            .text_in_byte_range(entry.byte_offset, entry.byte_offset + entry.byte_len)
            .unwrap_or_default();

        // Parse events for this block
        let events = parse_events_for_range(&block_text);

        blocks.push(PreviewBlock {
            entry: *entry,
            events,
            source: block_text,
            block_index: first_block_index + i,
        });
    }

    PreviewViewportResult {
        blocks,
        total_blocks,
        first_block_index,
    }
}

/// Maps a byte offset to a block index for scroll position synchronization.
pub fn byte_offset_to_block_index(doc: &Document, byte_offset: usize) -> usize {
    let guard = doc.block_index();
    match guard.as_ref().and_then(|g| g.as_ref()) {
        Some(index) => index
            .first_block_at_or_after(byte_offset)
            .unwrap_or(index.len().saturating_sub(1)),
        None => 0,
    }
}

/// Maps a block index to its byte offset for scroll position synchronization.
pub fn block_index_to_byte_offset(doc: &Document, block_idx: usize) -> usize {
    let guard = doc.block_index();
    match guard.as_ref().and_then(|g| g.as_ref()) {
        Some(index) => index.get(block_idx).map(|e| e.byte_offset).unwrap_or(0),
        None => 0,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;
    use tempfile::NamedTempFile;

    fn create_test_doc(content: &str) -> Document {
        let mut f = NamedTempFile::new().unwrap();
        f.write_all(content.as_bytes()).unwrap();
        f.flush().unwrap();
        let doc = Document::open(f.path()).unwrap();
        doc.build_block_index();
        // Keep the tempfile alive by leaking it (test only)
        std::mem::forget(f);
        doc
    }

    #[test]
    fn test_source_viewport_query() {
        let content = "# Title\n\nParagraph one.\n\n## Sub\n\nParagraph two.\n";
        let doc = create_test_doc(content);
        let query = ViewportQuery::new(0, content.len());
        let result = query_source_viewport(&doc, &query);

        assert_eq!(result.text, content);
        assert_eq!(result.total_bytes, content.len());
        assert!(!result.highlights.is_empty());
    }

    #[test]
    fn test_source_viewport_partial() {
        let content = "Line 1\nLine 2\nLine 3\nLine 4\nLine 5\n";
        let doc = create_test_doc(content);

        // Only request first 14 bytes (Line 1\nLine 2\n)
        let query = ViewportQuery::new(0, 14).with_overscan(0);
        let result = query_source_viewport(&doc, &query);

        assert_eq!(result.text, "Line 1\nLine 2\n");
        assert_eq!(result.offset_in_document, 0);
        assert_eq!(result.total_bytes, content.len());
    }

    #[test]
    fn test_preview_viewport_query() {
        let content = "# Title\n\nParagraph one.\n\n## Sub\n\nParagraph two.\n";
        let doc = create_test_doc(content);
        let query = ViewportQuery::new(0, content.len());
        let result = query_preview_viewport(&doc, &query);

        assert!(!result.blocks.is_empty());
        assert!(result.total_blocks > 0);
    }

    #[test]
    fn test_preview_viewport_partial() {
        let content = "# First\n\nParagraph one.\n\n# Second\n\nParagraph two.\n\n# Third\n\nParagraph three.\n";
        let doc = create_test_doc(content);

        // Only request the first part
        let query = ViewportQuery::new(0, 25).with_overscan(0);
        let result = query_preview_viewport(&doc, &query);

        // Should get only the blocks in the first 25 bytes
        assert!(result.blocks.len() < result.total_blocks);
    }

    #[test]
    fn test_byte_offset_to_block_index() {
        let content = "# A\n\nPara 1\n\n# B\n\nPara 2\n";
        let doc = create_test_doc(content);

        let idx = byte_offset_to_block_index(&doc, 0);
        assert_eq!(idx, 0); // First block

        let idx_end = byte_offset_to_block_index(&doc, content.len());
        assert!(idx_end > 0); // Later block
    }

    #[test]
    fn test_block_index_to_byte_offset() {
        let content = "# A\n\nPara 1\n\n# B\n\nPara 2\n";
        let doc = create_test_doc(content);

        let offset = block_index_to_byte_offset(&doc, 0);
        assert_eq!(offset, 0); // First block starts at 0
    }

    #[test]
    fn test_viewport_query_with_overscan() {
        let query = ViewportQuery::new(100, 200).with_overscan(50);
        let (start, end) = query.effective_range(1000);
        assert_eq!(start, 50);
        assert_eq!(end, 250);
    }

    #[test]
    fn test_viewport_query_clamped() {
        let query = ViewportQuery::new(0, 100).with_overscan(50);
        let (start, end) = query.effective_range(80);
        assert_eq!(start, 0); // Can't go below 0
        assert_eq!(end, 80); // Clamped to max
    }
}
