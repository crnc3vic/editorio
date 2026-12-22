//
//  AutosaveManager.swift
//  Editorio
//
//  Created on 2026-05-20.
//
//  Periodic autosave service. Every `autoSaveInterval` seconds (default 30),
//  saves documents that have unsaved changes AND a file URL.
//  Integrates with NSDocument's `save(_:)` so `isDocumentEdited` clears properly.
//

import Cocoa

/// Notification posted after a successful autosave. `object` is the document.
/// The status bar observes this to show a brief "Autosaved" flash.
extension Notification.Name {
    static let documentDidAutosave = Notification.Name("EditorioDocumentDidAutosave")
}

/// Manages periodic autosave for all open documents.
/// Uses a single repeating timer; on each tick, iterates open documents
/// and saves any that are dirty and have a file URL.
final class AutosaveManager {

    static let shared = AutosaveManager()

    /// D-437-2: holds the process out of sudden termination while a document's
    /// text differs from disk with a clean change counter, i.e. while only the
    /// quit-path flush would write it. Swappable for tests.
    var terminationGuard = SuddenTerminationGuard.shared

    /// The repeating timer that drives periodic autosave.
    private var timer: Timer?

    /// Per-document timestamps of last autosave — used to avoid redundant
    /// saves when no edits occurred between ticks.
    private var lastAutosaveDates: [ObjectIdentifier: Date] = [:]

    /// Hash of the content each document was last known to have ON DISK.
    ///
    /// **UX-03 fix (2026-08-24):** `isDocumentEdited` alone cannot be trusted
    /// as "needs saving". `applyIncrementalEdit` calls
    /// `updateChangeCount(.changeDone)` per keystroke, and NSDocument's own
    /// `NSUndoManagerDidUndoChange` observation decrements that counter back to
    /// zero on ⌘Z — so after type-then-undo the document reports
    /// `isDocumentEdited == false` while the disk still holds the typed text.
    /// The undone state was therefore never written, quit raised no prompt, and
    /// the user's ⌘Z was silently discarded (`autosavesInPlace` is false, so
    /// AppKit provides no safety net of its own).
    ///
    /// Comparing against the last content we actually wrote is
    /// change-counter-independent: it is true whenever disk and memory differ,
    /// regardless of which direction the edit counter moved.
    ///
    /// Keyed by `ObjectIdentifier` rather than stored on `MarkdownDocument`
    /// because that file is over its §6 size budget. Entries are pruned in the
    /// sweep once a document is no longer open, so this cannot leak.
    private var lastSavedContentHashes: [ObjectIdentifier: Int] = [:]
    /// `textVersion` at that moment. The hash misses a change of the same length in the
    /// middle of a long text, such as a ticked box; the version never does.
    private var lastSavedVersions: [ObjectIdentifier: Int] = [:]

    /// Hash used for save-state comparison: `NSString.hash`, O(1) — CFStringHash
    /// samples 96 UTF-16 units of a long string plus its length (~64 ns on 10 MB,
    /// measured), so it also runs per keystroke from the recovery change hook.
    /// A PRE-FILTER only: equal hashes do not prove equal text. Whoever acts on a
    /// match must confirm exactly (`CrashRecoveryManager.verifyOnDisk`).
    private func contentHash(of document: MarkdownDocument) -> Int {
        return document.markdownContentBacking.hash
    }

    /// Records `document`'s current content as the on-disk state. Call after
    /// every successful write, whatever triggered it.
    func recordSavedState(_ document: MarkdownDocument) {
        lastSavedContentHashes[ObjectIdentifier(document)] = contentHash(of: document)
        lastSavedVersions[ObjectIdentifier(document)] = document.textVersion
        releaseTerminationHold(document)
    }

    /// The document's text is on disk again (or it closed): ⌘Q may exit fast.
    func releaseTerminationHold(_ document: MarkdownDocument) {
        terminationGuard.release(ObjectIdentifier(document))
    }

