//
//  AppDelegate.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import UniformTypeIdentifiers
import os.log

/// Logger for debugging
private let logger = OSLog(subsystem: "com.editorio.app", category: "AppDelegate")

/// Main application delegate for Editorio.
/// Handles application lifecycle and global app configuration.
@main
class AppDelegate: NSObject, NSApplicationDelegate {

    /// D-086: routes SIGTERM into `NSApp.terminate` (see `installTerminationSignalHandler`).
    private var sigtermSource: DispatchSourceSignal?
    
    // MARK: - Test Detection
    
    /// Returns true when the process is hosted by XCTest (unit-test runner).
    /// Delegates to `AppEnvironment.isRunningTests` — the single source of truth.
    static var isRunningTests: Bool {
        AppEnvironment.isRunningTests
    }
    
    // MARK: - Bundle Sanity
    
    private static let bundleLogger = Logger(subsystem: "app.editorio", category: "Bundle")
    
    /// Verify `Resources/Settings/AppearancePreview.md` is present in the
    /// bundle. The Settings → Appearance preview pane requires this file.
    /// Missing it indicates a build
    /// misconfiguration; we log a `Logger.error` so the issue is visible
    /// in Console.app even on Release. We do not crash so the app still
    /// runs (the pane has an embedded fallback) but the build should be
    /// considered broken.
    static func assertAppearancePreviewBundled() {
        let url = Bundle.main.url(forResource: "AppearancePreview",
                                  withExtension: "md",
                                  subdirectory: "Settings")
            ?? Bundle.main.url(forResource: "AppearancePreview",
                               withExtension: "md")
        if url == nil {
            bundleLogger.error("Bundle missing required asset: Resources/Settings/AppearancePreview.md — Settings → Appearance preview will use embedded fallback. Verify Copy Bundle Resources phase.")
        }
    }
    
    // MARK: - Static Main
    
    /// Strong reference to the delegate to prevent ARC deallocation.
    /// NSApplication.delegate is weak, so without this the delegate instance
    /// could be released before the run loop starts.
    private static var retainedDelegate: AppDelegate?
    
    /// Explicit static main() to ensure AppDelegate is properly set as delegate.
    /// Uses app.run() instead of NSApplicationMain because this is a
    /// programmatic app with no MainMenu.nib.
    ///
    /// **Telemetry (2026-05-21):** Allocates `EditorioApplication`
    /// (a `NSApplication` subclass) so `sendEvent` can intercept
    /// every mouse / keyboard / scroll event and log it via
    /// `PerfLogger`. The interleaved input + action stream lets an
    /// analyser compute input → result latency for any interaction.
    static func main() {
        // Reset the perf log so each launch starts a fresh session.
        PerfLogger.reset()
        PerfLogger.action("app_launch")

        let app = EditorioApplication.shared
        let delegate = AppDelegate()
        AppDelegate.retainedDelegate = delegate
        app.delegate = delegate

        // Required for programmatic (non-nib) apps to appear in Dock
        // and receive keyboard events properly
        app.setActivationPolicy(.regular)

        // Run the application event loop
        app.run()
    }
    
    // MARK: - Application Lifecycle
    
