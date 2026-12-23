// EditorioCore — fenced code blocks for the markdown highlighter.
//
// The markdown highlighter is line-pattern based. Without block awareness,
// inline-code and emphasis patterns ran across lines and fences: a closing
// "```" opened an "inline code" span that swallowed the prose after it, so
// whole screens were coloured as code and real code blocks as prose. This
// module finds the fenced blocks (CommonMark: up to 3 spaces of indent,
// 3 or more "`" or "~", closed by the same marker at least as long, with no
// info string; unclosed blocks run to the end) so they are coloured as code
// and nothing else is matched inside them.

/// A fence line: marker byte, run length, whether an info string follows.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct Fence {
    marker: u8,
    length: usize,
    has_info: bool,
}

fn parse_fence(line: &[u8]) -> Option<Fence> {
    let indent = line.iter().take_while(|&&b| b == b' ').count();
    if indent > 3 {
        return None;
    }
    let rest = &line[indent..];
    let marker = *rest.first()?;
    if marker != b'`' && marker != b'~' {
        return None;
    }
    let length = rest.iter().take_while(|&&b| b == marker).count();
    if length < 3 {
        return None;
    }
    let info = &rest[length..];
    if marker == b'`' && info.contains(&b'`') {
        return None; // inline code, not a fence
    }
    let has_info = info.iter().any(|&b| !matches!(b, b' ' | b'\t' | b'\r'));
    Some(Fence {
        marker,
        length,
        has_info,
    })
}

use crate::highlighter::{HighlightKind, HighlightSpan};

/// Colour the fenced code blocks of `source` as code: drop every span that
/// overlaps a block (O(log blocks) each) and add one code span per block.
pub fn apply_fenced_blocks(source: &str, spans: &mut Vec<HighlightSpan>) {
    let blocks = fenced_blocks(source);
    if blocks.is_empty() {
        return;
    }
    spans.retain(|s| {
        let i = blocks.partition_point(|&(_, end)| end <= s.byte_start);
        i == blocks.len() || blocks[i].0 >= s.byte_end
    });
    spans.extend(blocks.iter().map(|&(start, end)| HighlightSpan {
        byte_start: start,
        byte_end: end,
        kind: HighlightKind::MarkdownCode,
    }));
}

/// Byte ranges of the fenced code blocks in `source`, fence lines included.
pub fn fenced_blocks(source: &str) -> Vec<(usize, usize)> {
    let bytes = source.as_bytes();
    let mut blocks = Vec::new();
    let mut open: Option<(Fence, usize)> = None;
    let mut line_start = 0;
    while line_start < bytes.len() {
        let line_end = bytes[line_start..]
            .iter()
            .position(|&b| b == b'\n')
            .map_or(bytes.len(), |p| line_start + p + 1);
        let content = &bytes[line_start..line_end];
        let content = content.strip_suffix(b"\n").unwrap_or(content);
        if let Some(fence) = parse_fence(content) {
            match open {
                None => open = Some((fence, line_start)),
                Some((opener, start)) => {
                    if fence.marker == opener.marker
                        && fence.length >= opener.length
                        && !fence.has_info
                    {
                        blocks.push((start, line_end));
                        open = None;
                    }
                }
            }
        }
        line_start = line_end;
    }
    if let Some((_, start)) = open {
        blocks.push((start, bytes.len()));
    }
    blocks
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn lines_that_end_in_cr_have_the_colours_of_lf() {
        let hl = crate::highlighter::Highlighter::new();
        let lf = "# Title\n\n```rust\nlet a = 1;\n```\n\n- prose **bold** and `code`\n\n> é\n";
        let spans = |text: &str| {
            let spans = hl.highlight(text, Some("markdown"));
            spans
                .iter()
                .map(|s| (s.byte_start, s.byte_end, s.kind))
                .collect::<Vec<_>>()
        };
        assert!(spans(lf).len() > 3);
        assert_eq!(spans(&lf.replace('\n', "\r")), spans(lf));
    }

    #[test]
    fn test_fenced_block_is_code_and_prose_after_it_is_not() {
        let hl = crate::highlighter::Highlighter::new();
        let src = "```rust\nlet a = `x`;\n```\n\nprose **bold** and `code`\n";
        let spans = hl.highlight(src, Some("markdown"));
        let block = src.find("\n\n").unwrap() + 1;
        assert!(spans.iter().any(|s| s.byte_start == 0
            && s.byte_end == block
            && s.kind == HighlightKind::MarkdownCode));
        assert!(
            spans
                .iter()
                .all(|s| s.byte_start >= block || s.byte_end <= block),
            "no span crosses the block end"
        );
        assert!(spans
            .iter()
            .any(|s| s.kind == HighlightKind::MarkdownBold && s.byte_start > block));
        let code = src.rfind("`code`").unwrap();
        assert!(spans
            .iter()
            .any(|s| s.byte_start == code && s.kind == HighlightKind::MarkdownCode));
    }

    #[test]
    fn closed_and_unclosed_blocks() {
        let src = "a\n```rust\nfn x() {}\n```\nb `c` d\n~~~~\n```\n~~~~\n```js\nopen\n";
        let blocks = fenced_blocks(src);
        assert_eq!(blocks.len(), 3);
        assert_eq!(&src[blocks[0].0..blocks[0].1], "```rust\nfn x() {}\n```\n");
        assert_eq!(&src[blocks[1].0..blocks[1].1], "~~~~\n```\n~~~~\n");
        assert_eq!(&src[blocks[2].0..blocks[2].1], "```js\nopen\n");
    }

    #[test]
    fn inline_backticks_and_deep_indent_are_not_fences() {
        assert!(fenced_blocks("``` `x`\ntext\n").is_empty());
        assert!(fenced_blocks("    ```\ncode\n    ```\n").is_empty());
        assert!(fenced_blocks("``\n").is_empty());
    }

    #[test]
    fn closing_fence_must_be_bare_and_long_enough() {
        let src = "````\n```\n```` x\n````\nafter\n";
        let blocks = fenced_blocks(src);
        assert_eq!(blocks, vec![(0, src.len() - "after\n".len())]);
    }
}
