//
//  MarkdownFormat.swift
//  Editorio
//
//  Bold, headings, lists, links: what each Format command does to Markdown text.
//  Pure text in, one edit out, so every rule can be tested without a window.
//

import Foundation

struct MarkdownEdit: Equatable {
    /// What is replaced, with what, and what is selected in the new text afterwards.
    var range: NSRange
    var text: String
    var selection: NSRange
}

enum MarkdownFormat {
    enum Inline { case bold, italic, strikethrough, code }
    enum Block { case bullets, numbers, tasks, quote }

    // MARK: - Bold, italic, strikethrough, code

    /// Puts the marks around the selection or the word at the caret, or takes them away when they are there.
    static func toggle(_ style: Inline, in text: NSString, selection: NSRange) -> MarkdownEdit? {
        if selection.length == 0 { return toggleAtCaret(style, in: text, caret: selection.location) }
        let parts = pieces(of: selection, in: text)
        guard !parts.isEmpty else { return nil }
        let hits = parts.map { wrapped($0, by: style, in: text) }
        let isOff = hits.allSatisfy { $0 != nil }
        // What each piece becomes: marks, text, marks.
        let changes = zip(parts, hits).map { part, hit -> (range: NSRange, before: String, inner: String, after: String) in
            if let hit {
                let mark = text.substring(with: NSRange(location: hit.outer.location, length: hit.inner.location - hit.outer.location))
                let inner = text.substring(with: hit.inner)
                return isOff ? (hit.outer, "", inner, "") : (hit.outer, mark, inner, mark)
            }
            let inner = removingInner(style, from: text.substring(with: part))
            let (before, after) = marks(for: style, around: inner)
            return (part, before, inner, after)
        }
        let start = changes[0].range.location
        var result = "", position = start
        var selected = NSRange(location: start + changes[0].before.utf16.count, length: 0)
        for change in changes {
            result += text.substring(with: NSRange(location: position, length: change.range.location - position))
            result += change.before + change.inner
            selected.length = start + result.utf16.count - selected.location
            result += change.after
            position = NSMaxRange(change.range)
        }
        return MarkdownEdit(range: NSRange(location: start, length: position - start), text: result, selection: selected)
    }

    private static func toggleAtCaret(_ style: Inline, in text: NSString, caret: Int) -> MarkdownEdit {
        let empty = NSRange(location: caret, length: 0)
        let word = self.word(at: caret, in: text)
        if let hit = wrapped(word ?? empty, by: style, in: text) {
            let closing = NSMaxRange(hit.outer) - NSMaxRange(hit.inner)
            if word != nil, caret == NSMaxRange(hit.inner) {
                // ⌘B, a word, ⌘B again: the caret steps out behind the marks.
                return MarkdownEdit(range: empty, text: "", selection: NSRange(location: caret + closing, length: 0))
            }
            let opening = hit.inner.location - hit.outer.location
            return MarkdownEdit(range: hit.outer, text: text.substring(with: hit.inner), selection: NSRange(location: caret - opening, length: 0))
        }
        // Inside a longer bold text: the caret at its end steps out too.
        let mark = basicMark(style)
        if word == nil || caret == NSMaxRange(word!), caret > 0, text.length - caret >= mark.utf16.count,
           text.substring(with: NSRange(location: caret, length: mark.utf16.count)) == mark, !isSpace(text.character(at: caret - 1)),
           isOpen(mark, before: caret, in: text) {
            return MarkdownEdit(range: empty, text: "", selection: NSRange(location: caret + mark.utf16.count, length: 0))
        }
        guard let word else {
            return MarkdownEdit(range: empty, text: mark + mark, selection: NSRange(location: caret + mark.utf16.count, length: 0))
        }
        let inner = text.substring(with: word)
        let (before, after) = marks(for: style, around: inner)
        return MarkdownEdit(range: word, text: before + inner + after, selection: NSRange(location: caret + before.utf16.count, length: 0))
    }

    /// An odd number of marks between the start of the line and `position`.
    private static func isOpen(_ mark: String, before position: Int, in text: NSString) -> Bool {
        let line = text.lineRange(for: NSRange(location: position, length: 0))
        let before = text.substring(with: NSRange(location: line.location, length: position - line.location))
        return before.components(separatedBy: mark).count % 2 == 0
    }

    private static func basicMark(_ style: Inline) -> String {
        switch style {
        case .bold: return "**"
        case .italic: return "*"
        case .strikethrough: return "~~"
        case .code: return "`"
        }
    }

    private static func marks(for style: Inline, around inner: String) -> (String, String) {
        guard style == .code else { return (basicMark(style), basicMark(style)) }
        var longest = 0, run = 0
        for character in inner { run = character == "`" ? run + 1 : 0; longest = max(longest, run) }
        let ticks = String(repeating: "`", count: longest + 1)
        let pad = inner.hasPrefix("`") || inner.hasSuffix("`") ? " " : ""
        return (ticks + pad, pad + ticks)
    }

