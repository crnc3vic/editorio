//
//  LaunchSessionRestore.swift
//  Editorio
//
//  Created on 2026-12-13 for ticket 437.
//
//  The opt-in "Reopen documents from last session on launch" setting, and the
//  ONLY production gate into `SessionRestoreManager` (tripwire:
//  `SessionRestoreUnwiredTests`). D-076 stays the default and stays intact:
//
//  - OFF by default. With the setting off nothing is stored at quit and any
//    stored session is cleared at launch (the D-076 migration).
//  - A bare launch only (Dock, Spotlight, `open -a`). AppKit asks
//    `applicationShouldOpenUntitledFile` for exactly that case, BEFORE
//    `applicationDidFinishLaunching`; a Finder / open-file launch never asks, so
//    the file the user opened is the only document and the active tab.
//  - After a clean quit only. The session is consumed (cleared) by the first
//    launch decision, so a crash or force-kill later never replays it.
//  - A user open that arrives while the replay runs stops the replay and keeps
//    the replay from activating a restored tab over the user's file.
//
//  Main thread only, like `DocumentOpenQueue` (CONTRIBUTING.md, "Engineering standards").
//

import Cocoa

final class LaunchSessionRestore {

    static let shared = LaunchSessionRestore(
        manager: .shared,
        isEnabled: { PreferencesManager.shared.reopenLastSessionOnLaunch })

    private let manager: SessionRestoreManager
    private let isEnabled: () -> Bool
    /// `true` = disable sudden termination, `false` = enable it again.
    private let setSuddenTerminationDisabled: (Bool) -> Void
    private var suddenTerminationDisabled = false

    /// Set by the first launch event (bare launch, file open, or launch end).
    private var launchDecided = false
    /// A user-initiated open happened; restore must not take focus from it.
    private var userOpened = false
    private var plan: (urls: [URL], activeIndex: Int)?

    var plannedURLs: [URL] { plan?.urls ?? [] }

    init(manager: SessionRestoreManager, isEnabled: @escaping () -> Bool,
         setSuddenTerminationDisabled: @escaping (Bool) -> Void = LaunchSessionRestore.guardSuddenTermination) {
        self.manager = manager
        self.isEnabled = isEnabled
        self.setSuddenTerminationDisabled = setSuddenTerminationDisabled
    }

    /// One owner of the process opt-out (D-437-2): the session record is one key.
    static func guardSuddenTermination(disabled: Bool) {
        let key = "session-restore"
        disabled ? SuddenTerminationGuard.shared.hold(key) : SuddenTerminationGuard.shared.release(key)
    }

    // MARK: - Sudden termination

    /// Info.plist declares `NSSupportsSuddenTermination`, so with only clean
    /// documents ⌘Q (and logout) end the process WITHOUT `applicationShouldTerminate`
    /// — the session would never be saved (D-437-1: 0/17 in the VM; an attached
    /// AX client masks it). While the setting is ON the app opts out, so the quit
    /// hook runs; OFF restores the fast exit. Balanced: one disable at most.
    func syncSuddenTermination() {
        let wanted = isEnabled()
        guard wanted != suddenTerminationDisabled else { return }
        suddenTerminationDisabled = wanted
        setSuddenTerminationDisabled(wanted)
    }

    // MARK: - Launch

    /// From `applicationShouldOpenUntitledFile`. True = a session will be
    /// reopened, so AppKit must not create the blank document.
    func claimBareLaunch() -> Bool {
        guard !launchDecided else { return false }
        launchDecided = true
        defer { manager.clearSession() }
        guard isEnabled() else { return false }
        let restorable = manager.urlsToRestore(alreadyOpen: [])
        guard !restorable.urls.isEmpty else { return false }
        plan = restorable
        PerfLogger.action("session_restore_planned", ["docs": "\(restorable.urls.count)"])
        return true
    }

    /// From `application(_:openFile(s):)`: the file the user opened wins.
    func noteUserOpen() {
        userOpened = true
        manager.cancelReplay()
        guard !launchDecided else { return }
        launchDecided = true
        manager.clearSession()
    }

    /// From `applicationDidFinishLaunching`: start the planned replay.
    func finishLaunch() {
        syncSuddenTermination()
        if !launchDecided {
            launchDecided = true
            manager.clearSession()
        }
        guard let plan = plan else { return }
        self.plan = nil
        // A file the user opened before launch finished already has the window.
        guard !userOpened else { return }
        manager.replay(plan, shouldActivate: { [weak self] in !(self?.userOpened ?? false) }) {
            // Every restored file failed to open: a launch must still show a window.
            guard NSDocumentController.shared.documents.isEmpty else { return }
            _ = try? NSDocumentController.shared.openUntitledDocumentAndDisplay(true)
        }
    }

    // MARK: - Quit

    /// From `applicationShouldTerminate` (clean quit, documents still open).
    func persistAtQuit() {
        let controllers = NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
        let key = NSApp.keyWindow?.windowController as? DocumentWindowController
        persistAtQuit(workspaces: controllers.map { $0.workspace },
                      activeWorkspace: (key ?? controllers.first)?.workspace)
    }

    func persistAtQuit(workspaces: [WorkspaceController], activeWorkspace: WorkspaceController?) {
        let enabled = isEnabled()
        PerfLogger.action("session_persist", ["enabled": "\(enabled)", "workspaces": "\(workspaces.count)",
                                              "docs": "\(workspaces.reduce(0) { $0 + $1.documents.count })"])
        guard enabled else {
            manager.clearSession()
            return
        }
        manager.snapshot(workspaces: workspaces, activeWorkspace: activeWorkspace)
    }
}
