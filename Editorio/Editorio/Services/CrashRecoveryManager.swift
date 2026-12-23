//
//  CrashRecoveryManager.swift
//  Editorio
//
//  Created on 2026-05-20.
//
//  Periodic crash-recovery snapshots written to:
//    ~/Library/Application Support/Editorio/Recovery/
//
//  Snapshots are independent of autosave — they survive crashes because
//  they are written to a separate location from the document's file URL.
//  On clean close/save the snapshot is deleted; on crash the files remain
//  and are detected at next launch.
//

import Cocoa

// MARK: - RecoveryEntry

/// Represents one recovered document snapshot found on disk.
struct RecoveryEntry: Codable {
    /// Absolute path of the original document (nil for untitled).
    let documentURL: String?
    /// Full document text at snapshot time.
    let content: String
    /// ISO8601 timestamp of the snapshot.
    let timestamp: Date
    /// Encoding name (e.g. "utf-8").
    let encoding: String
    /// The UUID used in the filename — needed to delete after restore.
    var recoveryFileID: String?
}

// MARK: - CrashRecoveryManager

/// Manages periodic crash-recovery snapshots for all open documents.
final class CrashRecoveryManager {

    static let shared = CrashRecoveryManager()

    /// Timer for periodic snapshot writes.
    private var timer: Timer?

    /// Maps document identity → recovery file UUID.
    private var documentRecoveryIDs: [ObjectIdentifier: String] = [:]

    /// D-085: documents whose snapshot was removed at close. A closed document
    /// can stay alive (and `isDocumentEdited`) until ARC frees it; the 10 s
    /// timer used to re-snapshot it under a FRESH uuid that nothing deleted, so
    /// a "Don't Save" edit came back as a recovered document (10/15 in the VM).
    /// `writeSnapshot` refuses these (set by `documentDidClose`). Cleared by
    /// `discardAll`.
    private var closedDocuments: Set<ObjectIdentifier> = []
    /// Bumped on every change-count update; an off-main disk compare started
    /// before a newer edit is discarded (review 2e4c07a F1).
    private var editGeneration: [ObjectIdentifier: UInt64] = [:]

    /// Tests only: redirect snapshots to a scratch directory.
    var recoveryDirectoryOverride: URL?

    /// Tests only: whether `id` is currently refused snapshots.
    func isClosed(_ id: ObjectIdentifier) -> Bool { closedDocuments.contains(id) }

    /// Snapshot interval in seconds. Separate from autosave.
    private let snapshotInterval: TimeInterval = 10

    // MARK: - Recovery Directory

    private var recoveryDirectoryURL: URL {
        if let override = recoveryDirectoryOverride {
            try? FileManager.default.createDirectory(at: override, withIntermediateDirectories: true)
            return override
        }
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Editorio", isDirectory: true)
            .appendingPathComponent("Recovery", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support
    }

    // MARK: - Lifecycle

    /// Start the recovery snapshot timer.
    func start() {
        guard timer == nil else { return }
        // Hermetic-test guard (2026-05-21): the perf harness drives
        // 100s of typing/save events; persisting recovery snapshots
        // for those means the next launch always pops the
        // "Recovered Documents Found" alert, blocking automation
        // until a human dismisses it. The harness also already
        // captures full session state via `PerfLogger`; recovery
        // snapshots add no diagnostic value here.
        guard !AppEnvironment.isRunningPerfHarness else {
            #if DEBUG
            NSLog("[RECOVERY] Skipped — perf harness mode (env EDITORIO_PERF_HARNESS=1)")
            #endif
            return
        }
        timer = Timer.scheduledTimer(withTimeInterval: snapshotInterval, repeats: true) { [weak self] _ in
            self?.writeSnapshotsForAllDocuments()
        }
        RunLoop.main.add(timer!, forMode: .common)
    }

    /// Stop the recovery snapshot timer.
    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - Snapshot Write

    /// Write a recovery snapshot for a specific document.
    func writeSnapshot(for document: MarkdownDocument) {
        let id = ObjectIdentifier(document)
        guard !closedDocuments.contains(id) else { return }  // D-085
        let uuid = documentRecoveryIDs[id] ?? UUID().uuidString
        documentRecoveryIDs[id] = uuid

        let entry = RecoveryEntry(
            documentURL: document.fileURL?.absoluteString,
            content: document.markdownContent,
            timestamp: Date(),
            encoding: "utf-8"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = .prettyPrinted

        guard let data = try? encoder.encode(entry) else { return }

        let fileURL = recoveryDirectoryURL.appendingPathComponent("recovery-\(uuid).json")
        try? data.write(to: fileURL, options: .atomic)
    }

    /// Remove the recovery snapshot for a document (on successful save/close).
    func removeSnapshot(for document: MarkdownDocument) {
        removeSnapshot(forID: ObjectIdentifier(document))
    }

    private func removeSnapshot(forID id: ObjectIdentifier) {
        guard let uuid = documentRecoveryIDs.removeValue(forKey: id) else { return }
        let fileURL = recoveryDirectoryURL.appendingPathComponent("recovery-\(uuid).json")
        try? FileManager.default.removeItem(at: fileURL)
    }

    /// The document is going away (its `close()` ran): drop its snapshot AND
    /// refuse any later one. Distinct from `removeSnapshot`, which also runs
    /// after a successful save of a document that stays open (D-085).
    func documentDidClose(_ document: MarkdownDocument) {
        closedDocuments.insert(ObjectIdentifier(document))
        removeSnapshot(for: document)
    }

    /// The document object is being freed (`MarkdownDocument.deinit`). Its
    /// address may be REUSED by the next document allocated, so its identity
    /// must leave `closedDocuments` now — otherwise a brand-new dirty document
    /// at the same address would be silently refused crash-recovery snapshots.
    /// `deinit` can run off the main thread (see its crash-fix note); this
    /// state is main-thread only, so hop when needed. Takes the identity, not
    /// the object: nothing may touch the dying instance after this returns.
    func documentDidDeallocate(_ id: ObjectIdentifier) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { self.documentDidDeallocate(id) }
            return
        }
        removeSnapshot(forID: id)
        closedDocuments.remove(id)
    }

