//
//  ModePillSyncTests.swift
//  EditorioTests
//
//  D-077 (2026-09-28): the Source/Preview pills in the tab bar's trailing zone
//  froze on the last *clicked* mode, because ⌘U
//  (`ContentContainerViewController.toggleSourceView`) flipped the view without
//  writing the tab's display-mode pin or refreshing the bar — the
//  "toggle/view desync" class. Invariant held here on both entry points:
//  rendered view == highlighted pill == the tab's remembered mode after every
//  toggle, and a pill click still switches exactly once (no feedback loop
//  through the bar refresh that ⌘U now triggers).
//
//  D-078 (2026-09-29), same class: the status bar's `Ln` is another surface
//  that must follow a mode switch. Entering Source only un-hides the text
//  view, so no selection notification fires and `Ln` kept its old value.
//

@testable import Editorio
import XCTest

final class ModePillSyncTests: XCTestCase {
    private var container: ContentContainerViewController!
    private var workspace: WorkspaceController!
    private var doc: MarkdownDocument!
    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        // Default Preview is the reported repro. Split is pinned off because
        // `applyDocument` schedules a split restore that would otherwise follow
        // the real settings.json. Both restored in tearDown.
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.sideBySideEnabled = false
        }
        // Document recipe: ContentContainerTests.makeMarkdownDocument. Six
        // lines, no trailing newline, so the end-of-document caret is on
        // `Ln 6`, which can't be mistaken for the initial `Ln 1` (D-078).
        doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll("# Title\n\nline 3\nline 4\nline 5\nline 6")
        workspace = WorkspaceController()
        workspace.open(doc)
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        // Production wiring: DocumentWindowController attaches the bar to the
        // workspace, then pushes the active document into the container.
        container.tabBarView!.attach(to: workspace)
        container.applyDocument(workspace.activeDocument)
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    func test_commandU_movesPillHighlight() {
        XCTAssertFalse(container.isShowingSource, "precondition: default Preview")
        XCTAssertEqual(container.tabBarView!.trailingZone.activeMode, .preview, "precondition")
        container.toggleSourceView()
        assertViewPillAndPinAgree(on: .source)
        // The switch animation must finish, or the in-flight guard drops the
        // next toggle (headless it took ~670 ms, not the nominal 0.2 s).
        let deadline = Date().addingTimeInterval(2)
        while container.isAnimatingViewSwitch, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertFalse(container.isAnimatingViewSwitch, "switch animation must settle within 2 s")
        container.toggleSourceView()
        assertViewPillAndPinAgree(on: .preview)
    }

    func test_pillClick_stillSwitchesMode_andDoesNotLoop() {
        let bar = container.tabBarView!
        let sourcePill = bar.trailingZone.pills()[0]
        // `performViewSwitch` bumps the find-target generation exactly once, so
        // the generation counts real view switches.
        let switchesBefore = container.findTargetGeneration
        bar.tabPillView(sourcePill, didActivateModeToggle: .source)
        assertViewPillAndPinAgree(on: .source)
        XCTAssertEqual(container.findTargetGeneration, switchesBefore + 1, "exactly one switch per click")
        bar.tabPillView(sourcePill, didActivateModeToggle: .source)
        assertViewPillAndPinAgree(on: .source)
        XCTAssertEqual(container.findTargetGeneration, switchesBefore + 1, "re-clicking the active pill is a no-op")
    }

    /// D-079: a mode-only change must NOT tear down and rebuild the tab pills
    /// (they never render the mode); only the trailing-zone pills repaint.
    /// The tab pill instance survives ⌘U, while the highlight still moves.
    func test_commandU_doesNotRebuildTabPills() {
        let bar = container.tabBarView!
        let before = bar.tabsZone.orderedPills()
        XCTAssertEqual(before.count, 1, "precondition: one tab pill")
        container.toggleSourceView()
        let after = bar.tabsZone.orderedPills()
        XCTAssertEqual(after.count, 1)
        XCTAssertTrue(before[0] === after[0],
                      "D-079: ⌘U must not rebuild the tab pills — same instance expected")
        XCTAssertEqual(bar.trailingZone.activeMode, .source, "trailing pills still repaint")
    }

    /// D-078: `Ln` must name the caret line the moment Source comes on screen.
    /// The caret moves here without a notification (`stillSelecting`): with one
    /// the label would follow at once and mask the bug.
    func test_commandU_intoSource_statusBarLineMatchesCaret() {
        let source = container.sourceViewController!
        let end = NSRange(location: (source.textView.string as NSString).length, length: 0)
        source.textView.setSelectedRange(end, affinity: .downstream, stillSelecting: true)
        let expected = "Ln \(source.caretLineColumn.line)"
        XCTAssertNotEqual(lineLabel(), expected, "precondition: label stale before the switch")
        container.toggleSourceView()
        let deadline = Date().addingTimeInterval(2)
        while container.isAnimatingViewSwitch, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(container.isShowingSource, "precondition: now in Source")
        XCTAssertEqual(lineLabel(), expected, "D-078: Ln must follow the caret on entering Source")
    }

    /// The status bar `Ln` label, found like `ContentContainerTests.allLabels`.
    private func lineLabel() -> String? {
        func labels(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { sub in ((sub as? NSTextField).map { [$0] } ?? []) + labels(in: sub) }
        }
        return labels(in: container.statusBar!).first { $0.stringValue.hasPrefix("Ln ") }?.stringValue
    }

    private func assertViewPillAndPinAgree(on mode: TabDisplayMode, line: UInt = #line) {
        XCTAssertEqual(container.isShowingSource, mode == .source, "rendered view", line: line)
        XCTAssertEqual(container.tabBarView!.trailingZone.activeMode, mode, "highlighted pill", line: line)
        XCTAssertEqual(doc.preferredDisplayMode, mode, "tab's remembered mode", line: line)
    }
}
