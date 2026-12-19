//
//  SuddenTerminationGuardTests.swift
//  EditorioTests
//
//  D-437-2: with `NSSupportsSuddenTermination` and only clean documents, ⌘Q
//  exits with no quit hook, so an edit undone past an autosave (clean change
//  counter, text differs from disk) stayed on disk as the TYPED text. While
//  such text exists the app must opt out of sudden termination, and opt back
//  in once the text is on disk or the document is closed.
//

@testable import Editorio
import XCTest

final class SuddenTerminationGuardTests: XCTestCase {
    private var calls: [Bool] = []
    private var sut: SuddenTerminationGuard!
    private var savedGuard: SuddenTerminationGuard!
    private var scratch: URL!
    private var docs: [MarkdownDocument] = []

    override func setUp() {
        super.setUp()
        calls = []
        sut = SuddenTerminationGuard(setDisabled: { [unowned self] in self.calls.append($0) })
        savedGuard = AutosaveManager.shared.terminationGuard
        AutosaveManager.shared.terminationGuard = sut
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("sudden-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
    }

    override func tearDown() {
        for doc in docs { NSDocumentController.shared.removeDocument(doc) }
        RunLoop.main.run(until: Date().addingTimeInterval(1.3))  // drain the 1 s undo-flush debounce
        docs = []
        AutosaveManager.shared.terminationGuard = savedGuard
        try? FileManager.default.removeItem(at: scratch)
        super.tearDown()
    }

    // MARK: - Guard

    func test_holds_areBalanced_oneProcessCallPerTransition() {
        sut.hold("a")
        sut.hold("a")
        sut.hold("b")
        XCTAssertEqual(calls, [true], "the first key opts out once; repeats and more keys add nothing")
        sut.release("a")
        XCTAssertEqual(calls, [true], "another key still holds")
        sut.release("unknown")
        sut.release("b")
        sut.release("b")
        XCTAssertEqual(calls, [true, false], "the last key opts back in exactly once")
        XCTAssertFalse(sut.isHolding)
    }

    // MARK: - AutosaveManager wiring

    private func openDoc(_ text: String) throws -> (MarkdownDocument, URL) {
        let url = scratch.appendingPathComponent("\(UUID().uuidString).md")
        try text.write(to: url, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        doc.fileURL = url
        doc.fileType = MarkdownDocument.markdownTypeName
        NSDocumentController.shared.addDocument(doc)
        docs.append(doc)
        return (doc, url)
    }

    /// The repro state: typed → autosaved → ⌘Z back to clean. Only the quit
    /// flush writes this, so ⌘Q must not exit suddenly.
    private func undoPastAutosave(_ doc: MarkdownDocument, url: URL) throws {
        doc.applyReplaceAll("originalZZ")
        try "originalZZ".write(to: url, atomically: true, encoding: .utf8)
        AutosaveManager.shared.recordSavedState(doc)
        doc.applyReplaceAll("original")
        doc.updateChangeCount(.changeCleared)
    }

    func test_openCleanDocument_holdsNothing() throws {
        let (doc, _) = try openDoc("original")
        XCTAssertFalse(doc.isDocumentEdited)
        XCTAssertFalse(sut.isHolding, "a clean document on disk keeps the fast ⌘Q")
        XCTAssertEqual(calls, [])
    }

    func test_undoPastAutosave_holds_untilTheFlushWrites() throws {
        let (doc, url) = try openDoc("original")
        try undoPastAutosave(doc, url: url)
        XCTAssertTrue(sut.isHeld(ObjectIdentifier(doc)),
                      "D-437-2: clean-but-differs text must keep the quit hook alive")
        AutosaveManager.shared.flushAllPendingSaves()
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original")
        XCTAssertFalse(sut.isHolding, "once the text is on disk the fast exit returns")
        XCTAssertEqual(calls, [true, false])
    }

    func test_undoPastAutosave_closeReleasesTheHold() throws {
        let (doc, url) = try openDoc("original")
        try undoPastAutosave(doc, url: url)
        XCTAssertTrue(sut.isHolding)
        doc.close()
        XCTAssertFalse(sut.isHolding, "a closed document leaves nothing for quit to write")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "original", "close flushed it (UX-03)")
    }

    func test_backToDiskText_releasesTheHold() throws {
        let (doc, url) = try openDoc("original")
        try undoPastAutosave(doc, url: url)
        XCTAssertTrue(sut.isHolding)
        doc.applyReplaceAll("originalZZ")      // redo: memory equals disk again
        doc.updateChangeCount(.changeCleared)
        XCTAssertFalse(sut.isHolding, "text equal to disk needs no quit hook")
    }
}
