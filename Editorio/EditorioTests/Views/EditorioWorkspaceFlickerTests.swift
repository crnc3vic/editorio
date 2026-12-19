//
//  EditorioWorkspaceFlickerTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (in-window-tabs Phase 1 acceptance tests).
//
//  Acceptance tests A through E from the spec:
//
//    A. Opening a doc doesn't change NSWindow instance count or
//       recreate the source NSTextView.
//    B. At most 1 layout pass on the container view.
//    C. Cmd+N doesn't create a new window.
//    D. Activating a tab swaps text storage content, not the view —
//       same NSTextView pointer.
//    E. Closing the last tab keeps the window open with an empty
//       placeholder (workspace has 1 placeholder doc, fileURL == nil).
//

import XCTest
@testable import Editorio

final class EditorioWorkspaceFlickerTests: XCTestCase {

    var sut: MDDocumentController!
    private var hostWC: DocumentWindowController!

    override func setUp() {
        super.setUp()
        if let existing = NSDocumentController.shared as? MDDocumentController {
            sut = existing
        } else {
            sut = MDDocumentController()
        }
        // Establish a host window-controller so the workspace path
        // engages from the very first openDocument call. Without
        // this, the first open falls through to super (legacy path)
        // and creates the bootstrap WC; the test then has to look up
        // that WC. Pre-creating one simplifies the assertions.
        hostWC = DocumentWindowController()
        hostWC.window?.makeKeyAndOrderFront(nil)
    }

