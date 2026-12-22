//
//  MarkdownFormat+Links.swift
//  Editorio
//
//  Making links, by command and by pasting an address over a text.
//

import Foundation

extension MarkdownFormat {
    // MARK: - Links

    private static let linkPattern = try! NSRegularExpression(pattern: #"\[((?:[^\[\]\\]|\\.)*)\]\((<[^>\n]*>|[^()\s]*(?:\([^()\s]*\)[^()\s]*)*)"#)

    /// Makes a link of the selection or the word at the caret. In a link, selects its address.
    static func link(in text: NSString, selection: NSRange, clipboard: String?) -> MarkdownEdit {
        let line = text.lineRange(for: selection)
        for hit in linkPattern.matches(in: text as String, range: line)
        where hit.range.location <= selection.location && NSMaxRange(selection) <= NSMaxRange(hit.range) + 1 && selection.location > hit.range.location {
            return MarkdownEdit(range: NSRange(location: selection.location, length: 0), text: "", selection: hit.range(at: 2))
        }
        let range = selection.length > 0 ? selection : word(at: selection.location, in: text) ?? selection
        let title = text.substring(with: range)
        if let address = address(in: title) {
            return MarkdownEdit(range: range, text: "[](\(address))", selection: NSRange(location: range.location + 1, length: 0))
        }
        let address = clipboard.flatMap(self.address) ?? ""
        let label = escaped(title)
        let result = "[\(label)](\(address))"
        let caret = title.isEmpty ? 1 : address.isEmpty ? label.utf16.count + 3 : result.utf16.count
        return MarkdownEdit(range: range, text: result, selection: NSRange(location: range.location + caret, length: 0))
    }

    /// `[selection](address)` when an address is pasted over a text. Nil when it is to be pasted as it is.
    static func paste(_ pasted: String, over selection: NSRange, in text: NSString) -> MarkdownEdit? {
        guard selection.length > 0, let address = address(in: pasted) else { return nil }
        let title = text.substring(with: selection)
        guard !title.contains(where: \.isNewline), !title.allSatisfy(\.isWhitespace), self.address(in: title) == nil,
              !title.contains("](") else { return nil }
        // In code, in the address of a link, and in <…> the text is no title.
        let line = text.lineRange(for: selection)
        let before = text.substring(with: NSRange(location: line.location, length: selection.location - line.location))
        guard before.filter({ $0 == "`" }).count % 2 == 0, !before.hasSuffix("]("), !before.hasSuffix("<"), !before.hasSuffix("\""),
              !before.hasSuffix("="), !before.hasPrefix("    "), !before.hasPrefix("\t") else { return nil }
        let start = title.prefix { $0 == " " }, end = title.reversed().prefix { $0 == " " }
        let label = escaped(String(title.dropFirst(start.count).dropLast(end.count)))
        let result = "\(start)[\(label)](\(address))\(String(end))"
        return MarkdownEdit(range: selection, text: result, selection: NSRange(location: selection.location + result.utf16.count - end.count, length: 0))
    }

    /// The text as a link target when it is one web or mail address and nothing else.
    static func address(in text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.utf16.count <= 8192, !text.contains(where: { $0.isWhitespace || $0 == "<" || $0 == ">" }),
              let scheme = ["https://", "http://", "mailto:"].first(where: { text.lowercased().hasPrefix($0) }),
              text.count > scheme.count else { return nil }
        var depth = 0
        for character in text {
            if character == "(" { depth += 1 } else if character == ")" { depth -= 1 }
            if depth < 0 { break }
        }
        return depth == 0 ? text : "<\(text)>"
    }

    /// A lone bracket would end the title early.
    private static func escaped(_ title: String) -> String {
        var depth = 0, isBalanced = true
        for character in title {
            if character == "[" { depth += 1 } else if character == "]" { depth -= 1 }
            if depth < 0 { isBalanced = false }
        }
        if isBalanced, depth == 0 { return title }
        return title.replacingOccurrences(of: "[", with: "\\[").replacingOccurrences(of: "]", with: "\\]")
    }
}
