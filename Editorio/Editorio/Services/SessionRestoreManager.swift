//
//  SessionRestoreManager.swift
//  Editorio
//
//  Created on 2026-08-24 for UX-09.
//
//  Opt-in since ticket 437 (2026-12-13): the setting "Reopen documents from
//  last session on launch" (default OFF) drives this manager, and ONLY through
//  `LaunchSessionRestore`, which keeps D-076 intact (bare launch after a clean
//  quit only; an opened file always wins). Tripwire: `SessionRestoreUnwiredTests`.
//
//  Remembers which files were open when the app quit, and reopens them — in
//  order, with the same active tab — on the next launch.
//
//  Nothing persisted this before: `WindowStateManager` stores frame / minimap /
//  zoom only, and `CrashRecoveryManager` deliberately skips clean documents, so
//  quitting with three tabs reliably produced a blank Untitled window
//  in UI testing.
//
//  Why bookmarks and not paths: the app is sandboxed. A plain path recorded at
//  quit grants no access at the next launch, so `openDocument` would fail (or
//  silently produce an empty document) for anything outside the container.
//  Security-scoped bookmark Data survives across launches and, unlike a path,
//  also survives the file being moved or renamed.
//

import Cocoa
import os.log

/// Persists the open-tab list at quit and replays it at launch.
///
/// Deliberately separate from `SecurityScopedBookmarkManager`: that one keeps an
/// unordered path→Data *dictionary* of directories granted by an open panel,
/// whereas a session is an ordered list of files plus an active index, and order
/// is the whole point.
final class SessionRestoreManager {

    static let shared = SessionRestoreManager()

    private enum Keys {
        static let bookmarks = "com.editorio.session.openDocumentBookmarks"
        static let activeIndex = "com.editorio.session.activeTabIndex"
    }

    private let logger = Logger(subsystem: "app.editorio", category: "SessionRestore")
    private let defaults: UserDefaults

    /// Paths that must NOT be restored, evaluated fresh on every call: every
    /// document already registered with the document controller, plus every open
    /// `DocumentOpenQueue` has accepted but not yet finished.
    ///
    /// **The phantom-tab fix (2026-09-16).** Restore used to de-duplicate solely
    /// against a snapshot of `NSDocumentController.shared.documents` taken by
    /// `AppDelegate` before replay. A file the user double-clicked in Finder
    /// arrives via `application(_:openFiles:)` in the *same* runloop pass that
    /// dispatches restore, and its document is not registered with the controller
    /// until its open completes — so the snapshot was empty, the filter was
    /// blind, and restore opened a second copy of that very file. Reading the
    /// queue's backlog closes that window: an accepted-but-unfinished open is
    /// visible here from the pass it was accepted in.
    ///
    /// Injectable so the launch race can be unit-tested without an app launch.
    private let occupiedPaths: () -> Set<String>

    /// Cached result of `restorableSession()`. See that method for why: each
    /// resolution starts a security scope per bookmark, and the launch sequence
    /// asks twice.
    private var resolvedSession: (urls: [URL], activeIndex: Int)?

    /// Set by `cancelReplay()`; checked before each replayed document.
    private var replayCancelled = false

    init(defaults: UserDefaults = .standard,
         occupiedPaths: @escaping () -> Set<String> = SessionRestoreManager.liveOccupiedPaths) {
        self.defaults = defaults
        self.occupiedPaths = occupiedPaths
    }

    /// Production source for `occupiedPaths`. Main thread only — both inputs are
    /// main-thread state (CONTRIBUTING.md, "Engineering standards").
    static func liveOccupiedPaths() -> Set<String> {
        var paths = DocumentOpenQueue.shared.pendingPaths
        for case let doc as MarkdownDocument in NSDocumentController.shared.documents {
            guard let url = doc.fileURL else { continue }
            paths.insert(url.standardizedFileURL.path)
        }
        return paths
    }

    // MARK: - Persist (quit)

