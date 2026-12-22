//
//  HTMLTree.swift
//  Editorio
//
//  The HTML that people write inside Markdown, read into a small tree. It is only ever
//  turned into text and formatting: nothing is run and nothing is loaded.
//

import Foundation

/// One piece of HTML source.
enum HTMLToken: Equatable {
    case text(String)
    case start(name: String, attributes: [String: String], closed: Bool)
    case end(String)
}

/// Splits HTML source into tags and text. Comments, `<!…>` and `<?…>` are left out.
struct HTMLTokenizer {
    private let bytes: [UInt8]
    private var position = 0
    /// Set by a tag that never ends. What follows is read without quotes, so each search
    /// for a `>` ends at the next one, and never again at the end of the text.
    private var ignoresQuotes = false
    private let lastEnd: Int

    static func tokens(in source: String) -> [HTMLToken] {
        var tokenizer = HTMLTokenizer(bytes: Array(source.utf8))
        var tokens: [HTMLToken] = []
        while let token = tokenizer.next() { tokens.append(contentsOf: token) }
        return tokens
    }

    private init(bytes: [UInt8]) {
        self.bytes = bytes
        lastEnd = bytes.lastIndex(of: UInt8(ascii: ">")) ?? -1
    }

    private mutating func next() -> [HTMLToken]? {
        guard position < bytes.count else { return nil }
        if bytes[position] == UInt8(ascii: "<") {
            if starts(with: "<!--") { skip(past: "-->", from: position + 4); return [] }
            if starts(with: "<!") || starts(with: "<?") { skip(past: ">", from: position + 2); return [] }
            if let tag = tag() { return [tag] }
        }
        let start = position
        position += 1
        while position < bytes.count, bytes[position] != UInt8(ascii: "<") { position += 1 }
        return [.text(HTMLEntities.decode(string(start, position)))]
    }

    /// The tag at `position`, or nil (and no movement) when the text there is no tag.
    private mutating func tag() -> HTMLToken? {
        guard position < lastEnd else { return nil }
        let start = position
        var index = position + 1
        let isEnd = index < bytes.count && bytes[index] == UInt8(ascii: "/")
        if isEnd { index += 1 }
        let nameStart = index
        guard index < bytes.count, Self.isLetter(bytes[index]) else { return nil }
        while index < bytes.count, !Self.isSpace(bytes[index]), bytes[index] != UInt8(ascii: ">"),
              bytes[index] != UInt8(ascii: "/") { index += 1 }
        let name = string(nameStart, index).lowercased()
        position = index
        var attributes: [String: String] = [:]
        var closed = false
        while position < bytes.count, bytes[position] != UInt8(ascii: ">") {
            if bytes[position] == UInt8(ascii: "/") { closed = true; position += 1; continue }
            if Self.isSpace(bytes[position]) { position += 1; continue }
            closed = false
            let (key, value) = attribute()
            if attributes[key] == nil { attributes[key] = value }
        }
        guard position < bytes.count else {
            position = start
            if ignoresQuotes { return nil }
            ignoresQuotes = true
            return tag()
        }
        position += 1
        return isEnd ? .end(name) : .start(name: name, attributes: attributes, closed: closed)
    }

    private mutating func attribute() -> (String, String) {
        let start = position
        position += 1
        while position < bytes.count, !Self.isSpace(bytes[position]),
              !Self.isOne(of: "=>/", bytes[position]) { position += 1 }
        let key = string(start, position).lowercased()
        var ahead = position
        while ahead < bytes.count, Self.isSpace(bytes[ahead]) { ahead += 1 }
        guard ahead < bytes.count, bytes[ahead] == UInt8(ascii: "=") else { return (key, "") }
        position = ahead + 1
        while position < bytes.count, Self.isSpace(bytes[position]) { position += 1 }
        guard position < bytes.count else { return (key, "") }
        let quote = bytes[position]
        let valueStart: Int
        if !ignoresQuotes, Self.isOne(of: "\"'", quote) {
            position += 1
            valueStart = position
            while position < bytes.count, bytes[position] != quote { position += 1 }
            let value = string(valueStart, position)
            position = min(position + 1, bytes.count)
            return (key, HTMLEntities.decode(value))
        }
        valueStart = position
        while position < bytes.count, !Self.isSpace(bytes[position]), bytes[position] != UInt8(ascii: ">") { position += 1 }
        return (key, HTMLEntities.decode(string(valueStart, position)))
    }

