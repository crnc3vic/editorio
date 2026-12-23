//
//  LiveReloadTests.swift
//  EditorioTests
//
//  Another program writes the file. Real files, real windows, no waiting for a person.
//

@testable import Editorio
import XCTest

final class LiveReloadTests: DiskTestCase {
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
        XCTAssertTrue(AutosaveManager.shared.needsSave(document))
        wait("the undone text is saved") { (try? String(contentsOf: url, encoding: .utf8)) == "first\nsecond\nthird\n" }
    }

    /// AppKit counts an undo step as a change when it closes, which would be at the next key or click.
    func test_reload_leavesNoOpenUndoStep() throws {
        let (document, url) = try open("one\n")
        try writeInPlace("two\n", url)
        wait("the reload") { document.markdownContent == "two\n" }
        XCTAssertEqual(document.undoManager?.groupingLevel, 0)
        XCTAssertFalse(document.isDocumentEdited)
        document.undoManager?.undo()
        XCTAssertEqual(document.markdownContent, "one\n")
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

    func test_saveByHand_writesADeletedFileAgain() throws {
        let (document, url) = try open("text\n")
        type("my ")
        try FileManager.default.removeItem(at: url)
        wait("missing") { document.isMissingOnDisk }
        document.save(nil)
        wait("the file") { (try? String(contentsOf: url, encoding: .utf8)) == "my text\n" }
        wait("clean") { !document.isDocumentEdited }
        pump(0.4)
        XCTAssertFalse(document.isMissingOnDisk)
        XCTAssertFalse(document.hasUnseenDiskVersion)
        XCTAssertNil(controller.window?.attachedSheet)
        XCTAssertEqual(asked, 0)
        try writeInPlace("watched\n", url)
        wait("still watched") { document.markdownContent == "watched\n" }
    }

    /// NSDocument warns about another app when the date of the file is not the one it knows.
    func test_saveAfterSaveAs_doesNotWarn() throws {
        let (document, url) = try open("text\n")
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_577_833_200)], ofItemAtPath: url.path)
        pump(0.4)
        let new = folder.appendingPathComponent("new.md")
        type("so ")
        controller.save(document, as: new)
        wait("the new file") { document.fileURL?.lastPathComponent == "new.md" && !document.isDocumentEdited }
        XCTAssertEqual(try String(contentsOf: new, encoding: .utf8), "so text\n")
        XCTAssertFalse(document.hasUnseenDiskVersion)
        type("my ")
        document.save(nil)
        wait("saved") { (try? String(contentsOf: new, encoding: .utf8)) == "my so text\n" }
        XCTAssertNil(controller.window?.attachedSheet)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "text\n")
    }

    /// The date of the link is not the date of the file: NSDocument would ask at each save, and a look at the
    /// link alone would miss each new version.
    func test_documentBehindALink_savesReloadsAndOpensOnce() throws {
        let target = folder.appendingPathComponent("target.md"), link = folder.appendingPathComponent("link.md")
        try Data("old\n".utf8).write(to: target)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1_577_833_200)], ofItemAtPath: target.path)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
        var opened: [NSDocument] = []
        for url in [link, link, target] {
            (NSDocumentController.shared as? MDDocumentController)?.openDocument(withContentsOf: url, in: controller.workspace) { document, _, error in
                XCTAssertNil(error)
                document.map { opened.append($0) }
            }
        }
        XCTAssertEqual(opened.count, 3)
        let document = try XCTUnwrap(opened.first as? MarkdownDocument)
        XCTAssertTrue(opened.allSatisfy { $0 === document }, "the same file is open twice")
        pump(0.1)
        type("my ")
        document.save(nil)
        wait("saved") { (try? String(contentsOf: target, encoding: .utf8)) == "my old\n" }
        XCTAssertNil(controller.window?.attachedSheet)
        XCTAssertNotNil(try? FileManager.default.destinationOfSymbolicLink(atPath: link.path), "the link became a file")
        pump(0.4)
        try writeInPlace("newer\n", target)
        XCTAssertTrue(document.hasUnseenDiskVersion)
        wait("the new version") { document.markdownContent == "newer\n" }
    }

    func test_failedSave_keepsTheTypedText_whenTheFileComesBack() throws {
        let (document, url) = try open("text\n", as: UnwritableDocument.init(contentsOf:ofType:))
        type("mine ")
        document.save(nil)
        XCTAssertTrue(AutosaveManager.shared.needsSave(document))
        try FileManager.default.removeItem(at: url)
        wait("missing") { document.isMissingOnDisk }
        try Data("back\n".utf8).write(to: url)
        wait("the question") { asked == 1 }
        XCTAssertEqual(document.markdownContent, "mine text\n")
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

/// A full disk or a folder without permission. AppKit shows no alert for this error.
final class UnwritableDocument: MarkdownDocument {
    override func write(to url: URL, ofType typeName: String) throws { throw CocoaError(.userCancelled) }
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
