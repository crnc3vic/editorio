//
//  MarkdownHeadingScan.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  Fence-aware ATX heading scan over raw markdown, producing UTF-16
//  offsets for `SplitAnchorMap`.
//
//  --------------------------------------------------------------------
//  Why not just reuse `SymbolOutline.symbols(in:language:)`
//  --------------------------------------------------------------------
//  It is the closest existing scanner and its `location` is already a
//  UTF-16 line-start offset, but it is *not fence-aware*: every `#`
//  comment inside a ```-fenced shell or Python block is reported as a
//  heading. That is harmless for the symbol-outline sidebar (a spurious
//  jump target) and fatal here — the renderer's AST does not emit those
//  as headings, so each one shifts the preview list by one ordinal and
//  every subsequent pair describes a different section.
//
//  The safety valve in `SplitAnchorMap.paired` would *catch* that (count
//  mismatch), but catching it means silently reverting to the
//  proportional sync this change exists to replace — on every document
//  containing a shell snippet, which for a developer-facing editor is
//  most of them. So the scan has to be right, not merely guarded.
//
//  It lives beside `SymbolOutline` rather than inside it because the two
//  have different contracts: the outline is a lenient UI affordance,
//  this is an alignment input where a false positive costs correctness.
//  Merging them would mean either making the outline stricter (a visible
//  behaviour change to a shipped feature, outside this change's scope)
//  or making this one lenient.
//
//  --------------------------------------------------------------------
//  Scope, and what is deliberately excluded
//  --------------------------------------------------------------------
//  Recognised: ATX headings, `^ {0,3}#{1,6}` followed by a space, tab or
//  end-of-line, outside fenced and indented code.
//
//  NOT recognised, each because the renderer's own view of it is not
//  reliably the same:
//   * **setext headings** (`Title` / `=====`). Excluded on purpose: a
//     `-----` line is a setext H2 after a paragraph but a thematic break
//     after a blank line, and getting that wrong *adds* a phantom anchor,
//     which is the expensive direction of error. The 5 MB fixture's six
//     `-------` lines are all thematic breaks (each preceded by a blank
//     line), so treating them as headings would have desynced the table
//     on the very fixture this change is verified against. A document
//     written entirely with setext headings therefore yields no anchors
//     and keeps the proportional fallback — correct-but-coarse, never
//     wrong.
//   * headings inside blockquotes (`> # Title`) — a different AST
//     nesting, so the renderer's top-level walk does not record them.
//   * HTML headings (`<h1>`) — not an AST heading node at all.
//

import Foundation

/// Fence-aware ATX heading scan. Pure and `NSString`-based so it can run
/// on a background queue against a detached snapshot.
enum MarkdownHeadingScan {

    /// ATX headings in `text`, in document order, as
    /// `SplitAnchorMap.Candidate` values whose `offset` is the UTF-16
    /// offset of the heading's line start.
    ///
    /// The line start (not the first `#`, and not the title text) is used
    /// because it is the offset a reader's "topmost visible character"
    /// naturally lands on when the heading is at the top of the viewport.
    ///
    /// - Parameter text: raw markdown. Must be a snapshot the caller owns
    ///   — see `FindTarget.contentSnapshot` (D-043) for why a live
    ///   `NSTextStorage.string` must never be scanned off-main.
    /// `underlined`: also titles over a line of `=` or `-`. The outline shows them; the split anchors leave them out.
    static func headings(in text: NSString, underlined: Bool = false) -> [SplitAnchorMap.Candidate] {
        let length = text.length
        var candidates: [SplitAnchorMap.Candidate] = []
        // Settings at the top may hold `# comments`, which are no headings.
        var lineStart = FrontMatter.length(in: text)
        /// The fence marker character (` or ~) we are currently inside,
        /// plus its run length. CommonMark requires the closing fence to
        /// use the same character and be at least as long, so tracking
        /// both prevents a ```` ``` ```` inside a ```` ~~~ ```` block from
        /// closing it.
        var openFence: (marker: unichar, count: Int)?
        /// The paragraph line directly above, for `underlined`.
        var paragraph: NSRange?

        while lineStart < length {
            var lineEnd = lineStart
            while lineEnd < length, text.character(at: lineEnd) != 0x0A { lineEnd += 1 }

            let indent = leadingIndentWidth(text, from: lineStart, to: lineEnd)
            let contentStart = lineStart + indent.characters

            if let fence = openFence {
                // Inside a fence: the only thing that matters is whether
                // this line closes it. Everything else, `#` included, is
                // literal code.
                if let closing = fenceRun(text, from: contentStart, to: lineEnd),
                   indent.columns <= 3,
                   closing.marker == fence.marker,
                   closing.count >= fence.count,
                   isBlank(text, from: contentStart + closing.count, to: lineEnd) {
                    openFence = nil
                }
            } else if indent.columns <= 3,
                      let opening = fenceRun(text, from: contentStart, to: lineEnd) {
                openFence = opening
            } else if indent.columns <= 3,
                      isATXHeading(text, from: contentStart, to: lineEnd) {
                // An indented code block needs 4 columns, so the ≤ 3 check
                // above also excludes `    # not a heading`.
                if let title = atxTitle(text, from: contentStart, to: lineEnd) {
                    candidates.append(SplitAnchorMap.Candidate(offset: lineStart, title: title))
                }
            }

            if underlined {
                let line = NSRange(location: lineStart, length: lineEnd - lineStart)
                if let title = paragraph, openFence == nil, indent.columns <= 3,
                   isUnderline(text, from: contentStart, to: lineEnd) {
                    candidates.append(SplitAnchorMap.Candidate(
                        offset: title.location, title: text.substring(with: title).trimmingCharacters(in: .whitespacesAndNewlines)))
                    paragraph = nil
                } else {
                    paragraph = openFence == nil && isParagraph(text, from: contentStart, to: lineEnd, columns: indent.columns,
                                                                goesOn: paragraph != nil) ? line : nil
                }
            }
            lineStart = lineEnd + 1
        }
        return candidates
    }