    /// Called before the app finishes launching.
    /// Menu setup MUST happen here for programmatic menus to work properly.
    func applicationWillFinishLaunching(_ notification: Notification) {
        // CRITICAL: Register the custom document controller FIRST, before any
        // document operations happen. The first NSDocumentController instance
        // allocated becomes the shared instance. Using MDDocumentController()
        // (not .shared) ensures our subclass is used.
        _ = MDDocumentController()
        
        // Load user settings.json (KeyBindingRegistry overrides applied internally).
        SettingsStore.shared.load()
        
        // CRITICAL: Create main menu BEFORE app finishes launching
        // This is required for programmatic menus (no MainMenu.nib)
        setupMainMenu()
        
        // Setup View menu items
        setupViewMenu()
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        RecentFilesMenu.shared.removeSystemMenu(from: NSApp.mainMenu)

        // Resolve stored security-scoped bookmarks so the sidebar can
        // access previously-granted directories without re-prompting.
        SecurityScopedBookmarkManager.shared.resolveAllBookmarks()
        
        // Configure global app appearance
        configureAppearance()
        
        // Verify bundled appearance preview asset is present. The
        // Settings → Appearance pane requires this file; if it is missing
        // the bundle is malformed and we abort launch with a clear log.
        Self.assertAppearancePreviewBundled()
        
        // Skip all UI-facing side effects when running inside the test harness
        guard !Self.isRunningTests else {
            #if DEBUG
            print("[DEBUG] applicationDidFinishLaunching completed (test mode — skipped UI side effects)")
            #endif
            return
        }
        
        // --- Crash Recovery: check for leftover snapshots from a previous crash ---
        let recoveries = CrashRecoveryManager.shared.checkForRecoveries()
        if !recoveries.isEmpty {
            // Present the recovery alert (blocking modal — runs before
            // the first untitled document is created).
            CrashRecoveryManager.shared.presentRecoveryAlert(entries: recoveries)
        }
        
        // --- Start autosave + crash recovery managers ---
        AutosaveManager.shared.start()
        CrashRecoveryManager.shared.start()
        PluginEvents.shared.start()
        
        // Updates are handled by the Mac App Store — no custom update checker needed.
        
        // Intercept Save (⌘S) and Save As (⇧⌘S) keyboard shortcuts directly.
        // This bypasses the unreliable menu action dispatch for custom
        // selectors in this programmatic (no-nib) app.
        //
        // This monitor is the sole EXECUTION path for both shortcuts.
        // The File-menu items carry matching key equivalents purely so
        // the menu displays "⌘S" / "⇧⌘S" (fix A3, 2026-08-23). No
        // double-fire results: local monitors run ahead of menu
        // `performKeyEquivalent:` in AppKit's dispatch order, and
        // returning `nil` below consumes the event before the menu sees
        // it.
        //
        // NOTE: ⌘T is NOT handled here. It is handled by the "New Tab" menu item
        // (keyEquivalent: "t") which routes through the standard menu dispatch.
        // Using the menu system is more reliable than the event monitor for shortcuts
        // that have corresponding menu items — the event monitor can conflict with
        // macOS's native tab handling and the menu item's own key equivalent.
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            switch FormatMenuController.saveShortcut(event) {
            case .save?: self?.handleSave()
            case .saveAs?: self?.showSaveAsPanel()
            case nil: return event
            }
            return nil // Consume the event
        }
        
        // Activate the app (required for programmatic apps without a nib)
        NSApp.activate(ignoringOtherApps: true)

        // D-076: no session restore by default. Ticket 437 adds it as an opt-in
        // setting; `LaunchSessionRestore` is the only gate. This starts the
        // replay a bare launch planned, or clears any stored session (the D-076
        // migration for 5.6/5.7 installs) — never on a document-open path.
        LaunchSessionRestore.shared.finishLaunch()
        installTerminationSignalHandler()

