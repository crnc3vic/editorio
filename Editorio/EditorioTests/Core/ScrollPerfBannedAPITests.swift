//
//  ScrollPerfBannedAPITests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (smooth mouse-wheel scrolling —
//  the Responsive-Scrolling Fix).
//
//  Static (grep) tests that pin the AppKit responsive-scrolling contract
//  defined in WWDC 2013 Session 215 (*Optimizing Drawing and Scrolling on
//  OS X*).
//
//  The contract this file enforces (banned APIs and patterns):
//
//   * Editor document-view subclasses (`PlainTextPasteTextView`,
//     `PlainTextCopyTextView`) MUST configure `wantsLayer = true`;
//     `wantsLayer = false` writes are forbidden.
//   * Editor scroll views MUST set `usesPredominantAxisScrolling = false`.
//   * No `scrollWheel(_:)` override may insert work between event arrival
//     and the `super.scrollWheel(with:)` forward, except a guarded early
//     return for `Cmd+scroll` zoom (whitelisted via magic comment).
//   * `setNeedsDisplay`/`setNeedsLayout` inside a `boundsDidChange` or
//     `frameDidChange` notification observer are forbidden, except where
//     whitelisted (the minimap viewport indicator, magic comment
//     `// SCROLL-OBSERVER-ALLOWED: minimap-viewport`).
//   * `NSTextLayoutManager.enumerateTextLayoutFragments` must not be
//     called from a scroll observer; the only legal call site is the
//     viewport-layout delegate, which is already coalesced.
//
//  Each rule is asserted against the production source tree. The test
//  fixture mirrors `PerformanceBannedAPITests` so the project's existing
//  `Tests → Core` group picks the suite up automatically.
//

import XCTest
import Foundation

final class ScrollPerfBannedAPITests: XCTestCase {

