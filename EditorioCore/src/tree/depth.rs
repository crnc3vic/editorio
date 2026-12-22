// EditorioCore — a limit for the nesting of the Markdown tree

use super::*;

/// Quotes, lists and formatting nested deeper than this are left out and their content moves up to
/// this depth. The Swift side walks the tree recursively, so a file of nothing but `>` would end the
/// app. Same value as `MarkdownParser.maxDepth`, for the cmark-gfm tree.
const MAX_DEPTH: usize = 60;

/// Can hold others of its kind without end.
fn is_nestable(kind: u8) -> bool {
    matches!(
        kind,
        KIND_BLOCKQUOTE
            | KIND_LIST
            | KIND_LIST_ITEM
            | KIND_TASK_LIST_ITEM
            | KIND_EMPHASIS
            | KIND_STRONG
            | KIND_STRIKETHROUGH
            | KIND_LINK
            | KIND_IMAGE
            | KIND_UNKNOWN
    )
}

/// Puts a finished node into `parent`, or only what is in it when it is too deep.
pub(super) fn attach(mut node: Node, parent: &mut Node, ancestors: usize) {
    if ancestors <= MAX_DEPTH || !is_nestable(node.kind) {
        parent.children.push(node);
    } else if parent.children.is_empty() {
        // No copy: a list can be long and a thousand levels deep.
        parent.children = node.children;
    } else {
        parent.children.append(&mut node.children);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn depth_and_text(node: &Node, text: &mut String) -> usize {
        text.push_str(node.literal.as_deref().unwrap_or(""));
        let deepest = node.children.iter().map(|n| depth_and_text(n, text)).max();
        1 + deepest.unwrap_or(0)
    }

    #[test]
    fn deep_nesting_is_cut_and_keeps_the_text() {
        let list: String = (0..300)
            .map(|n| format!("{}- i{n}\n", " ".repeat(2 * n)))
            .collect();
        for (source, wanted) in [
            (format!("{}x\n\nend", "> ".repeat(5000)), vec!["x", "end"]),
            (
                "*a **b ".repeat(2000) + &"** *".repeat(2000),
                vec!["a", "b"],
            ),
            (list, vec!["i0", "i59", "i299"]),
            (format!("{}```\ncode\n", "> ".repeat(500)), vec!["code"]),
        ] {
            let mut text = String::new();
            let depth = depth_and_text(&build_tree(&source), &mut text);
            assert!(depth <= MAX_DEPTH + 4, "{depth}");
            for part in wanted {
                assert!(text.contains(part), "{part}");
            }
        }
    }
}