    // MARK: - Line classification

    /// Leading whitespace as both a character count and a *column* count
    /// (tab = 4 columns), because CommonMark's "≤ 3 spaces of indent"
    /// rule is expressed in columns while offsets are in characters.
    private static func leadingIndentWidth(_ text: NSString,
                                          from start: Int,
                                          to end: Int) -> (characters: Int, columns: Int) {
        var i = start
        var columns = 0
        while i < end {
            let c = text.character(at: i)
            if c == 0x20 { columns += 1 } else if c == 0x09 { columns += 4 } else { break }
            i += 1
        }
        return (i - start, columns)
    }

    /// A run of ≥ 3 identical fence markers starting at `start`, or `nil`.
    private static func fenceRun(_ text: NSString,
                                 from start: Int,
                                 to end: Int) -> (marker: unichar, count: Int)? {
        guard start < end else { return nil }
        let marker = text.character(at: start)
        guard marker == 0x60 /* ` */ || marker == 0x7E /* ~ */ else { return nil }
        var count = 0
        var i = start
        while i < end, text.character(at: i) == marker { count += 1; i += 1 }
        return count >= 3 ? (marker, count) : nil
    }

    /// `#{1,6}` followed by a space, tab, or end of line.
    ///
    /// The end-of-line case matters: `##` alone is a valid empty ATX
    /// heading in CommonMark and the AST emits a heading node for it, so
    /// rejecting it here would skew the ordinal pairing.
    private static func isATXHeading(_ text: NSString, from start: Int, to end: Int) -> Bool {
        guard start < end, text.character(at: start) == 0x23 /* # */ else { return false }
        var hashes = 0
        var i = start
        while i < end, text.character(at: i) == 0x23 { hashes += 1; i += 1 }
        guard hashes <= 6 else { return false }
        if i == end { return true }
        let next = text.character(at: i)
        return next == 0x20 || next == 0x09
    }

    /// Title text of an ATX heading line, with the leading hashes, the
    /// optional closing hash sequence (`## Title ##`) and surrounding
    /// whitespace removed. `nil` for an empty heading, which carries no
    /// usable text for the title cross-check but still counts as an
    /// anchor-worthy AST node — so callers get one fewer candidate than
    /// the AST has headings.
    ///
    /// That asymmetry is intentional and safe: it makes the count differ,
    /// the valve rejects the table, and sync falls back. An empty heading
    /// is rare enough that losing anchoring on those documents is a
    /// better trade than guessing at a pairing we cannot verify.
    private static func atxTitle(_ text: NSString, from start: Int, to end: Int) -> String? {
        var i = start
        while i < end, text.character(at: i) == 0x23 { i += 1 }
        var titleEnd = end
        // Strip the closing hash run and the whitespace on both sides of it.
        while titleEnd > i, isSpace(text.character(at: titleEnd - 1)) { titleEnd -= 1 }
        var hashEnd = titleEnd
        while hashEnd > i, text.character(at: hashEnd - 1) == 0x23 { hashEnd -= 1 }
        if hashEnd < titleEnd, hashEnd == i || isSpace(text.character(at: hashEnd - 1)) {
            titleEnd = hashEnd
            while titleEnd > i, isSpace(text.character(at: titleEnd - 1)) { titleEnd -= 1 }
        }
        while i < titleEnd, isSpace(text.character(at: i)) { i += 1 }
        guard i < titleEnd else { return nil }
        return text.substring(with: NSRange(location: i, length: titleEnd - i))
    }

    /// `===` or `---`, with spaces behind it at most.
    private static func isUnderline(_ text: NSString, from start: Int, to end: Int) -> Bool {
        guard start < end, [0x3D, 0x2D].contains(text.character(at: start)) else { return false }
        var i = start
        while i < end, text.character(at: i) == text.character(at: start) { i += 1 }
        return isBlank(text, from: i, to: end)
    }

    /// Not blank, and not the start of a heading, quote, list, table, HTML block or fence.
    private static func isParagraph(_ text: NSString, from start: Int, to end: Int, columns: Int, goesOn: Bool) -> Bool {
        guard !isBlank(text, from: start, to: end), columns <= 3 || goesOn else { return false }
        let first = text.character(at: start)
        if [0x23, 0x3E, 0x7C, 0x3C, 0x60, 0x7E].contains(first), first != 0x23 || isATXHeading(text, from: start, to: end),
           first != 0x60 && first != 0x7E || fenceRun(text, from: start, to: end) != nil { return false }
        var i = start
        if [0x2D, 0x2A, 0x2B].contains(first) { return i + 1 < end && !isSpace(text.character(at: i + 1)) }
        while i < end, (0x30...0x39).contains(text.character(at: i)) { i += 1 }
        return !(i > start && i + 1 < end && [0x2E, 0x29].contains(text.character(at: i)) && isSpace(text.character(at: i + 1)))
    }

    private static func isSpace(_ c: unichar) -> Bool { c == 0x20 || c == 0x09 || c == 0x0D }

    private static func isBlank(_ text: NSString, from start: Int, to end: Int) -> Bool {
        var i = start
        while i < end {
            if !isSpace(text.character(at: i)) { return false }
            i += 1
        }
        return true
    }
}
