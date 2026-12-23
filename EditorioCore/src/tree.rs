// EditorioCore — Markdown AST tree builder + serializer
//
// Parses a full markdown document with `pulldown-cmark` and produces a binary
// tree blob designed for byte-for-byte parity with the existing Swift
// `MarkdownAST` shape (which mirrors cmark-gfm's tree shape).
//
// Why a flat binary blob instead of N FFI calls per node?
//   - One allocation, one FFI hop, one free. Per-keystroke parse stays
//     allocation-light on the C side.
//   - The Swift consumer reads bytes sequentially with a tiny cursor and
//     reconstructs `MarkdownAST` recursively. No `enum_array_marshalling`
//     headaches across the boundary.
//
// Wire format (recursive):
//
//   Node = [type: u8] [type-specific fields...] [children_count: u32 LE] [Node...]
//
//   Strings: [len: u32 LE] [utf-8 bytes...]   (a 0-length string means empty)
//
// Type tags match `MarkdownNodeType` in `MarkdownAST.swift`. See the
// `NodeKind` enum below for the canonical mapping. Unknown / future tags
// must round-trip as `0xFF` so the Swift side can tolerate them.

mod depth;
mod footnotes;

use std::io::Write;

use crate::line_ends::cr_as_lf;
use pulldown_cmark::{CodeBlockKind, Event, HeadingLevel, Options, Parser, Tag};

// ---------------------------------------------------------------------------
// Node-kind byte tags. Wire-format constants: do NOT change without bumping
// `TREE_FORMAT_VERSION` and updating the Swift deserializer.
// ---------------------------------------------------------------------------

const KIND_DOCUMENT: u8 = 0x01;
const KIND_PARAGRAPH: u8 = 0x02;
const KIND_HEADING: u8 = 0x03;
const KIND_BLOCKQUOTE: u8 = 0x04;
const KIND_LIST: u8 = 0x05;
const KIND_LIST_ITEM: u8 = 0x06;
const KIND_CODE_BLOCK: u8 = 0x07;
const KIND_HTML_BLOCK: u8 = 0x08;
const KIND_THEMATIC_BREAK: u8 = 0x09;
const KIND_TEXT: u8 = 0x0A;
const KIND_SOFT_BREAK: u8 = 0x0B;
const KIND_LINE_BREAK: u8 = 0x0C;
const KIND_CODE: u8 = 0x0D;
const KIND_HTML_INLINE: u8 = 0x0E;
const KIND_EMPHASIS: u8 = 0x0F;
const KIND_STRONG: u8 = 0x10;
const KIND_LINK: u8 = 0x11;
const KIND_IMAGE: u8 = 0x12;
const KIND_STRIKETHROUGH: u8 = 0x13;
const KIND_TABLE: u8 = 0x14;
const KIND_TABLE_HEADER: u8 = 0x15;
const KIND_TABLE_ROW: u8 = 0x16;
const KIND_TABLE_CELL: u8 = 0x17;
const KIND_TASK_LIST_ITEM: u8 = 0x18;
const KIND_UNKNOWN: u8 = 0xFF;

pub const TREE_FORMAT_VERSION: u32 = 1;

// ---------------------------------------------------------------------------
// In-memory tree
// ---------------------------------------------------------------------------

#[derive(Debug)]
pub struct Node {
    kind: u8,
    /// Heading level (1–6). Only meaningful for `KIND_HEADING`.
    heading_level: u8,
    /// `true` for ordered lists. Only meaningful for `KIND_LIST`.
    ordered: bool,
    /// First number of an ordered list. Only meaningful for `KIND_LIST`.
    list_start: u64,
    /// Task-list checkbox state. `Some(true/false)` only for `KIND_TASK_LIST_ITEM`.
    task_checked: Option<bool>,
    /// Literal text content. Used by text/code/code_block/html/html_inline.
    literal: Option<String>,
    /// URL (links + images).
    url: Option<String>,
    /// Title (links + images).
    title: Option<String>,
    /// Code-block info string (language tag).
    info: Option<String>,
    children: Vec<Node>,
}

impl Node {
    fn new(kind: u8) -> Self {
        Node {
            kind,
            heading_level: 0,
            ordered: false,
            list_start: 1,
            task_checked: None,
            literal: None,
            url: None,
            title: None,
            info: None,
            children: Vec::new(),
        }
    }
}

