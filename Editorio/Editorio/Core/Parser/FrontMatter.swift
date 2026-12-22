//
//  FrontMatter.swift
//  Editorio
//
//  The block of settings some tools keep at the top of a Markdown file, between two `---`
//  lines (YAML) or two `+++` lines (TOML).
//

import Foundation

struct FrontMatter {
    /// UTF-8 bytes from the start of the file to the start of the line after the closing marker.
    let byteCount: Int
    let fields: [(name: String, value: String)]

    /// The largest block that is looked at. A real one has a few lines.
    private static let limit = 64 * 1024

    /// Nil when `text` starts with a plain rule, or with anything that is not settings.
    init?(in text: String) {
        guard text.hasPrefix("---") || text.hasPrefix("+++") || text.hasPrefix("\u{FEFF}") else { return nil }
        var text = text
        guard let result = text.withUTF8({ Self.scan(UnsafeBufferPointer(rebasing: $0.prefix(Self.limit))) }) else { return nil }
        byteCount = result.0
        fields = result.1
    }

    /// UTF-16 length of the settings at the top of `text`, 0 when there are none.
    static func length(in text: NSString) -> Int {
        let head = text.substring(to: text.length > limit ? text.rangeOfComposedCharacterSequence(at: limit).location : text.length)
        guard let settings = FrontMatter(in: head) else { return 0 }
        return String(decoding: head.utf8.prefix(settings.byteCount), as: UTF8.self).utf16.count
    }

    private static func scan(_ bytes: UnsafeBufferPointer<UInt8>) -> (Int, [(String, String)])? {
        var position = bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        func nextLine() -> String? {
            guard position < bytes.count else { return nil }
            var end = position
            while end < bytes.count, bytes[end] != 0x0A, bytes[end] != 0x0D { end += 1 }
            let line = String(decoding: UnsafeBufferPointer(rebasing: bytes[position..<end]), as: UTF8.self)
            if end + 1 < bytes.count, bytes[end] == 0x0D, bytes[end + 1] == 0x0A { end += 1 }
            position = min(end + 1, bytes.count)
            return line
        }
        guard let marker = nextLine().map(trimmedEnd), marker == "---" || marker == "+++" else { return nil }
        let separator: Character = marker == "---" ? ":" : "="
        var fields: [(String, String)] = []
        while let line = nextLine() {
            let end = trimmedEnd(line)
            if end == marker || (marker == "---" && end == "...") {
                return fields.isEmpty ? nil : (position, fields.map { ($0.0, clean($0.1)) })
            }
            let text = line.trimmingCharacters(in: .whitespaces)
            if text.isEmpty || text.hasPrefix("#") { continue }
            if separator == "=", text.hasPrefix("["), text.hasSuffix("]"), line.first == "[" { continue }  // a TOML section
            let isIndented = line.first == " " || line.first == "\t"
            let isItem = text == "-" || text.hasPrefix("- ")
            if isIndented || isItem || (separator == "=" && !text.contains("=")) {
                // More of the value above: a list item, a nested setting or a long text.
                guard !fields.isEmpty else { return nil }
                let part = isItem ? clean(String(text.dropFirst())) : text
                let value = fields[fields.count - 1].1
                let isBlockMark = ["|", ">", "|-", ">-", "|+", ">+", "["].contains(value)
                let glue = isItem || text.contains(": ") ? ", " : " "
                fields[fields.count - 1].1 = value.isEmpty || isBlockMark ? part : value + glue + part
                continue
            }
            guard let colon = text.firstIndex(of: separator), colon > text.startIndex else { return nil }
            let after = text[text.index(after: colon)...]
            let name = text[..<colon].trimmingCharacters(in: .whitespaces)
            guard separator == "=" || after.isEmpty || after.first == " " || after.first == "\t", name.count <= 80 else { return nil }
            fields.append((clean(name), after.trimmingCharacters(in: .whitespaces)))
        }
        return nil
    }

    private static func trimmedEnd(_ line: String) -> String {
        var line = line[...]
        while let last = line.last, last == " " || last == "\t" { line.removeLast() }
        return String(line)
    }

    /// `"text"` and `[a, b]` without their marks.
    private static func clean(_ value: String) -> String {
        var value = value.trimmingCharacters(in: .whitespaces)
        for (open, close) in [("\"", "\""), ("'", "'"), ("[", "]")] where value.count >= 2 && value.hasPrefix(open) && value.hasSuffix(close) {
            value = String(value.dropFirst().dropLast())
            if open == "[" {
                return value.split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }.joined(separator: ", ")
            }
            break
        }
        return value
    }

    /// Two columns: the name of a setting and its value.
    var table: MarkdownAST {
        let rows = fields.map { field in
            MarkdownAST(type: .tableRow, children: [
                MarkdownAST(type: .tableCell, children: [MarkdownAST(type: .strong, children: [HTMLContent.literal(.text, field.name)])]),
                MarkdownAST(type: .tableCell, children: [HTMLContent.literal(.text, field.value)]),
            ])
        }
        return MarkdownAST(type: .table, children: rows)
    }
}
