//
//  TabSwitchPreviewTests.swift
//  EditorioTests
//
//  Regression suite for the tab-switching preview pipeline. Locks in
//  the user-visible contract from the 2026-05-21 feedback round:
//
//    "When I change tabs and I go back at it again, this keeps loading
//     and loading. Just stuck at 'Rendering preview...'"
//
//  Root cause was that `MarkdownDocument.rerender()` only notified via
//  `windowControllers`, but workspace tabs added through
//  `WorkspaceController.open(_:)` after the first never receive an
//  `addWindowController` (AppKit only binds the first document). The
//  rerender's main-thread completion therefore had no observer to
//  push the rendered content into the preview pane → the loading
//  indicator stayed visible forever.
//
//  These tests simulate the exact workflow:
//    Open A → switch to B → switch back to A → switch to B → switch to A
//  and assert that on every activation the preview pane eventually
//  receives the rendered content (i.e. the loading indicator is
//  dismissed and the text storage holds non-empty rendered output).
//

import XCTest
import AppKit
@testable import Editorio

final class TabSwitchPreviewTests: XCTestCase {

    private var workspace: WorkspaceController!
    private var container: ContentContainerViewController!
    private var savedSettings: EditorioSettings!
    /// Stand-in for `DocumentWindowController.documentContentDidChange`
    /// — re-pushes the active document into `applyDocument` whenever
    /// any document broadcasts a content change. The production code
    /// has this wiring built into `DocumentWindowController`; the
    /// tests run a bare `ContentContainerViewController` so we
    /// reproduce the observer locally.
    private var contentChangeObserver: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        workspace = WorkspaceController()
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }
        contentChangeObserver = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self else { return }
            guard let doc = note.object as? MarkdownDocument,
                  doc === self.workspace.activeDocument else { return }
            self.container.applyDocument(doc)
        }
    }

    override func tearDown() {
        if let token = contentChangeObserver {
            NotificationCenter.default.removeObserver(token)
        }
        contentChangeObserver = nil
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// Builds a markdown body large enough to exercise the async-parse
    /// branch (>100 K chars) but small enough to parse in <2 s on CI.
    private func buildMarkdown(chapters: Int = 50) -> String {
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. " +
                   "Quixote rode through La Mancha with Sancho at his side."
        let block = (1...300).map { "\($0). \(line)" }.joined(separator: "\n")
        return (1...chapters).map { "## Chapter \($0)\n\n\(block)" }
            .joined(separator: "\n\n")
    }

    private func makeDoc(content: String, name: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/tabswitch-\(name).md")
        doc.preferredDisplayMode = nil
        doc.setDocumentKind(.markdown)
        // updateContent kicks the debounced or sync parse path. For
        // large fixtures we go through the async path; for small ones
        // synchronous parse populates renderedContent immediately.
        doc.updateContent(content, immediately: content.count <= 100_000)
        return doc
    }

    /// Pumps the run loop until `condition()` returns true or the
    /// timeout elapses. Returns true on success. Used in lieu of
    /// XCTestExpectation when the producing event lives on the
    /// document's `parseQueue` and posts back to main asynchronously.
    @discardableResult
    private func wait(timeout: TimeInterval, until condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        return condition()
    }

    /// Drives a workspace activation as the production code does:
    /// updates active index → notifies. Mirrors what the tab bar does
    /// when the user clicks a different pill.
    private func activate(_ index: Int) {
        workspace.activate(at: index)
        container.applyDocument(workspace.activeDocument)
    }

    /// Reads the current preview text storage length, accounting for
    /// either the legacy NSTextView path or the EditorTextView path used
    /// for large rendered output.
    private func previewLength(_ vc: PreviewViewController) -> Int {
        if let st = vc.largePreviewTextView {
            return st.attributedText?.length ?? 0
        }
        return vc.textView.textStorage?.length ?? 0
    }

    /// Whether the loading-indicator overlay (centered spinner +
    /// label) is currently visible in the preview pane.
    private func loadingIndicatorVisible(_ vc: PreviewViewController) -> Bool {
        return vc.view.subviews.contains { sub in
            !sub.isHidden && sub.subviews.contains(where: { $0 is NSProgressIndicator })
        }
    }

    // MARK: - Acceptance tests

    /// T1 — open-only path: the freshly-opened document's preview is
    /// either populated synchronously (small file) or shows a loading
    /// indicator that resolves to populated content within the budget.
    func test_T1_openSingleTab_previewEventuallyPopulates() {
        let doc = makeDoc(content: "# Title\n\nBody paragraph.", name: "T1-small")
        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)

        guard let preview = container.previewViewController else {
            XCTFail("Preview view controller missing")
            return
        }
        let didPopulate = wait(timeout: 5) {
            self.previewLength(preview) > 0
        }
        XCTAssertTrue(didPopulate,
                      "T1: preview pane must populate after opening a single tab")
    }

    /// T2 — the user-reported failure: open A → open B → switch to A.
    /// On the buggy code, A's preview stayed at "Rendering preview…"
    /// forever because rerender's notification never reached the
    /// window controller (A had no windowControllers attached).
    /// Post-fix: the observer-based `.documentContentDidChange`
    /// notification reaches the window controller and pushes the
    /// rendered content into A's preview within the budget.
    func test_T2_switchAB_thenBackToA_previewPopulates() {
        let docA = makeDoc(content: buildMarkdown(chapters: 30), name: "T2-A")
        let docB = makeDoc(content: buildMarkdown(chapters: 30), name: "T2-B")

        // Step 1: open A, wait for its initial parse.
        workspace.open(docA)
        container.applyDocument(workspace.activeDocument)
        XCTAssertTrue(
            wait(timeout: 10) { docA.renderedContent != nil },
            "Precondition T2: A's initial async parse must complete"
        )

        // Step 2: open B (deactivates A; A.renderedContent dropped).
        workspace.open(docB)
        container.applyDocument(workspace.activeDocument)
        XCTAssertNil(docA.renderedContent,
                     "Precondition T2: deactivating A must drop A's renderedContent")
        XCTAssertTrue(
            wait(timeout: 10) { docB.renderedContent != nil },
            "Precondition T2: B's initial async parse must complete"
        )

        // Step 3: switch back to A. Rerender must republish A's render
        // and the preview pane must end up showing the rendered output.
        activate(0)
        guard let preview = container.previewViewController else {
            XCTFail("Preview view controller missing")
            return
        }
        let backToASettled = wait(timeout: 10) {
            // A is the active document AND its rendered content has
            // been pushed into the preview pane (length > 0 AND
            // loading indicator dismissed).
            return docA.renderedContent != nil
                && self.previewLength(preview) > 0
                && !self.loadingIndicatorVisible(preview)
        }
        XCTAssertTrue(
            backToASettled,
            "T2: switching back to tab A must NOT leave the preview stuck on the loading indicator. " +
            "renderedContent=\(docA.renderedContent != nil ? "set" : "nil") " +
            "previewLength=\(self.previewLength(preview)) " +
            "loadingVisible=\(self.loadingIndicatorVisible(preview))"
        )
    }

    /// T3 — multi-cycle stability: A → B → A → B → A. Every
    /// re-activation must converge to a populated preview without
    /// ever leaving the loading indicator visible after the budget.
    func test_T3_multipleSwitches_previewAlwaysSettles() {
        let docA = makeDoc(content: buildMarkdown(chapters: 20), name: "T3-A")
        let docB = makeDoc(content: buildMarkdown(chapters: 20), name: "T3-B")

        workspace.open(docA)
        container.applyDocument(workspace.activeDocument)
        XCTAssertTrue(
            wait(timeout: 10) { docA.renderedContent != nil },
            "Precondition T3: A's initial parse must complete"
        )
        workspace.open(docB)
        container.applyDocument(workspace.activeDocument)
        XCTAssertTrue(
            wait(timeout: 10) { docB.renderedContent != nil },
            "Precondition T3: B's initial parse must complete"
        )

        guard let preview = container.previewViewController else {
            XCTFail("Preview view controller missing")
            return
        }

        let cycles: [Int] = [0, 1, 0, 1, 0]
        for (i, idx) in cycles.enumerated() {
            activate(idx)
            let activeDoc = self.workspace.activeDocument
            let settled = wait(timeout: 10) {
                activeDoc?.renderedContent != nil
                    && self.previewLength(preview) > 0
                    && !self.loadingIndicatorVisible(preview)
            }
            XCTAssertTrue(
                settled,
                "T3 cycle #\(i + 1) (activate idx=\(idx)): preview must settle. " +
                "renderedContent=\(activeDoc?.renderedContent != nil ? "set" : "nil") " +
                "previewLength=\(self.previewLength(preview)) " +
                "loadingVisible=\(self.loadingIndicatorVisible(preview))"
            )
        }
    }

    /// T4 — the loading indicator shows synchronously when a tab is
    /// activated whose `renderedContent` was dropped by deactivation,
    /// even before the async re-render completes. Without this the
    /// user sees an empty preview pane during the gap.
    func test_T4_reactivation_showsLoadingIndicatorImmediately() {
        let docA = makeDoc(content: buildMarkdown(chapters: 30), name: "T4-A")
        let docB = makeDoc(content: "# Other\n\nSmall.", name: "T4-B")

        workspace.open(docA)
        container.applyDocument(workspace.activeDocument)
        XCTAssertTrue(
            wait(timeout: 10) { docA.renderedContent != nil },
            "Precondition T4: A's parse must complete"
        )
        workspace.open(docB)
        container.applyDocument(workspace.activeDocument)

        // Switch back to A — its renderedContent has been dropped.
        activate(0)
        XCTAssertNil(docA.renderedContent,
                     "Precondition T4: A's renderedContent dropped on deactivate")
        // ApplyDocument should have shown the loading indicator OR
        // the rerender already produced rendered content (race-tolerant
        // assertion).
        guard let preview = container.previewViewController else {
            XCTFail("Preview view controller missing")
            return
        }
        let initialState = loadingIndicatorVisible(preview) || previewLength(preview) > 0
        XCTAssertTrue(
            initialState,
            "T4: on re-activation the preview must show either the loading indicator or already-rendered content (not a blank pane)"
        )
    }
}