    // MARK: - Project paths (mirrors PerformanceBannedAPITests)

    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Editorio/EditorioTests/Core/ScrollPerfBannedAPITests.swift
        return thisFile
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio") // Editorio/Editorio
    }

    // MARK: - Rule 1 — usesPredominantAxisScrolling = true is banned

    /// AppKit's default of `true` adds per-event axis-locking
    /// computation. The fix pins it to `false` for every editor
    /// scroll view. Any future regression that flips it back is a
    /// build break.
    func test_scrollPerf_noPredominantAxisScrollingTrue() throws {
        let count = try grepProductionSources(
            regex: #"usesPredominantAxisScrolling\s*=\s*true"#
        )
        XCTAssertEqual(
            count,
            0,
            "`usesPredominantAxisScrolling = true` is forbidden on editor scroll views."
        )
    }

    // MARK: - Rule 2 — wantsLayer = false on the document view is banned

    /// `wantsLayer = false` is the diagnostic bug that pre-dates this
    /// round: it strips the document view of its layer cache and
    /// disables responsive scrolling. The fix sets `wantsLayer = true`
    /// in every editor `NSTextView` subclass; this test pins that.
    func test_scrollPerf_noWantsLayerFalseInProductionSources() throws {
        let count = try grepProductionSources(
            regex: #"wantsLayer\s*=\s*false"#
        )
        XCTAssertEqual(
            count,
            0,
            "`wantsLayer = false` is forbidden in production sources."
        )
    }

    // MARK: - Rule 3 — setNeedsDisplay/setNeedsLayout in scroll observers

    /// Walk every Swift file under the production tree. For each file
    /// that registers a `boundsDidChangeNotification` or
    /// `frameDidChangeNotification` observer, find the selector's
    /// implementation and assert that no `setNeedsDisplay` /
    /// `setNeedsLayout` call appears anywhere inside it — unless the
    /// line carries the documented whitelist comment.
    func test_scrollPerf_noNeedsDisplayInScrollObservers() throws {
        let observerSelectors = try collectScrollObserverSelectors()
        var violations: [String] = []

        try forEachSwiftFile { url, content in
            let nsContent = content as NSString
            let lines = content.components(separatedBy: "\n")

            for selector in observerSelectors[url.path] ?? [] {
                guard let body = extractFunctionBody(content: content,
                                                    nsContent: nsContent,
                                                    selectorName: selector,
                                                    lines: lines) else {
                    continue
                }
                for (idx, line) in body.lines.enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                    if line.contains("// SCROLL-OBSERVER-ALLOWED: minimap-viewport") { continue }
                    if line.range(of: #"\bsetNeedsDisplay\b"#, options: .regularExpression) != nil ||
                        line.range(of: #"\bneedsDisplay\s*=\s*true"#, options: .regularExpression) != nil ||
                        line.range(of: #"\bsetNeedsLayout\b"#, options: .regularExpression) != nil ||
                        line.range(of: #"\bneedsLayout\s*=\s*true"#, options: .regularExpression) != nil {
                        let absoluteLine = body.startLine + idx + 1
                        violations.append("\(url.lastPathComponent):\(absoluteLine) [\(selector)]: \(trimmed)")
                    }
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            """
            `setNeedsDisplay` / `setNeedsLayout` inside a scroll observer is \
            forbidden by the responsive-scrolling contract. \
            Whitelist via the magic comment `// SCROLL-OBSERVER-ALLOWED: minimap-viewport` only. \
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Rule 4 — enumerateTextLayoutFragments inside scroll observers

    /// `NSTextLayoutManager.enumerateTextLayoutFragments` is the
    /// expensive query that responsive scrolling exists to coalesce.
    /// Calling it from a per-tick observer defeats the entire fix.
    func test_scrollPerf_noEnumerateFragmentsInScrollObservers() throws {
        let observerSelectors = try collectScrollObserverSelectors()
        var violations: [String] = []

        try forEachSwiftFile { url, content in
            let nsContent = content as NSString
            let lines = content.components(separatedBy: "\n")
            for selector in observerSelectors[url.path] ?? [] {
                guard let body = extractFunctionBody(content: content,
                                                    nsContent: nsContent,
                                                    selectorName: selector,
                                                    lines: lines) else {
                    continue
                }
                for (idx, line) in body.lines.enumerated() {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                    if line.contains("enumerateTextLayoutFragments") {
                        let absoluteLine = body.startLine + idx + 1
                        violations.append("\(url.lastPathComponent):\(absoluteLine) [\(selector)]: \(trimmed)")
                    }
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            """
            `enumerateTextLayoutFragments` inside a scroll observer is \
            forbidden. Move the query \
            into the viewport-layout delegate, which is coalesced by AppKit. \
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Rule 5 — superseded by ScrollKernelEnforcementTests
    //
    // The previous-round rule required `scrollWheel(with:)` overrides
    // to forward `super.scrollWheel(with:)` as the first statement.
    // Routing wheel scrolling through the minimap-drag code path
    // inverted
    // that contract: the editor's `scrollWheel(_:)` adapter is now
    // the sole entry point and MUST NOT call super. The stricter
    // rule lives in `ScrollKernelEnforcementTests::test_scrollKernel_noSuperScrollWheel`,
    // which asserts zero `super.scrollWheel(with:)` calls anywhere
    // in production sources.
    //
    // The previous-round test is preserved here as a no-op skip so
    // the CI history remains discoverable.

    func test_scrollPerf_scrollWheelOverridesForwardSuperFirst() throws {
        throw XCTSkip("Superseded by ScrollKernelEnforcementTests.test_scrollKernel_noSuperScrollWheel.")
    }

    // MARK: - Helpers

    /// Returns a map from file path to the list of selector names that
    /// the file registers as `boundsDidChange` / `frameDidChange`
    /// notification observers.
    private func collectScrollObserverSelectors() throws -> [String: [String]] {
        var result: [String: [String]] = [:]
        try forEachSwiftFile { url, content in
            // Match registrations of the form (multi-line tolerated):
            //   addObserver(self,
            //               selector: #selector(foo),
            //               name: NSView.boundsDidChangeNotification, ...)
            // The selector argument must be IMMEDIATELY followed by the
            // `name:` argument (whitespace / comments aside) to count as
            // a paired registration. This avoids false positives where
            // an unrelated `themeDidChange` selector registration sits
            // anywhere in the same file as a separate scroll observer.
            let pattern = #"selector\s*:\s*#selector\(([^)]+)\)\s*,\s*name\s*:\s*(?:NSView\.boundsDidChangeNotification|NSView\.frameDidChangeNotification)"#
            let regex = try? NSRegularExpression(pattern: pattern, options: [])
            guard let regex = regex else { return }
            let nsContent = content as NSString
            let matches = regex.matches(
                in: content,
                options: [],
                range: NSRange(location: 0, length: nsContent.length)
            )
            for match in matches where match.numberOfRanges > 1 {
                let raw = nsContent.substring(with: match.range(at: 1))
                let selector = raw
                    .components(separatedBy: "(")
                    .first?
                    .trimmingCharacters(in: .whitespaces)
                if let selector = selector, !selector.isEmpty {
                    result[url.path, default: []].append(selector)
                }
            }
        }
        return result
    }

    private struct FunctionBody {
        let startLine: Int   // 0-indexed line of the opening `{`
        let lines: [String]  // body lines between `{` and matching `}`, exclusive
    }

    /// Brace-balanced extraction of the body of the function whose name
    /// matches `selectorName`. Returns `nil` if not found.
    private func extractFunctionBody(content: String,
                                     nsContent: NSString,
                                     selectorName: String,
                                     lines: [String]) -> FunctionBody? {
        let escaped = NSRegularExpression.escapedPattern(for: selectorName)
        let pattern = #"func\s+"# + escaped + #"\s*\("#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return nil
        }
        let range = NSRange(location: 0, length: nsContent.length)
        guard let match = regex.firstMatch(in: content, options: [], range: range) else {
            return nil
        }
        let declStart = match.range.location
        // Find opening `{` after declStart.
        var i = declStart
        while i < nsContent.length && nsContent.character(at: i) != UInt16(UnicodeScalar("{").value) {
            i += 1
        }
        if i >= nsContent.length { return nil }

        // Translate offset to line index.
        var startLine = 0
        var charsConsumed = 0
        for (idx, line) in lines.enumerated() {
            let lineLen = (line as NSString).length + 1 // newline
            if charsConsumed + lineLen > i {
                startLine = idx
                break
            }
            charsConsumed += lineLen
        }

        // Walk forward, counting braces.
        var depth = 0
        var bodyLines: [String] = []
        var seenOpening = false
        for idx in startLine..<lines.count {
            let line = lines[idx]
            for ch in line {
                if ch == "{" {
                    depth += 1
                    seenOpening = true
                } else if ch == "}" {
                    depth -= 1
                    if seenOpening && depth == 0 {
                        return FunctionBody(startLine: startLine, lines: bodyLines)
                    }
                }
            }
            if seenOpening && idx != startLine {
                bodyLines.append(line)
            }
        }
        return FunctionBody(startLine: startLine, lines: bodyLines)
    }

    private func extractBodyAfterLine(idx: Int, lines: [String], nsContent: NSString) -> [String]? {
        var depth = 0
        var bodyLines: [String] = []
        var seenOpening = false
        for j in idx..<lines.count {
            let line = lines[j]
            for ch in line {
                if ch == "{" {
                    depth += 1
                    seenOpening = true
                } else if ch == "}" {
                    depth -= 1
                    if seenOpening && depth == 0 {
                        return bodyLines
                    }
                }
            }
            if seenOpening && j != idx {
                bodyLines.append(line)
            }
        }
        return nil
    }

    /// A scrollWheel override is acceptable iff:
    ///   * the first non-blank, non-comment statement is `super.scrollWheel(with:)`, OR
    ///   * the first non-blank, non-comment statement is a `guard`/`if`
    ///     that early-returns on `event.modifierFlags.contains(.command)`,
    ///     possibly followed by a `super.scrollWheel(with:)` later.
    private func bodyForwardsSuperFirst(body: [String]) -> Bool {
        var sawCommandGuard = false
        for raw in body {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("//") || line.hasPrefix("///") { continue }
            if line.hasPrefix("super.scrollWheel(with:") {
                return true
            }
            // Allow a single-line guard / if for Cmd+scroll zoom that
            // returns or calls a zoom helper. Pattern-match the modifier
            // check; tolerate either { return } or applyZoom-style call.
            if (line.hasPrefix("guard ") || line.hasPrefix("if "))
                && (line.contains(".command")
                    || line.contains("modifierFlags")) {
                sawCommandGuard = true
                continue
            }
            // After a Cmd guard, we still require the next non-trivial
            // statement to be super.scrollWheel(with:) — but tolerate
            // that the guard's body in a single-line variant already
            // returned above. If we get here with sawCommandGuard true,
            // keep scanning for super.
            if sawCommandGuard {
                if line.hasPrefix("super.scrollWheel(with:") {
                    return true
                }
                // Closing brace of guard body — keep scanning.
                if line == "}" || line == "{" { continue }
                // Anything else is work-before-super → fail.
                return false
            }
            return false
        }
        return false
    }

    /// Walk every `*.swift` under `Editorio/Editorio/`.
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

    /// Recursively scan `*.swift` files under `sourceRoot`, count regex
    /// matches. Skips comment-only lines (heuristic).
    private func grepProductionSources(regex pattern: String) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        var total = 0
        try forEachSwiftFile { _, content in
            for raw in content.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(raw)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                if trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }
                let nsLine = line as NSString
                let range = NSRange(location: 0, length: nsLine.length)
                total += regex.numberOfMatches(in: line, options: [], range: range)
            }
        }
        return total
    }
}
