//
//  HTMLContent.swift
//  Editorio
//
//  HTML inside Markdown, as the Markdown elements that look the same.
//

import Foundation

enum HTMLContent {
    // MARK: Blocks

    /// The Markdown elements for a block of HTML. Empty for a comment or a lone end tag.
    static func blocks(from source: String) -> [MarkdownAST] {
        guard source.utf8.contains(UInt8(ascii: "<")) else { return [] }
        return blocks(of: HTMLNode.tree(from: source))
    }

    private static func blocks(of nodes: [HTMLNode]) -> [MarkdownAST] {
        var result: [MarkdownAST] = []
        var line: [MarkdownAST] = []
        func endLine() {
            let content = trimmed(line)
            if !content.isEmpty { result.append(MarkdownAST(type: .paragraph, children: content)) }
            line = []
        }
        for node in nodes {
            if case .element(let name, let attributes, let children) = node, isBlock(node) {
                endLine()
                result.append(contentsOf: block(name, attributes, children))
            } else {
                line.append(contentsOf: inlines(of: [node]))
            }
        }
        endLine()
        return result
    }

    /// `<a><h1>…</h1></a>` holds a block too.
    private static func isBlock(_ node: HTMLNode) -> Bool {
        guard case .element(let name, _, let children) = node else { return false }
        return HTMLNames.blocks.contains(name) || children.contains(where: isBlock)
    }

    private static func block(_ name: String, _ attributes: [String: String], _ children: [HTMLNode]) -> [MarkdownAST] {
        switch name {
        case "h1", "h2", "h3", "h4", "h5", "h6":
            var content = MarkdownContent()
            content.level = Int(name.dropFirst())
            let title = trimmed(inlines(of: children))
            return title.isEmpty ? [] : [MarkdownAST(type: .heading, content: content, children: title)]
        case "summary", "dt", "caption", "legend":
            let title = trimmed(inlines(of: children))
            return title.isEmpty ? [] : [MarkdownAST(type: .paragraph, children: [MarkdownAST(type: .strong, children: title)])]
        case "hr":
            return [MarkdownAST(type: .thematicBreak)]
        case "blockquote":
            let quoted = blocks(of: children)
            return quoted.isEmpty ? [] : [MarkdownAST(type: .blockquote, children: quoted)]
        case "pre":
            return pre(children)
        case "ul", "ol", "menu":
            return list(ordered: name == "ol", start: attributes["start"].flatMap(Int.init), children)
        case "table":
            return table(children)
        case "input":
            return []
        default:
            return blocks(of: children)
        }
    }

    private static func pre(_ children: [HTMLNode]) -> [MarkdownAST] {
        var content = MarkdownContent()
        var code = children.map(\.plainText).joined()
        if code.hasPrefix("\n") { code.removeFirst() }
        content.literal = code.hasSuffix("\n") ? code : code + "\n"
        for case .element("code", let attributes, _) in children {
            content.info = attributes["class"]?.split(separator: " ")
                .first { $0.hasPrefix("language-") }.map { String($0.dropFirst("language-".count)) }
        }
        return [MarkdownAST(type: .codeBlock, content: content)]
    }

    private static func list(ordered: Bool, start: Int?, _ children: [HTMLNode]) -> [MarkdownAST] {
        var content = MarkdownContent()
        content.listType = ordered ? .ordered : .bullet
        if ordered { content.listStart = start ?? 1 }
        let items = children.compactMap { child -> MarkdownAST? in
            guard case .element(let name, _, let parts) = child else { return nil }
            let inner = name == "li" ? blocks(of: parts) : blocks(of: [child])
            return inner.isEmpty ? nil : MarkdownAST(type: .listItem, children: inner)
        }
        return items.isEmpty ? [] : [MarkdownAST(type: .list, content: content, children: items)]
    }

    private static func table(_ children: [HTMLNode]) -> [MarkdownAST] {
        var before: [MarkdownAST] = []
        var rows: [(isHeader: Bool, cells: [MarkdownAST])] = []
        func collect(_ nodes: [HTMLNode]) {
            for case .element(let name, let attributes, let parts) in nodes {
                switch name {
                case "tr":
                    var isHeader = true
                    var cells: [MarkdownAST] = []
                    for case .element(let cell, let cellAttributes, let content) in parts where cell == "td" || cell == "th" {
                        if cell == "td" { isHeader = false }
                        cells.append(MarkdownAST(type: .tableCell, children: cellContent(content)))
                        let span = min(cellAttributes["colspan"].flatMap(Int.init) ?? 1, 64)
                        for _ in 1..<max(span, 1) { cells.append(MarkdownAST(type: .tableCell)) }
                    }
                    if !cells.isEmpty { rows.append((isHeader, cells)) }
                case "caption": before = block(name, attributes, parts)
                default: collect(parts)
                }
            }
        }
        collect(children)
        guard !rows.isEmpty else { return before }
        let lines = rows.enumerated().map { index, row in
            MarkdownAST(type: index == 0 && row.isHeader ? .tableHeader : .tableRow, children: row.cells)
        }
        return before + [MarkdownAST(type: .table, children: lines)]
    }

    /// A cell is one paragraph, so blocks inside it become lines.
    private static func cellContent(_ nodes: [HTMLNode]) -> [MarkdownAST] {
        var lines: [MarkdownAST] = []
        for block in blocks(of: nodes) {
            if !lines.isEmpty { lines.append(MarkdownAST(type: .lineBreak)) }
            lines.append(contentsOf: block.type == .codeBlock ? [literal(.code, block.content.literal ?? "")] : block.children)
        }
        return lines
    }

