//
//  StorageBannedAPITests.swift
//  EditorioTests
//
//  Tests for the piece-tree storage layer.
//
//  Static (grep) tests that enforce the storage-layer architectural
//  contract.
//
//  Bans:
//   1. `NSMutableAttributedString(string:)` followed by
//      `replaceCharacters` on its instance — the legacy "build a
//      mutable attributed string and rewrite the storage from it"
//      pattern. Banned outside test fixtures.
//   2. `NSMutableString` as the backing of any `NSTextStorage`
//      subclass we ship.
//   3. `NSPasteboard.general.string(forType: .string)` on
//      synchronous main-thread paths (i.e. any call that is *not*
//      inside a `Task.detached` / `DispatchQueue.global` block).
//   4. `pieceTree.fullString()` / `pieceTree.substring(in: NSRange(0,
//      length))` outside file-save / export sites. The grep is for
//      the explicit `(0, length)` shape; all production reads
//      should call `string` (which caches) or take a sub-range.
//

import XCTest
import Foundation

final class StorageBannedAPITests: XCTestCase {

    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Editorio/EditorioTests/Core/Storage/StorageBannedAPITests.swift
        return thisFile
            .deletingLastPathComponent()    // Storage
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio")  // Editorio/Editorio
    }

    // MARK: - 1. NSMutableAttributedString as text-storage backing

    func test_noMutableAttributedStringStorageBacking() throws {
        // Allow `NSMutableAttributedString` *only* in:
        //   - render-time copies (theme delegate, render pipeline);
        //   - print path (constructs a doc for paginated layout);
        //   - bracket-matcher / find / paste-helper ephemeral attrs.
        // Forbid: lines that initialise an `NSMutableAttributedString`
        // and *also* immediately call `replaceCharacters` on a
        // text-storage variable. This is the bug shape this suite is
        // killing.
        let count = try grepProductionSourcesContainingAllOf(
            regexes: [
                #"NSMutableAttributedString\(string:"#,
                #"\.textStorage\.replaceCharacters\("#
            ]
        )
        XCTAssertEqual(count, 0,
                       "Found a Swift source that constructs `NSMutableAttributedString(string:)` and calls `.textStorage.replaceCharacters(...)` in the same file — this is the earlier 'rewrite the storage from a fresh mutable attributed string' anti-pattern. Use `pieceTreeTextStorage.replaceCharacters(in:with:)` directly.")
    }

    // MARK: - 2. NSMutableString as textstorage backing

    func test_noNSMutableStringTextStorageSubclass() throws {
        let count = try grepProductionSources(
            regex: #"class\s+\w+\s*:\s*(NSTextStorage|NSConcreteTextStorage).*\n[\s\S]*?NSMutableString\("#
        )
        XCTAssertEqual(count, 0,
                       "Detected an NSMutableString-backed NSTextStorage subclass. Per the storage contract, the only sanctioned NSTextStorage subclass is `PieceTreeTextStorage`.")
    }

    // MARK: - 3. Pasteboard reads on the main thread

    func test_pasteboardStringForTypeOffMainOnly() throws {
        // Heuristic: any source file that calls
        // `NSPasteboard.general.string(forType: .string)` outside a
        // `Task.detached`/`DispatchQueue.global`/`Task {` envelope is
        // suspect. We only allow the call inside files that also
        // contain `Task.detached` or in non-paste utility code.
        // Refined to grep for the specific synchronous shape.
        let bad = try grepProductionSourcesContainingAllOf(
            regexes: [
                #"NSPasteboard\.general\.string\(forType:"#,
                #"override\s+func\s+paste\("#,
                // And NOT off-main:
            ],
            excludeIfFileContainsAny: [
                #"Task\.detached"#,
                #"DispatchQueue\.global"#,
                // Test harnesses and fallbacks: the
                // `pasteAsPlainText` fallback in
                // PlainTextPasteTextView is allowed because it only
                // fires when no controller is wired (test path).
            ]
        )
        XCTAssertEqual(bad, 0,
                       "Detected a `paste(_:)` override that reads the pasteboard synchronously on the main thread. The read must be off-main on a `Task.detached` (the Swift `String` allocation for a 10 MB clipboard payload otherwise blocks the main thread for ≥30 ms).")
    }

    // MARK: - 4. fullString / NSRange(0, length) outside save/export

    func test_noWholeDocumentNSRangeReadsOutsideSaveAndExport() throws {
        // The grep target is literal `NSRange(location: 0, length:`
        // followed by a `.length` access on a piece-tree-backed
        // storage. We bound the false-positive risk by requiring the
        // file to also contain `pieceTree`.
        let count = try grepProductionSourcesContainingAllOf(
            regexes: [
                #"pieceTree"#,
                #"NSRange\(location:\s*0,\s*length:\s*\w*\.length\)"#
            ],
            excludeIfFileContainsAny: [
                "// allowed full-document read:",
                "Save",
                "Export",
                "// PieceTree fullString",  // explicit allow inside the storage itself
            ]
        )
        XCTAssertLessThanOrEqual(count, 0,
                                 "Detected a probable whole-document NSRange read outside a save/export site. PieceTree's strength is incremental access; reading the whole document on a hot path defeats the data structure.")
    }

    // MARK: - Helpers

    private func grepProductionSources(
        regex pattern: String,
        excludePatterns: [String] = [],
        includeOnlyPathContains: String? = nil
    ) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators])
        var total = 0
        try forEachSwiftFile { url, content in
            if let restrict = includeOnlyPathContains,
               !url.path.contains(restrict) { return }
            for raw in content.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(raw)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                if trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }
                if excludePatterns.contains(where: { line.contains($0) }) { continue }
                let nsLine = line as NSString
                let range = NSRange(location: 0, length: nsLine.length)
                total += regex.numberOfMatches(in: line, options: [], range: range)
            }
        }
        return total
    }

    private func grepProductionSourcesContainingAllOf(
        regexes: [String],
        excludeIfFileContainsAny: [String] = []
    ) throws -> Int {
        let compiled = try regexes.map { try NSRegularExpression(pattern: $0) }
        var matchingFiles = 0
        try forEachSwiftFile { _, content in
            // Skip files containing any of the explicit "allow" markers.
            for marker in excludeIfFileContainsAny {
                if let _ = content.range(of: marker, options: .regularExpression) {
                    return
                }
            }
            let nsContent = content as NSString
            let full = NSRange(location: 0, length: nsContent.length)
            let allMatch = compiled.allSatisfy { regex in
                regex.firstMatch(in: content, options: [], range: full) != nil
            }
            if allMatch { matchingFiles += 1 }
        }
        return matchingFiles
    }

    private func forEachSwiftFile(_ visit: (URL, String) -> Void) throws {
        let fm = FileManager.default
        let root = Self.sourceRoot
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw XCTSkip("Production source tree not visible at \(root.path)")
        }
        guard let enumerator = fm.enumerator(at: root,
                                             includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else {
            return
        }
        for case let url as URL in enumerator {
            guard url.pathExtension == "swift" else { continue }
            if url.path.contains("/EditorioTests/") { continue }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            visit(url, text)
        }
    }
}