    /// The selection line by line, without the spaces at the ends and without `- `, `## ` and the like at the start:
    /// marks must touch the text, and they do not reach over lines.
    private static func pieces(of selection: NSRange, in text: NSString) -> [NSRange] {
        var parts: [NSRange] = []
        var position = selection.location
        while position < NSMaxRange(selection) {
            let line = text.lineRange(for: NSRange(location: position, length: 0))
            var start = position, end = min(NSMaxRange(line), NSMaxRange(selection))
            if start == line.location {
                start += min(prefixLength(of: text.substring(with: line)), end - start)
            }
            while end > start, isSpace(text.character(at: end - 1)) { end -= 1 }
            while start < end, isSpace(text.character(at: start)) { start += 1 }
            if start < end { parts.append(NSRange(location: start, length: end - start)) }
            position = NSMaxRange(line)
        }
        return parts
    }

    /// Where the marks of `style` begin and end around `part`, whether the selection includes them or not.
    private static func wrapped(_ part: NSRange, by style: Inline, in text: NSString) -> (outer: NSRange, inner: NSRange)? {
        let characters: [unichar] = style == .bold || style == .italic ? [0x2A, 0x5F] : style == .strikethrough ? [0x7E] : [0x60]
        for mark in characters {
            // The selection can hold all of the marks, some, or none: `core` is without them.
            var start = part.location, end = NSMaxRange(part)
            while start < end, text.character(at: start) == mark { start += 1 }
            while end > start, text.character(at: end - 1) == mark { end -= 1 }
            if start == end, part.length > 0 { continue }
            var left = 0, right = 0
            while start - left > 0, text.character(at: start - left - 1) == mark { left += 1 }
            while end + right < text.length, text.character(at: end + right) == mark { right += 1 }
            guard let count = count(style, min(left, right)), start < end || left == right else { continue }
            let inner = NSRange(location: start, length: end - start)
            let content = text.substring(with: inner)
            // **a** b **c** is not one bold text.
            guard !holdsMark(style, count, content) else { continue }
            return (NSRange(location: start - count, length: inner.length + 2 * count), inner)
        }
        return nil
    }

    /// How many of a run of marks belong to `style`: *** is bold and italic.
    private static func count(_ style: Inline, _ run: Int) -> Int? {
        switch style {
        case .bold: return run >= 2 ? 2 : nil
        case .italic: return run == 1 || run >= 3 ? 1 : nil
        case .strikethrough: return run >= 2 ? 2 : nil
        case .code: return run >= 1 ? run : nil
        }
    }

    private static func holdsMark(_ style: Inline, _ count: Int, _ content: String) -> Bool {
        guard style == .code else { return removingInner(style, from: content) != content }
        return content.split(whereSeparator: { $0 != "`" }).contains { $0.count == count }
    }

    /// Takes the pairs of the same marks out, so bold over a partly bold text gives one bold text.
    private static func removingInner(_ style: Inline, from text: String) -> String {
        let pattern: String
        switch style {
        case .bold: pattern = #"\*\*"#
        case .italic: pattern = #"(?<!\*)\*(?!\*)"#
        case .strikethrough: pattern = "~~"
        case .code: return text
        }
        let marks = try! NSRegularExpression(pattern: pattern)
        let whole = NSRange(location: 0, length: text.utf16.count)
        guard case let count = marks.numberOfMatches(in: text, range: whole), count > 0, count % 2 == 0 else { return text }
        return marks.stringByReplacingMatches(in: text, range: whole, withTemplate: "")
    }

    static func word(at caret: Int, in text: NSString) -> NSRange? {
        func isWord(_ index: Int) -> Bool {
            let unit = text.character(at: index)
            if unit == 0x27 || unit == 0x2019 {  // don't
                return index > 0 && index + 1 < text.length && isLetter(text.character(at: index - 1)) && isLetter(text.character(at: index + 1))
            }
            return isLetter(unit)
        }
        var start = caret, end = caret
        while start > 0, isWord(start - 1) { start -= 1 }
        while end < text.length, isWord(end) { end += 1 }
        return start < end ? NSRange(location: start, length: end - start) : nil
    }

    static func isLetter(_ unit: unichar) -> Bool {
        // A half of a surrogate pair: letters outside the first plane (and emoji) stay whole.
        UTF16.isSurrogate(unit) || UnicodeScalar(unit).map(CharacterSet.alphanumerics.contains) ?? false
    }

    static func isSpace(_ unit: unichar) -> Bool { unit == 0x20 || unit == 0x09 || unit == 0x0A || unit == 0x0D || unit == 0xA0 }
}
