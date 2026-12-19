//
//  TabBarViewModelTests.swift
//  EditorioTests
//
//  Created on 2026-05-19.
//
//  Regression coverage for the dirty-on-save bug — the tab pill's dirty dot must clear
//  immediately on Cmd+S, not on the next focus change.
//

import XCTest
@testable import Editorio

final class TabBarViewModelTests: XCTestCase {

    // MARK: - Test delegate

    private final class RecordingDelegate: TabBarViewModelDelegate {
        var tabsChangedCount = 0
        var activeChangedCount = 0
        func tabBarViewModelDidChangeTabs(_ viewModel: TabBarViewModel) {
            tabsChangedCount += 1
        }
        func tabBarViewModelDidChangeActiveTab(_ viewModel: TabBarViewModel) {
            activeChangedCount += 1
        }
    }

    // MARK: - Helpers

    /// Pump the run loop one turn so `scheduleRefresh()`'s
    /// `DispatchQueue.main.async` callback fires.
    private func waitForRefresh() {
        let exp = expectation(description: "main run-loop hop")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    // MARK: - Bug 2 — dirty dot reflects edited-state transitions

    func test_dirtyDot_setOnChangeDone_withoutFocusChange() {
        // Given — a workspace with one document attached to the
        // view-model. No window key changes are simulated.
        let workspace = WorkspaceController()
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/dirty-dot-test.md")
        workspace.open(doc, activate: true)

        let viewModel = TabBarViewModel()
        let recorder = RecordingDelegate()
        viewModel.delegate = recorder
        viewModel.attach(to: workspace)
        viewModel.refreshNow()

        XCTAssertEqual(viewModel.tabs.first?.isDirty, false,
                       "Precondition: a fresh document is not dirty")
        let baselineTabsCount = recorder.tabsChangedCount

        // When — mark the document as edited via NSDocument's
        // standard mutation API. This is the path
        // `MarkdownDocument.updateContent(_:)` takes on every keystroke.
        doc.updateChangeCount(.changeDone)
        waitForRefresh()

        // Then — the tab is dirty, and the delegate was notified.
        XCTAssertTrue(viewModel.tabs.first?.isDirty ?? false,
                      "Tab should be dirty after .changeDone")
        XCTAssertGreaterThan(recorder.tabsChangedCount, baselineTabsCount,
                             "Delegate must observe the dirty-state transition")
    }

    func test_dirtyDot_clearedOnChangeCleared_withoutFocusChange() {
        // Given — a workspace with one document marked as edited.
        let workspace = WorkspaceController()
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/dirty-dot-clear-test.md")
        workspace.open(doc, activate: true)

        let viewModel = TabBarViewModel()
        viewModel.attach(to: workspace)
        doc.updateChangeCount(.changeDone)
        waitForRefresh()
        XCTAssertTrue(viewModel.tabs.first?.isDirty ?? false,
                      "Precondition: tab is dirty before save")

        // When — simulate a save by clearing the change count.
        // Cmd+S routes through NSDocument's save machinery which
        // ultimately calls `updateChangeCount(_:)` (or the token-
        // based variant) with `.changeCleared`. No window key
        // change is simulated.
        doc.updateChangeCount(.changeCleared)
        waitForRefresh()

        // Then — the tab pill is clean WITHOUT having to lose +
        // regain focus.
        XCTAssertFalse(viewModel.tabs.first?.isDirty ?? true,
                       "Tab should be clean immediately after .changeCleared, no focus change required")
    }

    // MARK: - Fix 3: copyPath / revealInFinder use workspace path

    /// When a workspace is attached, `copyPath(id:)` must look up the
    /// document via `workspace.documents` (using `TabModel(document:).id`)
    /// and write its `fileURL.path` to the pasteboard.
    ///
    /// Regression: before the fix both helpers went through `window(for:)`
    /// whose ID format ("hex-integer") never matched the workspace-driven
    /// "doc-<hash>" IDs, silently producing a no-op.
    func test_copyPath_withWorkspace_writesCorrectPathToPasteboard() {
        // Given — workspace with one document that has a known fileURL.
        let workspace = WorkspaceController()
        let doc = MarkdownDocument()
        let expectedURL = URL(fileURLWithPath: "/tmp/test-copy-path-\(UUID().uuidString).md")
        doc.fileURL = expectedURL
        workspace.open(doc, activate: true)

        let viewModel = TabBarViewModel()
        viewModel.attach(to: workspace)
        viewModel.refreshNow()

        guard let tab = viewModel.tabs.first(where: { !$0.isPlaceholder }) else {
            XCTFail("Precondition: workspace must have at least one real tab")
            return
        }

        // Wipe pasteboard so we can detect a fresh write.
        NSPasteboard.general.clearContents()

        // When
        viewModel.copyPath(id: tab.id)

        // Then — pasteboard must contain the doc's path.
        let pasteboardContent = NSPasteboard.general.string(forType: .string)
        XCTAssertEqual(pasteboardContent, expectedURL.path,
                       "Fix 3: copyPath must write the workspace document's fileURL.path, not a no-op")
    }

    /// When a workspace is attached, `revealInFinder(id:)` must locate
    /// the document through the workspace. We verify the URL that would
    /// be passed to NSWorkspace by confirming the document is found
    /// (non-nil fileURL lookup succeeds) rather than silently failing.
    ///
    /// NSWorkspace.activateFileViewerSelecting cannot be stubbed without
    /// method swizzling in the test target, so we confirm the fix-path
    /// precondition: the document is discoverable by its workspace-
    /// driven tab ID.
    func test_revealInFinder_withWorkspace_documentIsDiscoverableByTabID() {
        // Given — workspace with one document.
        let workspace = WorkspaceController()
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/test-reveal-\(UUID().uuidString).md")
        workspace.open(doc, activate: true)

        let viewModel = TabBarViewModel()
        viewModel.attach(to: workspace)
        viewModel.refreshNow()

        guard let tab = viewModel.tabs.first(where: { !$0.isPlaceholder }) else {
            XCTFail("Precondition: workspace must have at least one real tab")
            return
        }

        // The fix-path: workspace.documents.first(where: { TabModel(document:$0).id == id })
        // Replicate the exact lookup used in the fixed revealInFinder to confirm
        // the document is found (the bug was that the wrong ID format was used).
        let found = workspace.documents.first { TabModel(document: $0).id == tab.id }
        XCTAssertNotNil(found,
                        "Fix 3: the workspace-driven TabModel ID must match the tab.id so revealInFinder can locate the document")
        XCTAssertEqual(found?.fileURL, doc.fileURL,
                       "Fix 3: the discovered document must be the correct one with the expected fileURL")
    }
}