    /// Record `urls` (tab order) and `activeIndex`.
    ///
    /// Call from `applicationShouldTerminate`. `applicationWillTerminate` also
    /// runs on the ⌘Q path (measured 2026-08-24, D-036, and re-measured this
    /// wave: 9 ms later — the older comment here and in `AppDelegate` claiming
    /// otherwise was wrong), but it runs *after* this hook and after
    /// `stopAccessingAll()`, so it is the wrong place to create
    /// security-scoped bookmarks from.
    ///
    /// Untitled documents are skipped by the caller (they have no URL, so there
    /// is nothing to reopen). An empty list clears the stored session rather
    /// than leaving the previous one behind to be restored twice.
    func persistSession(urls: [URL], activeIndex: Int) {
        guard !urls.isEmpty else {
            clearSession()
            return
        }
        let bookmarks: [Data] = urls.compactMap { url in
            do {
                return try url.bookmarkData(options: .withSecurityScope,
                                            includingResourceValuesForKeys: nil,
                                            relativeTo: nil)
            } catch {
                // A file we cannot bookmark simply drops out of the session.
                // Failing the whole save would lose the other tabs too.
                logger.warning("session bookmark failed for \(url.path): \(error.localizedDescription)")
                PerfLogger.action("session_bookmark_failed", ["error": error.localizedDescription])
                return nil
            }
        }
        PerfLogger.action("session_bookmarks", ["urls": "\(urls.count)", "written": "\(bookmarks.count)"])
        guard !bookmarks.isEmpty else {
            clearSession()
            return
        }
        defaults.set(bookmarks, forKey: Keys.bookmarks)
        // Clamp: bookmarking can drop entries, so the stored index must be
        // valid against what was actually written, not against the input.
        defaults.set(min(max(0, activeIndex), bookmarks.count - 1), forKey: Keys.activeIndex)
        // Writing a session invalidates any resolution read from the previous
        // one. In production this only ever runs at quit, but keeping the cache
        // truthful means it can never serve a session that has been superseded.
        resolvedSession = nil
        logger.info("persisted session: \(bookmarks.count) document(s)")
    }

    func clearSession() {
        defaults.removeObject(forKey: Keys.bookmarks)
        defaults.removeObject(forKey: Keys.activeIndex)
        resolvedSession = nil
    }

    // MARK: - Restore (launch)

    /// The saved session as resolvable URLs plus the active index.
    ///
    /// Resolution is forgiving by design: a file that was deleted, unmounted, or
    /// whose bookmark went unresolvable is skipped **silently**. Showing an
    /// error at launch for a file the user themselves moved would be worse than
    /// the missing tab. Stale bookmarks still resolve (macOS tracks the inode),
    /// so a renamed file reopens at its new location.
    ///
    /// **Cached (2026-08-24).** This runs at least twice per launch —
    /// `applicationShouldOpenUntitledFile` asks "is there a session?" before
    /// `applicationDidFinishLaunching` starts the replay — and each
    /// pass started a security scope per bookmark. Two starts, one stop, per
    /// file, every launch. Resolving once and reusing the result makes the
    /// number of starts equal the number of files, which is what the release
    /// path is sized for. The cache is correct for the whole process lifetime
    /// because the stored bookmarks are only ever written at quit.
    func restorableSession() -> (urls: [URL], activeIndex: Int) {
        if let cached = resolvedSession { return cached }
        let resolved = resolveSessionFromDefaults()
        resolvedSession = resolved
        return resolved
    }

    /// Drops the cached resolution. Only needed by tests, which drive several
    /// synthetic sessions through one instance without going through
    /// `persistSession` / `clearSession` every time.
    func invalidateResolvedSessionCache() {
        resolvedSession = nil
    }

    private func resolveSessionFromDefaults() -> (urls: [URL], activeIndex: Int) {
        guard let bookmarks = defaults.array(forKey: Keys.bookmarks) as? [Data],
              !bookmarks.isEmpty else {
            return ([], 0)
        }
        var urls: [URL] = []
        for data in bookmarks {
            var isStale = false
            do {
                let url = try URL(resolvingBookmarkData: data,
                                  options: .withSecurityScope,
                                  relativeTo: nil,
                                  bookmarkDataIsStale: &isStale)
                // Access must be started before the document controller reads
                // the file and has to outlive this function, so the scope is
                // handed to `SecurityScopedBookmarkManager` to release at quit
                // in `stopAccessingAll()`. Before 2026-08-24 the comment here
                // claimed exactly that while never registering anything, so the
                // scopes leaked for the life of the process.
                if url.startAccessingSecurityScopedResource() {
                    SecurityScopedBookmarkManager.shared.adoptStartedAccess(for: url)
                }
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                urls.append(url)
                if isStale { logger.info("stale session bookmark resolved: \(url.path)") }
            } catch {
                logger.info("dropping unresolvable session bookmark: \(error.localizedDescription)")
            }
        }
        let stored = defaults.integer(forKey: Keys.activeIndex)
        let index = urls.isEmpty ? 0 : min(max(0, stored), urls.count - 1)
        return (urls, index)
    }

    /// URLs from the saved session that are not already open.
    ///
    /// The de-duplication is what makes this safe alongside macOS's own
    /// "reopen windows when logging back in" and alongside files passed on the
    /// command line: whichever mechanism gets there first wins, and the other
    /// contributes nothing instead of opening a second copy.
    ///
    /// `alreadyOpen` is the caller's snapshot; it is UNIONED with the live
    /// `occupiedPaths` (registered documents + in-flight queue entries) rather
    /// than trusted alone, because a snapshot taken before an in-flight open
    /// completes is exactly the blind spot the phantom-tab bug lived in.
    func urlsToRestore(alreadyOpen: [URL]) -> (urls: [URL], activeIndex: Int) {
        let session = restorableSession()
        guard !session.urls.isEmpty else { return ([], 0) }
        let openPaths = occupiedPaths().union(alreadyOpen.map { $0.standardizedFileURL.path })
        let pending = session.urls.filter { !openPaths.contains($0.standardizedFileURL.path) }
        guard !pending.isEmpty else { return ([], 0) }
        // Keep the saved active document selected when it survived the filter;
        // otherwise fall back to the first thing actually being reopened.
        let target = session.urls[session.activeIndex]
        let index = pending.firstIndex(of: target) ?? 0
        return (pending, index)
    }

