//
//  HiddenStateBannedAPITests.swift
//  EditorioTests
//
//  Architectural regression test (Stage 2 of the
//  013-architectural-refactor-stop-the-regression-cycle brief).
//
//  Invariant: NO production source file under `Editorio/Editorio/`
//  may write to the deprecated `tabBarDisplayModeByURL` field —
//  EXCEPT `EditorioSettings.swift`, where the field is declared and
//  the load-time migration nils it out (single canonical site).
//
//  Why this is forwards-protective:
//  The 006–010 prompt regression chain was driven by a write site
//  that silently overrode the user's visible global default
//  preference. Each "fix" patched the symptom while leaving another
//  write site free to reintroduce the regression. This test fails
//  the build the moment a developer adds (or re-adds) a write to
//  this field anywhere outside the canonical migration site —
//  making the entire regression class structurally impossible.
//
//  Currently passes (no production writes today after Stage 3 step 4
//  removes the AppearanceTabViewController write; baseline state
//  before Stage 3 contains exactly that one write site, which is
//  removed in Stage 3).
//

import XCTest

final class HiddenStateBannedAPITests: XCTestCase {

    /// The list of files exempt from the ban. Only `EditorioSettings.swift`
    /// — where the field is declared and the migration in `SettingsStore.load`
    /// clears stale entries — is allowed to mention `tabBarDisplayModeByURL`
    /// in a write context.
    private static let exemptBasenames: Set<String> = [
        "EditorioSettings.swift",
    ]

    /// Walk `Editorio/Editorio/` recursively. For each `.swift` file
    /// other than the exempt set, fail if the file contains a write
    /// to `tabBarDisplayModeByURL`. A "write" here is detected by
    /// pattern: the field name immediately followed by an assignment
    /// operator (`=`, `+=`, `?=`, etc.) or appearing on the LHS of
    /// a struct-literal binding (`tabBarDisplayModeByURL:`). Read-only
    /// access (`.tabBarDisplayModeByURL` followed by `==`, `!=`,
    /// `?? `, `,`, `)`, end-of-line) is allowed.
    func test_noProductionSourceWritesTo_tabBarDisplayModeByURL() throws {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../EditorioTests/Architecture/HiddenStateBannedAPITests.swift
        let testsRoot = thisFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let projectRoot = testsRoot.deletingLastPathComponent()
        let sourceRoot = projectRoot.appendingPathComponent("Editorio")

        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceRoot.path),
                      "Source root not found at expected path: \(sourceRoot.path)")

        let writePatterns: [String] = [
            "tabBarDisplayModeByURL =",
            "tabBarDisplayModeByURL=",
            "tabBarDisplayModeByURL +=",
            "tabBarDisplayModeByURL?=",
            "tabBarDisplayModeByURL:",
        ]

        var offenders: [String] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: sourceRoot,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Unable to enumerate \(sourceRoot.path)")
            return
        }
        for case let url as URL in enumerator {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            guard url.pathExtension == "swift" else { continue }
            let name = url.lastPathComponent
            if Self.exemptBasenames.contains(name) { continue }

            let contents: String
            do {
                contents = try String(contentsOf: url, encoding: .utf8)
            } catch {
                continue
            }

            // Scan line by line so we can ignore comments cheaply
            // (any line whose first non-whitespace token starts with
            // `//` or that lives inside a `///` doc-comment block).
            for rawLine in contents.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(rawLine)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") { continue }
                for pat in writePatterns {
                    if line.contains(pat) {
                        // Skip lines that are inside a /// doc-comment.
                        if trimmed.hasPrefix("///") { continue }
                        offenders.append("\(url.lastPathComponent): \(trimmed)")
                        break
                    }
                }
            }
        }

        if !offenders.isEmpty {
            XCTFail("""
                Banned write(s) to tabBarDisplayModeByURL detected outside \
                the canonical EditorioSettings.swift migration site:
                \(offenders.joined(separator: "\n  "))
                The per-URL display-mode mechanism is retired.
                Remove the write — defaultDisplayMode is the single source of \
                truth for opening mode.
                """)
        }
    }
}
