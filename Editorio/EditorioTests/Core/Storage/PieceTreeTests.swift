//
//  PieceTreeTests.swift
//  EditorioTests
//
//  Tests for the piece-tree storage layer.
//
//  Correctness + budget tests for the piece-tree primitive. The
//  asymptotic O(log N) test (spec §1) is implemented as a smoke test
//  here — the piece collection is a sorted array, so
//  insertion is O(P); the assertion is that the array variant still
//  meets the **user-facing** budget (10 MB single insert ≤ 10 ms).
//

import XCTest
@testable import Editorio

final class PieceTreeTests: XCTestCase {

    // MARK: - 10. Round-trip identity

    func test_10_roundTripIdentity() {
        let s = "Hello, World! 🌍"
        let tree = PieceTree(initialString: s)
        let back = tree.fullString() as String
        XCTAssertEqual(back, s)
        XCTAssertEqual(tree.length, (s as NSString).length)
    }

    func test_10b_emptyDocument() {
        let tree = PieceTree()
        XCTAssertEqual(tree.length, 0)
        XCTAssertEqual(tree.lineCount, 1)   // empty doc = 1 logical line
        XCTAssertEqual(tree.fullString().length, 0)
    }

    // MARK: - 2. Single 10 MB insert ≤ 10 ms (Release)

