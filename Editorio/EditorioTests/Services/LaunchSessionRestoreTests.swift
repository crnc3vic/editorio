//
//  LaunchSessionRestoreTests.swift
//  EditorioTests
//
//  Ticket 437: opt-in "Reopen documents from last session on launch".
//  The gate must keep D-076 intact: OFF by default, a bare launch only,
//  a file the user opens always wins, and a crash never replays a session.
//

import XCTest
@testable import Editorio

final class LaunchSessionRestoreTests: XCTestCase {

    private var defaults: UserDefaults!
    private var suiteName: String!
    private var manager: SessionRestoreManager!
    private var enabled = false
    private var sut: LaunchSessionRestore!
    private var suddenTerminationCalls: [Bool] = []
    private var tempDir: URL!
    private var docs: [MarkdownDocument] = []

    override func setUp() {
        super.setUp()
        if !(NSDocumentController.shared is MDDocumentController) {
            _ = MDDocumentController()
        }
        suiteName = "com.editorio.tests.launch-session.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        manager = SessionRestoreManager(defaults: defaults, occupiedPaths: { [] })
        enabled = false
        suddenTerminationCalls = []
        sut = LaunchSessionRestore(manager: manager, isEnabled: { [unowned self] in self.enabled },
                                   setSuddenTerminationDisabled: { [unowned self] in
                                       self.suddenTerminationCalls.append($0) })
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("t437-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for doc in docs { NSDocumentController.shared.removeDocument(doc) }
        docs = []
        defaults.removePersistentDomain(forName: suiteName)
        try? FileManager.default.removeItem(at: tempDir)
        sut = nil
        manager = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func makeFile(_ name: String) -> URL {
        let url = tempDir.appendingPathComponent(name)
        try? "# \(name)\n".write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// A session as a clean ⌘Q with the setting ON would have left it.
    private func storeSession(_ urls: [URL]) {
        manager.persistSession(urls: urls, activeIndex: 0)
        manager.invalidateResolvedSessionCache()
    }

    private var storedSessionExists: Bool {
        defaults.object(forKey: "com.editorio.session.openDocumentBookmarks") != nil
    }

    private func makeWorkspace(_ urls: [URL]) -> WorkspaceController {
        let ws = WorkspaceController()
        for url in urls {
            let doc = MarkdownDocument()
            doc.suppressWindowCreation = true
            doc.fileURL = url
            NSDocumentController.shared.addDocument(doc)
            docs.append(doc)
            ws.open(doc, activate: false)
        }
        if !urls.isEmpty { ws.activate(at: 0) }
        return ws
    }

    // MARK: - Default OFF

    func test_preference_defaultsToOff() {
        let key = PreferencesManager.reopenLastSessionKey
        let saved = UserDefaults.standard.object(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
        defer { UserDefaults.standard.set(saved, forKey: key) }
        XCTAssertFalse(PreferencesManager.shared.reopenLastSessionOnLaunch,
                       "The option must be OFF until the user turns it on (D-076 stays the default).")
    }

    func test_bareLaunch_settingOff_opensUntitledAndClearsAnyStaleSession() {
        storeSession([makeFile("a.md")])
        XCTAssertFalse(sut.claimBareLaunch(), "Setting OFF: a bare launch shows a blank document.")
        XCTAssertFalse(storedSessionExists, "A stale session must not survive a launch (D-076 migration).")
    }

    // MARK: - Setting ON

    func test_bareLaunch_settingOn_reopensTheSessionInsteadOfUntitled() {
        enabled = true
        let a = makeFile("a.md"), b = makeFile("b.md")
        storeSession([a, b])
        XCTAssertTrue(sut.claimBareLaunch(), "Setting ON + session: suppress the blank document.")
        XCTAssertEqual(sut.plannedURLs.map(\.lastPathComponent), ["a.md", "b.md"])
    }

    func test_bareLaunch_consumesTheSession_soACrashNeverReplaysIt() {
        enabled = true
        storeSession([makeFile("a.md")])
        _ = sut.claimBareLaunch()
        XCTAssertFalse(storedSessionExists,
                       "The session is read once; only the next clean ⌘Q may write a new one.")
    }

    func test_fileLaunch_settingOn_doesNotRestore() {
        enabled = true
        storeSession([makeFile("a.md")])
        sut.noteUserOpen()
        XCTAssertFalse(sut.claimBareLaunch(), "A Finder/open-file launch shows only that file.")
        XCTAssertTrue(sut.plannedURLs.isEmpty)
        XCTAssertFalse(storedSessionExists)
    }

    func test_dockReopenAfterLaunch_opensUntitled() {
        enabled = true
        storeSession([makeFile("a.md")])
        XCTAssertTrue(sut.claimBareLaunch())
        storeSession([makeFile("b.md")])
        XCTAssertFalse(sut.claimBareLaunch(), "Only the launch may restore; a later reopen gets Untitled.")
    }

    func test_bareLaunch_settingOn_allFilesGone_opensUntitled() {
        enabled = true
        let a = makeFile("a.md")
        storeSession([a])
        try? FileManager.default.removeItem(at: a)
        XCTAssertFalse(sut.claimBareLaunch(), "Nothing to reopen: the user must still get a window.")
    }

    func test_finishLaunchWithoutAnyOpenEvent_stillClearsTheSession() {
        storeSession([makeFile("a.md")])
        sut.finishLaunch()
        XCTAssertFalse(storedSessionExists)
    }

    // MARK: - Quit

    func test_quit_settingOff_storesNothing() {
        let ws = makeWorkspace([makeFile("a.md")])
        sut.persistAtQuit(workspaces: [ws], activeWorkspace: ws)
        XCTAssertFalse(storedSessionExists, "Setting OFF: quitting closes the documents for good.")
    }

    func test_quit_settingOn_storesTheOpenTabs() {
        enabled = true
        let ws = makeWorkspace([makeFile("a.md"), makeFile("b.md")])
        sut.persistAtQuit(workspaces: [ws], activeWorkspace: ws)
        manager.invalidateResolvedSessionCache()
        XCTAssertEqual(manager.restorableSession().urls.map(\.lastPathComponent), ["a.md", "b.md"])
    }

    func test_quit_settingOn_noOpenDocuments_clearsTheSession() {
        enabled = true
        storeSession([makeFile("a.md")])
        sut.persistAtQuit(workspaces: [], activeWorkspace: nil)
        XCTAssertFalse(storedSessionExists, "⌘W on the last tab, then quit: nothing reopens.")
    }

    // MARK: - Sudden termination (D-437-1)

    func test_settingOff_leavesSuddenTerminationAlone() {
        sut.finishLaunch()
        sut.syncSuddenTermination()
        XCTAssertEqual(suddenTerminationCalls, [], "OFF keeps the fast ⌘Q exit untouched.")
    }

    func test_settingOn_disablesSuddenTerminationOnce_soTheQuitHookRuns() {
        enabled = true
        sut.finishLaunch()
        sut.syncSuddenTermination()
        XCTAssertEqual(suddenTerminationCalls, [true],
                       "With sudden termination on, ⌘Q skips applicationShouldTerminate and saves nothing.")
    }

    func test_toggleOnThenOff_rebalancesSuddenTermination() {
        enabled = true
        sut.syncSuddenTermination()
        enabled = false
        sut.syncSuddenTermination()
        sut.syncSuddenTermination()
        XCTAssertEqual(suddenTerminationCalls, [true, false])
    }
}