// ---------------------------------------------------------------------------
// Build tree from pulldown-cmark events
// ---------------------------------------------------------------------------

fn options() -> Options {
    // Match cmark-gfm's `MarkdownParser.swift` configuration plus the GFM
    // extensions explicitly attached there (table, strikethrough, autolink,
    // tagfilter, tasklist).
    let mut opts = Options::empty();
    opts.insert(Options::ENABLE_TABLES);
    opts.insert(Options::ENABLE_FOOTNOTES);
    opts.insert(Options::ENABLE_STRIKETHROUGH);
    opts.insert(Options::ENABLE_TASKLISTS);
    opts.insert(Options::ENABLE_SMART_PUNCTUATION);
    opts.insert(Options::ENABLE_HEADING_ATTRIBUTES);
    opts
}

/// Builds an AST from a markdown source string.
///
/// The returned tree's root is always `KIND_DOCUMENT`, regardless of the
/// input (an empty input still produces a `document` with zero children) —
/// this matches the cmark-gfm contract the Swift renderer assumes.
pub fn build_tree(source: &str) -> Node {
    let source = cr_as_lf(source);
    let parser = Parser::new_ext(&source, options());
    let notes = footnotes::Footnotes::in_source(&source);

    let mut root = Node::new(KIND_DOCUMENT);
    let mut stack: Vec<Node> = Vec::with_capacity(16);
    stack.push(std::mem::replace(&mut root, Node::new(KIND_DOCUMENT)));

    // Helper: append `node` as a child of the top-of-stack node.
    let push_leaf = |stack: &mut Vec<Node>, node: Node| {
        if let Some(parent) = stack.last_mut() {
            parent.children.push(node);
        }
    };

    for event in parser {
        match event {
            // ---- Block / inline starts: open a new node ------------------
            Event::Start(tag) => {
                let node = match &tag {
                    Tag::Paragraph => Node::new(KIND_PARAGRAPH),
                    Tag::Heading { level, .. } => {
                        let mut n = Node::new(KIND_HEADING);
                        n.heading_level = heading_level_to_u8(*level);
                        n
                    }
                    Tag::BlockQuote(_) => Node::new(KIND_BLOCKQUOTE),
                    Tag::CodeBlock(kind) => {
                        let mut n = Node::new(KIND_CODE_BLOCK);
                        match kind {
                            CodeBlockKind::Fenced(info) => {
                                n.info = Some(info.to_string());
                            }
                            CodeBlockKind::Indented => {
                                n.info = Some(String::new());
                            }
                        }
                        // Literal will be accumulated from child Text events.
                        n.literal = Some(String::new());
                        n
                    }
                    Tag::HtmlBlock => {
                        let mut n = Node::new(KIND_HTML_BLOCK);
                        n.literal = Some(String::new());
                        n
                    }
                    Tag::List(start) => {
                        let mut n = Node::new(KIND_LIST);
                        match start {
                            Some(s) => {
                                n.ordered = true;
                                n.list_start = *s;
                            }
                            None => {
                                n.ordered = false;
                                n.list_start = 1;
                            }
                        }
                        n
                    }
                    Tag::Item => Node::new(KIND_LIST_ITEM),
                    Tag::Emphasis => Node::new(KIND_EMPHASIS),
                    Tag::Strong => Node::new(KIND_STRONG),
                    Tag::Strikethrough => Node::new(KIND_STRIKETHROUGH),
                    Tag::Link {
                        dest_url, title, ..
                    } => {
                        let mut n = Node::new(KIND_LINK);
                        n.url = Some(dest_url.to_string());
                        n.title = Some(title.to_string());
                        n
                    }
                    Tag::Image {
                        dest_url, title, ..
                    } => {
                        let mut n = Node::new(KIND_IMAGE);
                        n.url = Some(dest_url.to_string());
                        n.title = Some(title.to_string());
                        n
                    }
                    Tag::Table(_) => Node::new(KIND_TABLE),
                    Tag::TableHead => Node::new(KIND_TABLE_HEADER),
                    Tag::TableRow => Node::new(KIND_TABLE_ROW),
                    Tag::TableCell => Node::new(KIND_TABLE_CELL),
                    Tag::FootnoteDefinition(name) => notes.definition(name),
                    Tag::DefinitionList
                    | Tag::DefinitionListTitle
                    | Tag::DefinitionListDefinition
                    | Tag::MetadataBlock(_) => {
                        // Not represented in the existing Swift AST —
                        // round-trip them as `unknown` so the renderer can
                        // ignore them gracefully.
                        Node::new(KIND_UNKNOWN)
                    }
                };

                // Move the partially-constructed node onto the stack and let
                // subsequent events accumulate children into it.
                stack.push(node);
            }

            // ---- End: pop the top node and attach it to its parent --------
            Event::End(_tag_end) => {
                if stack.len() <= 1 {
                    // Defensive: should never fire on well-formed input.
                    continue;
                }
                if let Some(mut node) = stack.pop() {
                    let ancestors = stack.len();
                    footnotes::finish(&mut node);
                    // cmark-gfm always emits code-block / html-block
                    // literals with a trailing newline. pulldown-cmark
                    // sometimes drops that final `\n` (notably for
                    // indented code blocks built without a fence).
                    // Normalise here so downstream Swift consumers see
                    // identical text regardless of which backend
                    // parsed the markdown.
                    if node.kind == KIND_CODE_BLOCK || node.kind == KIND_HTML_BLOCK {
                        if let Some(buf) = node.literal.as_mut() {
                            if !buf.is_empty() && !buf.ends_with('\n') {
                                buf.push('\n');
                            }
                        }
                    }
                    if let Some(parent) = stack.last_mut() {
                        depth::attach(node, parent, ancestors);
                    }
                }
            }

            // ---- Leaves --------------------------------------------------
            Event::Text(text) => {
                // Inside a code block or html block the text belongs to the
                // PARENT's literal field (matching cmark-gfm's tree shape,
                // which keeps code-block/html-block as leaf nodes carrying
                // the raw source on their own `literal`).
                if let Some(parent) = stack.last_mut() {
                    if parent.kind == KIND_CODE_BLOCK || parent.kind == KIND_HTML_BLOCK {
                        if let Some(buf) = parent.literal.as_mut() {
                            buf.push_str(&text);
                        }
                        continue;
                    }
                }
                // GFM autolink emulation: pulldown-cmark 0.12 does NOT
                // auto-link bare URLs the way cmark-gfm's autolink
                // extension does, so a paragraph like
                //   "Visit https://example.com today"
                // would otherwise come out as one big text run with no
                // link node. Scan plain-text runs for `http(s)://` /
                // `ftp://` patterns and split them into
                // text/link/text/... fragments. We do NOT autolink
                // when the parent chain already contains a link or
                // image (avoids nested-link nonsense).
                let inside_link = stack
                    .iter()
                    .any(|n| n.kind == KIND_LINK || n.kind == KIND_IMAGE);
                if inside_link {
                    let mut leaf = Node::new(KIND_TEXT);
                    leaf.literal = Some(text.to_string());
                    push_leaf(&mut stack, leaf);
                    continue;
                }
                for fragment in split_text_for_autolinks(&text) {
                    match fragment {
                        TextFragment::Text(s) => {
                            if s.is_empty() {
                                continue;
                            }
                            let mut leaf = Node::new(KIND_TEXT);
                            leaf.literal = Some(s);
                            push_leaf(&mut stack, leaf);
                        }
                        TextFragment::Autolink(url) => {
                            let mut link = Node::new(KIND_LINK);
                            link.url = Some(url.clone());
                            link.title = Some(String::new());
                            let mut text_child = Node::new(KIND_TEXT);
                            text_child.literal = Some(url);
                            link.children.push(text_child);
                            push_leaf(&mut stack, link);
                        }
                    }
                }
            }
            Event::Code(code) => {
                let mut leaf = Node::new(KIND_CODE);
                leaf.literal = Some(code.to_string());
                push_leaf(&mut stack, leaf);
            }
            Event::Html(html) | Event::InlineHtml(html) => {
                // Block-vs-inline routing: when the surrounding tag is an
                // `HtmlBlock`, accumulate; otherwise emit `htmlInline`.
                let is_block = stack
                    .last()
                    .map(|n| n.kind == KIND_HTML_BLOCK)
                    .unwrap_or(false);
                if is_block {
                    if let Some(parent) = stack.last_mut() {
                        if let Some(buf) = parent.literal.as_mut() {
                            buf.push_str(&html);
                        }
                    }
                } else {
                    let mut leaf = Node::new(KIND_HTML_INLINE);
                    leaf.literal = Some(html.to_string());
                    push_leaf(&mut stack, leaf);
                }
            }
            Event::FootnoteReference(name) => {
                if let Some(parent) = stack.last_mut() {
                    let mark = notes.reference(&name, parent);
                    parent.children.push(mark);
                }
            }
            Event::SoftBreak => push_leaf(&mut stack, Node::new(KIND_SOFT_BREAK)),
            Event::HardBreak => push_leaf(&mut stack, Node::new(KIND_LINE_BREAK)),
            Event::Rule => push_leaf(&mut stack, Node::new(KIND_THEMATIC_BREAK)),
            Event::TaskListMarker(checked) => {
                // pulldown-cmark emits this as a peer event INSIDE the list
                // item; cmark-gfm models it as the item itself being a
                // `tasklist` node carrying the checked state. Reflect that
                // into the parent list item.
                if let Some(parent) = stack.last_mut() {
                    if parent.kind == KIND_LIST_ITEM {
                        parent.kind = KIND_TASK_LIST_ITEM;
                        parent.task_checked = Some(checked);
                    }
                }
            }
            // pulldown-cmark 0.12 introduced these for definition lists /
            // metadata blocks; nothing else to do at the leaf level.
            #[allow(unreachable_patterns)]
            _ => {}
        }
    }

    // Drain any straggling open nodes (malformed input).
    while stack.len() > 1 {
        if let Some(node) = stack.pop() {
            if let Some(parent) = stack.last_mut() {
                parent.children.push(node);
            }
        }
    }

    stack.pop().unwrap_or_else(|| Node::new(KIND_DOCUMENT))
}

