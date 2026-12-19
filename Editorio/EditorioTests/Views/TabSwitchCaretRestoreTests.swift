//
//  TabSwitchCaretRestoreTests.swift
//  EditorioTests
//
//  D-080 (2026-09-29): a Source-mode tab came back from a tab round-trip with
//  its caret silently moved to end-of-document (13/13 in the VM) while the
//  viewport stayed put; typing then landed off-screen and autosaved.
//  `adoptDocument` reset the caret by design and nothing remembered it per
//  document; `applyDocument`'s re-highlight (`displayContent` without
//  `preserveSelection`) then pushed it to EOF. Tabs must preserve
//  scroll/caret to be preserved per tab. These tests pin that contract.
//

@testable import Editorio
import XCTest

final class TabSwitchCaretRestoreTests: XCTestCase {
    private var workspace: WorkspaceController!
    private var container: ContentContainerViewController!
    private var savedSettings: EditorioSettings!
    private var docA: MarkdownDocument!
    private var docB: MarkdownDocument!
    /// Mirrors `DocumentWindowController.workspaceDidChange` → `applyDocument`,
    /// so a workspace mutation drives the container exactly as in production
    /// (the review of 63b970b showed the forget test was hollow without it).
    private var workspaceObserver: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.sideBySideEnabled = false
        }
        docA = makeDoc((1...200).map { "row \($0) of two hundred" }.joined(separator: "\n"))
        docB = makeDoc("# B\n\nshort")
        workspace = WorkspaceController()
        workspace.open(docA)
        workspace.open(docB)
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
        workspaceObserver = NotificationCenter.default.addObserver(
            forName: .workspaceDidChange, object: workspace, queue: nil
        ) { [weak self] _ in
            guard let self = self else { return }
            self.container.applyDocument(self.workspace.activeDocument)
        }
        activate(0)
    }

    override func tearDown() {
        if let token = workspaceObserver { NotificationCenter.default.removeObserver(token) }
        workspaceObserver = nil
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    private func makeDoc(_ text: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        return doc
    }

    /// Tab switch the way `DocumentWindowController` drives it, then let the
    /// deferred `relayoutAfterUnhide` pass (which restores the viewport) run.
    private func activate(_ index: Int) {
        workspace.activate(at: index)  // → .workspaceDidChange → applyDocument
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
    }

    private var textView: NSTextView { container.sourceViewController!.textView }
    private var clip: NSClipView { container.sourceViewController!.scrollView.contentView }

    func test_roundTrip_restoresCaretAndScroll_forBothTabs() {
        XCTAssertTrue(container.isShowingSource, "precondition: A in Source")
        let caretA = (docA.markdownContent as NSString).range(of: "row 40 of").location
        textView.setSelectedRange(NSRange(location: caretA, length: 0))
        let maxY = max(0, textView.frame.height - clip.bounds.height)
        let scrollA = min(600, maxY)
        clip.scroll(to: CGPoint(x: 0, y: scrollA))
        XCTAssertGreaterThan(scrollA, 0, "precondition: 200 rows must overflow an 800 pt window")

        activate(1)
        textView.setSelectedRange(NSRange(location: 3, length: 0))  // B: caret in "# B"
        activate(0)

        XCTAssertEqual(textView.selectedRange(), NSRange(location: caretA, length: 0),
                       "D-080: A's caret must survive the round trip, not jump to EOF")
        XCTAssertEqual(clip.bounds.origin.y, scrollA, accuracy: 1,
                       "D-080: A's viewport must come back where it was left")

        activate(1)
        XCTAssertEqual(textView.selectedRange(), NSRange(location: 3, length: 0), "B's caret too")
    }

    func test_rememberedCaret_isClampedWhenContentShrank() {
        let far = (docA.markdownContent as NSString).range(of: "row 180 of").location
        textView.setSelectedRange(NSRange(location: far, length: 0))
        activate(1)
        docA.applyReplaceAll("tiny")
        activate(0)
        XCTAssertLessThanOrEqual(textView.selectedRange().location, 4, "clamped to the new length")
    }

    func test_closingATab_forgetsItsState() {
        textView.setSelectedRange(NSRange(location: 10, length: 0))
        activate(1)
        XCTAssertNotNil(EditorViewStateStore.shared.state(for: docA), "precondition: saved on leave")
        activate(0)
        // Closing the ACTIVE tab: the activation this triggers adopts B and
        // saves the outgoing (closing) A — forget must win, not be undone.
        workspace.close(at: 0)
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        XCTAssertNil(EditorViewStateStore.shared.state(for: docA),
                     "D-080 review: forget must run AFTER the activation postChange triggers")
    }

    /// Split enter/exit re-layout the source pane too (`relayoutAfterUnhide`)
    /// but must NOT apply the remembered origin — the store holds where the
    /// tab was last LEFT, not where it is now (review of 63b970b, HIGH #1).
    /// Note: split ENTRY itself resets the viewport to the top today — a
    /// pre-existing D-084 defect, probed at 2e430f9 (1200 → 0 → 0) — so this
    /// asserts only that the stale remembered value is never re-applied.
    func test_splitExit_doesNotApplyTheRememberedOrigin() {
        let maxY = max(0, textView.frame.height - clip.bounds.height)
        XCTAssertGreaterThan(maxY, 1200, "precondition: content tall enough")
        clip.scroll(to: CGPoint(x: 0, y: 600))
        activate(1)
        activate(0)  // remembered origin for A is now y = 600
        clip.scroll(to: CGPoint(x: 0, y: 1200))
        container.setSplitView(true)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        container.setSplitView(false)
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNotEqual(clip.bounds.origin.y, 600, accuracy: 1,
                          "split exit must never snap the viewport to the remembered y = 600 (63b970b did)")
    }
}