        #if DEBUG
        print("[DEBUG] applicationDidFinishLaunching completed")
        #endif
    }
    
    /// D-086: SIGTERM (force-quit from Activity Monitor, `pkill`, logout
    /// escalation) runs NO AppKit delegate hook by default, so the UX-03
    /// undo-persistence flush in `applicationShouldTerminate` never ran and an
    /// edit undone inside the autosave window stayed on disk (2/2 in the VM).
    /// Route the signal into the normal terminate path, so every quit hook runs
    /// exactly as on ⌘Q — including the standard save sheet for a DIRTY
    /// document, which is what macOS logout shows too (data safety first).
    /// `DispatchSourceSignal`, not a `signal()` closure: the work runs on the
    /// main queue, outside signal-handler context.
    private func installTerminationSignalHandler() {
        guard !Self.isRunningTests else { return }
        signal(SIGTERM, SIG_IGN)
        let source = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        source.setEventHandler { NSApp.terminate(nil) }
        source.resume()
        sigtermSource = source
    }

    func applicationWillTerminate(_ notification: Notification) {
        // D-086: second chance for the undo flush on any path that reaches
        // here without `applicationShouldTerminate` (idempotent — writes only
        // when `needsSave`). Before `stopAccessingAll()`: it needs sandbox access.
        AutosaveManager.shared.flushAllPendingSaves()
        // Release all security-scoped resource access.
        SecurityScopedBookmarkManager.shared.stopAccessingAll()

        // NOTE (corrected 2026-08-24, D-036; re-measured 2026-08-24): this
        // method DOES run on the ⌘Q path. Instrumented directly:
        // `applicationShouldTerminate` logged at 15:22:25.175, this method at
        // 15:22:25.184, and `stopAccessingAll()` released 12 scopes from here.
        // The earlier claim that it never runs was wrong. The UX-03
        // pending-save flush still belongs in `applicationShouldTerminate`,
        // but for a different and stronger reason: it must happen while the
        // documents are still open and their security-scoped access is still
        // live, i.e. before `stopAccessingAll()` above.

        // Stop autosave + recovery timers.
        AutosaveManager.shared.stop()
        CrashRecoveryManager.shared.stop()
        
        // On clean termination, remove all recovery snapshots — they are
        // only needed when the app crashes. All open documents have either
        // been saved or the user chose to discard them via the standard
        // NSDocument close sheets.
        CrashRecoveryManager.shared.discardAll()

        // Drain the perf-log write queue so the testing harness sees
        // every event recorded during the session — without this, the
        // last 50–60 s of writes get truncated when the harness's
        // `pkill` SIGTERMs the app before the async queue empties.
        PerfLogger.flush()
    }
    
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool {
        guard !Self.isRunningTests else { return false }
        // A blank Untitled on a bare launch (standard text editor behavior),
        // unless the opt-in setting reopens the last session instead (ticket
        // 437). AppKit asks this only for a launch or reopen WITHOUT files, so a
        // Finder open never restores anything (D-076).
        return !LaunchSessionRestore.shared.claimBareLaunch() && !GuideDocument.welcomeOnce()
    }
    
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Per 2026-05-21 update: closing the last tab via Cmd+W
        // (or the tab-pill `×`) closes the host window — and on
        // macOS, when the last window closes, the natural behaviour
        // is for the app to terminate. The previous rule (return
        // false, insert an `Untitled` placeholder so the window
        // stays alive) produced the "Cmd+W creates Untitled,
        // Cmd+W again creates Untitled 2" infinite loop the user
        // reported. Returning `true` here gives the standard
        // single-window-with-tabs Mac behaviour: ⌘W on the last tab
        // quits the app, ⌘W on a non-last tab just closes that tab.
        // ⌘Q (menu Quit) and ⌘⇧W (Close Window) continue to work
        // independently.
        return Self.terminatesAfterLastWindowClosed(isRunningTests: Self.isRunningTests)
    }

    /// Production: quit (⌘W on the last tab quits). Test host: never — a test's
    /// own window closing quit mid-suite and silently skipped every remaining
    /// test (review 601f050 F1). Pure so both halves of the contract are testable.
    static func terminatesAfterLastWindowClosed(isRunningTests: Bool) -> Bool { !isRunningTests }

    /// Hermetic-test guard for the AppleScript perf harness. AppKit
    /// otherwise iterates every dirty `NSDocument` on quit and shows
    /// the modal "Save changes?" sheet for each one — which:
    ///   • Hangs the harness's `osascript -e 'quit'` indefinitely
    ///     (the sheet is modal, no input source automatable from
    ///     outside the sheet).
    ///   • If a human clicks "Save" to clear the prompt, the dirty
    ///     content (the test's typed garbage) is committed to disk,
    ///     overwriting the next test run's baseline fixture.
    /// Under `EDITORIO_PERF_HARNESS=1` we discard every dirty
    /// document's edits before AppKit's terminate-time review fires
    /// — same effect as the user clicking "Don't Save" on every
    /// sheet, but without the sheet ever appearing. Production paths
    /// are unaffected.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppEnvironment.isRunningPerfHarness {
            for case let doc as MarkdownDocument in NSDocumentController.shared.documents {
                doc.updateChangeCount(.changeCleared)
            }
            return .terminateNow
        }
        // **UX-03 fix (2026-08-24):** flush here, NOT in
        // `applicationWillTerminate`. Not because that method fails to run — it
        // DOES run on the ⌘Q path; instrumented directly, this hook logged at
        // 15:22:25.175 and `applicationWillTerminate` at 15:22:25.184, 9 ms
        // later (D-036 correction; the earlier "no log output reached it" claim
        // was measuring the probe, not the hook). The real reason is ORDERING:
        // `applicationWillTerminate` calls
        // `SecurityScopedBookmarkManager.stopAccessingAll()`, so a flush placed
        // there would race the loss of the very sandbox access it needs to
        // write. This hook is the last point where the documents are still open
        // AND their security-scoped access is still live.
        //
        // Needed because after ⌘Z the change counter is back at zero, so
        // `isDocumentEdited` is false and AppKit's own terminate-time save
        // review finds nothing to prompt about — the content-hash check does.
        AutosaveManager.shared.flushAllPendingSaves()
        // D-076: quitting closes the documents. Only with the opt-in setting
        // (ticket 437) are they recorded for the next bare launch.
        LaunchSessionRestore.shared.persistAtQuit()
        return .terminateNow
    }
    
    // MARK: - File Opening
    
    func application(_ sender: NSApplication, openFile filename: String) -> Bool {
        LaunchSessionRestore.shared.noteUserOpen()
        let url = URL(fileURLWithPath: filename)
        if DocumentWindowController.isFolder(url) {
            DocumentWindowController.openFolderInFront(url)
            return true
        }
        // Store bookmark for the parent directory so the sidebar can
        // enumerate it without TCC prompts on subsequent launches.
        SecurityScopedBookmarkManager.shared.storeBookmark(for: url.deletingLastPathComponent())
        // One URL is just the degenerate case of the sequential opener, so both
        // entry points share one implementation.
        DocumentOpenQueue.shared.enqueue([url]) {}
        return true
    }
    
    func application(_ sender: NSApplication, openFiles filenames: [String]) {
        LaunchSessionRestore.shared.noteUserOpen()
        var bookmarkedDirs = Set<String>()
        var urls: [URL] = []
        for filename in filenames {
            let url = URL(fileURLWithPath: filename)
            if DocumentWindowController.isFolder(url) {
                DocumentWindowController.openFolderInFront(url)
                continue
            }
            let parentDir = url.deletingLastPathComponent()
            if bookmarkedDirs.insert(parentDir.path).inserted {
                SecurityScopedBookmarkManager.shared.storeBookmark(for: parentDir)
            }
            urls.append(url)
        }
        DocumentOpenQueue.shared.enqueue(urls) {
            sender.reply(toOpenOrPrint: .success)
        }
    }

    // Sequential-open mechanics live in `DocumentOpenQueue` (Services/) as of
    // 2026-09-16. It originally moved out so session restore could see the
    // queue's backlog; restore is gone (D-076), but the serialisation itself
    // is load-bearing (D-E multi-file open) and `AppDelegate` stays leaner.
    
    
    // MARK: - Private Methods
    
    private func configureAppearance() {
        // App follows system appearance by default
        // No additional configuration needed for MVP
    }
    
    // MARK: - Save Handlers
    
    /// Menu click handler for Save — @objc so NSMenuItem can target it
    @objc func handleSaveMenuClick(_ sender: Any?) {
        #if DEBUG
        NSLog("[SAVE] handleSaveMenuClick called from menu")
        #endif
        handleSave()
    }
    
    /// Menu click handler for Save As — @objc so NSMenuItem can target it
    @objc func handleSaveAsMenuClick(_ sender: Any?) {
        #if DEBUG
        NSLog("[SAVE] handleSaveAsMenuClick called from menu")
        #endif
        showSaveAsPanel()
    }
    
    private func handleSave() {
        // Target the key window's **active workspace document**, not just
        // any window's `wc.document`. After Part III, the AppKit-bound
        // `wc.document` is the original first document for the window's
        // lifetime; the user-visible tab content lives in
        // `wc.workspace.activeDocument`.
        keyWorkspaceDocument()?.save(nil)
    }
    
    private func showSaveAsPanel() {
        #if DEBUG
        NSLog("[SAVE] showSaveAsPanel called — routing to window controller")
        #endif
        
        // Route to the window controller's Save As which includes a file-type dropdown
        guard let wc = NSApp.keyWindow?.windowController as? DocumentWindowController else {
            #if DEBUG
            NSLog("[SAVE] showSaveAsPanel - no document window found")
            #endif
            return
        }
        wc.editorioSaveAs(nil)
    }
    
    // MARK: - New Tab Handler
    
    /// Menu click handler for New Tab — @objc so NSMenuItem can target it.
    /// This is the primary entry point for ⌘T (via menu key equivalent)
    /// and for clicking "New Tab" in the File menu.
    @objc func handleNewTabMenuClick(_ sender: Any?) {
        #if DEBUG
        NSLog("[TAB] ===== handleNewTabMenuClick CALLED (sender: %@) =====", String(describing: sender))
        #endif
        handleNewTab()
    }
    
    /// Creates a new untitled document as a tab in the current key window.
    /// Called by the menu item handler; NOT called from the event monitor.
    private func handleNewTab() {
        #if DEBUG
        NSLog("[TAB] ===== handleNewTab CALLED, keyWindow: %@ =====", String(describing: NSApp.keyWindow))
        NSLog("[TAB] keyWindow.windowController: %@", String(describing: NSApp.keyWindow?.windowController))
        #endif
        
        guard let currentWindow = NSApp.keyWindow else {
            // No key window — fall back to creating a new document window
            #if DEBUG
            NSLog("[TAB] No key window — falling back to newDocument(nil)")
            #endif
            NSDocumentController.shared.newDocument(nil)
            return
        }
        
        if let docController = NSDocumentController.shared as? MDDocumentController {
            #if DEBUG
            NSLog("[TAB] Calling docController.openNewTab(in: %@)", currentWindow)
            #endif
            docController.openNewTab(in: currentWindow)
        } else {
            #if DEBUG
            NSLog("[TAB] ERROR: NSDocumentController.shared is not MDDocumentController! Type: %@",
                  String(describing: type(of: NSDocumentController.shared)))
            #endif
        }
    }
    
    /// Closes every open document. Wired to ⇧⌘W in the File menu.
    @objc func closeAllDocumentsAction(_ sender: Any?) {
        NSDocumentController.shared.closeAllDocuments(
            withDelegate: nil,
            didCloseAllSelector: nil,
            contextInfo: nil
        )
    }
    
    // MARK: - About Window
    
    /// Shows the custom About window with app logo and developer information.
    @objc func showAboutWindow() {
        AboutWindowController.shared.showAboutWindow()
    }
    
    // MARK: - Preferences
    
    /// Shows the Preferences window.
    @objc func showPreferences() {
        PreferencesWindowController.shared.showPreferences()
    }
}