fn heading_level_to_u8(level: HeadingLevel) -> u8 {
    match level {
        HeadingLevel::H1 => 1,
        HeadingLevel::H2 => 2,
        HeadingLevel::H3 => 3,
        HeadingLevel::H4 => 4,
        HeadingLevel::H5 => 5,
        HeadingLevel::H6 => 6,
    }
}

// ---------------------------------------------------------------------------
// Serializer — flat, length-prefixed, recursive children
// ---------------------------------------------------------------------------

fn write_u32(out: &mut Vec<u8>, value: u32) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn write_u64(out: &mut Vec<u8>, value: u64) {
    out.extend_from_slice(&value.to_le_bytes());
}

fn write_string(out: &mut Vec<u8>, s: &str) {
    let bytes = s.as_bytes();
    write_u32(out, bytes.len() as u32);
    out.extend_from_slice(bytes);
}

/// Writes the type-specific metadata for a node.
/// The set of fields per kind is fixed and must stay in lockstep with the
/// Swift deserializer.
fn write_node_meta(out: &mut Vec<u8>, node: &Node) {
    match node.kind {
        KIND_HEADING => out.push(node.heading_level),
        KIND_LIST => {
            out.push(if node.ordered { 1 } else { 0 });
            write_u64(out, node.list_start);
        }
        KIND_TASK_LIST_ITEM => {
            out.push(node.task_checked.unwrap_or(false) as u8);
        }
        KIND_CODE_BLOCK => {
            write_string(out, node.info.as_deref().unwrap_or(""));
            write_string(out, node.literal.as_deref().unwrap_or(""));
        }
        KIND_HTML_BLOCK | KIND_HTML_INLINE | KIND_TEXT | KIND_CODE => {
            write_string(out, node.literal.as_deref().unwrap_or(""));
        }
        KIND_LINK | KIND_IMAGE => {
            write_string(out, node.url.as_deref().unwrap_or(""));
            write_string(out, node.title.as_deref().unwrap_or(""));
        }
        // kinds with no metadata: document, paragraph, blockquote, list_item,
        // soft_break, line_break, emphasis, strong, strikethrough, table*,
        // thematic_break, unknown.
        _ => {}
    }
}

