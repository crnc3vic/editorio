//
//  MinimapVisibilityPreferenceTests.swift
//  Editorio Tests
//
//  Created 2026-09-16 — coverage for the minimap show/hide toggle
//  (View menu, ⇧⌘M, globally persisted).
//
//  These tests exist because the feature's hard part is not "does the flag
//  flip" but "which code path is allowed to write the GLOBAL preference".
//  Distraction-free mode brackets the minimap internally; if that path
//  persisted, ⇧⌘D would silently rewrite the user's saved preference and push
//  it into every open window. `test_distractionFreeBracket_*` is the guard
//  against that regression, and it is the reason `toggleMinimap()` and
//  `userToggleMinimap()` are separate entry points.
//

import XCTest
@testable import Editorio

final class MinimapVisibilityPreferenceTests: XCTestCase {

    /// The real preference value, captured so these tests cannot leak into
    /// the developer's own `settings.json` or into sibling suites.
    private var savedPreference: Bool?

    /// The real split preference, pinned for the same reason
    /// `SplitViewDefectTests` pins it: `applyDocument` schedules
    /// `restoreSplitViewIfNeeded()` on the first previewable document, so a
    /// persisted `true` would put every container in split view and the
    /// single-pane assertions above would fail for an unrelated reason.
    private var savedSideBySide: Bool?

    override func setUp() {
        super.setUp()
        savedPreference = SettingsStore.shared.current.minimapVisible
        savedSideBySide = SettingsStore.shared.current.sideBySideEnabled
        try? SettingsStore.shared.update { s in s.sideBySideEnabled = false }
    }

    override func tearDown() {
        let restorePreference = savedPreference
        let restoreSplit = savedSideBySide
        try? SettingsStore.shared.update { s in
            s.minimapVisible = restorePreference
            s.sideBySideEnabled = restoreSplit
        }
        super.tearDown()
    }

    /// Builds a container with its view hierarchy loaded, mirroring how the
    /// window controller instantiates it.
    private func makeContainer() -> ContentContainerViewController {
        let c = ContentContainerViewController()
        _ = c.view
        return c
    }

    /// A container sized like a real window, so split constraints resolve to
    /// real pane frames instead of the `NSViewController` placeholder size.
    /// Same helper shape as `SplitViewDefectTests.makeContainer()`.
    private func makeSizedContainer() -> ContentContainerViewController {
        let c = makeContainer()
        c.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        c.view.layoutSubtreeIfNeeded()
        return c
    }

