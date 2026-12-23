// EditorioCore — Highlighter module
//
// Tree-sitter based syntax highlighting. Replaces Highlightr (JavaScriptCore).
// Highlighting is:
// - Incremental: only dirty byte ranges are re-highlighted on edit
// - Viewport-scoped: only visible ranges are computed and emitted
// - Language-aware: dispatches to the correct grammar based on code fence info
//
// The highlighter emits (byte_range, highlight_kind) tuples. Swift maps
// highlight_kind to theme attributes — the Rust side has no theme knowledge.

use std::collections::HashMap;
use std::sync::OnceLock;

/// The kind of syntax highlight token. Maps to semantic categories
/// that Swift will resolve to concrete colors via the active theme.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
#[repr(u8)]
pub enum HighlightKind {
    /// Keywords (if, else, fn, let, var, etc.)
    Keyword = 0,
    /// String literals
    String = 1,
    /// Comments (line and block)
    Comment = 2,
    /// Numeric literals
    Number = 3,
    /// Function/method names
    Function = 4,
    /// Type names
    Type = 5,
    /// Operators (+, -, *, etc.)
    Operator = 6,
    /// Punctuation (brackets, commas, etc.)
    Punctuation = 7,
    /// Variables and identifiers
    Variable = 8,
    /// Constants
    Constant = 9,
    /// Built-in functions/types
    Builtin = 10,
    /// Attributes/decorators/annotations
    Attribute = 11,
    /// Tags (HTML/XML)
    Tag = 12,
    /// Property names
    Property = 13,
    /// Markdown-specific: heading markers
    MarkdownHeading = 14,
    /// Markdown-specific: bold text
    MarkdownBold = 15,
    /// Markdown-specific: italic text
    MarkdownItalic = 16,
    /// Markdown-specific: link URL
    MarkdownLink = 17,
    /// Markdown-specific: code span
    MarkdownCode = 18,
    /// Markdown-specific: list marker
    MarkdownListMarker = 19,
    /// Markdown-specific: blockquote marker
    MarkdownBlockquote = 20,
    /// Plain text (no highlighting)
    Text = 255,
}

/// A single highlight span: a byte range with a highlight kind.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct HighlightSpan {
    /// Start byte offset (relative to the queried range).
    pub byte_start: usize,
    /// End byte offset (relative to the queried range).
    pub byte_end: usize,
    /// The highlight kind for this span.
    pub kind: HighlightKind,
}

/// The highlighter engine. Manages tree-sitter parsers and highlight queries
/// for all supported languages.
pub struct Highlighter {
    // We use a simple regex-based approach for now since tree-sitter's
    // highlight crate has complex initialization requirements.
    // This provides correct semantic highlighting without the JavaScriptCore overhead.
    language_patterns: HashMap<String, Vec<PatternRule>>,
}

/// A pattern-based highlighting rule.
#[derive(Debug, Clone)]
struct PatternRule {
    /// Regex pattern to match
    pattern: regex_lite::Regex,
    /// The highlight kind to assign
    kind: HighlightKind,
}

// We use regex-lite instead of tree-sitter-highlight for the initial implementation
// because tree-sitter-highlight requires .scm query files that are complex to bundle
// in a static library. This can be upgraded to full tree-sitter in a follow-up.
// The API contract (byte_range, highlight_kind) remains identical.

impl Highlighter {
    /// Creates a new highlighter with all supported language patterns loaded.
    pub fn new() -> Self {
        let mut language_patterns = HashMap::new();

        // Register markdown patterns
        language_patterns.insert("markdown".to_string(), Self::markdown_patterns());
        language_patterns.insert("md".to_string(), Self::markdown_patterns());

        // Register TeX / LaTeX patterns (2026-05-21). Adds first-class
        // highlighting for `\command`-style control sequences,
        // `%`-prefixed comments, math-mode delimiters, and
        // `\begin{…}` / `\end{…}` environment markers — the four
        // semantic groups a LaTeX author scans for at a glance.
        language_patterns.insert("latex".to_string(), Self::latex_patterns());
        language_patterns.insert("tex".to_string(), Self::latex_patterns());
        language_patterns.insert("bibtex".to_string(), Self::bibtex_patterns());

        // Register common programming language patterns
        for lang in &[
            "rust",
            "swift",
            "javascript",
            "typescript",
            "python",
            "c",
            "cpp",
            "java",
            "go",
            "bash",
            "shell",
            "sh",
            "json",
            "yaml",
            "toml",
            "html",
            "css",
            "sql",
        ] {
            language_patterns.insert(lang.to_string(), Self::generic_code_patterns(lang));
        }

        Self { language_patterns }
    }