fn write_node(out: &mut Vec<u8>, node: &Node) {
    out.push(node.kind);
    write_node_meta(out, node);
    write_u32(out, node.children.len() as u32);
    for child in &node.children {
        write_node(out, child);
    }
}

/// Top-level serialization entry point.
///
/// Output layout:
///   [version: u32 LE] [byte_len: u32 LE] [Node...]
///
/// Where `byte_len` is the number of bytes that follow it (so the C side
/// can both expose `len` to Swift and validate truncation).
pub fn serialize_tree(node: &Node) -> Vec<u8> {
    let mut payload: Vec<u8> = Vec::with_capacity(1024);
    write_node(&mut payload, node);

    let mut out = Vec::with_capacity(payload.len() + 8);
    write_u32(&mut out, TREE_FORMAT_VERSION);
    write_u32(&mut out, payload.len() as u32);
    let _ = out.write_all(&payload); // infallible for Vec<u8>
    out
}

/// Convenience: parse + serialize in one shot.
pub fn parse_and_serialize(source: &str) -> Vec<u8> {
    let tree = build_tree(source);
    serialize_tree(&tree)
}

// ---------------------------------------------------------------------------
// GFM autolink emulation
// ---------------------------------------------------------------------------

/// A plain-text fragment, optionally promoted to a synthetic autolink.
enum TextFragment {
    Text(String),
    Autolink(String),
}

