//
//  DocumentOutline.swift
//  Editorio
//
//  The headings of a Markdown text or the declarations in code, with their place and depth.
//

import Foundation

struct OutlineEntry: Equatable {
    let title: String
    /// 0 is the outermost level that occurs.
    var level: Int
    /// UTF-16 offset of the line in the text that is on the screen: the source or the preview.
    let location: Int
}

enum DocumentOutline {
    static func entries(in text: String, language: String) -> [OutlineEntry] {
        let entries = language.lowercased() == "markdown" ? headings(in: text as NSString)
            : SymbolOutline.symbols(in: text, language: language).map { symbol in
                OutlineEntry(title: symbol.name, level: indent(at: symbol.location, in: text as NSString), location: symbol.location)
            }
        return nested(entries)
    }

    /// Levels without gaps: a text that starts at ## and jumps to #### is two levels deep, not four.
    static func nested(_ entries: [OutlineEntry]) -> [OutlineEntry] {
        var open: [Int] = []
        return entries.map { entry in
            while let last = open.last, last >= entry.level { open.removeLast() }
            open.append(entry.level)
            return OutlineEntry(title: entry.title, level: open.count - 1, location: entry.location)
        }
    }

    /// The section that holds `location`. Blank lines above a heading belong to it: the reader sees the heading first.
    static func index(at location: Int, in entries: [OutlineEntry], text: NSString) -> Int? {
        let index = entries.lastIndex { $0.location <= location }
        let next = index.map { $0 + 1 } ?? 0
        guard next < entries.count, entries[next].location - location < 200, entries[next].location <= text.length else { return index }
        let between = text.substring(with: NSRange(location: location, length: entries[next].location - location))
        return between.allSatisfy(\.isWhitespace) ? next : index
    }

    private static func headings(in text: NSString) -> [OutlineEntry] {
        MarkdownHeadingScan.headings(in: text, underlined: true).map { heading in
            var start = heading.offset
            while [0x20, 0x09].contains(text.character(at: start)) { start += 1 }
            var level = 0
            while start + level < text.length, level < 6, text.character(at: start + level) == 0x23 { level += 1 }
            if level == 0 {
                let next = NSMaxRange(text.lineRange(for: NSRange(location: heading.offset, length: 0)))
                let underline = text.substring(with: text.lineRange(for: NSRange(location: min(next, text.length), length: 0)))
                level = underline.contains("=") ? 1 : 2
            }
            return OutlineEntry(title: plain(heading.title), level: level, location: heading.offset)
        }
    }

    private static let link = try! NSRegularExpression(pattern: #"!?\[([^\]]*)\]\([^)]*\)"#)
    private static let marks = try! NSRegularExpression(pattern: #"[*`~]+|(?<![\w])_+|_+(?![\w])"#)

    /// A heading as a person reads it, without the marks for links, bold and code.
    static func plain(_ title: String) -> String {
        var title = title
        for (expression, template) in [(link, "$1"), (marks, "")] {
            title = expression.stringByReplacingMatches(in: title, range: NSRange(location: 0, length: title.utf16.count), withTemplate: template)
        }
        return title
    }

    private static func indent(at location: Int, in text: NSString) -> Int {
        var position = location, columns = 0
        while position < text.length, [0x20, 0x09].contains(text.character(at: position)) {
            columns += text.character(at: position) == 0x09 ? 4 : 1
            position += 1
        }
        return columns
    }
}
