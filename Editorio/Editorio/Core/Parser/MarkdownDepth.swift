//
//  MarkdownDepth.swift
//  Editorio
//
//  A limit for nesting. The tree is walked by functions that call themselves, so a file of
//  nothing but `>` characters would end the app.
//

import cmark_gfm

extension MarkdownParser {
    /// Quotes, lists and formatting nested deeper than this are left out, and their content moves up
    /// to this depth. Same value as `MAX_DEPTH` in EditorioCore/src/tree/depth.rs, for the Rust tree.
    static let maxDepth = 60

    private static let nestable: Set<MarkdownNodeType> = [
        .blockquote, .list, .listItem, .taskListItem, .emphasis, .strong, .strikethrough, .link, .image, .unknown,
    ]

    /// The children of `node`, at `depth`. A child that would be too deep is replaced by what is in it.
    static func nestedChildren(of node: UnsafeMutablePointer<cmark_node>, depth: Int) -> [UnsafeMutablePointer<cmark_node>] {
        var result: [UnsafeMutablePointer<cmark_node>] = []
        var child = cmark_node_first_child(node)
        guard depth > maxDepth else {
            while let current = child {
                result.append(current)
                child = cmark_node_next(current)
            }
            return result
        }
        // Down, along and up again without recursion.
        while let current = child {
            if nestable.contains(mapNodeType(cmark_node_get_type(current), node: current)), let first = cmark_node_first_child(current) {
                child = first
                continue
            }
            result.append(current)
            var last = current
            child = cmark_node_next(last)
            while child == nil, let parent = cmark_node_parent(last), parent != node {
                last = parent
                child = cmark_node_next(last)
            }
        }
        return result
    }
}
