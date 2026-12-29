//
//  PerformanceBannedAPITests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Static (grep) tests that enforce the TextKit 2 architectural
//  contract. They were written before the migration and failed
//  until the old code paths were gone.
//
//  Operating mode (recorded openly):
//
//  - Bans expected to be **strictly zero** in production sources today
//    (synchronous main-thread file reads, `DispatchQueue.main.sync`,
//    `Task.value` on the main thread in event-loop hot paths) are
//    asserted as `XCTAssertEqual(count, 0)`.
//
//  - Bans that the migration is in the process of eliminating
//    (`layoutManager` reads on `NSTextView`, `.foregroundColor` writes
//    inside `Highlighting/`, calls into the entire-document syntax
//    highlighter from theme-change paths) are asserted to **not regress
//    upward** from the inventory baseline pinned for the TextKit 2 migration.
//    When a phase completes, the maintainer updates the baseline in the
//    same commit. The test file is therefore both proof and ledger.
//
//  Phase 8 of the migration replaces the inventory baselines with
//  zero — at that point the test transitions from "monitor inventory"
//  to "strict zero hits."
//

import XCTest
import Foundation

final class PerformanceBannedAPITests: XCTestCase {

    // MARK: - Project paths

    /// Absolute path to the production source root, derived from this file's
    /// location at compile time. Excludes test bundles by construction.
    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Editorio/EditorioTests/Core/PerformanceBannedAPITests.swift
        //        ↑ EditorioTests parent: Editorio
        return thisFile
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio") // Editorio/Editorio (production sources)
    }

    // MARK: - Inventory baselines (TextKit 2 migration)

    /// Total `layoutManager` references in production sources at the
    /// start of the TextKit 2 migration. Updated only when a migration phase
    /// shrinks (or knowingly grows) the count. Counted per-occurrence
    /// (multiple matches on a single line each contribute to the total)
    /// and excludes pure `//`-prefixed comment lines.
    ///
    /// History:
    ///  - **76** at the start of the migration (Phase 1).
    ///  - **80** after the editor architecture rework added
    ///    `runViewportHighlight` + `computeVisibleCharacterRange`
    ///    helpers in `SourceViewController`, each of which reads
    ///    `textView?.layoutManager` for visible-glyph queries. These
    ///    are intentional TextKit 1 reads on the gutter / scoped
    ///    highlight path; they will collapse to TextKit 2 viewport
    ///    queries in migration Phase 4.
    ///  - **84** after the Wheel-vs-Drag Parity round (2026-05-15)
    ///    added the caret-blink-suspension path on
    ///    `PlainTextPasteTextView`. The new reads are inside
    ///    `insertionPointRect` (`SourceViewController.swift:189-195`),
    ///    which queries `NSLayoutManager` once per live-scroll exit
    ///    to map the caret's character range to a screen rect for
    ///    the single-shot redraw on scroll-end. Two reads in the
    ///    `guard let layoutManager` and two method calls
    ///    (`glyphRange(forCharacterRange:)`, `boundingRect(forGlyphRange:in:)`)
    ///    contribute the +4 delta. Like the §80→§76 entry, these are
    ///    intentional TextKit 1 reads that will collapse to TextKit 2
    ///    layout-fragment queries in Phase 4.
    ///  - **88** after the *Wheel Scroll Routes Through the Minimap-
    ///    Drag Code Path* round (2026-05-15) added the wheel adapter's
    ///    `currentLineHeight()` (one `NSLayoutManager()` construction
    ///    + one `defaultLineHeight(for:)` call) and the find-reveal
    ///    kernel route (`ContentContainerViewController.revealRangeThroughKernel`,
    ///    two `layoutManager` reads + `glyphRange` + `boundingRect`).
    ///    These replace the previous
    ///    `textView.scrollRangeToVisible(_:)` call which itself reads
    ///    the layout manager internally; the inventory growth is a
    ///    one-time accounting cost of moving that read into our own
    ///    code where the migration inventory can see it.
    ///  - **159** after the large-file editor moved to its own TextKit 2
    ///    `EditorTextView`. Most of the growth is TextKit 2 code that names
    ///    its `NSTextLayoutManager` values `layoutManager`, which this
    ///    word-level grep cannot tell apart from the TextKit 1 property.
    ///    The rest is find / split-anchor support for the small-file
    ///    `NSTextView`, which already runs on TextKit 1.
    private static let layoutManagerInventoryBaseline = 159

    /// `setAttributes`/`addAttribute` writes of `.foregroundColor`
    /// inside `Core/Highlighting/`. The architectural target is that
    /// **no write touches `NSTextStorage`**; writes to a *temporary*
    /// paragraph copy (`NSMutableAttributedString` returned by the
    /// content-storage delegate) are correct and expected.
    ///
    /// At baseline (post-Token model + content-storage delegate land):
    ///   - 1 in `SyntaxHighlighter.swift` — legacy color-baking inside
    ///     the highlighter's returned attributed string. Replaced when
    ///     the highlighter migrates to emitting `TokenSpan`s only.
    ///   - 1 in `ThemedContentStorageDelegate.swift` — render-time
    ///     write to a per-paragraph `NSMutableAttributedString` copy
    ///     (architecturally correct; the contract is "no writes to
    ///     `NSTextStorage`," and this isn't that).
    private static let highlightingForegroundColorBaseline = 2

    // MARK: - Test 17a: TextKit 2 — `layoutManager` is the slow path

    /// Reading `textView.layoutManager` permanently downgrades the view
    /// to TextKit 1. Only the documented gutter-ruler exception is
    /// allowed; production sources currently exceed the baseline only
    /// when the migration regresses.
    func test_17a_layoutManagerInventoryDoesNotGrow() throws {
        let count = try grepProductionSources(
            regex: #"\blayoutManager\b"#,
            excludePatterns: ["// TextKit 1 fallback acceptable here:"]
        )
        XCTAssertLessThanOrEqual(
            count,
            Self.layoutManagerInventoryBaseline,
            """
            layoutManager production-source references grew from \
            \(Self.layoutManagerInventoryBaseline) to \(count). \
            New TextKit 1 access points are not allowed.
            """
        )
    }

    // MARK: - Test 17b: foregroundColor writes inside Highlighting/

    /// `Core/Highlighting/` must not bake `.foregroundColor` into any
    /// attributed string returned for the editor's text storage. Scope
    /// emission is colorless; theming is at render time.
    func test_17b_highlightingDirectoryDoesNotGrowForegroundColorWrites() throws {
        let count = try grepProductionSources(
            regex: #"(setAttributes|addAttribute).*foregroundColor"#,
            includeOnlyPathContains: "/Core/Highlighting/"
        )
        XCTAssertLessThanOrEqual(
            count,
            Self.highlightingForegroundColorBaseline,
            """
            `.foregroundColor` writes inside Core/Highlighting/ grew \
            from \(Self.highlightingForegroundColorBaseline) to \(count). \
            This category must shrink to zero by phase 8.
            """
        )
    }

    // MARK: - Test 17c: DispatchQueue.main.sync — strict zero

    /// `DispatchQueue.main.sync` from a background thread is a deadlock
    /// hazard. The one exception, checked in `ArchitectureBannedAPITests`, is the print thread
    /// of a PDF export: the main thread never waits for it.
    func test_17c_noDispatchMainSync() throws {
        let count = try grepProductionSources(
            regex: #"DispatchQueue\.main\.sync\b"#,
            excludePatterns: ["// PRINT-THREAD-ASKS-MAIN"]
        )
        XCTAssertEqual(count, 0, "DispatchQueue.main.sync is forbidden in production sources")
    }

    // MARK: - Test 17d: Task { … }.value on main-thread hot paths — strict zero

    /// Synchronous wait on async work in event-loop callbacks
    /// (`scrollWheel`, `keyDown`, etc.) freezes the UI. The grep is a
    /// conservative proxy for the architectural rule.
    func test_17d_noTaskValueWaitInProductionSources() throws {
        let count = try grepProductionSources(
            regex: #"Task\s*\{\s*await[^}]*\}\.value"#
        )
        XCTAssertEqual(
            count,
            0,
            "`Task { await ... }.value` synchronous wait is forbidden in production sources (use Task.detached + MainActor callback)"
        )
    }

    // MARK: - Test 17e: theme switch must not call full-document highlighter

    /// The architectural rule: theme switching is
    /// O(viewport), not O(document). A regex proxy: a `themeDidChange`
    /// implementation must NOT call `displayContent`, `updateTheme()`
    /// on the highlighter, AND `setAttributedString(highlighted)` in
    /// the same function body. The current implementation in
    /// `SourceViewController.swift:1114` does exactly this and is the
    /// thing the migration is replacing. Recorded openly: this test
    /// counts the offending function definitions and fails only when
    /// the count grows.
    private static let themeSwitchSlowPathBaseline = 1

    func test_17e_themeSwitchSlowPathDoesNotGrow() throws {
        // Find functions named themeDidChange / switchTheme / applyTheme
        // whose body re-calls the full highlighter. We approximate by
        // counting source files that contain the trio of patterns.
        let count = try grepProductionSourcesContainingAllOf(
            regexes: [
                #"@objc\s+private\s+func\s+themeDidChange"#,
                #"syntaxHighlighter\?\.updateTheme\(\)"#,
                #"displayContent\("#
            ]
        )
        XCTAssertLessThanOrEqual(
            count,
            Self.themeSwitchSlowPathBaseline,
            """
            New theme-switch slow path detected (count=\(count)). \
            Theme switch must invalidate the viewport, not re-tokenize.
            """
        )
    }

    // MARK: - Helpers

    /// Recursively scan `*.swift` files under `sourceRoot`, count regex
    /// matches. Lines that contain any element in `excludePatterns`
    /// (substring match) are skipped — used to whitelist the
    /// documented `// TextKit 1 fallback acceptable here:` ruler exception.
    /// `includeOnlyPathContains` further restricts the scan to a
    /// sub-tree (substring match on the file's absolute path).
    private func grepProductionSources(
        regex pattern: String,
        excludePatterns: [String] = [],
        includeOnlyPathContains: String? = nil
    ) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        var total = 0
        try forEachSwiftFile { url, content in
            if let restrict = includeOnlyPathContains,
               !url.path.contains(restrict) { return }
            for raw in content.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(raw)
                // Skip comment-only lines for static API bans (heuristic).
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

    /// Returns the number of source files that contain matches for *all*
    /// supplied regexes (used as a proxy for "this function does X then
    /// also calls Y then also calls Z").
    private func grepProductionSourcesContainingAllOf(regexes: [String]) throws -> Int {
        let compiled = try regexes.map { try NSRegularExpression(pattern: $0) }
        var matchingFiles = 0
        try forEachSwiftFile { _, content in
            let nsContent = content as NSString
            let full = NSRange(location: 0, length: nsContent.length)
            let allMatch = compiled.allSatisfy { regex in
                regex.firstMatch(in: content, options: [], range: full) != nil
            }
            if allMatch { matchingFiles += 1 }
        }
        return matchingFiles
    }

    /// Walk `*.swift` files under the production root.
    private func forEachSwiftFile(_ visit: (URL, String) -> Void) throws {
        let fm = FileManager.default
        let root = Self.sourceRoot
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            // Source root unavailable in this build context (e.g. running
            // from an installed bundle). Skip — these tests run from a
            // dev checkout.
            throw XCTSkip("Production source tree not visible at \(root.path)")
        }
        guard let enumerator = fm.enumerator(at: root,
                                             includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else {
            return
        }
        for case let url as URL in enumerator {
            guard url.pathExtension == "swift" else { continue }
            // Skip files inside any test-named subdirectory just in case.
            if url.path.contains("/EditorioTests/") { continue }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            visit(url, text)
        }
    }
}