    // MARK: - Launch Recovery Check

    /// Check the recovery directory for any leftover snapshot files.
    /// Returns an array of entries if found, empty array otherwise.
    func checkForRecoveries() -> [RecoveryEntry] {
        let dirURL = recoveryDirectoryURL
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        var entries: [RecoveryEntry] = []
        for file in files where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("recovery-") {
            guard let data = try? Data(contentsOf: file),
                  var entry = try? decoder.decode(RecoveryEntry.self, from: data) else {
                continue
            }
            // Extract UUID from filename for later deletion.
            let filename = file.deletingPathExtension().lastPathComponent
            let uuid = String(filename.dropFirst("recovery-".count))
            entry.recoveryFileID = uuid
            entries.append(entry)
        }

        return entries.sorted { $0.timestamp > $1.timestamp }
    }

    /// Restore all recovered entries as new untitled documents, the first one in front:
    /// behind an empty Untitled the text looks lost.
    func restoreAll(_ entries: [RecoveryEntry], in workspace: WorkspaceController? = CrashRecoveryManager.keyWorkspace) {
        var restored: [MarkdownDocument] = []
        for entry in entries {
            if let doc = restoreEntry(entry, in: workspace, activate: restored.isEmpty) { restored.append(doc) }
        }
        // Delete all recovery files after restoration. The text is not on disk yet: a crash
        // before the next tick of the timer must not lose it.
        discardAll()
        restored.forEach(writeSnapshot)
    }

    private static var keyWorkspace: WorkspaceController? {
        (NSApp.keyWindow?.windowController as? DocumentWindowController)?.workspace
    }

    func tickForTesting() { writeSnapshotsForAllDocuments() }

    /// Discard all recovery files without restoring.
    func discardAll() {
        let dirURL = recoveryDirectoryURL
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: dirURL,
            includingPropertiesForKeys: nil,
            options: [.skipsHiddenFiles]
        ) else { return }