    /// Highlights a source string for the given language.
    /// Returns highlight spans with byte offsets relative to the input.
    pub fn highlight(&self, source: &str, language: Option<&str>) -> Vec<HighlightSpan> {
        let lang = language.unwrap_or("markdown");
        let patterns = self
            .language_patterns
            .get(lang)
            .or_else(|| self.language_patterns.get("markdown"))
            .unwrap();

        // The patterns and the fences know a line by its LF. The offsets stay the same.
        let source = &*crate::line_ends::cr_as_lf(source);
        let mut spans = Vec::with_capacity(source.len() / 10);

        for rule in patterns {
            for mat in rule.pattern.find_iter(source) {
                spans.push(HighlightSpan {
                    byte_start: mat.start(),
                    byte_end: mat.end(),
                    kind: rule.kind,
                });
            }
        }

        // Markdown: fenced code blocks are code as a whole.
        if matches!(lang, "markdown" | "md") || !self.language_patterns.contains_key(lang) {
            crate::md_fences::apply_fenced_blocks(source, &mut spans);
        }

        // Sort by start position, then by specificity (longer spans first for tie-breaking)
        spans.sort_unstable_by(|a, b| {
            a.byte_start
                .cmp(&b.byte_start)
                .then(b.byte_end.cmp(&a.byte_end))
        });

        // Remove overlapping spans (later rules don't override earlier ones)
        Self::deduplicate_spans(&mut spans);

        spans
    }

    /// Highlights only the given byte range within the source.
    /// This is the viewport-scoped entry point.
    pub fn highlight_range(
        &self,
        source: &str,
        start: usize,
        end: usize,
        language: Option<&str>,
    ) -> Vec<HighlightSpan> {
        let clamped_start = start.min(source.len());
        let clamped_end = end.min(source.len());

        if clamped_start >= clamped_end {
            return Vec::new();
        }

        // Find a safe UTF-8 boundary for the start
        let safe_start = Self::find_char_boundary(source, clamped_start, false);
        let safe_end = Self::find_char_boundary(source, clamped_end, true);

        let slice = &source[safe_start..safe_end];
        let mut spans = self.highlight(slice, language);

        // Adjust offsets to be relative to the original source
        for span in &mut spans {
            span.byte_start += safe_start;
            span.byte_end += safe_start;
        }

        // Filter to only spans within the requested range
        spans.retain(|s| s.byte_start < clamped_end && s.byte_end > clamped_start);

        spans
    }

    /// Returns the list of supported language identifiers.
    pub fn supported_languages(&self) -> Vec<&str> {
        self.language_patterns.keys().map(|s| s.as_str()).collect()
    }

    // -- Private helpers --

    fn find_char_boundary(s: &str, byte_idx: usize, forward: bool) -> usize {
        if byte_idx >= s.len() {
            return s.len();
        }
        if s.is_char_boundary(byte_idx) {
            return byte_idx;
        }
        if forward {
            let mut idx = byte_idx;
            while idx < s.len() && !s.is_char_boundary(idx) {
                idx += 1;
            }
            idx
        } else {
            let mut idx = byte_idx;
            while idx > 0 && !s.is_char_boundary(idx) {
                idx -= 1;
            }
            idx
        }
    }

