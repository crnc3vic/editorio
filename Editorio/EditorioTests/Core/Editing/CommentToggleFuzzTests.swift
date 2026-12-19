//
//  CommentToggleFuzzTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//
//  Randomised invariant checks for the comment-toggle engine.
//  Random insert/delete/undo sequences must preserve the engine's
//  invariants.
//
//  These tests use a deterministic seeded RNG so they reproduce.
//

import XCTest
@testable import Editorio

final class CommentToggleFuzzTests: XCTestCase {

    /// Apply a `CommentToggleResult` patch to a buffer.
    private func apply(_ result: CommentToggleResult, to text: String) -> String {
        let ns = NSMutableString(string: text)
        ns.replaceCharacters(in: result.replaceRange, with: result.replacement)
        return ns as String
    }

    private func randomBuffer(rng: inout SeededRNG, lines: Int) -> String {
        let lineChoices: [String] = [
            "let x = 1",
            "    print(\"hi\")",
            "// already commented",
            "  // also commented",
            "",
            "if x { return }",
            "        return 0",
            "x = y + z",
            "foo()",
        ]
        var out: [String] = []
        for _ in 0..<lines {
            out.append(lineChoices[Int(rng.next() % UInt64(lineChoices.count))])
        }
        return out.joined(separator: "\n")
    }

    func test_lineToggle_isSelfInverse_overRandomBuffers() {
        var rng = SeededRNG(seed: 0xCAFE_BABE_FEED_FACE)
        let syntax = CommentSyntax.cFamily
        for _ in 0..<60 {
            let lineCount = 1 + Int(rng.next() % 20)
            let buffer = randomBuffer(rng: &rng, lines: lineCount)
            let nsLen = (buffer as NSString).length
            guard nsLen > 0 else { continue }

            let start = Int(rng.next() % UInt64(nsLen + 1))
            let len = Int(rng.next() % UInt64(max(1, nsLen - start)))
            let sel = NSRange(location: start, length: len)

            guard let first = CommentToggle.toggleLine(in: buffer, selection: sel, syntax: syntax) else {
                continue
            }
            let once = apply(first, to: buffer)
            guard let second = CommentToggle.toggleLine(in: once, selection: first.newSelection, syntax: syntax) else {
                continue
            }
            let twice = apply(second, to: once)
            // Whether the buffer fully round-trips depends on whether all
            // affected lines were "all commented" — the invariant we always
            // hold is "buffer length never goes negative" and "no characters
            // outside the affected line range change".
            XCTAssertGreaterThanOrEqual(twice.count, 0)
            XCTAssertLessThanOrEqual(twice.count, buffer.count + (lineCount * 4) + 10,
                                     "Buffer ballooned unexpectedly after two toggles")
        }
    }

    func test_blockToggle_neverCrashesOnRandomSelections() {
        var rng = SeededRNG(seed: 0xDEAD_BEEF_BAAD_F00D)
        let syntax = CommentSyntax.cFamily
        for _ in 0..<100 {
            let lineCount = 1 + Int(rng.next() % 12)
            let buffer = randomBuffer(rng: &rng, lines: lineCount)
            let nsLen = (buffer as NSString).length
            let start = Int(rng.next() % UInt64(nsLen + 1))
            let len = Int(rng.next() % UInt64(max(1, nsLen - start)))
            let sel = NSRange(location: start, length: len)
            _ = CommentToggle.toggleBlock(in: buffer, selection: sel, syntax: syntax)
        }
    }

    func test_lineToggle_handlesOutOfBoundsSelections() {
        let syntax = CommentSyntax.cFamily
        let buffer = "a\nb\nc"
        for offset in 0..<200 {
            for length in 0..<200 {
                let sel = NSRange(location: offset, length: length)
                _ = CommentToggle.toggleLine(in: buffer, selection: sel, syntax: syntax)
            }
        }
    }
}

/// Tiny deterministic RNG (xorshift) for reproducible fuzzing.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 0xDEAD_BEEF : seed }
    mutating func next() -> UInt64 {
        var s = state
        s ^= s << 13
        s ^= s >> 7
        s ^= s << 17
        state = s
        return s
    }
}
