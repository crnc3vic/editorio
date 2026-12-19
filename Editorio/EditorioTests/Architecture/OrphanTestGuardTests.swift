//
//  OrphanTestGuardTests.swift
//  EditorioTests
//
//  Architectural regression test (Stage 2 of the
//  013-architectural-refactor-stop-the-regression-cycle brief).
//
//  Invariant: every `*Tests.swift` and `*Simulation.swift` file under
//  `EditorioTests/` on disk must be referenced in
//  `Editorio/Editorio.xcodeproj/project.pbxproj` (i.e. it must be a
//  member of the EditorioTests target). A test file that exists on
//  disk but is NOT a member of the target NEVER RUNS — every regression
//  it would catch is invisible. Stage 0 found `MinimapHeadingContrastTests.swift`
//  was orphaned in exactly this way.
//
//  Why this is forwards-protective: this test fails the build the
//  moment a developer adds a test file but forgets to add it to the
//  target. The orphan can no longer be silently ignored.
//

import XCTest

final class OrphanTestGuardTests: XCTestCase {

    /// Every `*Tests.swift` / `*Simulation.swift` file under
    /// `EditorioTests/` must be referenced (by basename) in the project
    /// file. We locate the `EditorioTests/` source root by walking up
    /// from `#filePath` (this file lives at
    /// `EditorioTests/Architecture/OrphanTestGuardTests.swift`, so the
    /// root is two parents up). The test bundle in DerivedData cannot
    /// be used here — we need the source-tree layout.
    func test_everyTestFileOnDisk_isReferencedInProjectPbxproj() throws {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../EditorioTests/Architecture/OrphanTestGuardTests.swift
        //   parent ▸ Architecture/
        //   parent ▸ EditorioTests/
        let testsRoot = thisFile
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        // .../EditorioTests
        //   parent ▸ Editorio/
        //   sibling ▸ Editorio.xcodeproj/project.pbxproj
        let projectRoot = testsRoot.deletingLastPathComponent()
        let pbxprojURL = projectRoot
            .appendingPathComponent("Editorio.xcodeproj")
            .appendingPathComponent("project.pbxproj")

        // Sanity: the project file must exist where we expect.
        XCTAssertTrue(FileManager.default.fileExists(atPath: pbxprojURL.path),
                      "project.pbxproj not found at expected path: \(pbxprojURL.path)")

        let pbxString = try String(contentsOf: pbxprojURL, encoding: .utf8)

        // Walk EditorioTests/ recursively, collecting every Swift test
        // / simulation file basename.
        let testFiles = try Self.enumerateTestFiles(under: testsRoot)
        XCTAssertFalse(testFiles.isEmpty,
                       "Expected to find test files under \(testsRoot.path)")

        var orphans: [String] = []
        for url in testFiles {
            let basename = url.lastPathComponent
            // Heuristic: the project file references files by their
            // basename in `path = <basename>` for PBXFileReference entries.
            // A simple substring search for the basename is sufficient
            // because Swift filenames are unique enough in practice and
            // the substring will hit the PBXFileReference line.
            if !pbxString.contains(basename) {
                orphans.append(basename)
            }
        }

        if !orphans.isEmpty {
            XCTFail("Orphan test file(s) found on disk but NOT referenced in project.pbxproj: \(orphans.joined(separator: ", ")). Add them to the EditorioTests target.")
        }
    }

    /// Recursively enumerate `*Tests.swift` and `*Simulation.swift`
    /// files under the given directory.
    private static func enumerateTestFiles(under root: URL) throws -> [URL] {
        var results: [URL] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return results
        }
        for case let url as URL in enumerator {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) ?? false
            guard isFile else { continue }
            let name = url.lastPathComponent
            if name.hasSuffix("Tests.swift") || name.hasSuffix("Simulation.swift") {
                results.append(url)
            }
        }
        return results
    }
}
