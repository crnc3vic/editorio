// EditorioCore — Block Index module
//
// A sorted index of markdown block boundaries (paragraph, heading, code fence,
// list item, blockquote, table, html block, thematic break). Built by a single
// linear scan using pulldown-cmark's event stream.
//
// The index enables O(1) lookup of which blocks are visible in a given byte range,
// which is the foundation for viewport-scoped parsing and rendering.

use crate::line_ends::cr_as_lf;
use pulldown_cmark::{Event, Options, Parser, Tag, TagEnd};

/// The kind of markdown block element.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
#[repr(u8)]
pub enum BlockKind {
    Paragraph = 0,
    Heading1 = 1,
    Heading2 = 2,
    Heading3 = 3,
    Heading4 = 4,
    Heading5 = 5,
    Heading6 = 6,
    CodeBlock = 7,
    BlockQuote = 8,
    ListItem = 9,
    Table = 10,
    HtmlBlock = 11,
    ThematicBreak = 12,
    FootnoteDefinition = 13,
}

/// A single entry in the block-offset index.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct BlockEntry {
    /// Byte offset of the block start in the source text.
    pub byte_offset: usize,
    /// Byte length of the block.
    pub byte_len: usize,
    /// Kind of block element.
    pub kind: BlockKind,
}

/// The block-offset index: a sorted Vec of block entries covering
/// the entire document. Used for viewport-scoped operations.
pub struct BlockIndex {
    entries: Vec<BlockEntry>,
}

impl BlockIndex {
    /// Builds the block-offset index by scanning the source text with pulldown-cmark.
    /// This is a single linear pass — O(n) in document size.
    ///
    /// For the canonical ~15MB fixture, this should complete in well under 1 second
    /// on Apple Silicon.
    pub fn build(source: &str) -> Self {
        let options = Options::ENABLE_GFM
            | Options::ENABLE_TABLES
            | Options::ENABLE_FOOTNOTES
            | Options::ENABLE_STRIKETHROUGH
            | Options::ENABLE_TASKLISTS;

        let source = cr_as_lf(source);
        let parser = Parser::new_ext(&source, options);
        let mut entries = Vec::with_capacity(source.len() / 100); // ~100 bytes per block estimate
        let mut block_stack: Vec<(BlockKind, usize)> = Vec::with_capacity(16);

        for (event, range) in parser.into_offset_iter() {
            match event {
                Event::Start(tag) => {
                    let kind = match &tag {
                        Tag::Paragraph => Some(BlockKind::Paragraph),
                        Tag::Heading { level, .. } => Some(match *level {
                            pulldown_cmark::HeadingLevel::H1 => BlockKind::Heading1,
                            pulldown_cmark::HeadingLevel::H2 => BlockKind::Heading2,
                            pulldown_cmark::HeadingLevel::H3 => BlockKind::Heading3,
                            pulldown_cmark::HeadingLevel::H4 => BlockKind::Heading4,
                            pulldown_cmark::HeadingLevel::H5 => BlockKind::Heading5,
                            pulldown_cmark::HeadingLevel::H6 => BlockKind::Heading6,
                        }),
                        Tag::CodeBlock(_) => Some(BlockKind::CodeBlock),
                        Tag::BlockQuote(_) => Some(BlockKind::BlockQuote),
                        Tag::Item => Some(BlockKind::ListItem),
                        Tag::Table(_) => Some(BlockKind::Table),
                        Tag::HtmlBlock => Some(BlockKind::HtmlBlock),
                        Tag::FootnoteDefinition(_) => Some(BlockKind::FootnoteDefinition),
                        _ => None,
                    };
                    if let Some(k) = kind {
                        block_stack.push((k, range.start));
                    }
                }
                Event::End(tag_end) => {
                    let is_block = matches!(
                        tag_end,
                        TagEnd::Paragraph
                            | TagEnd::Heading(_)
                            | TagEnd::CodeBlock
                            | TagEnd::BlockQuote(_)
                            | TagEnd::Item
                            | TagEnd::Table
                            | TagEnd::HtmlBlock
                            | TagEnd::FootnoteDefinition
                    );
                    if is_block {
                        if let Some((kind, start)) = block_stack.pop() {
                            entries.push(BlockEntry {
                                byte_offset: start,
                                byte_len: range.end.saturating_sub(start),
                                kind,
                            });
                        }
                    }
                }
                Event::Rule => {
                    entries.push(BlockEntry {
                        byte_offset: range.start,
                        byte_len: range.end.saturating_sub(range.start),
                        kind: BlockKind::ThematicBreak,
                    });
                }
                _ => {}
            }
        }

        // Sort by byte_offset for binary search
        entries.sort_unstable_by_key(|e| e.byte_offset);
        entries.shrink_to_fit();

        Self { entries }
    }

    /// Returns all blocks that overlap with the given byte range.
    /// Uses binary search for O(log n + k) where k is the number of results.
    pub fn blocks_in_range(&self, start: usize, end: usize) -> &[BlockEntry] {
        if self.entries.is_empty() {
            return &[];
        }

        // Find the first block that might overlap with the range.
        // A block overlaps if block.byte_offset < end AND block.byte_offset + block.byte_len > start
        let first = self
            .entries
            .partition_point(|e| e.byte_offset + e.byte_len <= start);
        let last = self.entries.partition_point(|e| e.byte_offset < end);

        &self.entries[first..last]
    }

    /// Returns the block containing the given byte offset, if any.
    pub fn block_at_offset(&self, offset: usize) -> Option<&BlockEntry> {
        let idx = self.entries.partition_point(|e| e.byte_offset <= offset);
        if idx > 0 {
            let entry = &self.entries[idx - 1];
            if offset < entry.byte_offset + entry.byte_len {
                return Some(entry);
            }
        }
        None
    }

