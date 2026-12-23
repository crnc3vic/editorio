// EditorioCore — line ends for the Markdown parser

use std::borrow::Cow;

/// `source` with each CR that is not part of a CRLF as LF.
///
/// pulldown-cmark takes a file with CR line ends (classic Mac OS) for one line in some places, and
/// needs quadratic time for it. LF is one byte too, so every offset stays.
pub fn cr_as_lf(source: &str) -> Cow<'_, str> {
    let bytes = source.as_bytes();
    let is_lone = |at: usize| bytes[at] == b'\r' && bytes.get(at + 1) != Some(&b'\n');
    if !(0..bytes.len()).any(is_lone) {
        return Cow::Borrowed(source);
    }
    let changed = (0..bytes.len())
        .map(|at| if is_lone(at) { b'\n' } else { bytes[at] })
        .collect();
    // One ASCII byte takes the place of another, so this never fails.
    String::from_utf8(changed).map_or(Cow::Borrowed(source), Cow::Owned)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_a_lone_cr_changes() {
        assert_eq!(cr_as_lf("a\rb\r\nc\n\r\r\né\r"), "a\nb\r\nc\n\n\r\né\n");
        assert!(matches!(cr_as_lf("a\r\nb\n"), Cow::Borrowed(_)));
    }
}