    private func string(_ start: Int, _ end: Int) -> String { String(decoding: bytes[start..<end], as: UTF8.self) }

    private func starts(with text: String) -> Bool { bytes[position...].starts(with: text.utf8) }

    private mutating func skip(past marker: String, from start: Int) {
        let marker = Array(marker.utf8)
        position = min(start, bytes.count)
        while position < bytes.count, !bytes[position...].starts(with: marker) { position += 1 }
        position = min(position + marker.count, bytes.count)
    }

    private static func isLetter(_ byte: UInt8) -> Bool { (byte | 0x20) >= 0x61 && (byte | 0x20) <= 0x7A }
    private static func isSpace(_ byte: UInt8) -> Bool { byte == 0x20 || (byte >= 0x09 && byte <= 0x0D) }
    private static func isOne(of set: String, _ byte: UInt8) -> Bool { set.utf8.contains(byte) }
}

/// An element with its children, or text.
indirect enum HTMLNode {
    case text(String)
    case element(name: String, attributes: [String: String], children: [HTMLNode])

    static func tree(from source: String) -> [HTMLNode] {
        var builder = HTMLTreeBuilder()
        for token in HTMLTokenizer.tokens(in: source) { builder.add(token) }
        return builder.finished()
    }

    var plainText: String {
        switch self {
        case .text(let text): return text
        case .element(let name, _, let children): return name == "br" ? "\n" : children.map(\.plainText).joined()
        }
    }
}

/// Puts tokens into a tree the forgiving way browsers do: a tag that is never closed ends
/// with its parent, and an end tag that opens nothing is ignored.
private struct HTMLTreeBuilder {
    private struct Open {
        let name: String
        let attributes: [String: String]
        var children: [HTMLNode] = []
    }

    private static let maxDepth = 60
    private var stack = [Open(name: "", attributes: [:])]
    /// Set while the content of an element that is never shown goes by.
    private var hidden: (name: String, depth: Int)?

    mutating func add(_ token: HTMLToken) {
        if let hidden { return skip(token, in: hidden) }
        switch token {
        case .text(let text):
            stack[stack.count - 1].children.append(.text(text))
        case .start(let name, let attributes, let closed):
            if HTMLNames.hidden.contains(name) {
                if !closed { hidden = (name, 1) }
                return
            }
            guard HTMLNames.known.contains(name) else {
                // `<your-name>` is a placeholder a person typed, no HTML: it stays readable.
                if attributes.isEmpty { stack[stack.count - 1].children.append(.text("<\(name)>")) }
                return
            }
            closeImplied(by: name)
            if closed || HTMLNames.void.contains(name) {
                stack[stack.count - 1].children.append(.element(name: name, attributes: attributes, children: []))
            } else if stack.count <= Self.maxDepth {
                stack.append(Open(name: name, attributes: attributes))
            }
        case .end(let name):
            guard let index = stack.lastIndex(where: { $0.name == name }), index > 0 else { return }
            while stack.count > index { closeLast() }
        }
    }

    mutating func finished() -> [HTMLNode] {
        while stack.count > 1 { closeLast() }
        return stack[0].children
    }

    private mutating func skip(_ token: HTMLToken, in current: (name: String, depth: Int)) {
        switch token {
        case .start(current.name, _, false): hidden = (current.name, current.depth + 1)
        case .end(current.name): hidden = current.depth == 1 ? nil : (current.name, current.depth - 1)
        default: break
        }
    }

    private mutating func closeLast() {
        let last = stack.removeLast()
        stack[stack.count - 1].children.append(.element(name: last.name, attributes: last.attributes, children: last.children))
    }

    /// `<li>` ends the item before it, a block ends the paragraph before it, and so on.
    private mutating func closeImplied(by name: String) {
        let ends: Set<String>
        switch name {
        case "li": ends = ["li"]
        case "dt", "dd": ends = ["dt", "dd"]
        case "tr": ends = ["tr", "td", "th"]
        case "td", "th": ends = ["td", "th"]
        case "thead", "tbody", "tfoot": ends = ["thead", "tbody", "tfoot", "tr", "td", "th"]
        default: ends = HTMLNames.blocks.contains(name) ? ["p"] : []
        }
        guard !ends.isEmpty else { return }
        var index = stack.count - 1
        var last: Int?
        while index > 0, !["ul", "ol", "dl", "table"].contains(stack[index].name) {
            if ends.contains(stack[index].name) { last = index }
            index -= 1
        }
        guard let last else { return }
        while stack.count > last { closeLast() }
    }
}

