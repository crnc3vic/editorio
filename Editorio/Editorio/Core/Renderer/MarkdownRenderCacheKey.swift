//
//  MarkdownRenderCacheKey.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  Deterministic AST → cache-key hashing, extracted verbatim from
//  `MarkdownRenderer` on 2026-08-25.
//
//  Why it moved: it is a pure transform (AST in, hex digest out) with no
//  dependency on the renderer's theme, font or paragraph-style caches,
//  and `MarkdownRenderer.swift` is one of the grandfathered over-cap
//  files (CONTRIBUTING.md, "File size limits"). Content-anchored split sync needs a heading
//  marker written inside the renderer's `.heading` case; the ratchet says
//  those lines have to be paid for by extracting at least as many, and
//  this is the cleanest self-contained seam in the file — "pure
//  transforms → a small util", per §6.
//
//  Behaviour is unchanged: same serialisation order, same SHA-256, same
//  hex formatting, so previously cached renders still key identically.
//

import Foundation
import CryptoKit

/// Deterministic cache key for a parsed markdown AST.
enum MarkdownRenderCacheKey {

    /// SHA-256 over a structural serialisation of `ast`.
    ///
    /// Deliberately not `Hashable`/`hashValue`: Swift's string hashing is
    /// seeded per process, so a `hashValue`-based key would miss the cache
    /// on every launch.
    static func stableKey(for ast: MarkdownAST) -> String {
        var serialized = ""
        serialize(ast, into: &serialized)
        let data = Data(serialized.utf8)
        let digest = SHA256.hash(data: data)
        return digest.compactMap { String(format: "%02x", $0) }.joined()
    }

    /// Serialises every node's identity-bearing fields in pre-order (a node,
    /// then its children in order) with an explicit stack. Recursion over the
    /// AST overflowed the parse queue's 512 KB stack at 238 nested block
    /// quotes (`deep-nest-unclosed-fence.md`, RC sweep 2026-10-21, D-1).
    private static func serialize(_ root: MarkdownAST, into result: inout String) {
        var pending: [MarkdownAST] = [root]
        while let node = pending.popLast() {
            result.append("\(node.type)")
            if let literal = node.content.literal { result.append(literal) }
            if let url = node.content.url { result.append(url) }
            if let level = node.content.level { result.append("\(level)") }
            if let info = node.content.info { result.append(info) }
            if let listType = node.content.listType { result.append("\(listType)") }
            if let listStart = node.content.listStart { result.append("\(listStart)") }
            if let isChecked = node.content.isChecked { result.append("\(isChecked)") }
            pending.append(contentsOf: node.children.reversed())  // first child on top
        }
    }
}