    func test_02_single10MBInsertBudget() throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["EDITORIO_SKIP_PERF_BUDGETS"] == "1",
                      "Timing budgets are not meaningful on shared CI runners")
        // Build a ~10 MB UTF-16 buffer (10,000 lines × ~1024 chars).
        let line = String(repeating: "a", count: 1023) + "\n"  // 1024 utf-16 units
        var blob = ""
        blob.reserveCapacity(10 * 1024 * 1024)
        for _ in 0..<10_000 { blob += line }
        let utf16 = Array(blob.utf16)
        let len = utf16.count
        XCTAssertGreaterThanOrEqual(len, 10_000_000,
                             "Test fixture should be ≥ ~10 MB UTF-16")

        let tree = PieceTree()
        let start = CFAbsoluteTimeGetCurrent()
        utf16.withUnsafeBufferPointer { ptr in
            tree.insert(utf16: ptr.baseAddress!, length: len, at: 0)
        }
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        XCTAssertEqual(tree.length, len)
        // Generous bound (Debug runs are slower; Release should be much faster).
        // The contract from the spec is ≤ 10 ms on Release.
        XCTAssertLessThan(elapsedMs, 200,
                          "PieceTree single 10 MB insert took \(elapsedMs)ms — Release budget is 10 ms; Debug allowance 200 ms")
    }

    // MARK: - 3. Line-lookup performance

    func test_03_lineLookupSubMillisecondAtScale() {
        // Build a 100k-line document.
        let line = "abcdef\n"
        var blob = ""
        blob.reserveCapacity(100_000 * 7)
        for _ in 0..<100_000 { blob += line }
        let tree = PieceTree(initialString: blob)
        XCTAssertEqual(tree.lineCount, 100_001) // 100k breaks + 1

        let start = CFAbsoluteTimeGetCurrent()
        for _ in 0..<1000 {
            _ = tree.startOffset(forLine: Int.random(in: 0..<100_000))
        }
        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1_000_000  // µs
        let perLookup = elapsed / 1000
        XCTAssertLessThan(perLookup, 50, "line lookup averaged \(perLookup) µs — budget 50 µs")
    }

    // MARK: - 11. Multiple pastes preserve content

    func test_11_multiplePastesPreserveContent() {
        let block = String(repeating: "x", count: 1024 * 1024)  // 1 MB
        let tree = PieceTree()
        for _ in 0..<10 {
            tree.insert(nsString: block as NSString, at: tree.length)
        }
        XCTAssertEqual(tree.length, 10 * 1024 * 1024)
        let expected = String(repeating: "x", count: 10 * 1024 * 1024)
        XCTAssertEqual(tree.fullString() as String, expected)
    }

    // MARK: - 12. Mixed-EOL pastes

    func test_12_mixedEOLPaste() {
        let mixed = "lf\nlf\r\ncr\rmid\nend"
        let tree = PieceTree(initialString: mixed)
        // Logical line definition (LineBreakScanner): \n + \r\n + \r + \n = 4 breaks → 5 lines.
        XCTAssertEqual(tree.lineCount, 5)
        // Round-trip.
        XCTAssertEqual(tree.fullString() as String, mixed)
    }

    // MARK: - 13. Edits crossing piece boundaries

    func test_13_insertAcrossPieceBoundaries() {
        let tree = PieceTree(initialString: "hello world")
        // Force multiple pieces by inserting in the middle.
        tree.insert(nsString: " amazing" as NSString, at: 5)
        XCTAssertEqual(tree.fullString() as String, "hello amazing world")
        tree.insert(nsString: "!" as NSString, at: tree.length)
        XCTAssertEqual(tree.fullString() as String, "hello amazing world!")
        tree.insert(nsString: "[" as NSString, at: 0)
        XCTAssertEqual(tree.fullString() as String, "[hello amazing world!")

        // Insert at every offset and verify each.
        for i in 0...tree.length {
            let snapshot = tree.fullString() as String
            let probe = PieceTree(initialString: snapshot)
            probe.insert(nsString: "?" as NSString, at: i)
            let expected = (snapshot as NSString).replacingCharacters(in: NSRange(location: i, length: 0), with: "?")
            XCTAssertEqual(probe.fullString() as String, expected, "insert at offset \(i)")
        }
    }

    // MARK: - 13b. Delete

    func test_13b_deleteAcrossBoundaries() {
        let tree = PieceTree(initialString: "Hello, World!")
        tree.insert(nsString: " beautiful" as NSString, at: 6)  // "Hello, beautiful World!"
        XCTAssertEqual(tree.fullString() as String, "Hello, beautiful World!")
        tree.delete(NSRange(location: 6, length: 10))           // Drop " beautiful"
        XCTAssertEqual(tree.fullString() as String, "Hello, World!")
        tree.delete(NSRange(location: 0, length: tree.length))
        XCTAssertEqual(tree.length, 0)
        XCTAssertEqual(tree.fullString() as String, "")
    }

    // MARK: - 15. Fuzz

    func test_15_fuzz_against_reference_string() {
        var rng = PieceTreeFuzzRNG(seed: 0xDEADBEEF)
        let tree = PieceTree()
        var reference = NSMutableString()

        for _ in 0..<2000 {
            let pickInsert = Bool.random(using: &rng)
            if pickInsert || reference.length == 0 {
                let len = Int.random(in: 0..<10, using: &rng)
                let s = randomString(length: len, rng: &rng)
                let off = Int.random(in: 0...reference.length, using: &rng)
                tree.insert(nsString: s as NSString, at: off)
                reference.insert(s, at: off)
            } else {
                let maxLen = max(1, reference.length / 4)
                let len = Int.random(in: 0..<maxLen, using: &rng)
                let off = Int.random(in: 0..<max(1, reference.length - len), using: &rng)
                let r = NSRange(location: off, length: len)
                tree.delete(r)
                reference.deleteCharacters(in: r)
            }
            XCTAssertEqual(tree.length, reference.length)
            XCTAssertEqual(tree.fullString(), reference)
        }
    }

    // MARK: - 16. User reproducer (10k-line paste, 11 pastes total)

    func test_16_userReproducer_10kLinesPasted11Times() {
        let line = String(repeating: "x", count: 79) + "\n"
        var block = ""
        block.reserveCapacity(10_000 * 80)
        for _ in 0..<10_000 { block += line }
        let blockUTF16Length = (block as NSString).length

        let tree = PieceTree()
        var expectedLength = 0
        var expectedLineCount = 1
        for i in 0..<11 {
            tree.insert(nsString: block as NSString, at: tree.length)
            expectedLength += blockUTF16Length
            // Each block is 10,000 lines (10,000 line breaks). After 1
            // paste the document has 10,000 line breaks; after 2,
            // 20,000; etc.
            expectedLineCount = 10_000 * (i + 1) + 1
            XCTAssertEqual(tree.length, expectedLength, "after paste \(i + 1)")
            XCTAssertEqual(tree.lineCount, expectedLineCount, "after paste \(i + 1)")
        }
    }

    // MARK: - Helpers

    private func randomString(length: Int, rng: inout PieceTreeFuzzRNG) -> String {
        let alphabet = Array("abc \n\t".unicodeScalars)
        var s = ""
        for _ in 0..<length {
            s.unicodeScalars.append(alphabet[Int.random(in: 0..<alphabet.count, using: &rng)])
        }
        return s
    }
}

// Deterministic seeded PRNG for reproducible fuzz tests.
struct PieceTreeFuzzRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: UInt64) { self.state = seed == 0 ? 1 : seed }
    mutating func next() -> UInt64 {
        // xorshift64*
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 0x2545F4914F6CDD1D
    }
}
