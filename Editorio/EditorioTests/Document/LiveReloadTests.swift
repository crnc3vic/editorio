//
//  LiveReloadTests.swift
//  EditorioTests
//
//  Another program writes the file. Real files, real windows, no waiting for a person.
//

@testable import Editorio
import XCTest

final class LiveReloadTests: XCTestCase {
    private var folder: URL!
    private var controller: DocumentWindowController!
    private var asked = 0
    private var answer: Bool?
    private let present = DiskConflict.ask
    private let read = DiskConflict.read

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        controller = DocumentWindowController()
        asked = 0
        DiskConflict.ask = { [unowned self] _, _, reply in
            asked += 1
            if let answer { reply(answer) }
        }
    }

    override func tearDown() {
        DiskConflict.ask = present
        DiskConflict.read = read
        for document in controller.workspace.documents { NSDocumentController.shared.removeDocument(document) }
        controller.window?.orderOut(nil)
        controller.close()
        controller = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func open(_ text: String, name: String = "a.md") throws -> (MarkdownDocument, URL) {
        let url = folder.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        let document = try MarkdownDocument(contentsOf: url, ofType: MarkdownDocument.markdownTypeName)
        document.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(document)
        controller.workspace.open(document)
        pump(0.05)
        return (document, url)
    }

    private func pump(_ seconds: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

    private func wait(_ what: String, _ condition: () -> Bool, line: UInt = #line) {
        let end = Date().addingTimeInterval(6)
        while !condition(), Date() < end { pump(0.02) }
        XCTAssertTrue(condition(), what, line: line)
    }

    private var editor: NSTextView { controller.contentContainer!.sourceViewController!.editableTextView()! }

    private func writeInPlace(_ text: String, _ url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    // MARK: The three ways to write a file

    func test_inPlace_replaced_andAppended() throws {
        let (document, url) = try open("one\n")
        try writeInPlace("two two\n", url)
        wait("in place") { document.markdownContent == "two two\n" }
        try Data("three\n".utf8).write(to: url, options: .atomic)
        wait("a new file over the old one") { document.markdownContent == "three\n" }
        try Data("four\n".utf8).write(to: url, options: .atomic)
        wait("and again") { document.markdownContent == "four\n" }
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data("more\n".utf8))
        try handle.close()
        wait("appended") { document.markdownContent == "four\nmore\n" }
        XCTAssertEqual(editor.string, "four\nmore\n")
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertEqual(asked, 0)
    }

    func test_preview_showsTheNewVersion() throws {
        let (document, url) = try open("# Old\n")
        try writeInPlace("# New title\n", url)
        wait("the preview") { document.renderedContent?.string.contains("New title") == true }
    }

    func test_caretUndoAndSelection_survive() throws {
        let (document, url) = try open("first\nsecond\nthird\n")
        editor.setSelectedRange(NSRange(location: 14, length: 3))
        try writeInPlace("zero\nfirst\nsecond\nthird\n", url)
        wait("the reload") { document.markdownContent.hasPrefix("zero") }
        XCTAssertEqual((editor.string as NSString).substring(with: editor.selectedRange()), "hir")
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "first\nsecond\nthird\n")
        XCTAssertTrue(document.isDocumentEdited)
    }

    func test_aTabInTheBackground_reloads() throws {
        let (first, url) = try open("one\n")
        _ = try open("other\n", name: "b.md")
        try writeInPlace("two\n", url)
        wait("the background tab") { first.markdownContent == "two\n" }
        controller.workspace.activate(at: controller.workspace.documents.firstIndex { $0 === first }!)
        pump(0.05)
        XCTAssertEqual(editor.string, "two\n")
        XCTAssertFalse(first.undoManager?.canUndo ?? true)
    }

    func test_codeFile_reloads() throws {
        let (document, url) = try open("let a = 1\n", name: "a.swift")
        try writeInPlace("let a = 2\n", url)
        wait("code") { document.markdownContent == "let a = 2\n" && self.editor.string == "let a = 2\n" }
    }

    // MARK: Size tiers

    func test_largeFile_showsAndSavesTheNewVersion() throws {
        let line = "a line of text\n"
        let (document, url) = try open(String(repeating: line, count: 12_000))
        let new = "NEW\n" + String(repeating: line, count: 12_000)
        try writeInPlace(new, url)
        wait("large") { document.markdownContent == new }
        XCTAssertEqual(editor.string, new)
        XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownTypeName), Data(new.utf8))
    }

    func test_largeFileInABackgroundTab_showsTheNewVersion() throws {
        let line = "a line of text\n"
        let (document, url) = try open(String(repeating: line, count: 12_000))
        _ = try open("small\n", name: "b.md")
        let new = "NEW\n" + String(repeating: line, count: 12_000)
        try writeInPlace(new, url)
        wait("large") { document.markdownContent == new }
        controller.workspace.activate(at: controller.workspace.documents.firstIndex { $0 === document }!)
        pump(0.1)
        XCTAssertEqual(editor.string, new)
        XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownTypeName), Data(new.utf8))
    }

    func test_smallToLargeAndBack() throws {
        let (document, url) = try open("small\n")
        let large = String(repeating: "0123456789\n", count: 20_000)
        try writeInPlace(large, url)
        wait("grown") { document.markdownContent == large }
        pump(0.1)
        XCTAssertEqual(editor.string, large)
        try writeInPlace("small again\n", url)
        wait("shrunk") { document.markdownContent == "small again\n" }
        pump(0.1)
        XCTAssertEqual(editor.string, "small again\n")
        XCTAssertEqual(try document.data(ofType: MarkdownDocument.markdownTypeName), Data("small again\n".utf8))
        XCTAssertFalse(document.isDocumentEdited)
    }

    func test_emptyEncodingAndLineEndings() throws {
        let (document, url) = try open("a\nb\n")
        try writeInPlace("", url)
        wait("empty") { document.markdownContent.isEmpty }
        try writeInPlace("a\r\nb\r\n", url)
        wait("CRLF") { document.lineEnding == .crlf }
        try Data([0xFF, 0xFE, 0x61, 0x00, 0x62, 0x00]).write(to: url)
        wait("UTF-16") { document.markdownContent == "ab" }
        XCTAssertFalse(document.isDocumentEdited)
    }

    func test_aFileThatBecomesBinary_keepsTheText() throws {
        let (document, url) = try open("text\n")
        try Data([0, 1, 2, 3, 0, 0, 0, 255, 0, 9]).write(to: url)
        wait("the refusal") { document.isDocumentEdited }
        XCTAssertEqual(document.markdownContent, "text\n")
    }

    // MARK: The person's own text

    private func type(_ text: String) { editor.insertText(text, replacementRange: NSRange(location: 0, length: 0)) }

    func test_conflict_keepMine() throws {
        let (document, url) = try open("disk\n")
        type("mine ")
        answer = false
        try writeInPlace("theirs\n", url)
        wait("the question") { self.asked == 1 }
        XCTAssertEqual(document.markdownContent, "mine disk\n")
        XCTAssertTrue(document.isDocumentEdited)
        pump(0.5)
        XCTAssertEqual(asked, 1, "asked once per version")
        XCTAssertFalse(document.hasUnseenDiskVersion, "saving is allowed now")
    }

    func test_conflict_useDisk() throws {
        let (document, url) = try open("disk\n")
        type("mine ")
        answer = true
        try writeInPlace("theirs\n", url)
        wait("the new text") { document.markdownContent == "theirs\n" }
        XCTAssertFalse(document.isDocumentEdited)
    }

    func test_openQuestion_blocksAutosaveAndIsAskedOnce() throws {
        let (document, url) = try open("disk\n")
        type("mine ")
        answer = nil
        try writeInPlace("theirs\n", url)
        wait("the question") { self.asked == 1 }
        try writeInPlace("theirs again\n", url)
        pump(0.5)
        AutosaveManager.shared.autosaveNow(document)
        AutosaveManager.shared.flushAllPendingSaves()
        pump(0.3)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "theirs again\n")
        XCTAssertEqual(document.markdownContent, "mine disk\n")
        XCTAssertEqual(asked, 1)
    }

    func test_autosaveNeverOverwritesAVersionItHasNotSeen() throws {
        let (document, url) = try open("disk\n")
        type("mine ")
        answer = nil
        try Data("theirs\n".utf8).write(to: url, options: .atomic)
        AutosaveManager.shared.autosaveNow(document)  // before the watcher had a chance
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "theirs\n")
        XCTAssertEqual(asked, 1)
    }

    // MARK: A second version in the worst moment. The paths of verification/unseen-version, on the real code.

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

    func test_sameTextOnDisk_isNoConflict() throws {
        let (document, url) = try open("a\n")
        type("b")
        try writeInPlace("ba\n", url)
        wait("clean") { !document.isDocumentEdited }
        XCTAssertEqual(asked, 0)
    }

    // MARK: Our own saves, deleted files

    func test_ourOwnSave_isNoExternalChange() throws {
        let (document, url) = try open("a\n")
        for round in 1...3 {
            type("\(round)")
            let saved = expectation(description: "saved")
            document.save(to: url, ofType: MarkdownDocument.markdownTypeName, for: .saveOperation) { error in
                XCTAssertNil(error)
                saved.fulfill()
            }
            wait(for: [saved], timeout: 5)
            pump(0.4)
            XCTAssertFalse(document.hasUnseenDiskVersion)
        }
        XCTAssertEqual(document.markdownContent, "321a\n")
        XCTAssertTrue(document.undoManager?.canUndo ?? false, "a save must not reload")
        XCTAssertEqual(asked, 0)
    }

    func test_deletedFile_keepsTheText_andComesBack() throws {
        let (document, url) = try open("text\n")
        try FileManager.default.removeItem(at: url)
        wait("missing") { document.isMissingOnDisk }
        XCTAssertEqual(document.markdownContent, "text\n")
        XCTAssertTrue(document.isDocumentEdited, "closing must ask")
        AutosaveManager.shared.autosaveNow(document)
        pump(0.2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path), "autosave never brings it back")
        try Data("back\n".utf8).write(to: url)
        wait("back") { document.markdownContent == "back\n" }
        XCTAssertFalse(document.isDocumentEdited)
        XCTAssertEqual(asked, 0)
        try writeInPlace("watched\n", url)
        wait("still watched") { document.markdownContent == "watched\n" }
    }

    func test_shortGap_isNoDeletion() throws {
        let (document, url) = try open("text\n")
        try FileManager.default.removeItem(at: url)
        pump(0.3)
        try Data("new\n".utf8).write(to: url)
        wait("the new file") { document.markdownContent == "new\n" }
        XCTAssertFalse(document.isMissingOnDisk)
        XCTAssertFalse(document.isDocumentEdited)
    }

    func test_aFileThatIsWrittenAllTheTime_staysCurrent() throws {
        let (document, url) = try open("")
        for index in 0..<60 {
            try writeInPlace("line \(index)\n", url)
            pump(0.01)
        }
        wait("the last version") { document.markdownContent == "line 59\n" }
    }

    func test_closedDocument_isNotWatched() throws {
        let (document, url) = try open("a\n")
        document.close()
        try writeInPlace("b\n", url)
        pump(0.4)
        XCTAssertEqual(document.markdownContent, "a\n")
    }
}

final class TextReplacementTests: XCTestCase {
    func test_everyPair_givesTheNewText() {
        let texts = ["", "a", "ab", "ba", "aba", "a\r\n", "a\n", "\r", "\r\n", "\r\r\n", "\n", "😀", "😁", "a😀b", "é", "e\u{301}", "\0", "👩‍👩‍👧", "👩‍👧"]
        for old in texts {
            for new in texts {
                guard let change = TextReplacement(from: old, to: new) else {
                    XCTAssertTrue((old as NSString).isEqual(to: new), "\(old.debugDescription) \(new.debugDescription)")
                    continue
                }
                let result = (old as NSString).replacingCharacters(in: change.range, with: change.text)
                XCTAssertTrue((result as NSString).isEqual(to: new), "\(old.debugDescription) → \(new.debugDescription)")
            }
        }
        XCTAssertEqual(TextReplacement(from: "one two three", to: "one 2 three")?.range, NSRange(location: 4, length: 3))
    }
}