enum HTMLNames {
    /// Their content is code or data, never text for a reader.
    static let hidden: Set<String> = ["script", "style", "template", "svg", "math", "head", "title", "iframe", "object", "noscript"]
    static let void: Set<String> = ["br", "hr", "img", "input", "source", "col", "wbr", "meta", "link", "area", "base", "embed", "track", "param"]
    static let blocks: Set<String> = [
        "p", "div", "section", "article", "header", "footer", "main", "aside", "nav", "center", "details", "summary",
        "h1", "h2", "h3", "h4", "h5", "h6", "blockquote", "ul", "ol", "li", "dl", "dt", "dd", "pre", "table", "hr",
        "figure", "figcaption", "address", "form", "fieldset", "legend", "thead", "tbody", "tfoot", "tr", "td", "th",
        "caption", "colgroup", "html", "body", "dialog", "hgroup", "search", "menu",
    ]
    static let inlines: Set<String> = [
        "a", "abbr", "acronym", "b", "bdi", "bdo", "big", "button", "cite", "code", "data", "del", "dfn", "em", "font",
        "i", "ins", "kbd", "label", "map", "mark", "meter", "output", "picture", "progress", "q", "rp", "rt", "ruby", "s",
        "samp", "select", "option", "optgroup", "datalist", "slot", "small", "span", "strike", "strong", "sub", "sup",
        "textarea", "time", "tt", "u", "var", "video", "audio", "canvas", "marquee", "nobr",
    ]
    static let known = blocks.union(inlines).union(void)
}

enum HTMLEntities {
    private static let named: [String: String] = [
        "amp": "&", "lt": "<", "gt": ">", "quot": "\"", "apos": "'", "nbsp": "\u{A0}", "copy": "©", "reg": "®",
        "trade": "™", "hellip": "…", "mdash": "—", "ndash": "–", "lsquo": "‘", "rsquo": "’", "ldquo": "“", "rdquo": "”",
        "laquo": "«", "raquo": "»", "bull": "•", "middot": "·", "times": "×", "divide": "÷", "deg": "°", "plusmn": "±",
        "euro": "€", "pound": "£", "yen": "¥", "cent": "¢", "sect": "§", "para": "¶", "larr": "←", "rarr": "→",
        "uarr": "↑", "darr": "↓", "harr": "↔", "check": "✓", "hearts": "♥", "star": "☆", "infin": "∞", "ne": "≠",
        "le": "≤", "ge": "≥", "asymp": "≈", "micro": "µ", "frac12": "½", "frac14": "¼", "ensp": "\u{2002}",
        "emsp": "\u{2003}", "thinsp": "\u{2009}", "zwj": "\u{200D}", "zwnj": "\u{200C}", "shy": "\u{AD}",
        "auml": "ä", "ouml": "ö", "uuml": "ü", "Auml": "Ä", "Ouml": "Ö", "Uuml": "Ü", "szlig": "ß",
    ]

    static func decode(_ text: String) -> String {
        guard text.utf8.contains(UInt8(ascii: "&")) else { return text }
        var result = ""
        var rest = text[...]
        while let start = rest.firstIndex(of: "&") {
            result += rest[..<start]
            let after = rest.index(after: start)
            let window = rest[after...].prefix(12)
            if let end = window.firstIndex(of: ";"), let character = character(for: rest[after..<end]) {
                result += character
                rest = rest[rest.index(after: end)...]
            } else {
                result += "&"
                rest = rest[after...]
            }
        }
        return result + rest
    }

    private static func character(for name: Substring) -> String? {
        guard name.hasPrefix("#") else { return named[String(name)] }
        let digits = name.dropFirst()
        let value = digits.first == "x" || digits.first == "X" ? UInt32(digits.dropFirst(), radix: 16) : UInt32(digits)
        guard let value, value > 0, let scalar = Unicode.Scalar(value) else { return nil }
        return String(Character(scalar))
    }
}
