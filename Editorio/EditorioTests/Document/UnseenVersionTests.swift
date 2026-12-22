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
}