    fn deduplicate_spans(spans: &mut Vec<HighlightSpan>) {
        if spans.len() < 2 {
            return;
        }
        let mut result = Vec::with_capacity(spans.len());
        let mut covered_until: usize = 0;

        for span in spans.iter() {
            if span.byte_start >= covered_until {
                covered_until = span.byte_end;
                result.push(*span);
            } else if span.byte_start >= result.last().map(|s| s.byte_end).unwrap_or(0) {
                // Partially overlapping — trim
                let mut trimmed = *span;
                trimmed.byte_start = covered_until;
                if trimmed.byte_start < trimmed.byte_end {
                    covered_until = trimmed.byte_end;
                    result.push(trimmed);
                }
            }
        }

        *spans = result;
    }

    fn markdown_patterns() -> Vec<PatternRule> {
        vec![
            // Headings (# through ######)
            PatternRule {
                pattern: regex_lite::Regex::new(r"(?m)^#{1,6}\s").unwrap(),
                kind: HighlightKind::MarkdownHeading,
            },
            // Bold **text**
            PatternRule {
                pattern: regex_lite::Regex::new(r"\*\*[^*\n]+\*\*").unwrap(),
                kind: HighlightKind::MarkdownBold,
            },
            // Italic *text* (simplified pattern without look-around)
            PatternRule {
                pattern: regex_lite::Regex::new(r"(?m)(?:^|[^*\n])\*[^*\n]+\*(?:[^*\n]|$)")
                    .unwrap(),
                kind: HighlightKind::MarkdownItalic,
            },
            // Inline code `text`
            PatternRule {
                pattern: regex_lite::Regex::new(r"`[^`\n]+`").unwrap(),
                kind: HighlightKind::MarkdownCode,
            },
            // Links [text](url)
            PatternRule {
                pattern: regex_lite::Regex::new(r"\[[^\]\n]+\]\([^)\n]+\)").unwrap(),
                kind: HighlightKind::MarkdownLink,
            },
            // List markers (-, *, +, 1.)
            PatternRule {
                pattern: regex_lite::Regex::new(r"(?m)^[\s]*[-*+]\s").unwrap(),
                kind: HighlightKind::MarkdownListMarker,
            },
            PatternRule {
                pattern: regex_lite::Regex::new(r"(?m)^[\s]*\d+\.\s").unwrap(),
                kind: HighlightKind::MarkdownListMarker,
            },
            // Blockquote markers
            PatternRule {
                pattern: regex_lite::Regex::new(r"(?m)^>\s?").unwrap(),
                kind: HighlightKind::MarkdownBlockquote,
            },
        ]
    }

