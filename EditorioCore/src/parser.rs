// EditorioCore — Parser module
//
// Viewport-scoped markdown parsing using pulldown-cmark in pull/event mode.
// We never build a full-document AST. For any given viewport query, we parse
// only the bytes of the visible blocks (identified via the block-offset index).

use crate::line_ends::cr_as_lf;
use pulldown_cmark::{CodeBlockKind, Event, Options, Parser, Tag, TagEnd};

pub use crate::block_index::BlockKind;

/// A simplified markdown event for the FFI boundary.
/// Carries enough information for Swift to render preview blocks.
#[derive(Debug, Clone)]
pub enum MarkdownEvent {
    /// Start of a block or inline element
    Start(MarkdownTag),
    /// End of a block or inline element
    End(MarkdownTagEnd),
    /// Text content
    Text(String),
    /// Inline code
    Code(String),
    /// Hard line break
    HardBreak,
    /// Soft line break
    SoftBreak,
    /// Thematic break (hr)
    Rule,
    /// HTML (inline or block)
    Html(String),
    /// Task list marker
    TaskListMarker(bool),
}

/// Tag types for Start events
#[derive(Debug, Clone)]
pub enum MarkdownTag {
    Paragraph,
    Heading(u8), // level 1-6
    BlockQuote,
    CodeBlock(Option<String>), // language info
    List(bool),                // true = ordered
    Item,
    Emphasis,
    Strong,
    Strikethrough,
    Link(String, String),  // url, title
    Image(String, String), // url, title
    Table,
    TableHead,
    TableRow,
    TableCell,
    FootnoteDefinition(String),
}

/// Tag end types
#[derive(Debug, Clone)]
pub enum MarkdownTagEnd {
    Paragraph,
    Heading(u8),
    BlockQuote,
    CodeBlock,
    List,
    Item,
    Emphasis,
    Strong,
    Strikethrough,
    Link,
    Image,
    Table,
    TableHead,
    TableRow,
    TableCell,
    FootnoteDefinition,
}

/// Parses markdown events for a given byte range of source text.
/// This is the viewport-scoped parsing entry point — only the provided
/// slice is parsed, not the full document.
pub fn parse_events_for_range(source: &str) -> Vec<MarkdownEvent> {
    let options = Options::ENABLE_GFM
        | Options::ENABLE_TABLES
        | Options::ENABLE_FOOTNOTES
        | Options::ENABLE_STRIKETHROUGH
        | Options::ENABLE_TASKLISTS;

    let source = cr_as_lf(source);
    let parser = Parser::new_ext(&source, options);
    let mut events = Vec::with_capacity(source.len() / 20);

    for event in parser {
        let converted = match event {
            Event::Start(tag) => MarkdownEvent::Start(convert_tag(&tag)),
            Event::End(tag_end) => MarkdownEvent::End(convert_tag_end(&tag_end)),
            Event::Text(text) => MarkdownEvent::Text(text.to_string()),
            Event::Code(code) => MarkdownEvent::Code(code.to_string()),
            Event::HardBreak => MarkdownEvent::HardBreak,
            Event::SoftBreak => MarkdownEvent::SoftBreak,
            Event::Rule => MarkdownEvent::Rule,
            Event::Html(html) => MarkdownEvent::Html(html.to_string()),
            Event::InlineHtml(html) => MarkdownEvent::Html(html.to_string()),
            Event::TaskListMarker(checked) => MarkdownEvent::TaskListMarker(checked),
            Event::FootnoteReference(_) => continue, // skip for now
            Event::InlineMath(_) | Event::DisplayMath(_) => continue, // skip math
        };
        events.push(converted);
    }

    events
}

fn convert_tag(tag: &Tag) -> MarkdownTag {
    match tag {
        Tag::Paragraph => MarkdownTag::Paragraph,
        Tag::Heading { level, .. } => MarkdownTag::Heading(*level as u8),
        Tag::BlockQuote(_) => MarkdownTag::BlockQuote,
        Tag::CodeBlock(kind) => {
            let lang = match kind {
                CodeBlockKind::Fenced(info) => {
                    let info_str = info.as_ref();
                    if info_str.is_empty() {
                        None
                    } else {
                        // Extract language from info string (first word)
                        Some(
                            info_str
                                .split_whitespace()
                                .next()
                                .unwrap_or(info_str)
                                .to_string(),
                        )
                    }
                }
                CodeBlockKind::Indented => None,
            };
            MarkdownTag::CodeBlock(lang)
        }
        Tag::List(start) => MarkdownTag::List(start.is_some()),
        Tag::Item => MarkdownTag::Item,
        Tag::Emphasis => MarkdownTag::Emphasis,
        Tag::Strong => MarkdownTag::Strong,
        Tag::Strikethrough => MarkdownTag::Strikethrough,
        Tag::Link {
            dest_url, title, ..
        } => MarkdownTag::Link(dest_url.to_string(), title.to_string()),
        Tag::Image {
            dest_url, title, ..
        } => MarkdownTag::Image(dest_url.to_string(), title.to_string()),
        Tag::Table(_) => MarkdownTag::Table,
        Tag::TableHead => MarkdownTag::TableHead,
        Tag::TableRow => MarkdownTag::TableRow,
        Tag::TableCell => MarkdownTag::TableCell,
        Tag::FootnoteDefinition(name) => MarkdownTag::FootnoteDefinition(name.to_string()),
        _ => MarkdownTag::Paragraph, // fallback
    }
}