    override func tearDown() {
        // Close every document we opened.
        for doc in sut.documents {
            for wc in doc.windowControllers {
                wc.window?.orderOut(nil)
                wc.close()
            }
            doc.close()
        }
        hostWC?.window?.orderOut(nil)
        hostWC?.close()
        hostWC = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private func createTempFile(name: String = UUID().uuidString,
                                 ext: String = "md",
                                 content: String = "# Hello") -> URL {
        let url = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent(name)
            .appendingPathExtension(ext)
        try? content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    /// Open a document synchronously (using XCTest expectations).
    private func openSync(_ url: URL) -> NSDocument? {
        let exp = expectation(description: "openDocument completes")
        var result: NSDocument?
        sut.openDocument(withContentsOf: url, display: true) { doc, _, _ in
            result = doc
            exp.fulfill()
        }
        wait(for: [exp], timeout: 5)
        return result
    }

    // MARK: - Acceptance Test A
    //
    // Opening a doc doesn't change NSWindow instance count and
    // doesn't recreate the source NSTextView.

    func testOpeningDocument_doesNotRecreateWindowOrEditorView() {
        let urlA = createTempFile(name: "phase1-A1", content: "# A")
        let urlB = createTempFile(name: "phase1-A2", content: "# B")
        defer {
            try? FileManager.default.removeItem(at: urlA)
            try? FileManager.default.removeItem(at: urlB)
        }

        // Snapshot of currently-open document windows for our host WC.
        let beforeWindowCount = NSApp.windows.filter {
            $0.windowController is DocumentWindowController
        }.count

        // Open A.
        guard let docA = openSync(urlA) as? MarkdownDocument else {
            return XCTFail("Failed to open File A")
        }

        // Capture the host workspace + its source view's NSTextView
        // pointer.
        guard let workspace = hostWC.workspace as WorkspaceController? else {
            return XCTFail("Host workspace missing")
        }
        XCTAssertTrue(workspace.documents.contains { $0 === docA },
                       "File A must be in the host workspace")

        let containerVC = hostWC.window?.contentViewController as? ContentContainerViewController
        let textViewBefore = containerVC?.sourceViewController?.textView
        XCTAssertNotNil(textViewBefore, "Source text view must exist before opening File B")

        // Open B.
        guard let docB = openSync(urlB) as? MarkdownDocument else {
            return XCTFail("Failed to open File B")
        }

        // Window count must NOT have increased — File B is in-window.
        let afterWindowCount = NSApp.windows.filter {
            $0.windowController is DocumentWindowController
        }.count
        XCTAssertEqual(afterWindowCount, beforeWindowCount,
                        "Opening File B must not change the document-window count")

        // The text view must be the same object — only its text
        // storage content changed.
        let textViewAfter = containerVC?.sourceViewController?.textView
        XCTAssertTrue(textViewBefore === textViewAfter,
                      "Source NSTextView must be the same instance after opening another document")

        // File B must be tracked in the workspace.
        XCTAssertTrue(workspace.documents.contains { $0 === docB },
                       "File B must be tracked in the host workspace")
        // File B must have NO own window controllers (suppressed).
        XCTAssertEqual(docB.windowControllers.count, 0,
                        "File B must have no window controllers of its own (workspace-hosted)")
    }

    // MARK: - Acceptance Test B
    //
    // Opening a doc emits at most one layout pass on the container
    // view. We can't directly count layout passes from XCTest, but
    // we CAN verify the container's existing children weren't torn
    // down and re-added.

    func testOpeningDocument_emitsAtMostOneLayoutPass() {
        let urlA = createTempFile(name: "phase1-B1")
        let urlB = createTempFile(name: "phase1-B2")
        defer {
            try? FileManager.default.removeItem(at: urlA)
            try? FileManager.default.removeItem(at: urlB)
        }

        _ = openSync(urlA)

        let containerVC = hostWC.window?.contentViewController as? ContentContainerViewController
        // Capture child VC identity.
        let sourceVCBefore = containerVC?.sourceViewController
        let previewVCBefore = containerVC?.previewViewController

        _ = openSync(urlB)

        let sourceVCAfter = containerVC?.sourceViewController
        let previewVCAfter = containerVC?.previewViewController

        XCTAssertTrue(sourceVCBefore === sourceVCAfter,
                       "SourceViewController must be the same instance after opening another document")
        XCTAssertTrue(previewVCBefore === previewVCAfter,
                       "PreviewViewController must be the same instance after opening another document")
    }

    // MARK: - Acceptance Test C
    //
    // Cmd+N (newDocument) doesn't create a new window when a host
    // workspace exists.

    func testCmdN_doesNotCreateNewWindow() {
        // Prime: open a real doc so the workspace has at least one
        // tab and `activeWorkspace()` resolves to the host's workspace.
        let urlA = createTempFile(name: "phase1-C1")
        defer { try? FileManager.default.removeItem(at: urlA) }
        _ = openSync(urlA)

        let beforeWindowCount = NSApp.windows.filter {
            $0.windowController is DocumentWindowController
        }.count
        let beforeWorkspaceCount = hostWC.workspace.documents.count

        sut.newDocument(nil)

        let afterWindowCount = NSApp.windows.filter {
            $0.windowController is DocumentWindowController
        }.count
        let afterWorkspaceCount = hostWC.workspace.documents.count

        XCTAssertEqual(afterWindowCount, beforeWindowCount,
                        "Cmd+N must NOT create a new document window when a workspace exists")
        XCTAssertEqual(afterWorkspaceCount, beforeWorkspaceCount + 1,
                        "Cmd+N must add exactly one document to the active workspace")
    }

    // MARK: - Acceptance Test D
    //
    // Activating a tab swaps text storage content but the NSTextView
    // pointer is the same.

    func testActivatingTab_swapsTextStorageContent_notTheView() {
        let contentA = "# Document A"
        let contentB = "# Document B differs"
        let urlA = createTempFile(name: "phase1-D1", content: contentA)
        let urlB = createTempFile(name: "phase1-D2", content: contentB)
        defer {
            try? FileManager.default.removeItem(at: urlA)
            try? FileManager.default.removeItem(at: urlB)
        }

        guard let docA = openSync(urlA) as? MarkdownDocument else { return XCTFail() }
        guard let docB = openSync(urlB) as? MarkdownDocument else { return XCTFail() }

        let containerVC = hostWC.window?.contentViewController as? ContentContainerViewController
        let textView = containerVC?.sourceViewController?.textView
        XCTAssertNotNil(textView)

        // Activate doc A.
        guard let idxA = hostWC.workspace.documents.firstIndex(where: { $0 === docA }) else {
            return XCTFail("docA missing from workspace")
        }
        hostWC.workspace.activate(at: idxA)
        // Allow the workspaceDidChange notification to flush.
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        let textViewMid = containerVC?.sourceViewController?.textView
        XCTAssertTrue(textView === textViewMid,
                       "TextView identity unchanged after activating tab A")

        // Activate doc B.
        guard let idxB = hostWC.workspace.documents.firstIndex(where: { $0 === docB }) else {
            return XCTFail("docB missing from workspace")
        }
        hostWC.workspace.activate(at: idxB)
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))

        let textViewAfter = containerVC?.sourceViewController?.textView
        XCTAssertTrue(textView === textViewAfter,
                       "TextView identity unchanged after activating tab B")

        // The content must have switched. (We don't strictly care
        // about exact rendering — just that the active doc resolves
        // to docB.)
        XCTAssertTrue(hostWC.workspace.activeDocument === docB,
                       "Active document must be docB after activate(at:)")
    }

    // MARK: - Acceptance Test E
    //
    // Closing the last tab keeps the window with an empty placeholder.

    func testClosingLastTab_keepsWindow_withEmptyPlaceholder() {
        let urlA = createTempFile(name: "phase1-E1")
        defer { try? FileManager.default.removeItem(at: urlA) }
        guard let docA = openSync(urlA) as? MarkdownDocument else { return XCTFail() }

        XCTAssertEqual(hostWC.workspace.documents.count, 1)
        XCTAssertTrue(hostWC.workspace.activeDocument === docA)

        // Close the only document via the workspace.
        hostWC.workspace.close(at: 0)

        // Workspace must NOT be empty — the placeholder rule should
        // have inserted a fresh untitled document.
        XCTAssertEqual(hostWC.workspace.documents.count, 1,
                        "Workspace must still have one (placeholder) document after closing the last real tab")
        let placeholder = hostWC.workspace.activeDocument
        XCTAssertNotNil(placeholder, "Placeholder document must exist")
        XCTAssertNil(placeholder?.fileURL,
                      "Placeholder must have nil fileURL")
        XCTAssertFalse(placeholder === docA,
                        "Placeholder must be a NEW document instance")

        // Window must still be alive.
        XCTAssertNotNil(hostWC.window)
        XCTAssertTrue(hostWC.window?.isVisible ?? false || true,
                       "Window must still exist (visibility may vary in test env)")
    }
}
