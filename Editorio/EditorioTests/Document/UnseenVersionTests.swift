//
//  UnseenVersionTests.swift
//  EditorioTests
//
//  A second version of the file in the worst moment: the paths of verification/unseen-version
//  on the real code. A test for each guard, and it fails without that guard.
//

@testable import Editorio
import XCTest

final class UnseenVersionTests: DiskTestCase {
    /// `text` arrives right after the next read of the file.
    private func writeAfterTheNextRead(_ text: String) {
        DiskConflict.read = { [read] url in
            DiskConflict.read = read
            defer { try? Data(text.utf8).write(to: url, options: .atomic) }
            return try read(url)
        }
    }

    func test_versionDuringAReload_isNotOverwritten() throws {
        let (document, url) = try open("one\n")
        writeAfterTheNextRead("three, longer\n")
        try Data("two\n".utf8).write(to: url, options: .atomic)
        document.checkDisk()
        XCTAssertEqual(document.markdownContent, "two\n")
        XCTAssertTrue(document.hasUnseenDiskVersion)
        type("mine ")
        AutosaveManager.shared.autosaveNow(document)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "three, longer\n")
        XCTAssertEqual(asked, 1)
    }

    func test_versionDuringOpening_isNotOverwritten() throws {
        let url = folder.appendingPathComponent("a.md")
        try Data("one\n".utf8).write(to: url)
        let document = MarkdownDocument()
        try document.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        try Data("two, longer\n".utf8).write(to: url, options: .atomic)
        document.fileURL = url
        XCTAssertTrue(document.hasUnseenDiskVersion)
        document.close()
    }

    func test_versionDuringTheQuestion_getsItsOwnQuestion() throws {
        for useDisk in [false, true] {
            let (document, url) = try open("disk\n", name: "\(useDisk).md")
            type("mine ")
            asked = 0
            DiskConflict.ask = { [unowned self] _, _, reply in
                asked += 1
                if asked == 1 { try? Data("theirs, again\n".utf8).write(to: url, options: .atomic) }
                reply(useDisk)
            }
            try Data("theirs\n".utf8).write(to: url, options: .atomic)
            document.checkDisk()
            XCTAssertEqual(asked, 2)
            XCTAssertEqual(document.markdownContent, useDisk ? "theirs, again\n" : "mine disk\n")
            XCTAssertFalse(document.hasUnseenDiskVersion)
        }
    }

    func test_versionWhileAutosaveWaits_isNotOverwritten() throws {
        let (document, url) = try open("disk\n")
        type("mine ")
        document.isAutosaving = true
        defer { document.isAutosaving = false }
        try Data("theirs\n".utf8).write(to: url, options: .atomic)
        XCTAssertThrowsError(try document.writeSafely(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation))
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "theirs\n")
        try FileManager.default.removeItem(at: url)
        XCTAssertThrowsError(try document.writeSafely(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation))
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func test_versionThatCannotBeShown_isNotOverwritten() throws {
        let (document, url) = try open("text\n")
        let binary = Data([0x89, 0x50, 0x4E, 0x47, 0, 0, 0, 1, 2, 3, 0, 0])
        try binary.write(to: url, options: .atomic)
        document.checkDisk()
        type("mine ")
        AutosaveManager.shared.autosaveNow(document)
        AutosaveManager.shared.flushAllPendingSaves()
        pump(0.3)
        XCTAssertEqual(try Data(contentsOf: url), binary)
        XCTAssertEqual(document.markdownContent, "mine text\n")
        try Data("text again\n".utf8).write(to: url, options: .atomic)
        wait("the question") { self.asked >= 1 }
    }

    // MARK: A change that the quick hash of a long text does not see

    private var longText: String {
        String(repeating: "word and more words here\n", count: 40) + "- [ ] task\n" + String(repeating: "tail text of the file\n", count: 200)
    }

    private func tick(_ document: MarkdownDocument) throws {
        let box = (document.markdownContent as NSString).range(of: "[ ]")
        let source = try XCTUnwrap(controller.contentContainer?.sourceViewController)
        XCTAssertTrue(source.replaceAsUser(NSRange(location: box.location + 1, length: 1), with: "x"))
    }

    func test_aTickedBox_isTextOfYourOwn_whenTheFileGoesAndComesBack() throws {
        let (document, url) = try open(longText)
        try tick(document)
        try FileManager.default.removeItem(at: url)
        wait("missing") { document.isMissingOnDisk }
        try Data(("other version\n" + longText).utf8).write(to: url)
        wait("the question") { self.asked == 1 }
        XCTAssertTrue(document.markdownContent.contains("[x] task"))
    }

    func test_aTickedBox_takenBack_reachesTheDisk() throws {
        let (document, url) = try open(longText)
        try tick(document)
        AutosaveManager.shared.autosaveNow(document)
        wait("saved") { (try? String(contentsOf: url, encoding: .utf8))?.contains("[x] task") == true }
        document.undoManager?.undo()
        XCTAssertTrue(AutosaveManager.shared.needsSave(document))
        AutosaveManager.shared.flushAllPendingSaves()
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("[ ] task"))
        XCTAssertFalse(AutosaveManager.shared.needsSave(document))
    }

    func test_typedAndTakenBack_isNothingToSave() throws {
        let (document, url) = try open(longText)
        let before = DiskStamp(of: url)
        try tick(document)
        document.undoManager?.undo()
        document.updateChangeCount(.changeCleared)
        XCTAssertFalse(AutosaveManager.shared.needsSave(document))
        AutosaveManager.shared.flushAllPendingSaves()
        XCTAssertEqual(DiskStamp(of: url), before, "the file is not written again")
    }
}