/// Splits a text run into plain-text and autolink fragments.
///
/// Recognises `http://`, `https://`, and `ftp://` URLs the way
/// cmark-gfm's autolink extension does. The detector is intentionally
/// conservative — only schemes are matched (not bare `www.` or email
/// addresses), and trailing punctuation that is clearly sentence
/// punctuation rather than part of the URL is trimmed off
/// (`.,;:!?)>`).
fn split_text_for_autolinks(s: &str) -> Vec<TextFragment> {
    let mut out: Vec<TextFragment> = Vec::new();
    let bytes = s.as_bytes();
    let mut last_emit = 0usize;
    let mut i = 0usize;

    while i < bytes.len() {
        // Only start a match at a word boundary so "abchttp://x" isn't
        // mistakenly auto-linked.
        let at_word_boundary = i == 0 || {
            let prev = bytes[i - 1];
            !prev.is_ascii_alphanumeric() && prev != b'/' && prev != b'.'
        };
        if !at_word_boundary {
            i += 1;
            continue;
        }

        if let Some(scheme_end) = match_scheme(bytes, i) {
            // Walk to first whitespace / control char.
            let mut j = scheme_end;
            while j < bytes.len() && !is_url_terminator(bytes[j]) {
                j += 1;
            }
            // Trim trailing sentence punctuation. Stop trimming once
            // we'd shrink the URL below the scheme — bare `https://`
            // alone isn't a usable autolink.
            let mut url_end = j;
            while url_end > scheme_end && is_trailing_trim(bytes[url_end - 1]) {
                url_end -= 1;
            }

            if url_end > scheme_end {
                if i > last_emit {
                    out.push(TextFragment::Text(s[last_emit..i].to_string()));
                }
                out.push(TextFragment::Autolink(s[i..url_end].to_string()));
                last_emit = url_end;
                i = url_end;
                continue;
            }
        }
        // Advance by 1 byte. URLs are ASCII, so this is safe even if `s`
        // contains multi-byte UTF-8 codepoints — we'll re-enter the
        // scheme-match check at the next byte boundary and only trigger
        // on ASCII matches.
        i += 1;
    }

    if last_emit < s.len() {
        out.push(TextFragment::Text(s[last_emit..].to_string()));
    }
    out
}

/// Returns the byte index just past the scheme delimiter (`://`) if the
/// bytes at `i` start with one of the recognised URL schemes followed by
/// at least one non-terminator character; otherwise `None`.
fn match_scheme(bytes: &[u8], i: usize) -> Option<usize> {
    const SCHEMES: &[&[u8]] = &[b"https://", b"http://", b"ftp://"];
    for scheme in SCHEMES {
        if bytes.len() - i >= scheme.len() && &bytes[i..i + scheme.len()] == *scheme {
            // Must have at least one URL char after `://` to qualify.
            let next = i + scheme.len();
            if next < bytes.len() && !is_url_terminator(bytes[next]) {
                return Some(next);
            }
        }
    }
    None
}

