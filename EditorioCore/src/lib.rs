// EditorioCore — High-performance Rust engine for Editorio
//
// Architecture:
// - mmap-backed document storage (O(1) open)
// - ropey::Rope for editable text buffer (O(log n) edits)
// - pulldown-cmark for pull/event markdown parsing (viewport-scoped)
// - regex-based syntax highlighting (viewport-scoped, to be upgraded to tree-sitter)
// - Block-offset index for O(1) block lookup by byte position
//
// Safety:
// - No unsafe outside ffi module and mmap wrapper
// - All FFI functions are documented with their safety invariants
// - Per-keystroke path is allocation-free across FFI boundary

pub mod block_index;
pub mod document;
pub mod ffi;
pub mod highlighter;
pub mod line_ends;
mod md_fences;
pub mod parser;
pub mod plugins;
pub mod storage;
pub mod tree;
pub mod viewport;

// Re-exports for the public API
pub use block_index::{BlockEntry, BlockIndex};
pub use document::{Document, DocumentHandle};
pub use highlighter::{HighlightKind, HighlightSpan, Highlighter};
pub use parser::{parse_events_for_range, BlockKind, MarkdownEvent};
pub use storage::MmapStorage;
pub use tree::{parse_and_serialize, TREE_FORMAT_VERSION};
pub use viewport::ViewportQuery;
