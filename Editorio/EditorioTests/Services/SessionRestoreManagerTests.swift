//
//  SessionRestoreManagerTests.swift
//  EditorioTests
//
//  Created on 2026-08-24 for D-036.
//
//  Since ticket 437 the manager backs the opt-in launch restore again (gate:
//  `LaunchSessionRestore`, covered by `LaunchSessionRestoreTests`).
//
//  Covers the two rules that D-036 got wrong: the snapshot must be the UNION of
//  every open window's tabs (not one window's), and the stored active index must
//  fall back to the nearest file-backed tab rather than collapsing to 0 when the
//  active tab is untitled.
//
//  Uses an isolated `UserDefaults` suite so nothing here can disturb the real
//  session keys of the developer's own app.
//

import XCTest
@testable import Editorio

final class SessionRestoreManagerTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var sut: SessionRestoreManager!
    private var docs: [MarkdownDocument] = []
    private var tempDir: URL!
    /// Backs the `occupiedPaths` closure injected into `sut`, so a test can make
    /// a path "already open / opening" without standing up a real open.
    private var occupied: Set<String> = []

    override func setUp() {
        super.setUp()
        if !(NSDocumentController.shared is MDDocumentController) {
            _ = MDDocumentController()
        }
        suiteName = "com.editorio.tests.session.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        occupied = []
        sut = SessionRestoreManager(defaults: defaults,
                                    occupiedPaths: { [weak self] in self?.occupied ?? [] })
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("d036-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for doc in docs {
            NSDocumentController.shared.removeDocument(doc)
        }
        docs = []
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// A workspace-registered document backed by a real file, so
    /// `bookmarkData(.withSecurityScope)` can succeed.
    private func makeFileDoc(_ name: String) -> (MarkdownDocument, URL) {
        let url = tempDir.appendingPathComponent(name)
        try? "# \(name)\n".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.fileURL = url
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        return (doc, url)
    }

    private func makeUntitledDoc() -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        return doc
    }

    private func makeWorkspace(_ documents: [MarkdownDocument],
                              active: Int = 0) -> WorkspaceController {
        let ws = WorkspaceController()
        for doc in documents {
            ws.open(doc, activate: false)
        }
        if !documents.isEmpty {
            ws.activate(at: active)
        }
        return ws
    }

    private var storedCount: Int {
        (defaults.array(forKey: "com.editorio.session.openDocumentBookmarks") as? [Data])?.count ?? 0
    }

    private var storedActiveIndex: Int {
        defaults.integer(forKey: "com.editorio.session.activeTabIndex")
    }

    // MARK: - Union across windows (the D-036 data loss)

    func test_snapshot_unionsTabsFromEveryWindow() {
        let (a, _) = makeFileDoc("a.md")
        let (b, _) = makeFileDoc("b.md")
        let (c, _) = makeFileDoc("c.md")
        let (d, _) = makeFileDoc("d.md")
        let front = makeWorkspace([a, b], active: 1)
        let back = makeWorkspace([c, d], active: 0)

        sut.snapshot(workspaces: [front, back], activeWorkspace: front)

        XCTAssertEqual(storedCount, 4,
                       "All four tabs across both windows must be persisted; " +
                       "before D-036 only the active window's two were.")
    }

    func test_snapshot_singleWindowStillPersistsEveryTab() {
        let files = (1...6).map { makeFileDoc("f\($0).md") }
        let ws = makeWorkspace(files.map { $0.0 }, active: 5)

        sut.snapshot(workspaces: [ws], activeWorkspace: ws)

        XCTAssertEqual(storedCount, 6, "The reported six-tab case must persist six bookmarks")
        XCTAssertEqual(storedActiveIndex, 5)
    }

    func test_snapshot_deDuplicatesAFileOpenInTwoWindows() {
        let (a, _) = makeFileDoc("shared.md")
        let (b, _) = makeFileDoc("only-b.md")
        let front = makeWorkspace([a], active: 0)
        let back = makeWorkspace([a, b], active: 0)

        sut.snapshot(workspaces: [front, back], activeWorkspace: front)

        XCTAssertEqual(storedCount, 2,
                       "A file open in two windows must contribute one tab, not two")
    }

    func test_snapshot_noWorkspacesClearsTheSession() {
        let (a, _) = makeFileDoc("a.md")
        let ws = makeWorkspace([a], active: 0)
        sut.snapshot(workspaces: [ws], activeWorkspace: ws)
        XCTAssertEqual(storedCount, 1)

        sut.snapshot(workspaces: [], activeWorkspace: nil)

        XCTAssertEqual(storedCount, 0,
                       "Quitting with nothing open must clear, not keep a stale session")
    }

    // MARK: - Active index fallback (the wrong-tab-selected half of D-036)

    func test_activeIndex_untitledActiveTabFallsBackToPrecedingFileTab() {
        let files = (1...6).map { makeFileDoc("f\($0).md") }
        let untitled = makeUntitledDoc()
        let ws = makeWorkspace(files.map { $0.0 } + [untitled], active: 6)
        let urls = files.map { $0.1 }

        XCTAssertEqual(sut.activeIndex(in: ws, of: urls), 5,
                       "With the untitled tab active, the last FILE tab (index 5) " +
                       "must be restored active — not index 0.")
    }

    func test_activeIndex_untitledFirstTabFallsBackToZero() {
        let untitled = makeUntitledDoc()
        let (a, urlA) = makeFileDoc("a.md")
        let ws = makeWorkspace([untitled, a], active: 0)

        XCTAssertEqual(sut.activeIndex(in: ws, of: [urlA]), 0,
                       "Nothing to the left of an untitled first tab — 0 is correct here")
    }

    func test_activeIndex_fileActiveTabMapsToItsPositionInTheFilteredList() {
        let untitled = makeUntitledDoc()
        let (a, urlA) = makeFileDoc("a.md")
        let (b, urlB) = makeFileDoc("b.md")
        // Untitled sits FIRST, so the file tabs' workspace indices (1, 2) differ
        // from their indices in the persisted URL list (0, 1).
        let ws = makeWorkspace([untitled, a, b], active: 2)

        XCTAssertEqual(sut.activeIndex(in: ws, of: [urlA, urlB]), 1,
                       "Index must be resolved against the filtered URL list, " +
                       "not reused from workspace.activeIndex")
    }

    func test_activeIndex_noWorkspaceIsZero() {
        let (_, url) = makeFileDoc("a.md")
        XCTAssertEqual(sut.activeIndex(in: nil, of: [url]), 0)
    }

    // MARK: - Per-URL fault tolerance

    func test_persistSession_keepsGoodBookmarksWhenOneURLIsUnbookmarkable() {
        let (_, good1) = makeFileDoc("good1.md")
        let (_, good2) = makeFileDoc("good2.md")
        let missing = tempDir.appendingPathComponent("never-existed.md")

        sut.persistSession(urls: [good1, missing, good2], activeIndex: 2)

        XCTAssertEqual(storedCount, 2,
                       "One unbookmarkable URL must not take the whole session down")
        XCTAssertLessThanOrEqual(storedActiveIndex, 1,
                                 "The stored index must be clamped to what was written")
    }

    func test_persistSession_emptyListClearsRatherThanLeavingStaleKeys() {
        let (_, url) = makeFileDoc("a.md")
        sut.persistSession(urls: [url], activeIndex: 0)
        XCTAssertEqual(storedCount, 1)

        sut.persistSession(urls: [], activeIndex: 0)

        XCTAssertEqual(storedCount, 0)
    }

    // MARK: - Phantom tab: in-flight opens (2026-09-16)
    //
    // The user-visible bug: double-clicking one file in Finder produced TWO tabs
    // — the requested document plus a stale session document. `openFiles` and
    // `restorePreviousSession` are dispatched on the same runloop pass, so the
    // Finder document was accepted but not yet registered with
    // `NSDocumentController` when restore computed its plan. `alreadyOpen` was
    // therefore empty and restore re-opened the same file.

    func test_urlsToRestore_skipsURLOpenedByAnInFlightRequestNotYetInAlreadyOpen() {
        let (_, restored) = makeFileDoc("session-file.md")
        sut.persistSession(urls: [restored], activeIndex: 0)
        sut.invalidateResolvedSessionCache()
        // Exactly the launch race: the caller's snapshot is empty because the
        // Finder open has not landed, but the queue knows about it.
        occupied = [restored.standardizedFileURL.path]

        let plan = sut.urlsToRestore(alreadyOpen: [])

        XCTAssertTrue(plan.urls.isEmpty,
                      "A file with an open in flight must not be restored again — " +
                      "that is the phantom second tab the user reported.")
    }

    func test_urlsToRestore_stillRestoresWhenNothingIsInFlight() {
        let (_, restored) = makeFileDoc("session-file.md")
        sut.persistSession(urls: [restored], activeIndex: 0)
        sut.invalidateResolvedSessionCache()
        occupied = []

        let plan = sut.urlsToRestore(alreadyOpen: [])

        XCTAssertEqual(plan.urls.map { $0.standardizedFileURL.path },
                       [restored.standardizedFileURL.path],
                       "The guard must not break normal restore of a file nobody is opening")
    }

    func test_urlsToRestore_restoresOnlyTheURLsThatAreNotInFlight() {
        let (_, a) = makeFileDoc("a.md")
        let (_, b) = makeFileDoc("b.md")
        let (_, c) = makeFileDoc("c.md")
        sut.persistSession(urls: [a, b, c], activeIndex: 1)
        sut.invalidateResolvedSessionCache()
        occupied = [b.standardizedFileURL.path]

        let plan = sut.urlsToRestore(alreadyOpen: [])

        XCTAssertEqual(plan.urls.map { $0.lastPathComponent }, ["a.md", "c.md"],
                       "Only the in-flight file drops out; its siblings still restore")
        XCTAssertEqual(plan.activeIndex, 0,
                       "The saved active tab was the in-flight one, so the index must " +
                       "fall back to the first document actually being reopened")
    }

    func test_urlsToRestore_unionsTheCallerSnapshotWithTheLiveSet() {
        let (_, a) = makeFileDoc("a.md")
        let (_, b) = makeFileDoc("b.md")
        sut.persistSession(urls: [a, b], activeIndex: 0)
        sut.invalidateResolvedSessionCache()
        // One path known only to the caller, one known only to the live set:
        // neither source may be trusted alone.
        occupied = [b.standardizedFileURL.path]

        let plan = sut.urlsToRestore(alreadyOpen: [a])

        XCTAssertTrue(plan.urls.isEmpty,
                      "Both sources must be honoured — the union, not either one alone")
    }

    func test_urlsToRestore_pathComparisonIsStandardized() {
        let (_, url) = makeFileDoc("std.md")
        sut.persistSession(urls: [url], activeIndex: 0)
        sut.invalidateResolvedSessionCache()
        // A non-standardized spelling of the same file, e.g. as it would arrive
        // from an `open ./dir/../dir/std.md` invocation.
        let indirect = url.deletingLastPathComponent()
            .appendingPathComponent(".")
            .appendingPathComponent(url.lastPathComponent)
        occupied = [indirect.standardizedFileURL.path]

        XCTAssertTrue(sut.urlsToRestore(alreadyOpen: []).urls.isEmpty,
                      "De-duplication keys on standardizedFileURL.path, so a " +
                      "differently-spelled path to the same file must still match")
    }

    // MARK: - DocumentOpenQueue backlog contract

    func test_documentOpenQueue_reportsAndReleasesAnExplicitlyClaimedOpen() {
        let queue = DocumentOpenQueue()
        let url = tempDir.appendingPathComponent("claimed.md")

        XCTAssertFalse(queue.isPending(url), "Nothing is pending on a fresh queue")
        queue.beginPending(url)
        XCTAssertTrue(queue.isPending(url),
                      "A claimed open must be visible to session restore immediately, " +
                      "before the document reaches NSDocumentController")
        queue.endPending(url)
        XCTAssertFalse(queue.isPending(url),
                       "Releasing must clear the claim, otherwise the file could never " +
                       "be restored in a later session")
    }

    func test_documentOpenQueue_pendingPathsAreStandardized() {
        let queue = DocumentOpenQueue()
        let url = tempDir.appendingPathComponent("dot").appendingPathComponent("..")
            .appendingPathComponent("std.md")

        queue.beginPending(url)

        XCTAssertEqual(queue.pendingPaths,
                       [url.standardizedFileURL.path],
                       "The backlog must store standardized paths so the restore-side " +
                       "set lookup can match")
    }
}
