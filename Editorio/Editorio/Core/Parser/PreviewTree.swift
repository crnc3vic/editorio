//
//  PreviewTree.swift
//  Editorio
//
//  The parsed document made ready to show: HTML becomes Markdown elements, `> [!NOTE]`
//  becomes an alert, and every task checkbox gets its number. It works on the tree, so
//  both parsers give the same result.
//

import Foundation

enum PreviewTree {
    static func prepared(_ document: MarkdownAST) -> MarkdownAST {
        var pass = Pass()
        return pass.prepare(document, depth: 0) ?? document
    }

    private struct Pass {
        var tasks = 0

        /// The changed node, or nil when it stays as it is: most of a document does.
        mutating func prepare(_ node: MarkdownAST, depth: Int) -> MarkdownAST? {
            guard depth < 100, !node.children.isEmpty || node.type == .taskListItem else { return nil }
            var content = node.content
            if node.type == .taskListItem {
                content.taskNumber = tasks
                tasks += 1
            }
            var children: [MarkdownAST]?
            for (index, child) in node.children.enumerated() {
                if child.type == .htmlBlock {
                    if children == nil { children = Array(node.children[..<index]) }
                    let blocks = HTMLContent.blocks(from: child.content.literal ?? "")
                    // Inside a node of its own: a heading in here is no line in the source that starts with `#`.
                    if !blocks.isEmpty { children?.append(MarkdownAST(type: .unknown, children: blocks)) }
                } else if let changed = prepare(child, depth: depth + 1) {
                    if children == nil { children = Array(node.children[..<index]) }
                    if changed.type != .paragraph || !changed.children.isEmpty { children?.append(changed) }
                } else {
                    children?.append(child)
                }
            }
            if (children ?? node.children).contains(where: { $0.type == .htmlInline }) {
                children = InlineHTML.folded(children ?? node.children)
            }
            if node.type == .blockquote, let alert = Alert.node(from: children ?? node.children) { return alert }
            guard children != nil || node.type == .taskListItem else { return nil }
            return MarkdownAST(type: node.type, content: content, children: children ?? node.children)
        }
    }
}

/// `text <b>bold <i>both</i></b>` arrives as a row of tags and text. This puts the text into its tags.
private enum InlineHTML {
    private struct Open {
        let name: String
        let attributes: [String: String]
        var children: [MarkdownAST] = []
    }

    static func folded(_ nodes: [MarkdownAST]) -> [MarkdownAST] {
        var stack = [Open(name: "", attributes: [:])]
        func close() {
            let last = stack.removeLast()
            let isHidden = HTMLNames.hidden.contains(last.name)
            stack[stack.count - 1].children += isHidden ? [] : HTMLContent.inline(last.name, last.attributes, last.children)
        }
        for node in nodes {
            guard node.type == .htmlInline else {
                stack[stack.count - 1].children.append(node)
                continue
            }
            for token in HTMLTokenizer.tokens(in: node.content.literal ?? "") {
                switch token {
                case .text(let text):
                    stack[stack.count - 1].children.append(HTMLContent.literal(.text, text))
                case .start(let name, let attributes, let closed):
                    if closed || HTMLNames.void.contains(name) {
                        stack[stack.count - 1].children += HTMLContent.inline(name, attributes, [])
                    } else if HTMLNames.known.contains(name) || HTMLNames.hidden.contains(name) {
                        if stack.count < 60 { stack.append(Open(name: name, attributes: attributes)) }
                    } else if attributes.isEmpty {
                        stack[stack.count - 1].children.append(HTMLContent.literal(.text, node.content.literal ?? ""))
                    }
                case .end(let name):
                    guard let index = stack.lastIndex(where: { $0.name == name }), index > 0 else { continue }
                    while stack.count > index { close() }
                }
            }
        }
        // Never closed: the formatting is left out and the text stays.
        while stack.count > 1 {
            let last = stack.removeLast()
            stack[stack.count - 1].children += last.children
        }
        return stack[0].children
    }
}

/// GitHub's five alerts, and the names that Obsidian adds.
enum Alert: String {
    case note, tip, important, warning, caution

    private static let names: [String: Alert] = [
        "note": .note, "info": .note, "abstract": .note, "summary": .note, "todo": .note, "quote": .note, "example": .note,
        "tip": .tip, "hint": .tip, "success": .tip, "check": .tip, "done": .tip,
        "important": .important, "question": .important, "help": .important, "faq": .important,
        "warning": .warning, "attention": .warning,
        "caution": .caution, "danger": .caution, "error": .caution, "failure": .caution, "fail": .caution, "bug": .caution,
    ]

    /// The alert that a block quote with these children is, or nil for a plain quote.
    static func node(from children: [MarkdownAST]) -> MarkdownAST? {
        guard let first = children.first, first.type == .paragraph else { return nil }
        let end = first.children.firstIndex { $0.type == .softBreak || $0.type == .lineBreak } ?? first.children.count
        let line = first.children[..<end].map(\.plainText).joined()
        guard line.hasPrefix("[!"), first.children[0].type == .text, let close = line.firstIndex(of: "]") else { return nil }
        let name = line[line.index(line.startIndex, offsetBy: 2)..<close].lowercased()
        guard let alert = names[name] else { return nil }
        var title = line[line.index(after: close)...]
        if let fold = title.first, fold == "-" || fold == "+" { title = title.dropFirst() }  // Obsidian's folded state
        let custom = title.trimmingCharacters(in: .whitespaces)

        var content = MarkdownContent()
        content.info = alert.rawValue
        content.title = custom.isEmpty ? name.prefix(1).uppercased() + name.dropFirst() : custom
        var rest = Array(children.dropFirst())
        let text = Array(first.children.dropFirst(end + 1))
        if !text.isEmpty { rest.insert(MarkdownAST(type: .paragraph, children: text), at: 0) }
        return MarkdownAST(type: .alert, content: content, children: rest)
    }
}
