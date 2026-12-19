//
//  MarkdownRenderCacheKeyTests.swift
//  EditorioTests
//
//  D-1 (RC sweep 2026-10-21): `deep-nest-unclosed-fence.md` (238 nested block
//  quotes) crashed on open — a recursive AST serialisation overflowed the
//  parse queue's 512 KB stack. The serialisation is iterative now; T2 runs a
//  far deeper tree on a thread with exactly that stack.
//

import XCTest
@testable import Editorio

final class MarkdownRenderCacheKeyTests: XCTestCase {

    private func nested(depth: Int) -> MarkdownAST {
        var node = MarkdownAST(type: .paragraph,
                               content: { var c = MarkdownContent(); c.literal = "leaf"; return c }())
        for _ in 0..<depth { node = MarkdownAST(type: .blockquote, children: [node]) }
        return MarkdownAST(type: .document, children: [node])
    }

    /// T1 — the key is stable, order-sensitive and content-sensitive.
    func test_T1_keyIsStableAndSensitive() {
        func leaf(_ text: String) -> MarkdownAST {
            MarkdownAST(type: .text, content: { var c = MarkdownContent(); c.literal = text; return c }())
        }
        let ab = MarkdownAST(type: .document, children: [leaf("a"), leaf("b")])
        let ba = MarkdownAST(type: .document, children: [leaf("b"), leaf("a")])
        let ac = MarkdownAST(type: .document, children: [leaf("a"), leaf("c")])
        XCTAssertEqual(MarkdownRenderCacheKey.stableKey(for: ab), MarkdownRenderCacheKey.stableKey(for: ab))
        XCTAssertNotEqual(MarkdownRenderCacheKey.stableKey(for: ab), MarkdownRenderCacheKey.stableKey(for: ba))
        XCTAssertNotEqual(MarkdownRenderCacheKey.stableKey(for: ab), MarkdownRenderCacheKey.stableKey(for: ac))
        XCTAssertEqual(MarkdownRenderCacheKey.stableKey(for: ab).count, 64)
    }

    /// T2 — a 5,000-deep tree is keyed on a 512 KB stack (the parse queue's)
    /// without overflowing; 238 levels crashed before the fix.
    func test_T2_deepTree_onSmallStack_doesNotOverflow() {
        let ast = nested(depth: 5_000)
        let done = DispatchSemaphore(value: 0)
        var key: String?
        let thread = Thread {
            key = MarkdownRenderCacheKey.stableKey(for: ast)
            done.signal()
        }
        thread.stackSize = 512 * 1024
        thread.start()
        XCTAssertEqual(done.wait(timeout: .now() + 30), .success, "keying a 5,000-deep AST must finish")
        XCTAssertEqual(key?.count, 64)
        XCTAssertEqual(key, MarkdownRenderCacheKey.stableKey(for: nested(depth: 5_000)), "deterministic")
        XCTAssertNotEqual(key, MarkdownRenderCacheKey.stableKey(for: nested(depth: 4_999)))
    }
}