fn is_url_terminator(b: u8) -> bool {
    // Whitespace, control, angle-bracket, double-quote — also stop on `<`
    // so HTML-escaped angle brackets don't get pulled into the URL.
    b.is_ascii_whitespace() || b == b'<' || b == b'>' || b == b'"'
}

fn is_trailing_trim(b: u8) -> bool {
    matches!(b, b'.' | b',' | b';' | b':' | b'!' | b'?' | b')' | b']')
}

// ---------------------------------------------------------------------------
// Tests
// ---------------------------------------------------------------------------

#[cfg(test)]
mod tests {
    use super::*;

    fn parse(src: &str) -> Node {
        build_tree(src)
    }

    #[test]
    fn empty_document() {
        let n = parse("");
        assert_eq!(n.kind, KIND_DOCUMENT);
        assert!(n.children.is_empty());
    }

    #[test]
    fn paragraph() {
        let n = parse("hello world");
        assert_eq!(n.kind, KIND_DOCUMENT);
        assert_eq!(n.children.len(), 1);
        assert_eq!(n.children[0].kind, KIND_PARAGRAPH);
        assert_eq!(n.children[0].children.len(), 1);
        assert_eq!(n.children[0].children[0].kind, KIND_TEXT);
        assert_eq!(
            n.children[0].children[0].literal.as_deref(),
            Some("hello world")
        );
    }

    #[test]
    fn heading_levels() {
        for level in 1..=6u8 {
            let prefix = "#".repeat(level as usize);
            let src = format!("{} h{}", prefix, level);
            let n = parse(&src);
            assert_eq!(n.children.len(), 1, "level {}", level);
            assert_eq!(n.children[0].kind, KIND_HEADING);
            assert_eq!(n.children[0].heading_level, level);
        }
    }

    #[test]
    fn ordered_list_with_start() {
        let n = parse("3. one\n4. two");
        assert_eq!(n.children.len(), 1);
        assert_eq!(n.children[0].kind, KIND_LIST);
        assert!(n.children[0].ordered);
        assert_eq!(n.children[0].list_start, 3);
        assert_eq!(n.children[0].children.len(), 2);
    }

    #[test]
    fn fenced_code_block_carries_info_and_literal() {
        let n = parse("```swift\nlet x = 1\nlet y = 2\n```\n");
        assert_eq!(n.children.len(), 1);
        let cb = &n.children[0];
        assert_eq!(cb.kind, KIND_CODE_BLOCK);
        assert_eq!(cb.info.as_deref(), Some("swift"));
        assert_eq!(cb.literal.as_deref(), Some("let x = 1\nlet y = 2\n"));
    }

    #[test]
    fn link_carries_url_and_title() {
        let n = parse("[hello](http://example.com \"greet\")");
        let link = &n.children[0].children[0];
        assert_eq!(link.kind, KIND_LINK);
        assert_eq!(link.url.as_deref(), Some("http://example.com"));
        assert_eq!(link.title.as_deref(), Some("greet"));
    }

    #[test]
    fn task_list_marker_promotes_item() {
        let n = parse("- [x] done\n- [ ] todo\n");
        let list = &n.children[0];
        assert_eq!(list.kind, KIND_LIST);
        assert_eq!(list.children.len(), 2);
        assert_eq!(list.children[0].kind, KIND_TASK_LIST_ITEM);
        assert_eq!(list.children[0].task_checked, Some(true));
        assert_eq!(list.children[1].kind, KIND_TASK_LIST_ITEM);
        assert_eq!(list.children[1].task_checked, Some(false));
    }

    #[test]
    fn strikethrough_inline() {
        let n = parse("~~gone~~");
        let para = &n.children[0];
        assert_eq!(para.kind, KIND_PARAGRAPH);
        let strike = &para.children[0];
        assert_eq!(strike.kind, KIND_STRIKETHROUGH);
    }

    #[test]
    fn table_structure() {
        let n = parse("| a | b |\n|---|---|\n| 1 | 2 |\n");
        let tbl = &n.children[0];
        assert_eq!(tbl.kind, KIND_TABLE);
        assert!(tbl.children.iter().any(|c| c.kind == KIND_TABLE_HEADER));
        assert!(tbl.children.iter().any(|c| c.kind == KIND_TABLE_ROW));
    }

