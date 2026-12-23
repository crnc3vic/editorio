//
//  CrashRecoveryManagerTests.swift
//  EditorioTests
//
//  D-085 (2026-09-29): a document the user discarded with "Don't Save" came
//  back as a "Recovered Document" on the next launch (10/15 in the VM). The
//  snapshot was only removed in `MarkdownDocument.deinit`; between `close()`
//  and ARC freeing the (still dirty) document, the 10 s snapshot timer
//  re-snapshotted it under a fresh uuid nothing ever deleted.
//
//  D-086 (same day): an edit undone inside the autosave window stayed on disk
//  after SIGTERM, because SIGTERM ran no quit hook. The app now routes SIGTERM
//  through `NSApp.terminate`; the flush it reaches is pinned here.
//

@testable import Editorio
import XCTest

final class CrashRecoveryManagerTests: XCTestCase {
    private var scratch: URL!
    private var docs: [MarkdownDocument] = []

    override func setUp() {
        super.setUp()
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("recovery-tests-\(UUID().uuidString)", isDirectory: true)
        CrashRecoveryManager.shared.recoveryDirectoryOverride = scratch
        CrashRecoveryManager.shared.discardAll()
    }

    override func tearDown() {
        // Close first (a pending undo flush then refuses the document), then drain
        // the 1 s undo-flush debounce and any in-flight async save so neither
        // lands in the next suite. (An order-dependent LargeFileStatusBarLineTests
        // failure followed this suite without the drain; its exact mechanism is
        // otherwise unexplained.)
        for doc in docs { NSDocumentController.shared.removeDocument(doc) }
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))
        docs = []
        CrashRecoveryManager.shared.discardAll()
        CrashRecoveryManager.shared.recoveryDirectoryOverride = nil
        try? FileManager.default.removeItem(at: scratch)
        super.tearDown()
    }

    private func dirtyDoc(_ text: String = "discard me") -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(doc)
        doc.applyReplaceAll(text)
        doc.updateChangeCount(.changeDone)
        docs.append(doc)
        return doc
    }

    private func snapshotCount() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: scratch.path)) ?? []
        return files.filter { $0.hasPrefix("recovery-") && $0.hasSuffix(".json") }.count
    }

    /// N6: an edit undone back to the saved text must not leave a snapshot
    /// behind (a crash then offered "Recovered Documents Found" for a clean
    /// document, with the UNDONE text inside).
    func test_undoBackToSaved_removesTheSnapshot() throws {
        let url = scratch.appendingPathComponent("saved.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "saved text".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        doc.applyReplaceAll("saved textK")
        doc.updateChangeCount(.changeDone)
        CrashRecoveryManager.shared.writeSnapshot(for: doc)
        XCTAssertEqual(snapshotCount(), 1, "precondition: the dirty edit was snapshotted")

        doc.applyReplaceAll("saved text")
        doc.updateChangeCount(.changeUndone)
        XCTAssertFalse(doc.isDocumentEdited, "precondition: back to the saved state")
        XCTAssertEqual(snapshotCount(), 0, "N6: a clean saved document keeps no recovery snapshot")
    }

    /// N6r (final sweep 2802cea, 7/7): this editor's ⌘Z is itself an edit
    /// (`.changeDone`), so the document stays "edited" at the saved text. The
    /// snapshot must follow the CONTENT: neither the change hook nor the timer
    /// tick may keep or write one while the text equals the file.
    func test_undoAsAnEdit_backToSavedText_keepsNoSnapshot() throws {
        let url = scratch.appendingPathComponent("saved2.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "saved text".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        doc.applyReplaceAll("saved textK")
        doc.updateChangeCount(.changeDone)
        CrashRecoveryManager.shared.writeSnapshot(for: doc)
        XCTAssertEqual(snapshotCount(), 1, "precondition: the dirty edit was snapshotted")

        doc.applyReplaceAll("saved text")
        doc.updateChangeCount(.changeDone)  // ⌘Z in the EditorTextView/NSTextView funnel
        XCTAssertTrue(doc.isDocumentEdited, "precondition: the counter still says edited")
        XCTAssertTrue(waitFor { self.snapshotCount() == 0 }, "N6r: the snapshot of the undone edit must go")
        CrashRecoveryManager.shared.tickForTesting()
        pumpMain(0.3)
        XCTAssertEqual(snapshotCount(), 0, "N6r: the timer must not rewrite a disk-equal snapshot")

        doc.applyReplaceAll("saved textJ")
        doc.updateChangeCount(.changeDone)
        CrashRecoveryManager.shared.tickForTesting()
        XCTAssertEqual(snapshotCount(), 1, "a real divergence is still protected")
    }

    /// Review 7b3a778 F1 (HIGH): CFStringHash samples long strings, so a
    /// same-length edit in the middle of a long document hashes EQUAL to the
    /// saved text. That must never cost the snapshot.
    func test_sameLengthMidDocumentEdit_keepsItsSnapshot() throws {
        let url = scratch.appendingPathComponent("long.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let saved = (1...2_000).map { "- [ ] task \($0)" }.joined(separator: "\n")
        try saved.write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        let edited = saved.replacingOccurrences(of: "- [ ] task 1000\n", with: "- [x] task 1000\n")
        XCTAssertEqual((edited as NSString).length, (saved as NSString).length, "precondition: same length")
        XCTAssertEqual((edited as NSString).hash, (saved as NSString).hash, "precondition: the sampled hash collides")
        doc.applyReplaceAll(edited)
        doc.updateChangeCount(.changeDone)
        CrashRecoveryManager.shared.writeSnapshot(for: doc)
        pumpMain(0.3)
        XCTAssertEqual(snapshotCount(), 1, "F1: the hook must not drop a divergent document's snapshot")
        CrashRecoveryManager.shared.tickForTesting()
        pumpMain(0.3)
        XCTAssertEqual(snapshotCount(), 1, "F1: the tick must keep (rewrite) it")
    }

    /// Review 2e4c07a F1: a disk compare that started at the saved text must
    /// not delete the snapshot of an edit typed while it was in flight.
    func test_staleDiskCompare_cannotDeleteANewerEditsSnapshot() throws {
        let url = scratch.appendingPathComponent("race.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "saved text".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: "Markdown Document")
        doc.fileURL = url
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        doc.applyReplaceAll("saved textK")
        doc.updateChangeCount(.changeDone)
        doc.applyReplaceAll("saved text")
        doc.updateChangeCount(.changeDone)       // hash-equal → compare dispatched off-main
        doc.applyReplaceAll("saved textJ")       // the user types before it lands
        doc.updateChangeCount(.changeDone)
        CrashRecoveryManager.shared.writeSnapshot(for: doc)  // the tick protects J
        pumpMain(0.5)                             // the stale "equal" answer arrives
        XCTAssertEqual(snapshotCount(), 1, "a stale compare must not delete J's snapshot")
    }

    private func pumpMain(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    private func waitFor(_ timeout: TimeInterval = 2, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !condition() { pumpMain(0.02) }
        return condition()
    }

    func test_close_removesSnapshot_andALateTimerTickCannotRecreateIt() {
        let doc = dirtyDoc()
        CrashRecoveryManager.shared.writeSnapshot(for: doc)
        XCTAssertEqual(snapshotCount(), 1, "precondition: snapshot on disk")

        doc.close()  // what "Don't Save" does
        XCTAssertEqual(snapshotCount(), 0, "D-085: close() must remove the snapshot, not deinit")

        // The timer firing again while the closed document is still alive:
        XCTAssertTrue(doc.isDocumentEdited, "precondition: a Don't-Save'd doc is still dirty")
        CrashRecoveryManager.shared.writeSnapshot(for: doc)
        XCTAssertEqual(snapshotCount(), 0, "D-085: a closed document must never be re-snapshotted")
    }

    /// After a crash the restored text stood behind an empty Untitled, and had no
    /// recovery file until the next tick of the timer.
    func test_restore_showsTheFirstText_andKeepsItSafe() throws {
        let workspace = WorkspaceController()
        workspace.open(MarkdownDocument())
        let entries = ["first", "second"].map {
            RecoveryEntry(documentURL: nil, content: $0, timestamp: Date(), encoding: "utf-8", recoveryFileID: nil)
        }
        CrashRecoveryManager.shared.restoreAll(entries, in: workspace)
        docs += workspace.documents
        XCTAssertEqual(workspace.documents.map(\.markdownContent), ["", "first", "second"])
        XCTAssertEqual(workspace.activeDocument?.markdownContent, "first")
        workspace.documents.dropFirst().forEach(NSDocumentController.shared.addDocument)
        CrashRecoveryManager.shared.tickForTesting()
        XCTAssertEqual(snapshotCount(), 2, "a second crash must not lose the text")
    }

    func test_openDocument_stillSnapshots_andDiscardAllResetsTheClosedSet() {
        let closed = dirtyDoc()
        closed.close()
        CrashRecoveryManager.shared.discardAll()

        let open = dirtyDoc("keep me safe")
        CrashRecoveryManager.shared.writeSnapshot(for: open)
        XCTAssertEqual(snapshotCount(), 1, "an OPEN dirty document must still be protected")
    }

    /// D-085 review: a closed document's identity must be released when the
    /// object is freed — the next document allocated at the same address must
    /// NOT inherit the "closed, refuse snapshots" mark (it would silently lose
    /// crash protection).
    func test_deallocatedDocument_releasesItsIdentity_forAddressReuse() {
        var doc: MarkdownDocument? = MarkdownDocument()
        doc!.suppressWindowCreation = true
        doc!.applyReplaceAll("x")
        doc!.updateChangeCount(.changeDone)
        doc!.close()
        let id = ObjectIdentifier(doc!)
        doc = nil  // deinit → documentDidDeallocate
        XCTAssertFalse(CrashRecoveryManager.shared.isClosed(id),
                       "D-085: a freed document's identity must leave closedDocuments")
    }

    /// D-086: the flush SIGTERM now reaches (via `NSApp.terminate` →
    /// `applicationShouldTerminate`/`applicationWillTerminate`) writes an
    /// undone edit back even though the document reads clean.
    func test_flushAllPendingSaves_writesUndoneEditBackToDisk() throws {
        let url = scratch.appendingPathComponent("undo.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        doc.fileURL = url
        doc.fileType = MarkdownDocument.markdownTypeName
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)

        doc.applyReplaceAll("originalZZ")  // autosave wrote this…
        try doc.write(to: url, ofType: MarkdownDocument.markdownTypeName)
        AutosaveManager.shared.recordSavedState(doc)
        doc.applyReplaceAll("original")    // …then ⌘Z brought the counter back to zero
        doc.updateChangeCount(.changeCleared)
        XCTAssertFalse(doc.isDocumentEdited, "precondition: the undone doc reads clean")

        AutosaveManager.shared.flushAllPendingSaves()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original",
                       "D-086: the undone content must reach disk on the quit path")
    }

    /// D-UK (RC sweep 0918c8d, HIGH, 5.7 identical): type → autosave → ⌘Z left the
    /// undone text on disk until the next 30 s tick; a crash in that window kept it.
    /// Going clean while differing from disk now flushes promptly (~1 s).
    func test_undoPastAnAutosave_reachesDiskPromptly() throws {
        guard AutosaveManager.shared.isEnabled else { throw XCTSkip("autosave disabled in this environment") }
        let url = scratch.appendingPathComponent("uk.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        doc.fileURL = url
        doc.fileType = MarkdownDocument.markdownTypeName
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        doc.applyReplaceAll("originalQQ")                       // typed…
        try doc.write(to: url, ofType: MarkdownDocument.markdownTypeName)
        AutosaveManager.shared.recordSavedState(doc)            // …autosaved…
        doc.applyReplaceAll("original")
        doc.updateChangeCount(.changeCleared)                   // …⌘Z back to clean
        XCTAssertTrue(waitFor(4) { (try? String(contentsOf: url, encoding: .utf8)) == "original" },
                      "D-UK: the undone state must reach disk within seconds, not at the next 30 s tick")
    }

    /// Review 52caa6c F1: a document closed after going clean-but-differs (the
    /// "File Deleted → Close" path) must never be written by the pending flush.
    func test_pendingUndoFlush_neverWritesAClosedDocument() throws {
        guard AutosaveManager.shared.isEnabled else { throw XCTSkip("autosave disabled in this environment") }
        let url = scratch.appendingPathComponent("gone.md")
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        try "original".write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        doc.fileURL = url
        doc.fileType = MarkdownDocument.markdownTypeName
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        doc.applyReplaceAll("originalQQ")
        doc.updateChangeCount(.changeCleared)    // clean while differing → flush scheduled
        try FileManager.default.removeItem(at: url)  // the user deleted the file…
        doc.close()                              // …and chose Close
        pumpMain(2.0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path),
                       "a closed document's pending flush must not recreate the deleted file")
    }
}