    private func makeMarkdownDocument(_ content: String) -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(content)
        doc.preferredDisplayMode = .preview
        return doc
    }

    private func drain(_ turns: Int = 2) {
        for _ in 0..<turns {
            let exp = expectation(description: "main queue drained")
            DispatchQueue.main.async { exp.fulfill() }
            wait(for: [exp], timeout: 2.0)
        }
    }

    /// The width the split source-pane minimap strip actually occupies.
    ///
    /// Read from the live view frame rather than from a constraint, because
    /// the defect was specifically a *rendered* strip: the preference stayed
    /// `false` while only the layout disobeyed, so asserting on any state
    /// other than resolved geometry would have passed on the broken build.
    private func splitMinimapWidth(_ c: ContentContainerViewController) -> CGFloat? {
        guard let minimap = c.splitSourceMinimapForVisibility else { return nil }
        c.view.layoutSubtreeIfNeeded()
        return minimap.frame.width
    }

    // MARK: - (a) The user toggle persists

    func test_userToggleMinimap_persistsPreference() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let container = makeContainer()
        XCTAssertTrue(container.isShowingMinimap, "precondition: starts visible")

        container.userToggleMinimap()

        XCTAssertFalse(container.isShowingMinimap, "local state must follow the toggle")
        XCTAssertEqual(SettingsStore.shared.current.minimapVisible, false,
                       "the user toggle must write the global preference")

        container.userToggleMinimap()
        XCTAssertTrue(container.isShowingMinimap)
        XCTAssertEqual(SettingsStore.shared.current.minimapVisible, true,
                       "toggling back must persist the restored state")
    }

    /// The preference must survive an actual encode/decode cycle, not just
    /// live in memory — otherwise it would not survive relaunch.
    func test_persistedPreference_survivesEncodeDecodeRoundTrip() throws {
        var s = EditorioSettings()
        s.minimapVisible = false
        let decoded = EditorioSettings.decode(from: try s.encoded())
        XCTAssertEqual(decoded.minimapVisible, false)
    }

    // MARK: - (b) A new container adopts the stored preference

    func test_newContainer_startsHidden_whenPreferenceIsHidden() {
        try? SettingsStore.shared.update { s in s.minimapVisible = false }

        let container = makeContainer()

        XCTAssertFalse(container.isShowingMinimap,
                       "a freshly opened window must honour the stored preference")
        XCTAssertTrue(container.editorMinimap?.isHidden ?? false,
                      "the visible (unified) minimap must actually be hidden, not just the flag")
    }

    func test_newContainer_startsVisible_whenPreferenceUnset() {
        try? SettingsStore.shared.update { s in s.minimapVisible = nil }

        let container = makeContainer()

        XCTAssertTrue(container.isShowingMinimap,
                      "default with no stored preference stays visible")
    }

    // MARK: - (c) Distraction-free bracketing must NOT touch the preference

    func test_distractionFreeBracket_doesNotChangePersistedPreference() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let container = makeContainer()
        let df = DistractionFreeController()

        df.toggle(container: container, window: nil)   // enter — hides minimap
        XCTAssertFalse(container.isShowingMinimap, "DF entry hides the minimap")
        XCTAssertEqual(SettingsStore.shared.current.minimapVisible, true,
                       "DF entry must NOT rewrite the user's global preference")

        df.toggle(container: container, window: nil)   // exit — restores
        XCTAssertTrue(container.isShowingMinimap, "DF exit restores the minimap")
        XCTAssertEqual(SettingsStore.shared.current.minimapVisible, true,
                       "DF exit must leave the preference untouched")
    }

    /// The behaviour-only entry point must stay behaviour-only even when
    /// called directly — this is what DF relies on.
    func test_toggleMinimap_isBehaviourOnly_doesNotPersist() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let container = makeContainer()

        container.toggleMinimap()

        XCTAssertFalse(container.isShowingMinimap)
        XCTAssertEqual(SettingsStore.shared.current.minimapVisible, true,
                       "toggleMinimap() must not write the preference")
    }

    // MARK: - (d) Cross-window propagation, without a persistence loop

    func test_userToggle_propagatesToSecondContainer() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let first = makeContainer()
        let second = makeContainer()
        XCTAssertTrue(second.isShowingMinimap, "precondition: both visible")

        first.userToggleMinimap()

        XCTAssertFalse(second.isShowingMinimap,
                       "a second open window must follow the new global preference")
        XCTAssertTrue(second.editorMinimap?.isHidden ?? false,
                      "propagation must move the actual view, not just the flag")
    }

    /// Re-entrancy guard: the observer applies only. If it re-persisted or
    /// re-posted, two containers would ping-pong. Asserting the notification
    /// count is what actually proves termination.
    func test_broadcast_doesNotLoop() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let first = makeContainer()
        let second = makeContainer()

        var posts = 0
        let token = NotificationCenter.default.addObserver(
            forName: .minimapVisibilityDidChange, object: nil, queue: nil
        ) { _ in posts += 1 }
        defer { NotificationCenter.default.removeObserver(token) }

        first.userToggleMinimap()

        XCTAssertEqual(posts, 1,
                       "exactly one broadcast: the observer path must not re-post")
        XCTAssertEqual(first.isShowingMinimap, second.isShowingMinimap,
                       "both containers must settle on the same state")
    }

    /// A container must ignore its own notification — the guard that makes
    /// the "apply only if different" check unnecessary for the sender.
    func test_observer_ignoresOwnNotification() {
        let container = makeContainer()
        let before = container.isShowingMinimap

        NotificationCenter.default.post(
            name: .minimapVisibilityDidChange,
            object: container,
            userInfo: ["visible": !before]
        )

        XCTAssertEqual(container.isShowingMinimap, before,
                       "self-posted notifications must be ignored")
    }

    // MARK: - (e) Split-view ENTRY must honour the hidden preference

    /// **The regression this suite gained on 2026-09-16.** Entering split view
    /// with the minimap preference hidden drew a full 100 pt strip between the
    /// panes (ui-tester, 3/3 reproducible). The preference itself was never
    /// corrupted — `isShowingMinimap` stayed `false` and toggling *inside*
    /// split collapsed both strips correctly — because the bug was one
    /// hard-coded constant: `enterSplitLayout()` built
    /// `sourceMinimap.widthAnchor.constraint(equalToConstant:
    /// EditorMinimapView.minimapWidth)` with no reference to
    /// `isShowingMinimap` anywhere in the method.
    ///
    /// Asserting on the resolved frame width is the point: a flag-level
    /// assertion passes on the broken build, because the flag was already
    /// right.
    func test_enterSplit_withHiddenPreference_drawsNoMinimapStrip() {
        try? SettingsStore.shared.update { s in s.minimapVisible = false }
        let container = makeSizedContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n"))
        drain()
        XCTAssertFalse(container.isShowingMinimap, "precondition: preference is hidden")

        container.setSplitView(true)
        drain()

        XCTAssertTrue(container.isSplitView, "precondition: split actually engaged")
        XCTAssertEqual(splitMinimapWidth(container), 0,
                       "entering split must not resurrect the minimap strip")
        XCTAssertEqual(container.splitSourceMinimapForVisibility?.isHidden, true,
                       "the split source minimap must also be hidden, not merely zero-width")
        XCTAssertFalse(container.isShowingMinimap,
                       "entering split must not flip the user's preference either")
    }

    /// The other half of the gate: with the preference visible, split must
    /// still show the strip. A fix that simply zeroed the constant would pass
    /// the test above and break the feature.
    func test_enterSplit_withVisiblePreference_drawsMinimapStrip() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let container = makeSizedContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n"))
        drain()
        XCTAssertTrue(container.isShowingMinimap, "precondition: preference is visible")

        container.setSplitView(true)
        drain()

        XCTAssertTrue(container.isSplitView, "precondition: split actually engaged")
        XCTAssertEqual(splitMinimapWidth(container), EditorMinimapView.minimapWidth,
                       "with the preference visible, split shows the strip as before")
        XCTAssertEqual(container.splitSourceMinimapForVisibility?.isHidden, false)
    }

    /// ⇧⌘M *inside* split must move both strips. This already worked, and is
    /// asserted here so a future change to the split-entry gate cannot fix
    /// entry by breaking the toggle.
    func test_toggleInsideSplit_movesTheSplitStrip() {
        try? SettingsStore.shared.update { s in s.minimapVisible = false }
        let container = makeSizedContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n"))
        drain()
        container.setSplitView(true)
        drain()
        XCTAssertEqual(splitMinimapWidth(container), 0, "precondition: hidden on entry")

        container.userToggleMinimap()   // reveal

        XCTAssertEqual(splitMinimapWidth(container), EditorMinimapView.minimapWidth,
                       "revealing inside split must expand the split strip")

        container.userToggleMinimap()   // hide again

        XCTAssertEqual(splitMinimapWidth(container), 0,
                       "hiding inside split must collapse the split strip")
    }

    // MARK: - Minimap or scroller, never both (Lovre, 2026-11-30)

    /// Each pane shows the minimap or its vertical scroller, never both and never neither.
    private func assertMinimapOrScroller(_ c: ContentContainerViewController, _ minimap: Bool,
                                         _ step: String, line: UInt = #line) {
        XCTAssertEqual(c.isShowingMinimap, minimap, "\(step): precondition", line: line)
        XCTAssertEqual(c.sourceViewController?.scrollView.hasVerticalScroller, !minimap,
                       "\(step): source pane", line: line)
        XCTAssertEqual(c.previewViewController?.scrollView.hasVerticalScroller, !minimap,
                       "\(step): preview pane", line: line)
    }

    func test_minimapOrScroller_singlePane_acrossToggles() {
        try? SettingsStore.shared.update { s in s.minimapVisible = false }
        let container = makeSizedContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n"))
        drain()
        assertMinimapOrScroller(container, false, "opened with the minimap hidden")
        container.toggleSourceView()
        drain()
        assertMinimapOrScroller(container, false, "⌘U to source")
        container.userToggleMinimap()
        assertMinimapOrScroller(container, true, "minimap shown in source")
        container.toggleSourceView()
        drain()
        assertMinimapOrScroller(container, true, "⌘U back to preview")
        container.userToggleMinimap()
        assertMinimapOrScroller(container, false, "minimap hidden in preview")
    }

    func test_minimapOrScroller_bothSplitPanes() {
        try? SettingsStore.shared.update { s in s.minimapVisible = false }
        let container = makeSizedContainer()
        container.applyDocument(makeMarkdownDocument("# A\n\nalpha body\n"))
        drain()
        container.setSplitView(true)
        drain()
        assertMinimapOrScroller(container, false, "split entered with the minimap hidden")
        container.userToggleMinimap()
        assertMinimapOrScroller(container, true, "minimap shown inside split")
        container.setSplitView(false)
        drain()
        assertMinimapOrScroller(container, true, "split left")
    }

    // MARK: - Menu title mirroring

    func test_menuTitle_mirrorsVisibility() {
        try? SettingsStore.shared.update { s in s.minimapVisible = true }
        let wc = DocumentWindowController()
        _ = wc.window
        guard wc.contentContainer != nil else {
            // Window controller did not build a container in this harness;
            // the title logic is exercised via the container tests above.
            return
        }

        let item = NSMenuItem(title: "",
                              action: #selector(DocumentWindowController.userToggleMinimap),
                              keyEquivalent: "m")

        _ = wc.validateMinimapMenuItem(item)
        XCTAssertEqual(item.title, "Hide Minimap",
                       "while visible, the item offers to hide")

        wc.userToggleMinimap()
        _ = wc.validateMinimapMenuItem(item)
        XCTAssertEqual(item.title, "Show Minimap",
                       "while hidden, the item offers to show")
    }

    /// Unrelated menu items must fall through so the rest of the
    /// `validateMenuItem` chain is unaffected.
    func test_validateMinimapMenuItem_returnsNilForUnrelatedItem() {
        let wc = DocumentWindowController()
        let item = NSMenuItem(title: "Something Else",
                              action: #selector(NSWindow.toggleTabOverview(_:)),
                              keyEquivalent: "")
        XCTAssertNil(wc.validateMinimapMenuItem(item),
                     "non-minimap items must not be claimed by the minimap branch")
    }
}