    #[test]
    fn html_block_accumulates_literal() {
        let n = parse("<div>\nfoo\n</div>\n");
        let block = &n.children[0];
        assert_eq!(block.kind, KIND_HTML_BLOCK);
        assert!(block.literal.as_deref().unwrap_or("").contains("<div>"));
        assert!(block.literal.as_deref().unwrap_or("").contains("</div>"));
    }

    #[test]
    fn serialize_round_trip_paragraph() {
        let blob = parse_and_serialize("hello");
        // Header: version (4) + byte_len (4) + at least one node (1 + 4 = 5)
        assert!(blob.len() >= 13);
        let version = u32::from_le_bytes(blob[0..4].try_into().unwrap());
        let byte_len = u32::from_le_bytes(blob[4..8].try_into().unwrap()) as usize;
        assert_eq!(version, TREE_FORMAT_VERSION);
        assert_eq!(byte_len, blob.len() - 8);
        assert_eq!(blob[8], KIND_DOCUMENT);
    }

    #[test]
    fn malformed_unbalanced_input_does_not_panic() {
        // Stray tokens, weird HTML, abrupt EOF — must not crash the
        // deserializer and must still produce a Document root.
        let _ = parse("# unfinished heading\n\n- [ ");
        let _ = parse("```\nunterminated");
        let _ = parse("<div><span>");
        let _ = parse("[broken](");
    }

    // -- GFM autolink emulation -------------------------------------

    #[test]
    fn autolink_bare_https_in_paragraph() {
        let n = parse("Visit https://example.com today");
        let para = &n.children[0];
        assert_eq!(para.kind, KIND_PARAGRAPH);
        let kinds: Vec<u8> = para.children.iter().map(|c| c.kind).collect();
        // Expect text · link · text (the three-segment split).
        assert!(
            kinds.contains(&KIND_LINK),
            "no autolink emitted: {:?}",
            kinds
        );
        let link = para
            .children
            .iter()
            .find(|c| c.kind == KIND_LINK)
            .expect("link node");
        assert_eq!(link.url.as_deref(), Some("https://example.com"));
    }

    #[test]
    fn autolink_strips_trailing_punctuation() {
        let n = parse("Go to https://example.com.");
        let para = &n.children[0];
        let link = para
            .children
            .iter()
            .find(|c| c.kind == KIND_LINK)
            .expect("link node");
        assert_eq!(
            link.url.as_deref(),
            Some("https://example.com"),
            "trailing dot must NOT be part of the URL"
        );
        // The dot must remain in the trailing text node.
        let last_text = para
            .children
            .iter()
            .rev()
            .find(|c| c.kind == KIND_TEXT)
            .expect("trailing text");
        assert!(
            last_text.literal.as_deref().unwrap_or("").contains('.'),
            "trailing punctuation lost"
        );
    }

    #[test]
    fn autolink_inside_explicit_link_is_not_double_linked() {
        // [http://example.com](http://example.com) — the inner text run
        // is INSIDE a link node, so must NOT be auto-linked again.
        let n = parse("[http://example.com](http://example.com)");
        let para = &n.children[0];
        let link = &para.children[0];
        assert_eq!(link.kind, KIND_LINK);
        // The link's children should be exactly one text node, NOT a
        // nested link.
        assert_eq!(
            link.children.iter().filter(|c| c.kind == KIND_LINK).count(),
            0,
            "no nested autolink allowed inside explicit link"
        );
    }

    #[test]
    fn autolink_does_not_fire_inside_code_block() {
        // Code blocks must keep raw URLs as literal text — autolinking
        // them would corrupt code samples.
        let n = parse("```\nuse https://example.com\n```\n");
        let cb = &n.children[0];
        assert_eq!(cb.kind, KIND_CODE_BLOCK);
        assert!(
            cb.literal
                .as_deref()
                .unwrap_or("")
                .contains("https://example.com"),
            "code-block content must keep the URL verbatim"
        );
    }

    #[test]
    fn autolink_word_boundary_required() {
        // "abchttp://x.com" should NOT match — the http must be at a
        // word boundary.
        let n = parse("abchttp://example.com");
        let para = &n.children[0];
        let has_link = para.children.iter().any(|c| c.kind == KIND_LINK);
        assert!(!has_link, "autolink fired without word boundary");
    }
}
