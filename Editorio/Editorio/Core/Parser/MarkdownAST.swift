//
//  MarkdownAST.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Foundation

/// Represents the type of a markdown node.
enum MarkdownNodeType: Hashable {
    // Block elements
    case document
    case paragraph
    case heading
    case blockquote
    case list
    case listItem
    case codeBlock
    case htmlBlock
    case thematicBreak
    /// `> [!NOTE]`: `info` holds the kind and `title` the heading. Made by `PreviewTree`.
    case alert
    
    // Inline elements
    case text
    case softBreak
    case lineBreak
    case code
    case htmlInline
    case emphasis
    case strong
    case link
    case image
    case strikethrough
    
    // Table elements (GFM extension)
    case table
    case tableHeader
    case tableRow
    case tableCell
    
    // Task list (GFM extension)
    case taskListItem
    
    // Unknown/unsupported
    case unknown
}

/// List type for ordered/unordered lists.
enum ListType: Hashable {
    case bullet
    case ordered
}

/// Content associated with a markdown node.
struct MarkdownContent: Hashable {
    var literal: String?
    var url: String?
    var title: String?
    var level: Int?
    var info: String?
    var listType: ListType?
    var listStart: Int?
    var isChecked: Bool?
    /// Which task checkbox of the document this is, from 0. Set by `PreviewTree`.
    var taskNumber: Int?
}

/// Represents a node in the markdown AST.
/// Conforms to Hashable for efficient caching.
struct MarkdownAST: Hashable {
    let type: MarkdownNodeType
    let content: MarkdownContent
    let children: [MarkdownAST]
    
    init(type: MarkdownNodeType, content: MarkdownContent = MarkdownContent(), children: [MarkdownAST] = []) {
        self.type = type
        self.content = content
        self.children = children
    }
    
    // MARK: - Hashable
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(type)
        hasher.combine(content)
        hasher.combine(children)
    }
    
    static func == (lhs: MarkdownAST, rhs: MarkdownAST) -> Bool {
        return lhs.type == rhs.type &&
               lhs.content == rhs.content &&
               lhs.children == rhs.children
    }
}

// MARK: - Debug Description

extension MarkdownAST: CustomDebugStringConvertible {
    var debugDescription: String {
        var result = "\(type)"
        
        if let literal = content.literal {
            result += " \"\(literal.prefix(30))\""
        }
        if let level = content.level {
            result += " level=\(level)"
        }
        if let url = content.url {
            result += " url=\"\(url)\""
        }
        
        if !children.isEmpty {
            result += " [\(children.count) children]"
        }
        
        return result
    }
}