    /// True when `document` has content that differs from what we last wrote.
    ///
    /// Returns false when no baseline exists yet: a document opened and never
    /// saved by us is clean on disk by definition, so absent an explicit edit
    /// signal there is nothing to write. `isDocumentEdited` still covers the
    /// ordinary dirty case, so this only ever ADDS saves that the change
    /// counter missed — it never suppresses one.
    /// N6r pre-filter: the recorded on-disk hash equals the document's — whatever
    /// the change counter says (⌘Z here is a `.changeDone` edit, so a document
    /// undone back to its saved text stays "edited"). May be a false positive.
    func matchesSavedContent(_ document: MarkdownDocument) -> Bool {
        guard let saved = lastSavedContentHashes[ObjectIdentifier(document)] else { return false }
        return saved == contentHash(of: document)
    }

    private func contentDiffersFromDisk(_ document: MarkdownDocument) -> Bool {
        let id = ObjectIdentifier(document)
        guard let saved = lastSavedContentHashes[id], lastSavedVersions[id] != document.textVersion else { return false }
        guard saved == contentHash(of: document), let url = document.fileURL,
              let (text, _) = try? FileEncodingDetector.decodeFile(at: url),
              document.markdownContentBacking.isEqual(to: text) else { return true }
        lastSavedVersions[id] = document.textVersion  // typed and taken back
        return false
    }

    /// True when the text is the one that was last read or written. Safe for a file that is
    /// gone: a text that was changed and changed back counts as new.
    func hasSavedText(_ document: MarkdownDocument) -> Bool {
        lastSavedVersions[ObjectIdentifier(document)] == document.textVersion
    }

    /// True when `document` should be written: either AppKit thinks it is
    /// dirty, or our own record says the file on disk no longer matches.
    func needsSave(_ document: MarkdownDocument) -> Bool {
        guard document.fileURL != nil else { return false }
        return document.isDocumentEdited || contentDiffersFromDisk(document)
    }

    // MARK: - Lifecycle

