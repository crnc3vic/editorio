//
//  SessionRestoreUnwiredTests.swift
//  EditorioTests
//
//  Architectural tripwire for D-076 (2026-09-28), narrowed by ticket 437.
//
//  Invariant: NO production source file under `Editorio/Editorio/` other than
//  `SessionRestoreManager.swift` and its one gate `LaunchSessionRestore.swift`
//  may call into the session-restore machinery. The owner's principle stays the
//  default: a document the user closed — including by quitting — never reopens
//  on its own, and the file the user opens is the active tab. The only way back
//  is the opt-in setting, enforced in that gate (`LaunchSessionRestoreTests`).
//
//  Source-scanning, same shape as `HiddenStateBannedAPITests`: comment lines
//  are ignored so prose may still name the methods.
//

import XCTest

final class SessionRestoreUnwiredTests: XCTestCase {

    private static let exemptBasenames: Set<String> = ["SessionRestoreManager.swift",
                                                         "LaunchSessionRestore.swift"]

    private static let bannedCalls: [String] = [
        "replaySession(",
        "replay(",
        "cancelReplay(",
        "clearSession(",
        "restorePreviousSession(",
        "persistSessionForRestore(",
        "restorableSession(",
        "urlsToRestore(",
        "snapshot(windowControllers:",
        "snapshot(workspaces:",
        "persistSession(",
    ]

    func test_sessionRestoreAtLaunch_isNotWiredIntoAnyProductionSource() throws {
        // .../EditorioTests/App/SessionRestoreUnwiredTests.swift → .../Editorio/Editorio
        let sourceRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("Editorio")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceRoot.path),
                      "Source root not found at expected path: \(sourceRoot.path)")
        guard let enumerator = FileManager.default.enumerator(
            at: sourceRoot, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]
        ) else {
            return XCTFail("Unable to enumerate \(sourceRoot.path)")
        }

        var offenders: [String] = []
        var scanned = 0
        for case let url as URL in enumerator where url.pathExtension == "swift" {
            guard !Self.exemptBasenames.contains(url.lastPathComponent),
                  let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scanned += 1
            for (index, rawLine) in contents.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }
                if let hit = Self.bannedCalls.first(where: { trimmed.contains($0) }) {
                    offenders.append("\(url.lastPathComponent):\(index + 1): \(hit) — \(trimmed)")
                }
            }
        }

        // Guard against a vacuous pass if the path computation ever breaks.
        XCTAssertGreaterThan(scanned, 50, "Scanned suspiciously few sources under \(sourceRoot.path)")
        XCTAssertTrue(offenders.isEmpty, """
            Session restore is OFF by owner principle (D-076) and only reachable through the \
            opt-in gate LaunchSessionRestore (ticket 437). Route these call(s) through it:
              \(offenders.joined(separator: "\n  "))
            """)
    }
}