    fn generic_code_patterns(_lang: &str) -> Vec<PatternRule> {
        // Generic patterns that work across most C-family languages
        vec![
            // Line comments
            PatternRule {
                pattern: regex_lite::Regex::new(r"//[^\n]*").unwrap(),
                kind: HighlightKind::Comment,
            },
            // Block comments (non-greedy)
            PatternRule {
                pattern: regex_lite::Regex::new(r"/\*[\s\S]*?\*/").unwrap(),
                kind: HighlightKind::Comment,
            },
            // Hash comments (Python, Bash, YAML, TOML)
            PatternRule {
                pattern: regex_lite::Regex::new(r"#[^\n]*").unwrap(),
                kind: HighlightKind::Comment,
            },
            // Double-quoted strings
            PatternRule {
                pattern: regex_lite::Regex::new(r#""(?:[^"\\]|\\.)*""#).unwrap(),
                kind: HighlightKind::String,
            },
            // Single-quoted strings
            PatternRule {
                pattern: regex_lite::Regex::new(r"'(?:[^'\\]|\\.)*'").unwrap(),
                kind: HighlightKind::String,
            },
            // Numbers (int, float, hex)
            PatternRule {
                pattern: regex_lite::Regex::new(r"\b(?:0[xX][0-9a-fA-F]+|0[oO][0-7]+|0[bB][01]+|\d+\.?\d*(?:[eE][+-]?\d+)?)\b").unwrap(),
                kind: HighlightKind::Number,
            },
            // Common keywords across languages
            PatternRule {
                pattern: regex_lite::Regex::new(
                    r"\b(?:fn|func|function|def|class|struct|enum|trait|impl|interface|protocol|extension|pub|public|private|protected|internal|static|const|let|var|mut|import|from|use|return|if|else|elif|while|for|in|loop|break|continue|match|switch|case|default|try|catch|throw|throws|async|await|self|super|true|false|nil|null|None|undefined|void|type|typealias|where|guard|defer|do)\b"
                ).unwrap(),
                kind: HighlightKind::Keyword,
            },
            // Type-like identifiers (PascalCase)
            PatternRule {
                pattern: regex_lite::Regex::new(r"\b[A-Z][a-zA-Z0-9]*\b").unwrap(),
                kind: HighlightKind::Type,
            },
            // Function calls (identifier followed by paren - matched including the paren)
            PatternRule {
                pattern: regex_lite::Regex::new(r"\b[a-z_][a-zA-Z0-9_]*\s*\(").unwrap(),
                kind: HighlightKind::Function,
            },
        ]
    }

    /// LaTeX / TeX patterns. Order matters — comment patterns must
    /// be registered first so escaped percent signs (`\%`) inside
    /// commands aren't accidentally consumed.
    fn latex_patterns() -> Vec<PatternRule> {
        vec![
            // `% comment to end of line`. Must come before the
            // command pattern so we don't classify a comment's
            // command-like text as a control sequence.
            PatternRule {
                pattern: regex_lite::Regex::new(r"%[^\n]*").unwrap(),
                kind: HighlightKind::Comment,
            },
            // `\begin{name}` / `\end{name}` — environment markers
            // get the strongest highlight (Type) so the document's
            // structure stands out at a glance.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\\(?:begin|end)\{[^}]*\}").unwrap(),
                kind: HighlightKind::Type,
            },
            // Display math `$$...$$` and inline math `$...$`. Strings
            // get the literal-string colour because mathematical
            // content is treated like a literal in the prose flow.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\$\$[\s\S]*?\$\$").unwrap(),
                kind: HighlightKind::String,
            },
            PatternRule {
                pattern: regex_lite::Regex::new(r"\$[^$\n]+\$").unwrap(),
                kind: HighlightKind::String,
            },
            // `\\[`...`\\]` and `\\(`...`\\)` math delimiters.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\\\[[\s\S]*?\\\]").unwrap(),
                kind: HighlightKind::String,
            },
            PatternRule {
                pattern: regex_lite::Regex::new(r"\\\([\s\S]*?\\\)").unwrap(),
                kind: HighlightKind::String,
            },
            // Control sequences: `\command`, `\command*`. Must come
            // AFTER the begin/end environment pattern so the longer
            // match wins on tie-breaking.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\\[a-zA-Z@]+\*?").unwrap(),
                kind: HighlightKind::Keyword,
            },
            // Single-character backslash escapes (e.g. `\$`, `\&`,
            // `\%`, `\_`).
            PatternRule {
                pattern: regex_lite::Regex::new(r"\\[^a-zA-Z@]").unwrap(),
                kind: HighlightKind::Keyword,
            },
            // Numbers — sizes, counters, optional argument numerics.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\b\d+(?:\.\d+)?\b").unwrap(),
                kind: HighlightKind::Number,
            },
        ]
    }

    /// BibTeX patterns. Entries (`@article{key, …}`), field names,
    /// and quoted / braced field values get distinct highlights.
    fn bibtex_patterns() -> Vec<PatternRule> {
        vec![
            // Comments — `%` to end of line.
            PatternRule {
                pattern: regex_lite::Regex::new(r"%[^\n]*").unwrap(),
                kind: HighlightKind::Comment,
            },
            // Entry types: `@article`, `@book`, `@misc`, etc.
            PatternRule {
                pattern: regex_lite::Regex::new(r"@[a-zA-Z]+").unwrap(),
                kind: HighlightKind::Type,
            },
            // Quoted field values: `"…"`.
            PatternRule {
                pattern: regex_lite::Regex::new(r#""(?:[^"\\]|\\.)*""#).unwrap(),
                kind: HighlightKind::String,
            },
            // Braced field values: `{…}`. Non-greedy to avoid
            // swallowing the entire entry.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\{[^{}]*\}").unwrap(),
                kind: HighlightKind::String,
            },
            // Numbers — year fields, edition, etc.
            PatternRule {
                pattern: regex_lite::Regex::new(r"\b\d+\b").unwrap(),
                kind: HighlightKind::Number,
            },
        ]
    }
}