    /// Start the autosave timer. Safe to call multiple times (idempotent).
    func start() {
        guard timer == nil else { return }
        // Hermetic-test guard (2026-05-21): under the AppleScript
        // perf harness, autosave races against the test's typing
        // and silently rewrites the on-disk fixture mid-run, which
        // tripped the integrity check on every red-team scenario
        // and produced the "ISSUE-001 corruption returned" false
        // positive. The harness ends each run with the same
        // fixtures it started with by virtue of `Cmd+Z` cleanup
        // in S05/S07; autosave would defeat that contract by
        // committing typing before the undo runs.
        guard !AppEnvironment.isRunningPerfHarness else {
            #if DEBUG
            NSLog("[AUTOSAVE] Skipped — perf harness mode (env EDITORIO_PERF_HARNESS=1)")
            #endif
            return
        }
        let interval = effectiveInterval()
        guard interval > 0 else { return } // 0 means autosave disabled
        timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            self?.autosaveAllDirtyDocuments()
        }
        // Ensure the timer fires even when the user is tracking menus / scrolling.
        RunLoop.main.add(timer!, forMode: .common)
    }

    /// Stop the autosave timer. Called on app termination.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Restart the timer (e.g. after settings change).
    func restart() {
        stop()
        start()
    }

    /// Reset the timer countdown. Called after a manual Cmd+S so the next
    /// autosave tick is a full interval from now.
    func resetTimer() {
        guard timer != nil else { return }
        stop()
        start()
    }

    // MARK: - Manual Trigger

    /// Whether periodic autosave writes to disk at all (interval 0 disables it).
    var isEnabled: Bool { !AppEnvironment.isRunningPerfHarness && effectiveInterval() > 0 }

    /// D-UK (RC sweep 0918c8d, 5.7 identical): type → autosave → ⌘Z left the
    /// UNDONE text on disk for up to a whole interval, and a crash in that window
    /// kept it there (no dialog on small files). When a saved document goes clean
    /// while its text differs from the file, write it after a short debounce.
    /// `evenIfEdited`: the large-file (EditorTextView) editor's ⌘Z arrives as an
    /// ordinary edit, so the document stays "edited" after an undo — same intent,
    /// same prompt write (D-UK residual, RC 9386380 sweep 0/7 on > 100 K chars).
    func scheduleUndoFlush(_ document: MarkdownDocument, evenIfEdited: Bool = false) {
        let id = ObjectIdentifier(document)
        // D-437-2: until a write lands, only the quit flush saves this text, so
        // ⌘Q must not exit suddenly — autosave off included (then it waits for ⌘S,
        // close or quit). Released by `recordSavedState` or close.
        terminationGuard.hold(id)
        guard isEnabled else { return }
        // Trailing debounce: a held ⌘Z writes once, 1 s after the LAST undo.
        pendingUndoFlushes[id]?.cancel()
        let work = DispatchWorkItem { [weak self, weak document] in
            self?.pendingUndoFlushes[id] = nil
            // Still open (a closed, discarded document must never be written —
            // review 52caa6c F1) and, for the small tier, still clean.
            guard let self = self, let document = document, evenIfEdited || !document.isDocumentEdited,
                  self.openDocuments().contains(where: { $0 === document }) else { return }
            self.autosaveNow(document)
        }
        pendingUndoFlushes[id] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: work)
    }

    /// The pending undo flush per document (an undo can arrive as several edits).
    private var pendingUndoFlushes: [ObjectIdentifier: DispatchWorkItem] = [:]

    /// Force an immediate autosave of a specific document (e.g. called from
    /// the recovery snapshot path to piggyback on the save).
    func autosaveNow(_ document: MarkdownDocument) {
        guard needsSave(document) else { return }
        performAutosave(document)
    }

    /// Write every document whose content no longer matches disk. Called from
    /// `applicationShouldTerminate` so a ⌘Z immediately followed by ⌘Q still
    /// persists (UX-03): the sweep timer may be up to `autoSaveInterval` away,
    /// and with `isDocumentEdited == false` after an undo AppKit raises no save
    /// prompt of its own, so without this the undone state would be lost.
    ///
    /// Not in `applicationWillTerminate` — that method does run (measured
    /// 2026-08-24: 9 ms after `applicationShouldTerminate`), but it is where
    /// `SecurityScopedBookmarkManager.stopAccessingAll()` lives, so a flush
    /// there would race the loss of the sandbox access it needs.
    ///
    /// Uses `writeSafely(to:ofType:for:)` — the SYNCHRONOUS save entry point —
    /// deliberately. `save(to:ofType:for:completionHandler:)` performs the write
    /// asynchronously, so on the termination path the process exits before the
    /// bytes reach disk; measured as the undo surviving the sweep but NOT
    /// surviving quit. `writeSafely` still gives atomic-replace semantics and
    /// honours the file-coordination machinery.
    func flushAllPendingSaves() {
        for doc in openDocuments() where needsSave(doc) {
            writeSynchronously(doc)
        }
    }

    /// Write `document` if it holds state AppKit was never able to ask about.
    /// Called from `MarkdownDocument.close()`, i.e. on **every** teardown route:
    /// per-tab ⌘W, last-tab ⌘W, ⌘⇧W, and `closeAllDocuments`.
    ///
    /// The predicate is deliberately NARROWER than `needsSave`. It fires only
    /// when the content differs from what we last wrote **and** the change
    /// counter reads clean — precisely the type → autosave → ⌘Z → ⌘W sequence,
    /// where `canClose` sees `isDocumentEdited == false`, raises no prompt, and
    /// the undone state used to die with the tab while disk kept the typed text.
    ///
    /// When `isDocumentEdited` is true AppKit's own close review DID run and the
    /// user answered it. Writing then would resurrect edits they explicitly told
    /// us not to save — the inverse data-loss bug — so that case is left alone.
    /// `close()` is also the wrong place to widen this: it runs after the review,
    /// so it cannot distinguish "Save" from "Don't Save".
    ///
    /// `MarkdownDocument.close()` is the seam rather than `canClose` because
    /// `DocumentWindowController.closeWindow`'s `!anyDirty` fast path skips
    /// `canClose` entirely — exactly the clean-looking document this fixes.
    func flushStateAppKitCouldNotPromptFor(_ document: MarkdownDocument) {
        defer { releaseTerminationHold(document) }  // closing: nothing left for quit to write
        guard !document.isDocumentEdited, contentDiffersFromDisk(document) else { return }
        writeSynchronously(document)
    }

    /// The synchronous write itself. Skips a document whose file has since been
    /// deleted (`handleExternalFileDeletion` clears the change count and closes
    /// on the user's "Close" choice — re-creating the file they just deleted
    /// would be worse than the lost edit), and no-ops under the perf harness,
    /// whose contract is that fixtures survive a run byte-identical.
    private func writeSynchronously(_ document: MarkdownDocument) {
        guard !AppEnvironment.isRunningPerfHarness,
              let url = document.fileURL, let typeName = document.fileType,
              FileManager.default.fileExists(atPath: url.path), !document.hasUnseenDiskVersion else { return }
        document.isAutosaving = true
        defer { document.isAutosaving = false }
        do {
            try document.writeSafely(to: url, ofType: typeName, for: .saveOperation)
            document.updateChangeCount(.changeCleared)
            recordSavedState(document)
            CrashRecoveryManager.shared.removeSnapshot(for: document)
        } catch {
            // Leave the recovery snapshot in place so the content is still
            // reachable after an unclean exit.
            NSLog("[AUTOSAVE] Synchronous flush failed for %@: %@",
                  url.lastPathComponent, error.localizedDescription)
        }
    }

    // MARK: - Private

    private func openDocuments() -> [MarkdownDocument] {
        return NSDocumentController.shared.documents.compactMap { $0 as? MarkdownDocument }
    }

    private func effectiveInterval() -> TimeInterval {
        let settings = SettingsStore.shared.current
        // Default 30 seconds; 0 disables.
        return settings.autoSaveInterval ?? 30
    }

    private func autosaveAllDirtyDocuments() {
        let documents = openDocuments()
        // Drop hash baselines for documents that have since closed.
        let live = Set(documents.map(ObjectIdentifier.init))
        lastSavedContentHashes = lastSavedContentHashes.filter { live.contains($0.key) }
        lastSavedVersions = lastSavedVersions.filter { live.contains($0.key) }
        for doc in documents where needsSave(doc) {
            performAutosave(doc)
        }
    }

    private func performAutosave(_ document: MarkdownDocument) {
        // Use NSDocument's save(to:ofType:for:completionHandler:) with
        // .saveOperation so the edited flag clears and the standard
        // save pipeline (file presenter suppression, etc.) is honoured.
        guard let url = document.fileURL, let typeName = document.fileType,
              FileManager.default.fileExists(atPath: url.path) else { return }  // never recreate a deleted file
        guard !document.hasUnseenDiskVersion else { return document.checkDisk() }  // nor overwrite a new version

        document.isAutosaving = true
        document.save(to: url, ofType: typeName, for: .saveOperation) { [weak document] error in
            guard let document = document else { return }
            document.isAutosaving = false
            guard error == nil else { return document.checkDisk() }
            // Record what we just wrote so the next sweep can tell disk and
            // memory apart even when the change counter lies (UX-03). Captured
            // AFTER a successful write, so a failed save correctly leaves the
            // document looking unsaved.
            AutosaveManager.shared.recordSavedState(document)
            // Post notification so status bar can flash "Autosaved".
            NotificationCenter.default.post(name: .documentDidAutosave, object: document)
            // Write a recovery snapshot (piggyback on the save — the
            // recovery file is now up to date with the disk version and
            // can be removed).
            CrashRecoveryManager.shared.removeSnapshot(for: document)
        }
    }
}
