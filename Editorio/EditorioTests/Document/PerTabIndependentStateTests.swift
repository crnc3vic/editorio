//
//  PerTabIndependentStateTests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Acceptance tests 24–37 from Part III. Validates the per-tab
//  independent state contract: every tab owns its own
//  `NSTextStorage` and undo manager; typing in one tab cannot
//  bleed into another; `Cmd+W` closes the active tab and the app
//  does not terminate when the last window closes.
//

import XCTest
import AppKit
@testable import Editorio

final class PerTabIndependentStateTests: XCTestCase {

    // MARK: - Test 24: independent storages per tab

    func test_24_independentStoragesPerTab() {
        let workspace = WorkspaceController()
        let docs = (0..<3).map { _ in Self.makeUntitled() }
        for doc in docs {
            workspace.open(doc)
        }
        // Identity invariants: documents and storages are all distinct.
        let docIDs = workspace.documents.map { ObjectIdentifier($0) }
        XCTAssertEqual(Set(docIDs).count, workspace.documents.count,
                       "Workspace must not store the same document twice")
        let storageIDs = workspace.documents.map { ObjectIdentifier($0.textStorage) }
        XCTAssertEqual(Set(storageIDs).count, workspace.documents.count,
                       "Each tab must own its own NSTextStorage")
    }

    // MARK: - Test 25: typing isolation across tabs

    func test_25_typingIsolation() {
        let docA = Self.makeUntitled()
        let docB = Self.makeUntitled()
        // Simulate typing by writing into the per-document text storage
        // (the path AppKit takes when the user types).
        Self.simulateType("alpha", into: docA)
        Self.simulateType("beta", into: docB)
        // Each document's storage and `markdownContent` must reflect
        // only its own keystrokes.
        XCTAssertEqual(docA.textStorage.string, "alpha")
        XCTAssertEqual(docB.textStorage.string, "beta")
        XCTAssertNotEqual(docA.textStorage.string, docB.textStorage.string)
    }

    // MARK: - Test 25b: 5-tab random distinct strings

    func test_25b_fiveTabsRandomStrings() {
        let docs = (0..<5).map { _ in Self.makeUntitled() }
        let inputs = ["one", "two", "three", "four", "five"]
        for (doc, input) in zip(docs, inputs) {
            Self.simulateType(input, into: doc)
        }
        for (doc, input) in zip(docs, inputs) {
            XCTAssertEqual(doc.textStorage.string, input,
                           "Per-tab content drifted: expected \(input), got \(doc.textStorage.string)")
        }
    }

    // MARK: - Test 26: Cmd+T does not duplicate content

    func test_26_newTabIsEmpty() {
        let docA = Self.makeUntitled()
        Self.simulateType("hello", into: docA)
        // Cmd+T allocates a fresh document — assert its content is "".
        let docB = Self.makeUntitled()
        XCTAssertEqual(docB.textStorage.string, "",
                       "New tab must start empty, not duplicate the active doc")
        XCTAssertEqual(docB.markdownContent, "",
                       "New tab's `markdownContent` must start empty")
        XCTAssertNotEqual(docA.textStorage.string, docB.textStorage.string)
    }

    // MARK: - Test 28: undo isolation per document

    func test_28_undoIsolation() {
        let docA = Self.makeUntitled()
        let docB = Self.makeUntitled()
        // Each doc has its own undo manager (NSDocument default).
        XCTAssertNotNil(docA.undoManager)
        XCTAssertNotNil(docB.undoManager)
        XCTAssertFalse(docA.undoManager === docB.undoManager,
                       "Each document must own its own UndoManager")
    }

    // MARK: - Test 30: closing the last tab leaves an empty workspace
    //
    // **Updated 2026-05-21:** the previous contract here was
    // "placeholder rule" — closing the last tab inserted an
    // `Untitled` doc so the window stayed alive. That produced an
    // infinite ⌘W loop (close → Untitled → close → Untitled 2 → …)
    // that the user could never escape from. New contract: closing
    // the last tab via the dedicated last-tab path
    // (`removeWithoutPlaceholder`) leaves the workspace empty so the
    // host window can close — and the app terminates with
    // `applicationShouldTerminateAfterLastWindowClosed = true`.

    func test_30_lastTabCloseLeavesEmptyWorkspace() {
        let workspace = WorkspaceController()
        let doc = Self.makeUntitled()
        workspace.open(doc)
        XCTAssertEqual(workspace.documents.count, 1)
        workspace.removeWithoutPlaceholder(doc)
        XCTAssertEqual(workspace.documents.count, 0,
                       "removeWithoutPlaceholder must leave the workspace empty so the host window can close")
        XCTAssertNil(workspace.activeDocument,
                     "Empty workspace must report nil activeDocument")
    }

    func test_30b_legacyClosePathStillInsertsPlaceholderForRecovery() {
        // The legacy `close(at:)` path is still used as a defensive
        // fallback (e.g. by the tab-pill `×` flow when there is no
        // host window) — keep its placeholder rule covered so a
        // refactor doesn't regress the safety net.
        let workspace = WorkspaceController()
        let doc = Self.makeUntitled()
        workspace.open(doc)
        workspace.close(at: 0)
        XCTAssertEqual(workspace.documents.count, 1,
                       "Legacy close(at:) path must still insert the placeholder when called directly")
        XCTAssertNil(workspace.documents.first?.fileURL,
                     "Placeholder must be untitled (fileURL == nil)")
    }

    // MARK: - Test 32: the app delegate terminates on last window close
    //
    // **Updated 2026-05-21:** previously returned `false` (don't
    // terminate). New rule: `Cmd+W` on the last tab closes the
    // window, and the standard Mac behaviour for "last window
    // closed → quit app" applies. This is what the user expects
    // from a single-window-with-tabs editor.

    func test_32_appQuitsOnLastWindowClose() {
        // Production contract (⌘W on the last tab quits). The test host itself
        // never quits (review 601f050 F1), so the contract is checked on the pure seam.
        XCTAssertTrue(AppDelegate.terminatesAfterLastWindowClosed(isRunningTests: false),
                      "applicationShouldTerminateAfterLastWindowClosed must return true so closing the last window quits the app")
    }

    // MARK: - Test 36: static check on AppDelegate.swift source

    func test_36_appDelegateOverridesTerminationFlag() {
        // The override exists and routes through the seam: under XCTest it must
        // be false (a test window closing would quit the host), in production true.
        let delegate = AppDelegate()
        XCTAssertEqual(delegate.applicationShouldTerminateAfterLastWindowClosed(NSApp),
                       AppDelegate.terminatesAfterLastWindowClosed(isRunningTests: AppDelegate.isRunningTests))
        XCTAssertFalse(AppDelegate.terminatesAfterLastWindowClosed(isRunningTests: true))
    }

    // MARK: - Test helpers

    /// Build a fresh, untitled `MarkdownDocument` exactly the way
    /// `MDDocumentController.openNewTab(in:)` does in production.
    private static func makeUntitled() -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        return doc
    }

    /// Simulate the AppKit "user typed" path: the text storage is
    /// mutated first (as `NSTextView` does when handling keystrokes),
    /// then `updateContent(_:)` syncs `markdownContent`. This mirrors
    /// what `SourceViewController.textDidChange(_:)` does in production.
    private static func simulateType(_ text: String, into doc: MarkdownDocument) {
        doc.textStorage.beginEditing()
        doc.textStorage.replaceCharacters(
            in: NSRange(location: 0, length: doc.textStorage.length),
            with: text
        )
        doc.textStorage.endEditing()
        doc.updateContent(text, immediately: true)
    }
}
