//
//  ScrollKernelEnforcementTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (wheel scrolling routed through the
//  minimap-drag code path).
//
//  Static (grep) tests that pin the ScrollKernel contract:
//
//   * Exactly one declaration of `scrollBy(deltaY:source:)` exists in
//     production sources.
//   * Direct AppKit scroll-mutation APIs (`clip.scroll(to:)`,
//     `scrollPoint(_:)`, `bounds.origin =`) appear outside the kernel
//     only with an explicit `// SCROLL-KERNEL-EXEMPT: <reason>`
//     magic-comment whitelist.
//   * `super.scrollWheel(with:)` is forbidden anywhere in the editor's
//     text-view or scroll-view subclasses. The wheel adapter is the
//     sole entry point.
//

import XCTest
import Foundation

final class ScrollKernelEnforcementTests: XCTestCase {

    // MARK: - Project paths (mirrors PerformanceBannedAPITests)

    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Editorio/EditorioTests/Core/ScrollKernelEnforcementTests.swift
        return thisFile
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio")
    }

    // MARK: - Rule 1 — one and only one scrollBy declaration

    /// Production sources contain **exactly one** declaration of
    /// `func scrollBy(deltaY:source:)`. There is one scroll function;
    /// every input source calls it. (Tests can declare a counting
    /// helper of the same name; this rule excludes test files.)
    func test_scrollKernel_exactlyOneScrollByDeclaration() throws {
        let pattern = #"func\s+scrollBy\s*\(\s*deltaY\s*:[^)]*source\s*:"#
        let count = try grepProductionSources(regex: pattern)
        XCTAssertEqual(
            count, 1,
            """
            Exactly one `scrollBy(deltaY:source:)` declaration is permitted in \
            production sources. Found \(count). \
            All input adapters must funnel through the same kernel.
            """
        )
    }

    // MARK: - Rule 2 — no direct scroll-mutation APIs outside the kernel

    /// `clipView.scroll(to:)`, `scrollPoint(_:)`, and direct
    /// `bounds.origin = ...` assignments on a clip view are forbidden
    /// outside `FastEditorScrollView.scrollBy(deltaY:source:)` and the
    /// magic-comment-exempted call sites listed in §3 of the design.
    func test_scrollKernel_noDirectScrollMutationsOutsideKernel() throws {
        let patterns: [(String, String)] = [
            ("contentView.scroll\\(to:", "clipView.scroll(to:)"),
            ("contentView\\.bounds\\.origin\\s*=", "clipView.bounds.origin direct assignment"),
            ("contentView\\.bounds\\.origin\\.y\\s*=", "clipView.bounds.origin.y direct assignment"),
        ]
        var violations: [String] = []

        try forEachSwiftFile { url, content in
            // The kernel itself is allowed to perform these mutations.
            // Identify it by the file name + the presence of `func scrollBy(deltaY:`.
            let isKernelFile = content.contains("func scrollBy(deltaY:")

            let lines = content.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                if trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }

                // Magic-comment exemption: the line itself, or the
                // immediately-preceding non-blank line, may carry
                // `// SCROLL-KERNEL-EXEMPT: <reason>`.
                if Self.lineIsExempt(at: idx, lines: lines) { continue }

                for (pattern, label) in patterns {
                    guard line.range(of: pattern, options: .regularExpression) != nil else { continue }
                    if isKernelFile && Self.isInsideKernelFunction(at: idx, lines: lines) {
                        continue
                    }
                    violations.append("\(url.lastPathComponent):\(idx + 1) [\(label)]: \(trimmed)")
                }
            }
        }

        XCTAssertTrue(
            violations.isEmpty,
            """
            Direct scroll-mutation APIs are forbidden outside \
            FastEditorScrollView.scrollBy(deltaY:source:). Whitelist via \
            `// SCROLL-KERNEL-EXEMPT: <reason>` only. \
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Rule 3 — no super.scrollWheel(with:)

    /// `super.scrollWheel(with:)` is forbidden in every editor module
    /// source. The wheel adapter is the only entry point; AppKit's
    /// stock wheel pipeline is bypassed entirely.
    func test_scrollKernel_noSuperScrollWheel() throws {
        let count = try grepProductionSources(
            regex: #"super\.scrollWheel\s*\(\s*with\s*:"#
        )
        XCTAssertEqual(
            count,
            0,
            """
            `super.scrollWheel(with:)` is forbidden — the wheel adapter \
            in `PlainTextPasteTextView.scrollWheel(with:)` is the sole \
            entry point and routes via the kernel.
            """
        )
    }

    // MARK: - Rule 4 — scrollPoint forbidden in the editor module

    /// `scrollPoint(_:)` is forbidden inside the editor module.
    /// (NSTextView's `scrollRangeToVisible(_:)` is not a scrollPoint
    /// caller in our path; it is permitted because it goes through
    /// AppKit's range→rect mapping that we don't want to reimplement.)
    func test_scrollKernel_noScrollPointCalls() throws {
        // Only flag standalone `scrollPoint(` calls; not `scrollPoint:`
        // ObjC selectors in tests.
        let count = try grepProductionSources(
            regex: #"\.scrollPoint\s*\("#
        )
        XCTAssertEqual(
            count,
            0,
            "`scrollPoint(_:)` is forbidden in production sources; route through scrollBy(deltaY:source:)"
        )
    }

    // MARK: - Helpers

    /// Returns true if the line at `idx`, or the immediately-preceding
    /// non-blank line, carries the `// SCROLL-KERNEL-EXEMPT:` comment.
    private static func lineIsExempt(at idx: Int, lines: [String]) -> Bool {
        if lines[idx].contains("SCROLL-KERNEL-EXEMPT:") { return true }
        var j = idx - 1
        while j >= 0 {
            let trimmed = lines[j].trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty { j -= 1; continue }
            return trimmed.contains("SCROLL-KERNEL-EXEMPT:")
        }
        return false
    }

    /// Returns true if line `idx` is inside the body of the
    /// `scrollBy(deltaY:` function. Line-based brace count walking
    /// backward from `idx` until the function's opening brace.
    private static func isInsideKernelFunction(at idx: Int, lines: [String]) -> Bool {
        var depth = 0
        var i = idx
        while i >= 0 {
            let line = lines[i]
            for ch in line.reversed() {
                if ch == "}" { depth += 1 }
                else if ch == "{" {
                    if depth == 0 {
                        // Found the enclosing opening brace; check the
                        // line (or the preceding line) for the kernel
                        // function signature.
                        if line.range(of: #"func\s+scrollBy\s*\(\s*deltaY\s*:"#, options: .regularExpression) != nil {
                            return true
                        }
                        if i > 0,
                           lines[i - 1].range(of: #"func\s+scrollBy\s*\(\s*deltaY\s*:"#, options: .regularExpression) != nil {
                            return true
                        }
                        return false
                    } else {
                        depth -= 1
                    }
                }
            }
            i -= 1
        }
        return false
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