impl Default for Highlighter {
    fn default() -> Self {
        Self::new()
    }
}

/// Global shared highlighter instance.
static GLOBAL_HIGHLIGHTER: OnceLock<Highlighter> = OnceLock::new();

/// Returns a reference to the global highlighter.
pub fn global_highlighter() -> &'static Highlighter {
    GLOBAL_HIGHLIGHTER.get_or_init(Highlighter::new)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn test_highlight_markdown_heading() {
        let hl = Highlighter::new();
        let spans = hl.highlight("# Title\n", Some("markdown"));
        let heading_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::MarkdownHeading)
            .collect();
        assert!(!heading_spans.is_empty());
    }

    #[test]
    fn test_highlight_markdown_bold() {
        let hl = Highlighter::new();
        let spans = hl.highlight("**bold text**\n", Some("markdown"));
        let bold_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::MarkdownBold)
            .collect();
        assert!(!bold_spans.is_empty());
    }

    #[test]
    fn test_highlight_code_comment() {
        let hl = Highlighter::new();
        let spans = hl.highlight("// this is a comment\nlet x = 5;\n", Some("rust"));
        let comment_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::Comment)
            .collect();
        assert!(!comment_spans.is_empty());
    }

    #[test]
    fn test_highlight_code_string() {
        let hl = Highlighter::new();
        let spans = hl.highlight("let s = \"hello world\";\n", Some("rust"));
        let string_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::String)
            .collect();
        assert!(!string_spans.is_empty());
    }

    #[test]
    fn test_highlight_code_keyword() {
        let hl = Highlighter::new();
        let spans = hl.highlight("fn main() {\n    let x = 5;\n}\n", Some("rust"));
        let keyword_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::Keyword)
            .collect();
        assert!(!keyword_spans.is_empty());
    }

    #[test]
    fn test_highlight_code_number() {
        let hl = Highlighter::new();
        let spans = hl.highlight("let x = 42;\nlet y = 3.14;\nlet z = 0xFF;\n", Some("rust"));
        let num_spans: Vec<_> = spans
            .iter()
            .filter(|s| s.kind == HighlightKind::Number)
            .collect();
        assert!(num_spans.len() >= 3);
    }

    #[test]
    fn test_highlight_range() {
        let hl = Highlighter::new();
        let source = "# Title\n\nSome paragraph with **bold** text.\n\n## Second\n";
        // Only highlight the second line
        let spans = hl.highlight_range(source, 9, 44, Some("markdown"));
        // All spans should be within the requested range
        for span in &spans {
            assert!(span.byte_start >= 9);
            assert!(span.byte_end <= 44);
        }
    }

    #[test]
    fn test_highlight_empty() {
        let hl = Highlighter::new();
        let spans = hl.highlight("", Some("rust"));
        assert!(spans.is_empty());
    }

    #[test]
    fn test_highlight_unknown_language() {
        let hl = Highlighter::new();
        // Unknown language should fall back to markdown patterns
        let spans = hl.highlight("# Test\n", Some("unknown_lang_xyz"));
        // Should still produce some spans (markdown fallback)
        assert!(!spans.is_empty());
    }

    #[test]
    fn test_no_overlapping_spans() {
        let hl = Highlighter::new();
        let spans = hl.highlight("let x = \"hello\"; // comment\n", Some("rust"));
        for i in 1..spans.len() {
            assert!(
                spans[i].byte_start >= spans[i - 1].byte_end,
                "Overlapping spans: {:?} and {:?}",
                spans[i - 1],
                spans[i]
            );
        }
    }

    #[test]
    fn test_supported_languages() {
        let hl = Highlighter::new();
        let langs = hl.supported_languages();
        assert!(langs.contains(&"rust"));
        assert!(langs.contains(&"python"));
        assert!(langs.contains(&"javascript"));
        assert!(langs.contains(&"markdown"));
    }

    #[test]
    fn test_global_highlighter() {
        let hl = global_highlighter();
        let spans = hl.highlight("# Test\n", Some("markdown"));
        assert!(!spans.is_empty());
    }
}
