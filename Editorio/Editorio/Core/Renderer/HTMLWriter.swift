//
//  HTMLWriter.swift
//  Editorio
//
//  A Markdown document as clean HTML. It writes the same tree that the preview shows,
//  in which HTML from the source is text and formatting by now: a page never carries a
//  script, a style or an event handler from the document.
//

import Foundation

struct HTMLWriter {
    /// Turns the address of an image into what the page uses, for example the picture itself.
    var image: (String) -> String = { $0 }
    /// The HTML of a code block's text. It must be escaped.
    var code: (_ code: String, _ language: String?) -> String = { code, _ in HTMLWriter.escape(code) }

    private var slugs: [String: Int] = [:]

    init() {}

    /// The HTML of `document`, without `<html>` and `<body>`.
    func body(of document: MarkdownAST) -> String {
        DeepStack.run(for: document) {
            var writer = self
            return writer.blocks(PreviewTree.prepared(document).children, depth: 0)
        }
    }

    static func escape(_ text: String) -> String {
        guard text.utf8.contains(where: { "&<>\"".utf8.contains($0) }) else { return text }
        var result = ""
        result.reserveCapacity(text.utf8.count + 16)
        for scalar in text.unicodeScalars {
            switch scalar {
            case "&": result += "&amp;"
            case "<": result += "&lt;"
            case ">": result += "&gt;"
            case "\"": result += "&quot;"
            default: result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// An address that a browser may open, or nil: `javascript:` and its kind run code.
    static func safeAddress(_ address: String, isImage: Bool = false) -> String? {
        // A browser leaves out control characters and spaces in front of and inside the scheme.
        let plain = String(String.UnicodeScalarView(address.unicodeScalars.filter { $0.value > 0x20 })).lowercased()
        guard let end = plain.firstIndex(where: { ":/?#".contains($0) }), plain[end] == ":" else { return address }
        let scheme = plain[..<end]
        if ["javascript", "vbscript"].contains(scheme) { return nil }
        if scheme == "data" { return isImage && plain.hasPrefix("data:image/") ? address : nil }
        return address
    }

    // MARK: Blocks

    private static let maxDepth = 200

    private mutating func blocks(_ nodes: [MarkdownAST], depth: Int) -> String {
        var html = ""
        for node in nodes { html += block(node, depth: depth) }
        return html
    }

    private mutating func block(_ node: MarkdownAST, depth: Int) -> String {
        guard depth < Self.maxDepth else { return "" }
        switch node.type {
        case .paragraph:
            return "<p>\(inline(node.children, depth: depth))</p>\n"
        case .heading:
            let level = min(max(node.content.level ?? 1, 1), 6)
            return "<h\(level) id=\"\(Self.escape(slug(node.plainText)))\">\(inline(node.children, depth: depth))</h\(level)>\n"
        case .blockquote:
            return "<blockquote>\n\(blocks(node.children, depth: depth + 1))</blockquote>\n"
        case .alert:
            let kind = node.content.info ?? "note"
            return "<div class=\"alert \(kind)\">\n<p class=\"alert-title\">\(Self.escape(node.content.title ?? ""))</p>\n"
                + "\(blocks(node.children, depth: depth + 1))</div>\n"
        case .list:
            return list(node, depth: depth)
        case .listItem, .taskListItem:
            return item(node, isTight: false, depth: depth)
        case .codeBlock:
            let language = node.content.info?.split(whereSeparator: { " \t,{".contains($0) }).first.map(String.init)
            let name = language.map { " class=\"language-\(Self.escape($0))\"" } ?? ""
            return "<pre><code\(name)>\(code(node.content.literal ?? "", language))</code></pre>\n"
        case .thematicBreak:
            return "<hr>\n"
        case .table:
            return table(node, depth: depth)
        case .document, .unknown, .tableHeader, .tableRow, .tableCell:
            return blocks(node.children, depth: depth + 1)
        case .htmlBlock:
            return ""
        default:
            return inline([node], depth: depth)
        }
    }

    private mutating func list(_ node: MarkdownAST, depth: Int) -> String {
        let isOrdered = node.content.listType == .ordered
        let start = isOrdered && (node.content.listStart ?? 1) != 1 ? " start=\"\(node.content.listStart ?? 1)\"" : ""
        // One paragraph per item needs no `<p>`: that is how a list without blank lines looks.
        let isTight = node.children.allSatisfy { item in item.children.filter { $0.type == .paragraph }.count <= 1 }
        var html = isOrdered ? "<ol\(start)>\n" : "<ul>\n"
        for child in node.children { html += item(child, isTight: isTight, depth: depth + 1) }
        return html + (isOrdered ? "</ol>\n" : "</ul>\n")
    }

    private mutating func item(_ node: MarkdownAST, isTight: Bool, depth: Int) -> String {
        guard depth < Self.maxDepth else { return "" }
        guard node.type == .listItem || node.type == .taskListItem else { return "<li>\(block(node, depth: depth))</li>\n" }
        var html = "<li>"
        if node.type == .taskListItem {
            html = "<li class=\"task\"><input type=\"checkbox\" disabled\(node.content.isChecked == true ? " checked" : "")> "
        }
        for (index, child) in node.children.enumerated() {
            if isTight, child.type == .paragraph {
                html += inline(child.children, depth: depth)
                if index < node.children.count - 1 { html += "\n" }
            } else {
                let isInline = child.type.isInline
                if !isInline, index > 0, !html.hasSuffix("\n") { html += "\n" }
                html += isInline ? inline([child], depth: depth) : block(child, depth: depth + 1)
            }
        }
        return html + "</li>\n"
    }

    private mutating func table(_ node: MarkdownAST, depth: Int) -> String {
        let columns = node.children.map(\.children.count).max() ?? 0
        guard columns > 0 else { return "" }
        var head = "", rows = ""
        for row in node.children {
            let cell = row.type == .tableHeader ? "th" : "td"
            var line = "<tr>"
            for column in 0..<columns {
                let content = column < row.children.count ? inline(row.children[column].children, depth: depth) : ""
                line += "<\(cell)>\(content)</\(cell)>"
            }
            line += "</tr>\n"
            if row.type == .tableHeader { head += line } else { rows += line }
        }
        return "<table>\n" + (head.isEmpty ? "" : "<thead>\n\(head)</thead>\n")
            + (rows.isEmpty ? "" : "<tbody>\n\(rows)</tbody>\n") + "</table>\n"
    }

    /// The name GitHub gives a heading. A second "Usage" is `usage-1`.
    private mutating func slug(_ title: String) -> String {
        let base = HeadingSlug.slug(for: title)
        let count = slugs[base, default: 0]
        slugs[base] = count + 1
        return count == 0 ? base : "\(base)-\(count)"
    }

    // MARK: Inline

    private mutating func inline(_ nodes: [MarkdownAST], depth: Int) -> String {
        guard depth < Self.maxDepth else { return "" }
        var html = ""
        for node in nodes {
            switch node.type {
            case .text: html += Self.escape(node.content.literal ?? "")
            case .code: html += "<code>\(Self.escape(node.content.literal ?? ""))</code>"
            case .softBreak: html += "\n"
            case .lineBreak: html += "<br>\n"
            case .emphasis: html += "<em>\(inline(node.children, depth: depth + 1))</em>"
            case .strong: html += "<strong>\(inline(node.children, depth: depth + 1))</strong>"
            case .strikethrough: html += "<del>\(inline(node.children, depth: depth + 1))</del>"
            case .link:
                let content = inline(node.children, depth: depth + 1)
                guard let address = Self.safeAddress(node.content.url ?? "") else { html += content; continue }
                html += "<a href=\"\(Self.escape(address))\"\(title(of: node))>\(content)</a>"
            case .image:
                let text = Self.escape(node.children.map(\.plainText).joined())
                guard let address = Self.safeAddress(image(node.content.url ?? ""), isImage: true) else { html += text; continue }
                html += "<img src=\"\(Self.escape(address))\" alt=\"\(text)\"\(title(of: node))>"
            case .htmlInline, .htmlBlock: break
            default: if !node.type.isInline { html += block(node, depth: depth + 1) }
            }
        }
        return html
    }

    private func title(of node: MarkdownAST) -> String {
        guard let title = node.content.title, !title.isEmpty else { return "" }
        return " title=\"\(Self.escape(title))\""
    }
}

private extension MarkdownNodeType {
    var isInline: Bool {
        switch self {
        case .text, .softBreak, .lineBreak, .code, .htmlInline, .emphasis, .strong, .link, .image, .strikethrough: return true
        default: return false
        }
    }
}