    // MARK: Inline

    private static func inlines(of nodes: [HTMLNode]) -> [MarkdownAST] {
        nodes.flatMap { node -> [MarkdownAST] in
            switch node {
            case .text(let text):
                let collapsed = collapse(text)
                return collapsed.isEmpty ? [] : [literal(.text, collapsed)]
            case .element(let name, let attributes, let children):
                return inline(name, attributes, inlines(of: children))
            }
        }
    }

    static func inline(_ name: String, _ attributes: [String: String], _ children: [MarkdownAST]) -> [MarkdownAST] {
        switch name {
        case "br": return [MarkdownAST(type: .lineBreak)]
        case "img": return image(attributes)
        case "input":
            guard attributes["type"]?.lowercased() == "checkbox" else { return [] }
            return [literal(.text, attributes["checked"] == nil ? "☐ " : "☑ ")]
        case "video", "audio":
            guard let source = attributes["src"], !source.isEmpty else { return children }
            return [link(to: source, [literal(.text, "▶ " + (source as NSString).lastPathComponent)])]
        default: break
        }
        guard !children.isEmpty else { return [] }
        switch name {
        case "b", "strong": return [MarkdownAST(type: .strong, children: children)]
        case "i", "em", "cite", "var", "dfn": return [MarkdownAST(type: .emphasis, children: children)]
        case "s", "del", "strike": return [MarkdownAST(type: .strikethrough, children: children)]
        case "code", "kbd", "samp", "tt": return [literal(.code, children.map(\.plainText).joined())]
        case "a":
            guard let target = attributes["href"], !target.isEmpty else { return children }
            return [link(to: target, children)]
        case "q": return [literal(.text, "“")] + children + [literal(.text, "”")]
        case "sup": return raised(children, with: HTMLScript.superscript)
        case "sub": return raised(children, with: HTMLScript.subscript)
        default: return children
        }
    }

    private static func image(_ attributes: [String: String]) -> [MarkdownAST] {
        guard let source = attributes["src"], !source.isEmpty else {
            return attributes["alt"].map { $0.isEmpty ? [] : [literal(.text, $0)] } ?? []
        }
        var content = MarkdownContent()
        content.url = source
        content.title = attributes["title"] ?? ""
        let alt = attributes["alt"] ?? ""
        return [MarkdownAST(type: .image, content: content, children: alt.isEmpty ? [] : [literal(.text, alt)])]
    }

    private static func link(to target: String, _ children: [MarkdownAST]) -> MarkdownAST {
        var content = MarkdownContent()
        content.url = target
        content.title = ""
        return MarkdownAST(type: .link, content: content, children: children)
    }

    /// x² and H₂O when every character has such a form, else the plain text.
    private static func raised(_ children: [MarkdownAST], with forms: [Character: Character]) -> [MarkdownAST] {
        let text = children.map(\.plainText).joined()
        let raised = text.compactMap { forms[$0] }
        return raised.count == text.count ? [literal(.text, String(raised))] : children
    }

    // MARK: Text

    static func literal(_ type: MarkdownNodeType, _ text: String) -> MarkdownAST {
        var content = MarkdownContent()
        content.literal = text
        return MarkdownAST(type: type, content: content)
    }

    /// Runs of spaces and line ends are one space, as in a browser.
    private static func collapse(_ text: String) -> String {
        var result = ""
        var inSpace = false
        for scalar in text.unicodeScalars {
            let isSpace = scalar == " " || (scalar.value >= 9 && scalar.value <= 13)
            if !isSpace { result.unicodeScalars.append(scalar) } else if !inSpace { result.append(" ") }
            inSpace = isSpace
        }
        return result
    }

    /// `nodes` without the blank text at both ends.
    private static func trimmed(_ nodes: [MarkdownAST]) -> [MarkdownAST] {
        var nodes = nodes[...]
        func isBlank(_ node: MarkdownAST) -> Bool {
            node.type == .lineBreak || (node.type == .text && node.content.literal?.allSatisfy { $0 == " " } ?? true)
        }
        while let first = nodes.first, isBlank(first) { nodes.removeFirst() }
        while let last = nodes.last, isBlank(last) { nodes.removeLast() }
        if let first = nodes.first, first.type == .text, let text = first.content.literal, text.hasPrefix(" ") {
            nodes[nodes.startIndex] = literal(.text, String(text.drop { $0 == " " }))
        }
        if let last = nodes.last, last.type == .text, var text = last.content.literal, text.hasSuffix(" ") {
            text.removeLast()  // `collapse` leaves one at most
            nodes[nodes.endIndex - 1] = literal(.text, text)
        }
        return Array(nodes)
    }
}

private enum HTMLScript {
    static let superscript = forms("0123456789+-=()n", "⁰¹²³⁴⁵⁶⁷⁸⁹⁺⁻⁼⁽⁾ⁿ")
    static let `subscript` = forms("0123456789+-=()", "₀₁₂₃₄₅₆₇₈₉₊₋₌₍₎")

    private static func forms(_ plain: String, _ raised: String) -> [Character: Character] {
        Dictionary(uniqueKeysWithValues: zip(plain, raised))
    }
}

extension MarkdownAST {
    /// The text a reader sees, without its formatting.
    var plainText: String {
        switch type {
        case .text, .code, .codeBlock: return content.literal ?? ""
        case .softBreak: return " "
        case .lineBreak: return "\n"
        case .htmlInline, .htmlBlock: return ""
        default: return children.map(\.plainText).joined()
        }
    }
}