fn convert_tag_end(tag_end: &TagEnd) -> MarkdownTagEnd {
    match tag_end {
        TagEnd::Paragraph => MarkdownTagEnd::Paragraph,
        TagEnd::Heading(level) => MarkdownTagEnd::Heading(*level as u8),
        TagEnd::BlockQuote(_) => MarkdownTagEnd::BlockQuote,
        TagEnd::CodeBlock => MarkdownTagEnd::CodeBlock,
        TagEnd::List(_) => MarkdownTagEnd::List,
        TagEnd::Item => MarkdownTagEnd::Item,
        TagEnd::Emphasis => MarkdownTagEnd::Emphasis,
        TagEnd::Strong => MarkdownTagEnd::Strong,
        TagEnd::Strikethrough => MarkdownTagEnd::Strikethrough,
        TagEnd::Link => MarkdownTagEnd::Link,
        TagEnd::Image => MarkdownTagEnd::Image,
        TagEnd::Table => MarkdownTagEnd::Table,
        TagEnd::TableHead => MarkdownTagEnd::TableHead,
        TagEnd::TableRow => MarkdownTagEnd::TableRow,
        TagEnd::TableCell => MarkdownTagEnd::TableCell,
        TagEnd::FootnoteDefinition => MarkdownTagEnd::FootnoteDefinition,
        _ => MarkdownTagEnd::Paragraph, // fallback
    }
}

/// Extracts the code content and language from a code block source slice.
/// Useful for feeding code blocks to the tree-sitter highlighter.
pub fn extract_code_block_info(source: &str) -> Option<(String, Option<String>)> {
    let options = Options::ENABLE_GFM | Options::ENABLE_TABLES;
    let source = cr_as_lf(source);
    let parser = Parser::new_ext(&source, options);

    let mut in_code_block = false;
    let mut language: Option<String> = None;
    let mut code_content = String::new();

    for event in parser {
        match event {
            Event::Start(Tag::CodeBlock(kind)) => {
                in_code_block = true;
                language = match kind {
                    CodeBlockKind::Fenced(info) => {
                        let s = info.as_ref().trim();
                        if s.is_empty() {
                            None
                        } else {
                            Some(s.split_whitespace().next().unwrap_or(s).to_string())
                        }
                    }
                    CodeBlockKind::Indented => None,
                };
            }
            Event::End(TagEnd::CodeBlock) => {
                if in_code_block {
                    return Some((code_content, language));
                }
            }
            Event::Text(text) if in_code_block => {
                code_content.push_str(text.as_ref());
            }
            _ => {}
        }
    }

    None
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_parse_simple_paragraph() {
        let events = parse_events_for_range("Hello, world!\n");
        assert!(!events.is_empty());
        // Should start with Start(Paragraph)
        assert!(matches!(
            events[0],
            MarkdownEvent::Start(MarkdownTag::Paragraph)
        ));
        // Should contain text
        let has_text = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Text(t) if t == "Hello, world!"));
        assert!(has_text);
    }

    #[test]
    fn test_parse_heading() {
        let events = parse_events_for_range("# Title\n");
        let has_h1 = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Heading(1))));
        assert!(has_h1);
    }

    #[test]
    fn test_parse_code_block() {
        let source = "```rust\nfn main() {}\n```\n";
        let events = parse_events_for_range(source);
        let has_code_block = events.iter().any(|e| {
            matches!(e, MarkdownEvent::Start(MarkdownTag::CodeBlock(Some(lang))) if lang == "rust")
        });
        assert!(has_code_block);
    }

    #[test]
    fn test_parse_list() {
        let source = "- Item 1\n- Item 2\n";
        let events = parse_events_for_range(source);
        let item_count = events
            .iter()
            .filter(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Item)))
            .count();
        assert_eq!(item_count, 2);
    }

    #[test]
    fn test_parse_link() {
        let source = "[Click](https://example.com)\n";
        let events = parse_events_for_range(source);
        let has_link = events.iter().any(|e| {
            matches!(e, MarkdownEvent::Start(MarkdownTag::Link(url, _)) if url == "https://example.com")
        });
        assert!(has_link);
    }

    #[test]
    fn test_parse_emphasis() {
        let source = "*italic* and **bold**\n";
        let events = parse_events_for_range(source);
        let has_em = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Emphasis)));
        let has_strong = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Strong)));
        assert!(has_em);
        assert!(has_strong);
    }

    #[test]
    fn test_parse_table() {
        let source = "| A | B |\n|---|---|\n| 1 | 2 |\n";
        let events = parse_events_for_range(source);
        let has_table = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Table)));
        assert!(has_table);
    }

    #[test]
    fn test_parse_task_list() {
        let source = "- [x] Done\n- [ ] Todo\n";
        let events = parse_events_for_range(source);
        let markers: Vec<bool> = events
            .iter()
            .filter_map(|e| {
                if let MarkdownEvent::TaskListMarker(checked) = e {
                    Some(*checked)
                } else {
                    None
                }
            })
            .collect();
        assert_eq!(markers, vec![true, false]);
    }

    #[test]
    fn test_extract_code_block_info() {
        let source = "```python\nprint('hello')\n```\n";
        let result = extract_code_block_info(source);
        assert!(result.is_some());
        let (code, lang) = result.unwrap();
        assert_eq!(code, "print('hello')\n");
        assert_eq!(lang, Some("python".to_string()));
    }

    #[test]
    fn test_parse_empty() {
        let events = parse_events_for_range("");
        assert!(events.is_empty());
    }

    #[test]
    fn test_parse_blockquote() {
        let source = "> This is a quote\n";
        let events = parse_events_for_range(source);
        let has_bq = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::BlockQuote)));
        assert!(has_bq);
    }

    #[test]
    fn test_parse_strikethrough() {
        let source = "~~deleted~~\n";
        let events = parse_events_for_range(source);
        let has_strike = events
            .iter()
            .any(|e| matches!(e, MarkdownEvent::Start(MarkdownTag::Strikethrough)));
        assert!(has_strike);
    }
}