    // MARK: - Replay

    /// Reopen `plan`'s documents in order, then activate the tab that was
    /// active at quit when `shouldActivate()` still says so. `completion` runs
    /// once the chain ends (all opened, or cancelled).
    ///
    /// Opens **sequentially**, each completion chaining the next, because tab
    /// order is the order documents land in the workspace. A URL that fails to
    /// open is skipped silently: a file the user deleted between sessions must
    /// not greet them with an error dialog at launch.
    func replay(_ plan: (urls: [URL], activeIndex: Int),
                shouldActivate: @escaping () -> Bool,
                completion: @escaping () -> Void) {
        guard !plan.urls.isEmpty else { return completion() }
        open(plan.urls, at: 0) { [weak self] in
            if shouldActivate() { self?.activateRestoredTab(plan.urls[plan.activeIndex]) }
            completion()
        }
    }

    /// Stops a running replay before its next document (a user open arrived).
    func cancelReplay() {
        replayCancelled = true
    }

    private func open(_ urls: [URL], at index: Int,
                      done: @escaping () -> Void) {
        guard index < urls.count, !replayCancelled else { return done() }
        let url = urls[index]
        // Re-checked per URL, not once for the plan: the plan is computed in one
        // runloop pass but consumed over many, and a Dock / Finder / `open` request
        // can be accepted at any point in between.
        guard !occupiedPaths().contains(url.standardizedFileURL.path) else {
            logger.info("session restore skipped \(url.lastPathComponent): already open or opening")
            return open(urls, at: index + 1, done: done)
        }
        SecurityScopedBookmarkManager.shared.storeBookmark(for: url.deletingLastPathComponent())
        // Claim the path for the duration of this open so a Dock / Finder request
        // arriving mid-restore sees it as taken instead of opening a second copy.
        DocumentOpenQueue.shared.beginPending(url)
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { [weak self] _, _, error in
            DocumentOpenQueue.shared.endPending(url)
            if let error = error {
                self?.logger.info("session restore skipped \(url.lastPathComponent): \(error.localizedDescription)")
            }
            self?.open(urls, at: index + 1, done: done)
        }
    }

    /// Select the tab whose document is `url`, once every restored document is
    /// open. Without this the last-opened tab stays active, which is rarely the
    /// one the user was reading.
    private func activateRestoredTab(_ url: URL) {
        let controllers = NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
        guard let wc = (NSApp.keyWindow?.windowController as? DocumentWindowController) ?? controllers.first,
              let target = wc.workspace.documents.first(where: {
                  $0.fileURL?.standardizedFileURL == url.standardizedFileURL
              }) else { return }
        wc.workspace.open(target, activate: true)
    }

    // MARK: - Snapshot

    /// Snapshot every workspace's ordered tabs + the active document into the
    /// store. Reads workspaces, not `NSDocumentController.shared.documents`,
    /// because a workspace defines *tab order*. Untitled documents drop out (no
    /// URL, nothing to reopen). D-036: ALL windows are visited, front to back,
    /// de-duplicated by path, so the frontmost window's tab order wins.
    func snapshot(workspaces: [WorkspaceController],
                  activeWorkspace: WorkspaceController?) {
        var urls: [URL] = []
        var seen = Set<String>()
        for workspace in workspaces {
            for url in workspace.documents.compactMap({ $0.fileURL })
            where seen.insert(url.standardizedFileURL.path).inserted {
                urls.append(url)
            }
        }
        persistSession(urls: urls, activeIndex: activeIndex(in: activeWorkspace, of: urls))
    }

    /// Index of `workspace`'s active document within `urls`.
    ///
    /// **D-036:** falls back to the nearest *file-backed* tab to the left of the
    /// active one instead of collapsing to 0. An untitled active tab has no URL
    /// and so cannot itself be restored; returning 0 in that case reopened the
    /// session with the *first* tab selected, which is not where the user was.
    func activeIndex(in workspace: WorkspaceController?, of urls: [URL]) -> Int {
        guard let workspace = workspace, !urls.isEmpty else { return 0 }
        let paths = urls.map { $0.standardizedFileURL.path }
        let tabs = workspace.documents
        let active = min(max(0, workspace.activeIndex), max(0, tabs.count - 1))
        // Walk left from the active tab: the active tab itself when it is a
        // file, otherwise the closest preceding file tab.
        for i in stride(from: active, through: 0, by: -1) {
            guard let path = tabs[i].fileURL?.standardizedFileURL.path,
                  let index = paths.firstIndex(of: path) else { continue }
            return index
        }
        return 0
    }
}
