//
//  ArchitectureBannedAPITests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Static (grep) tests that enforce the editor's architectural
//  contract. Complements the
//  earlier `PerformanceBannedAPITests` (Phase-2 inventory baselines)
//  with strict-zero rules for the paste / mutation / gutter funnels.
//
//  Operating mode (recorded openly):
//
//  - Bans on paths that the architecture has eliminated
//    are asserted as `XCTAssertEqual(count, 0)`.
//  - A small whitelist of magic-comment exemptions is permitted —
//    these are documented at every call site in production sources.
//

import XCTest
import Foundation

final class ArchitectureBannedAPITests: XCTestCase {

    // MARK: - Project paths

    /// Absolute path to the production source root, derived from this file's
    /// location at compile time. Excludes test bundles by construction.
    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        return thisFile
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio") // Editorio/Editorio (production sources)
    }

    // MARK: - Test 1 — paste: must NOT loop insertText calls

    /// `paste(_:)` overrides that loop `insertText(_:replacementRange:)`
    /// are forbidden — a paste must be a single `TextEdit` flowing
    /// through `MarkdownDocument.apply(_:)`. Quick proxy: any `paste`
    /// override that explicitly mentions a `for ... insertText` or
    /// `forEach { … insertText }` pattern.
    func test_pasteOverrideDoesNotLoopInsertText() throws {
        let count = try grepProductionSources(
            regex: #"for[^\n]*insertText\([^)]*\)"#
        )
        XCTAssertEqual(
            count,
            0,
            "paste(_:) must construct one TextEdit and call Document.apply(_:); looping insertText is forbidden."
        )
    }

    // MARK: - Test 2 — lineFragmentPadding must NEVER be set to non-zero in the source editor

    /// AppKit's default 5 pt is the source of the 3-5 px overflow.
    /// The architecture sets it to `0` once at view setup and never
    /// touches it again. The architectural rule applies to the source
    /// editor (`SourceViewController.swift`); other read-only chrome
    /// previews (e.g. `ThemePreviewView.swift`) own their own padding
    /// and are excluded.
    func test_lineFragmentPaddingNotSetToNonZero() throws {
        let count = try grepProductionSources(
            // Match `lineFragmentPadding = X` where X is anything but 0.
            regex: #"lineFragmentPadding\s*=\s*(?!0\b)\d"#,
            excludePathContainsList: [
                "/Views/Preferences/ThemePreviewView.swift",
                "/Views/PreviewViewController.swift",
                "/Views/PrintableMarkdownView.swift",
            ]
        )
        XCTAssertEqual(
            count,
            0,
            "lineFragmentPadding must be 0 in the source editor (EditorTextView convention). Any non-zero value reintroduces the gutter overflow."
        )
    }

    // MARK: - Test 3 — invalidateLayout(documentRange) must be guarded

    /// Document-wide layout invalidation defeats viewport-bounded
    /// rendering. Allowed only on the theme-switch path with a magic
    /// comment whitelist. (Today the codebase is on TextKit 1 so this
    /// rule mostly proxies to the equivalent TextKit 1 anti-pattern,
    /// `setAttributedString(over the whole storage)`. The literal
    /// TextKit 2 form is included for forward-compat.)
    func test_documentRangeInvalidateLayoutIsWhitelisted() throws {
        let count = try grepProductionSources(
            regex: #"invalidateLayout\(for:\s*[^)]*documentRange[^)]*\)"#,
            excludePatterns: ["// THEME-SWITCH-FULL-INVALIDATE"]
        )
        XCTAssertEqual(
            count,
            0,
            "invalidateLayout(for: documentRange) is reserved for the theme-switch path. Whitelist with `// THEME-SWITCH-FULL-INVALIDATE` only."
        )
    }

    // MARK: - Test 4 — DispatchQueue.main.sync forbidden (re-asserted)

    func test_noDispatchMainSync() throws {
        let count = try grepProductionSources(
            regex: #"DispatchQueue\.main\.sync\b"#,
            excludePatterns: ["// PRINT-THREAD-ASKS-MAIN"]
        )
        XCTAssertEqual(count, 0, "DispatchQueue.main.sync is forbidden in production sources.")
        // AppKit asks for each page break from its print thread, and only the main thread can answer.
        XCTAssertEqual(try grepProductionSources(regex: "// PRINT-THREAD-ASKS-MAIN"), 1, "the one exception")
    }

    // MARK: - Test 5 — Task { … }.value synchronous wait forbidden

    func test_noTaskValueSynchronousWait() throws {
        let count = try grepProductionSources(
            regex: #"Task\s*\{\s*await[^}]*\}\.value"#
        )
        XCTAssertEqual(
            count,
            0,
            "`Task { await … }.value` synchronous wait is forbidden in production sources."
        )
    }

    // MARK: - Test 6 — String.components(separatedBy: "\n") only inside LineBreakScanner

    func test_componentsSeparatedByNewlineOnlyInLineBreakScanner() throws {
        let count = try grepProductionSources(
            regex: #"\.components\(separatedBy:\s*"\\n"\)"#,
            excludePatterns: ["LineBreakScanner.swift"],
            excludePathContains: "/LineBreakScanner.swift"
        )
        XCTAssertEqual(
            count,
            0,
            "String.components(separatedBy: \"\\n\") is forbidden outside LineBreakScanner."
        )
    }

    // MARK: - Test 7 — single source for textContainerInset.width in the source editor

    /// `textContainerInset` must have a single source of truth in the
    /// source editor's mutation path (the gutter-coupling code). Other
    /// chrome views (theme preview, print, read-only preview pane) own
    /// their own insets and are excluded.
    ///
    /// The source editor (SourceViewController.swift) is allowed:
    ///  * one assignment in `setupTextView` (initial inset = leadingLineSpacing)
    ///  * one assignment in `applyLeadingLineSpacingIfNeeded` (the bind)
    /// Any third assignment site is a regression — the inset binding
    /// has been duplicated.
    func test_textContainerInsetSingleSourceOfTruthInSourceEditor() throws {
        let count = try grepProductionSources(
            regex: #"textContainerInset\s*="#,
            includeOnlyPathContains: "/Views/SourceViewController.swift"
        )
        XCTAssertLessThanOrEqual(
            count,
            2,
            "textContainerInset in SourceViewController must have a single source of truth derived from leadingLineSpacing."
        )
    }

    // MARK: - Helpers

    /// Recursively scan `*.swift` files under `sourceRoot`, count regex
    /// matches. Lines containing any element in `excludePatterns`
    /// (substring match) are skipped. Files whose path contains
    /// `excludePathContains` (substring match) are skipped. Files whose
    /// path contains any element in `excludePathContainsList` are also
    /// skipped. Files NOT containing `includeOnlyPathContains` are
    /// skipped (when supplied).
    private func grepProductionSources(
        regex pattern: String,
        excludePatterns: [String] = [],
        excludePathContains: String? = nil,
        excludePathContainsList: [String] = [],
        includeOnlyPathContains: String? = nil
    ) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        var total = 0
        try forEachSwiftFile { url, content in
            if let exclude = excludePathContains, url.path.contains(exclude) { return }
            if excludePathContainsList.contains(where: { url.path.contains($0) }) { return }
            if let include = includeOnlyPathContains, !url.path.contains(include) { return }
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

    /// Walk `*.swift` files under the production root.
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