    /// Returns the total number of blocks in the index.
    #[inline]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Returns whether the index is empty.
    #[inline]
    pub fn is_empty(&self) -> bool {
        self.entries.is_empty()
    }

    /// Returns all entries as a slice.
    #[inline]
    pub fn entries(&self) -> &[BlockEntry] {
        &self.entries
    }

    /// Returns the block entry at the given index.
    #[inline]
    pub fn get(&self, index: usize) -> Option<&BlockEntry> {
        self.entries.get(index)
    }

    /// Finds the index of the first block at or after the given byte offset.
    pub fn first_block_at_or_after(&self, byte_offset: usize) -> Option<usize> {
        let idx = self
            .entries
            .partition_point(|e| e.byte_offset < byte_offset);
        if idx < self.entries.len() {
            Some(idx)
        } else {
            None
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_empty_document() {
        let index = BlockIndex::build("");
        assert!(index.is_empty());
    }

    #[test]
    fn test_single_paragraph() {
        let source = "Hello, world!\n";
        let index = BlockIndex::build(source);
        assert_eq!(index.len(), 1);
        assert_eq!(index.entries()[0].kind, BlockKind::Paragraph);
        assert_eq!(index.entries()[0].byte_offset, 0);
    }

    #[test]
    fn test_heading_levels() {
        let source = "# H1\n\n## H2\n\n### H3\n\n#### H4\n\n##### H5\n\n###### H6\n";
        let index = BlockIndex::build(source);
        let headings: Vec<BlockKind> = index.entries().iter().map(|e| e.kind).collect();
        assert_eq!(
            headings,
            vec![
                BlockKind::Heading1,
                BlockKind::Heading2,
                BlockKind::Heading3,
                BlockKind::Heading4,
                BlockKind::Heading5,
                BlockKind::Heading6,
            ]
        );
    }

    #[test]
    fn test_code_block() {
        let source = "# Title\n\n```rust\nfn main() {}\n```\n\nAfter code.\n";
        let index = BlockIndex::build(source);
        let kinds: Vec<BlockKind> = index.entries().iter().map(|e| e.kind).collect();
        assert!(kinds.contains(&BlockKind::Heading1));
        assert!(kinds.contains(&BlockKind::CodeBlock));
        assert!(kinds.contains(&BlockKind::Paragraph));
    }

    #[test]
    fn test_blocks_in_range() {
        let source = "# First\n\nParagraph one.\n\n# Second\n\nParagraph two.\n";
        let index = BlockIndex::build(source);

        // Get all blocks
        let all = index.blocks_in_range(0, source.len());
        assert_eq!(all.len(), index.len());

        // Get blocks in the first heading only
        let first_block = index.blocks_in_range(0, 9);
        assert!(!first_block.is_empty());
        assert_eq!(first_block[0].kind, BlockKind::Heading1);
    }

    #[test]
    fn test_block_at_offset() {
        let source = "# Title\n\nContent here.\n";
        let index = BlockIndex::build(source);

        // Offset 0 should be in the heading
        let block = index.block_at_offset(0);
        assert!(block.is_some());
        assert_eq!(block.unwrap().kind, BlockKind::Heading1);
    }

    #[test]
    fn test_thematic_break() {
        let source = "Above\n\n---\n\nBelow\n";
        let index = BlockIndex::build(source);
        let kinds: Vec<BlockKind> = index.entries().iter().map(|e| e.kind).collect();
        assert!(kinds.contains(&BlockKind::ThematicBreak));
    }

    #[test]
    fn test_list_items() {
        let source = "- Item one\n- Item two\n- Item three\n";
        let index = BlockIndex::build(source);
        let list_items: Vec<&BlockEntry> = index
            .entries()
            .iter()
            .filter(|e| e.kind == BlockKind::ListItem)
            .collect();
        assert_eq!(list_items.len(), 3);
    }

    #[test]
    fn test_table() {
        let source = "| A | B |\n|---|---|\n| 1 | 2 |\n";
        let index = BlockIndex::build(source);
        let tables: Vec<&BlockEntry> = index
            .entries()
            .iter()
            .filter(|e| e.kind == BlockKind::Table)
            .collect();
        assert_eq!(tables.len(), 1);
    }

    #[test]
    fn test_blockquote() {
        let source = "> This is a quote\n> with multiple lines\n";
        let index = BlockIndex::build(source);
        let quotes: Vec<&BlockEntry> = index
            .entries()
            .iter()
            .filter(|e| e.kind == BlockKind::BlockQuote)
            .collect();
        assert_eq!(quotes.len(), 1);
    }

    #[test]
    fn test_sorted_by_offset() {
        let source = "# Title\n\nPara 1\n\n## Sub\n\nPara 2\n\n---\n\nPara 3\n";
        let index = BlockIndex::build(source);
        for window in index.entries().windows(2) {
            assert!(window[0].byte_offset <= window[1].byte_offset);
        }
    }

    #[test]
    fn test_first_block_at_or_after() {
        let source = "# A\n\nParagraph.\n\n# B\n\nMore text.\n";
        let index = BlockIndex::build(source);

        let first = index.first_block_at_or_after(0);
        assert_eq!(first, Some(0));

        // After the first block
        let after_first = index.entries()[0].byte_offset + index.entries()[0].byte_len;
        let next = index.first_block_at_or_after(after_first);
        assert!(next.is_some());
        assert!(next.unwrap() > 0);
    }
}