        for file in files where file.pathExtension == "json" && file.lastPathComponent.hasPrefix("recovery-") {
            try? FileManager.default.removeItem(at: file)
        }
        documentRecoveryIDs.removeAll()
        closedDocuments.removeAll()
        editGeneration.removeAll()
    }

    // MARK: - Private

    private func writeSnapshotsForAllDocuments() {
        let documents = NSDocumentController.shared.documents.compactMap { $0 as? MarkdownDocument }
        for doc in documents {
            // Only snapshot documents that have content worth saving.
            guard !doc.markdownContent.isEmpty else { continue }
            // A guide has text and no file, but nobody wrote in it.
            guard doc.fileURL != nil || doc.isDocumentEdited else { removeSnapshot(for: doc); continue }
            // Only snapshot a document whose text is not on disk: untitled with
            // content, or a saved one that differs from its file. Keyed on the
            // CONTENT, not the change counter (N6r: ⌘Z back to the saved text
            // left the counter dirty, so a disk-equal snapshot was rewritten and a
            // crash offered — and Restore reopened — the undone edit).
            guard doc.isDocumentEdited else {  // clean and saved
                // D-UK: "clean" after an undo past an autosave is NOT on disk.
                guard AutosaveManager.shared.needsSave(doc) else { removeSnapshot(for: doc); continue }
                if AutosaveManager.shared.isEnabled { AutosaveManager.shared.autosaveNow(doc) } else { writeSnapshot(for: doc) }
                continue
            }
            if doc.fileURL != nil, AutosaveManager.shared.matchesSavedContent(doc) {
                verifyOnDisk(doc) { [weak self, weak doc] onDisk in
                    guard let self = self, let doc = doc else { return }
                    onDisk ? self.removeSnapshot(for: doc) : self.writeSnapshot(for: doc)
                }
                continue
            }
            writeSnapshot(for: doc)
        }
    }

    /// N6/N6r (RC sweeps 44333c9 4/4, 2802cea 7/7): type, ⌘Z back to the saved
    /// text, crash within ~15 s → "Recovered Documents Found" for a document
    /// with nothing unsaved, and Restore reopened the UNDONE edit. Called on
    /// every change-count update (each edit, each undo): text on disk → no snapshot.
    func documentEditedStateDidChange(_ document: MarkdownDocument) {
        editGeneration[ObjectIdentifier(document), default: 0] &+= 1  // invalidates in-flight compares
        guard document.fileURL != nil else { return }
        guard document.isDocumentEdited else {
            if AutosaveManager.shared.needsSave(document) { return AutosaveManager.shared.scheduleUndoFlush(document) }  // D-UK
            AutosaveManager.shared.releaseTerminationHold(document)  // D-437-2: text is on disk
            return removeSnapshot(for: document)
        }
        guard AutosaveManager.shared.matchesSavedContent(document) else { return }
        verifyOnDisk(document) { [weak self, weak document] onDisk in
            if onDisk, let document = document { self?.removeSnapshot(for: document) }
        }
    }

    /// Exact and conservative: is the document's text its file's text? The
    /// sampled `NSString.hash` is only the pre-filter — CFStringHash reads 96
    /// UTF-16 units of a long string plus its length, so a same-length
    /// mid-document edit (a checkbox toggle, a same-length replace) hashed EQUAL
    /// and lost its crash protection (review 7b3a778 F1, HIGH). Only the rare
    /// hash-equal-while-edited case pays: an immutable copy on main (a memcpy),
    /// then the file read and full compare off-main. Any doubt (unreadable,
    /// non-UTF-8, normalised line endings) → false, i.e. keep the snapshot.
    private func verifyOnDisk(_ document: MarkdownDocument, completion: @escaping (Bool) -> Void) {
        // Review 2e4c07a: bounded (the mmap tier's backing can be 300 MB — never
        // memcpy that on main), and an answer is dropped if ANY change-count
        // update happened since the copy (a newer edit's snapshot must survive).
        guard let url = document.fileURL, document.markdownContentBacking.length <= 50_000_000,
              let text = document.markdownContentBacking.copy() as? NSString else { return completion(false) }
        let id = ObjectIdentifier(document), generation = editGeneration[id, default: 0]
        DispatchQueue.global(qos: .utility).async {
            let disk = (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap { String(data: $0, encoding: .utf8) }
            let same = disk.map { text.isEqual(to: $0) } ?? false
            DispatchQueue.main.async { [weak self] in
                guard self?.editGeneration[id, default: 0] == generation else { return }
                completion(same)
            }
        }
    }

    private func restoreEntry(_ entry: RecoveryEntry, in workspace: WorkspaceController?, activate: Bool) -> MarkdownDocument? {
        let typeName = NSDocumentController.shared.defaultType ?? MarkdownDocument.plainTextTypeName

        guard let doc = try? MarkdownDocument(type: typeName) else { return nil }
        doc.suppressWindowCreation = true
        doc.applyReplaceAll(entry.content)
        doc.updateChangeCount(.changeDone)  // the text is in no file yet
        NSDocumentController.shared.addDocument(doc)

        // If the original file still exists, add context to the display name.
        if let urlString = entry.documentURL,
           let url = URL(string: urlString),
           FileManager.default.fileExists(atPath: url.path) {
            doc.displayName = "Recovered: \(url.lastPathComponent)"
        } else {
            let formatter = DateFormatter()
            formatter.dateStyle = .short
            formatter.timeStyle = .short
            doc.displayName = "Recovered (\(formatter.string(from: entry.timestamp)))"
        }

        // Open in the key window's workspace if available.
        if let workspace {
            workspace.open(doc, activate: activate)
        } else {
            doc.suppressWindowCreation = false
            doc.makeWindowControllers()
            doc.showWindows()
        }
        return doc
    }
}
