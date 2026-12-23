// EditorioCore — numbers for footnotes in the Markdown tree

use super::*;
use std::collections::HashMap;

/// Footnotes get their numbers in the order in which the text points to them, as in cmark-gfm.
pub(super) struct Footnotes(HashMap<String, usize>);

impl Footnotes {
    pub(super) fn in_source(source: &str) -> Self {
        let mut numbers = HashMap::new();
        // A note can stand before its mark, so the marks are read first. Most texts have none.
        if source.contains("[^") {
            for event in Parser::new_ext(source, options()) {
                if let Event::FootnoteReference(name) = event {
                    let next = numbers.len() + 1;
                    numbers.entry(name.to_lowercase()).or_insert(next);
                }
            }
        }
        Self(numbers)
    }

    /// The number of a note in superscript digits, which need no node of their own in the tree.
    fn mark(&self, name: &str) -> Option<String> {
        let number = self.0.get(&name.to_lowercase())?;
        Some(number.to_string().chars().map(superscript).collect())
    }

    /// The mark in the text that points to a note.
    pub(super) fn reference(&self, name: &str, parent: &Node) -> Node {
        let before = parent.children.last().and_then(|n| n.literal.as_deref());
        let mut mark = self.mark(name).unwrap_or_default();
        if before.is_some_and(|text| text.ends_with(is_superscript)) {
            // Two notes at one place: ¹ ² and not ¹².
            mark.insert(0, '\u{2009}');
        }
        text(mark)
    }

    /// A node for the note itself. `finish` puts its mark in front of the text. A note without a mark in
    /// the text has no number.
    pub(super) fn definition(&self, name: &str) -> Node {
        let mut node = Node::new(KIND_UNKNOWN);
        node.literal = self.mark(name);
        node
    }
}

/// Puts the mark of a note in front of its text.
pub(super) fn finish(node: &mut Node) {
    if node.kind != KIND_UNKNOWN {
        return;
    }
    let Some(mark) = node.literal.take() else {
        return;
    };
    let mark = text(mark + " ");
    match node.children.first_mut() {
        Some(first) if first.kind == KIND_PARAGRAPH => first.children.insert(0, mark),
        _ => {
            let mut paragraph = Node::new(KIND_PARAGRAPH);
            paragraph.children.push(mark);
            node.children.insert(0, paragraph);
        }
    }
}

fn text(literal: String) -> Node {
    let mut node = Node::new(KIND_TEXT);
    node.literal = Some(literal);
    node
}

const DIGITS: [char; 10] = ['⁰', '¹', '²', '³', '⁴', '⁵', '⁶', '⁷', '⁸', '⁹'];

fn superscript(digit: char) -> char {
    digit.to_digit(10).map_or(digit, |d| DIGITS[d as usize])
}

fn is_superscript(c: char) -> bool {
    DIGITS.contains(&c)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn text_of(source: &str) -> String {
        fn add(node: &Node, out: &mut String) {
            out.push_str(node.literal.as_deref().unwrap_or(""));
            node.children.iter().for_each(|n| add(n, out));
            if node.kind == KIND_PARAGRAPH {
                out.push('|');
            }
        }
        let mut out = String::new();
        add(&build_tree(source), &mut out);
        out
    }

    #[test]
    fn marks_point_to_notes() {
        for (source, wanted) in [
            (
                "A[^x], b[^y], a[^x].\n\n[^y]: Y\n\n[^x]: X\n",
                "A¹, b², a¹.|² Y|¹ X|",
            ),
            (
                "Two[^a][^b]\n\n[^a]: A\n\n[^b]: B\n",
                "Two¹\u{2009}²|¹ A|² B|",
            ),
            ("[^u]: Unused\n\nB[^K]\n\n[^k]: K\n", "Unused|B¹|¹ K|"),
            ("[^n]: Before\n\nIt[^n]\n", "¹ Before|It¹|"),
            (
                "Code[^c]\n\n[^c]:\n    ```\n    x\n    ```\n",
                "Code¹|¹ |x\n",
            ),
            (
                "No note[^none], `[^1]`, \\[^1]\n",
                "No note[^none], [^1], [^1]|",
            ),
        ] {
            assert_eq!(text_of(source), wanted, "{source:?}");
        }
    }

    #[test]
    fn numbers_over_nine_have_more_digits() {
        let source: String = (1..=12).map(|n| format!("n[^{n}] ")).collect::<String>()
            + "\n\n"
            + &(1..=12)
                .map(|n| format!("[^{n}]: t\n\n"))
                .collect::<String>();
        assert!(text_of(&source).contains("n¹¹ n¹²|"));
    }
}
