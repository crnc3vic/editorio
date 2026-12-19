//
//  RecentDocumentsGuardTests.swift
//  EditorioTests
//
//  Created on 2026-09-16 for the phantom-tab fix.
//
//  `noteNewRecentDocumentURL` writes to LSSharedFileList — per-USER state that
//  outlives the process. The suite opens dozens of `NSTemporaryDirectory()`
//  fixtures through `openDocument(withContentsOf:display:)`, so before the guard
//  every test run injected its throwaway files into the developer's (and CI
//  user's) real recent-documents list. From there they surface in Quick Open
//  (`DocumentWindowController.swift:812` reads `recentDocumentURLs`) and can be
//  opened and thereby captured into a persisted session — which is how a
//  long-deleted test fixture came back as an unrequested tab.
//
//  A separate file rather than more lines in `MDDocumentControllerTests` (865
//  code lines, over the §6 Never cap of 300, therefore may not grow).
//

import XCTest
@testable import Editorio

final class RecentDocumentsGuardTests: XCTestCase {

    private var sut: MDDocumentController!
    private var tempFiles: [URL] = []

    override func setUp() {
        super.setUp()
        // The first NSDocumentController allocated becomes the shared instance,
        // so adopt it when a previous suite already created ours.
        sut = (NSDocumentController.shared as? MDDocumentController) ?? MDDocumentController()
    }

    override func tearDown() {
        for url in tempFiles { try? FileManager.default.removeItem(at: url) }
        tempFiles = []
        // The shared document controller intentionally outlives the suite.
        sut = nil
        super.tearDown()
    }

    private func makeTempFile(_ content: String = "# Recent Guard") -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("recent-guard-\(UUID().uuidString)")
            .appendingPathExtension("md")
        try? content.write(to: url, atomically: true, encoding: .utf8)
        tempFiles.append(url)
        return url
    }

    private var recentPaths: [String] {
        sut.recentDocumentURLs.map { $0.standardizedFileURL.path }
    }

    func test_noteRecentDocumentIfAppropriate_suppressedUnderTests() {
        // Given
        let url = makeTempFile()
        let before = recentPaths
        XCTAssertTrue(AppEnvironment.isRunningTests,
                      "Precondition: the assertion below is only meaningful inside XCTest")

        // When — the guarded entry point is invoked directly. Driving this through
        // `openDocument` could not isolate the guard: NSDocumentController's own
        // implementation notes recent documents on the super path, so a passing
        // assertion there would prove nothing about this code.
        sut.noteRecentDocumentIfAppropriate(url)

        // Then
        XCTAssertFalse(recentPaths.contains(url.standardizedFileURL.path),
                       "A test-opened temp file must never enter the OS recent-documents list")
        XCTAssertEqual(recentPaths, before,
                       "The guard must leave the user's recent-documents list byte-identical")
    }

    func test_openDocument_doesNotAddTempFixtureToRecentDocuments() {
        // Given
        let url = makeTempFile("# Not Recent")
        let exp = expectation(description: "Document opened")
        var opened: NSDocument?

        // When — the real open path, the one every other open-flow test exercises
        sut.openDocument(withContentsOf: url, display: true) { document, _, _ in
            opened = document
            exp.fulfill()
        }
        waitForExpectations(timeout: 5)

        // Then
        XCTAssertNotNil(opened, "Precondition: the open must have succeeded")
        XCTAssertFalse(recentPaths.contains(url.standardizedFileURL.path),
                       "Opening a fixture during a test run must not pollute Open Recent / Quick Open")

        // Cleanup — the temp file itself is removed in tearDown.
        for wc in opened?.windowControllers ?? [] {
            wc.window?.orderOut(nil)
            wc.close()
        }
        opened?.close()
    }
}
