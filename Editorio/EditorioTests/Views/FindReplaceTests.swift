//
//  FindReplaceTests.swift
//  Editorio Tests
//
//  Created on 2026-03-12.
//  rewritten for the EditorioFindBar architecture (custom
//  find bar living at the ContentContainerViewController level, never
//  occluded by the gutter / minimap).
//
//  Verifies that the built-in NSTextView find bar is disabled on every
//  text view, that the Find menu items route to the new EditorioFindBar
//  selectors, and that spec §1 layout invariants hold.
//

import XCTest
@testable import Editorio

// MARK: - Built-in find bar disabled

final class SourceViewControllerFindBarTests: XCTestCase {

    var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        _ = sut.view
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func test_textView_usesFindBar_isFalse() {
        // built-in find bar must be disabled because the
        // custom EditorioFindBar replaces it. The custom bar lives at the
        // container level and is never occluded by the gutter.
        guard let textView = sut.textView else {
            XCTFail("textView should exist after view is loaded")
            return
        }
        XCTAssertFalse(
            textView.usesFindBar,
            "Source textView.usesFindBar must be false — custom EditorioFindBar replaces it"
        )
    }

    func test_textView_isIncrementalSearchingEnabled_isTrue() {
        guard let textView = sut.textView else {
            XCTFail("textView should exist after view is loaded")
            return
        }
        XCTAssertTrue(
            textView.isIncrementalSearchingEnabled,
            "isIncrementalSearchingEnabled stays on for any textFinder fallbacks"
        )
    }
}

final class PreviewViewControllerFindBarTests: XCTestCase {

    var sut: PreviewViewController!

    override func setUp() {
        super.setUp()
        sut = PreviewViewController()
        _ = sut.view
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    func test_textView_usesFindBar_isFalse() {
        guard let textView = sut.textView else {
            XCTFail("textView should exist after view is loaded")
            return
        }
        XCTAssertFalse(
            textView.usesFindBar,
            "Preview textView.usesFindBar must be false — custom EditorioFindBar replaces it"
        )
    }

    func test_textView_isNotEditable_butStillSupportsCustomFindBar() {
        guard let textView = sut.textView else {
            XCTFail("textView should exist after view is loaded")
            return
        }
        XCTAssertFalse(textView.isEditable, "Preview text view should be read-only")
        // Custom find bar is what the user sees — usesFindBar (built-in) must
        // be off.
        XCTAssertFalse(textView.usesFindBar)
    }
}

// MARK: - AppDelegate Find Menu wiring

final class FindMenuStructureTests: XCTestCase {

    var editMenu: NSMenu!
    var findMenu: NSMenu!

    override func setUp() {
        super.setUp()

        guard let mainMenu = NSApp.mainMenu else {
            XCTFail("NSApp.mainMenu should exist (AppDelegate.setupMainMenu called in applicationWillFinishLaunching)")
            return
        }
        guard let editMenuItem = mainMenu.items.first(where: { $0.title == "Edit" }),
              let editSubmenu = editMenuItem.submenu else {
            XCTFail("Edit menu should exist in the main menu bar")
            return
        }
        editMenu = editSubmenu
        guard let findMenuItem = editSubmenu.items.first(where: { $0.title == "Find" }),
              let findSubmenu = findMenuItem.submenu else {
            XCTFail("Find submenu should exist under the Edit menu")
            return
        }
        findMenu = findSubmenu
    }

    override func tearDown() {
        editMenu = nil
        findMenu = nil
        super.tearDown()
    }

    // MARK: - Find Submenu

    func test_editMenu_containsFindSubmenu() {
        XCTAssertNotNil(findMenu, "Edit menu must contain a Find submenu")
    }

    func test_findMenu_hasCorrectTitle() {
        XCTAssertEqual(findMenu.title, "Find")
    }

    func test_findMenu_hasExpectedItemCount() {
        XCTAssertGreaterThanOrEqual(
            findMenu.items.count, 5,
            "Find menu should have at least 5 items (Find, Find and Replace, Find Next, Find Previous, Use Selection for Find)"
        )
    }

    // MARK: - Find… (⌘F) — routes to EditorioFindBar

    func test_findMenuItem_exists() {
        XCTAssertNotNil(findMenu.items.first(where: { $0.title == "Find…" }))
    }

    func test_findMenuItem_keyEquivalent_isCmdF() {
        guard let item = findMenu.items.first(where: { $0.title == "Find…" }) else {
            XCTFail("Find… menu item should exist")
            return
        }
        XCTAssertEqual(item.keyEquivalent, "f")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
        XCTAssertFalse(item.keyEquivalentModifierMask.contains(.option),
                        "⌘F (Find) must NOT use ⌥; that is reserved for Find and Replace")
    }

    func test_findMenuItem_action_isToggleEditorioFindBar() {
        guard let item = findMenu.items.first(where: { $0.title == "Find…" }) else {
            XCTFail("Find… menu item should exist")
            return
        }
        XCTAssertEqual(
            item.action,
            #selector(DocumentWindowController.toggleEditorioFindBar(_:)),
            "⌘F must toggle the custom EditorioFindBar"
        )
    }

    func test_findMenuItem_target_isNil() {
        guard let item = findMenu.items.first(where: { $0.title == "Find…" }) else {
            XCTFail("Find… menu item should exist")
            return
        }
        XCTAssertNil(item.target, "Find… target must be nil to route through the responder chain")
    }

    // MARK: - Find and Replace… (⌥⌘F) — routes to EditorioFindBar (replace mode)

    func test_findAndReplaceMenuItem_exists() {
        XCTAssertNotNil(findMenu.items.first(where: { $0.title == "Find and Replace…" }))
    }

    func test_findAndReplaceMenuItem_keyEquivalent_isOptionCmdF() {
        guard let item = findMenu.items.first(where: { $0.title == "Find and Replace…" }) else {
            XCTFail("Find and Replace… menu item should exist")
            return
        }
        XCTAssertEqual(item.keyEquivalent, "f")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.option))
    }

    func test_findAndReplaceMenuItem_action_isToggleFindReplaceBar() {
        guard let item = findMenu.items.first(where: { $0.title == "Find and Replace…" }) else {
            XCTFail("Find and Replace… menu item should exist")
            return
        }
        XCTAssertEqual(
            item.action,
            #selector(DocumentWindowController.toggleEditorioFindReplaceBar(_:)),
            "⌥⌘F must open the EditorioFindBar with replace row visible"
        )
    }

    func test_findAndReplaceMenuItem_target_isNil() {
        guard let item = findMenu.items.first(where: { $0.title == "Find and Replace…" }) else {
            XCTFail("Find and Replace… menu item should exist")
            return
        }
        XCTAssertNil(item.target,
                     "Find and Replace… target must be nil to route through the responder chain")
    }

    // MARK: - Find Next (⌘G) — routes to EditorioFindBar

    func test_findNextMenuItem_exists() {
        XCTAssertNotNil(findMenu.items.first(where: { $0.title == "Find Next" }))
    }

    func test_findNextMenuItem_action_routesToEditorioFindBar() {
        guard let item = findMenu.items.first(where: { $0.title == "Find Next" }) else {
            XCTFail("Find Next menu item should exist")
            return
        }
        XCTAssertEqual(
            item.action,
            #selector(DocumentWindowController.editorioFindNext(_:)),
            "Find Next must route to EditorioFindBar"
        )
    }

    func test_findNextMenuItem_keyEquivalent_isCmdG() {
        guard let item = findMenu.items.first(where: { $0.title == "Find Next" }) else {
            XCTFail("Find Next menu item should exist")
            return
        }
        XCTAssertEqual(item.keyEquivalent, "g")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
        XCTAssertFalse(item.keyEquivalentModifierMask.contains(.shift))
    }

    // MARK: - Find Previous (⇧⌘G) — routes to EditorioFindBar

    func test_findPreviousMenuItem_exists() {
        XCTAssertNotNil(findMenu.items.first(where: { $0.title == "Find Previous" }))
    }

    func test_findPreviousMenuItem_action_routesToEditorioFindBar() {
        guard let item = findMenu.items.first(where: { $0.title == "Find Previous" }) else {
            XCTFail("Find Previous menu item should exist")
            return
        }
        XCTAssertEqual(
            item.action,
            #selector(DocumentWindowController.editorioFindPrevious(_:)),
            "Find Previous must route to EditorioFindBar"
        )
    }

    func test_findPreviousMenuItem_keyEquivalent_isShiftCmdG() {
        guard let item = findMenu.items.first(where: { $0.title == "Find Previous" }) else {
            XCTFail("Find Previous menu item should exist")
            return
        }
        XCTAssertEqual(item.keyEquivalent, "g")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.shift))
    }

    // MARK: - Use Selection for Find (⌘E) — left as legacy NSTextView action

    func test_useSelectionForFindMenuItem_exists() {
        XCTAssertNotNil(findMenu.items.first(where: { $0.title == "Use Selection for Find" }))
    }

    func test_useSelectionForFindMenuItem_keyEquivalent_isCmdE() {
        guard let item = findMenu.items.first(where: { $0.title == "Use Selection for Find" }) else {
            XCTFail("Use Selection for Find menu item should exist")
            return
        }
        XCTAssertEqual(item.keyEquivalent, "e")
        XCTAssertTrue(item.keyEquivalentModifierMask.contains(.command))
    }

    // MARK: - Ordering

    func test_findMenu_itemOrder_findIsFirst() {
        let nonSeparator = findMenu.items.filter { !$0.isSeparatorItem }
        XCTAssertEqual(nonSeparator.first?.title, "Find…")
    }

    func test_findMenu_findAndReplace_isSecond() {
        let nonSeparator = findMenu.items.filter { !$0.isSeparatorItem }
        XCTAssertGreaterThanOrEqual(nonSeparator.count, 2)
        XCTAssertEqual(nonSeparator[1].title, "Find and Replace…")
    }
}

// MARK: - EditorioFindBar layout invariants

final class EditorioFindBarLayoutTests: XCTestCase {

    private var container: ContentContainerViewController!
    private var window: NSWindow!

    override func setUp() {
        super.setUp()
        container = ContentContainerViewController()
        // Force loadView so the layout settles with subviews installed.
        _ = container.view

        window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.contentView = container.view
        container.view.frame = NSRect(x: 0, y: 0, width: 1280, height: 720)
        container.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        window = nil
        container = nil
        super.tearDown()
    }

    /// §1.1 — at multiple window widths, the find bar's frame spans
    /// from sidebar trailing → minimap leading. Sidebar starts hidden,
    /// so the bar must extend to view.leading.
    func test_findBar_spansEditorPaneWidth_acrossWindowWidths() {
        let widths: [CGFloat] = [1280, 1440, 1728, 2560]
        for width in widths {
            window.setContentSize(NSSize(width: width, height: 720))
            container.view.frame = NSRect(x: 0, y: 0, width: width, height: 720)
            container.view.layoutSubtreeIfNeeded()

            let bar = container.showFindBar()
            container.view.layoutSubtreeIfNeeded()

            // exact equality with the editor
            // pane's content-area edges. The unified `editorMinimap`
            // replaced the legacy dead `minimapView`; we read the active
            // minimap (preferring the unified one) so the assertion
            // tracks whichever minimap is occupying the right strip.
            let expectedMinX = container.sidebarHostView?.frame.maxX ?? 0
            let expectedMaxX = container.editorMinimap?.frame.minX
                ?? container.minimapView?.frame.minX
                ?? width
            XCTAssertEqual(
                bar.frame.minX, expectedMinX, accuracy: 0.5,
                "Find bar at width \(width): leading must equal sidebarHost.trailing"
            )
            XCTAssertEqual(
                bar.frame.maxX, expectedMaxX, accuracy: 0.5,
                "Find bar at width \(width): trailing must equal minimap.leading"
            )
            XCTAssertGreaterThan(
                bar.frame.width, 200,
                "Find bar at width \(width): must have meaningful width"
            )
            // The find bar is anchored to the BOTTOM of the persistent
            // tab bar. In non-flipped
            // coordinates that means its maxY ≈ view.height - tabBar.height.
            let tabBarHeight = container.tabBarView?.frame.height ?? 0
            XCTAssertEqual(
                bar.frame.maxY, container.view.bounds.height - tabBarHeight, accuracy: 1,
                "Find bar at width \(width): must be anchored to bottom of tab bar"
            )
            container.hideFindBar()
            container.view.layoutSubtreeIfNeeded()
        }
    }

    /// §1.2 — find bar is rendered ABOVE the gutter / minimap z-order,
    /// i.e. it is the last subview added (or has a higher subview index).
    func test_findBar_zOrder_isAboveGutterAndMinimap() {
        let bar = container.showFindBar()
        container.view.layoutSubtreeIfNeeded()
        guard let allSiblings = bar.superview?.subviews else {
            XCTFail("Find bar has no superview")
            return
        }
        guard let barIndex = allSiblings.firstIndex(of: bar) else {
            XCTFail("Find bar not in subview list")
            return
        }
        // Every other sibling that exists in the editor area must come BEFORE
        // the find bar in the subview array (lower z-order).
        for (idx, view) in allSiblings.enumerated() where view !== bar {
            XCTAssertLessThan(
                idx, barIndex,
                "View \(view) (idx \(idx)) must be below the find bar (idx \(barIndex))"
            )
        }
    }

    /// §1.3 — toggling the sidebar while the find bar is open re-lays out
    /// the bar within one frame.
    func test_findBar_relayoutsAfterSidebarToggle() {
        _ = container.showFindBar()
        container.view.layoutSubtreeIfNeeded()
        let beforeMinX = container.findBar?.frame.minX ?? -1

        container.toggleSidebar()
        container.view.layoutSubtreeIfNeeded()

        let afterMinX = container.findBar?.frame.minX ?? -1
        XCTAssertNotEqual(
            beforeMinX, afterMinX,
            "Find bar leading must shift when sidebar visibility changes"
        )
    }

    /// §1.4 — toggling editor zoom doesn't change the find bar's height
    /// and the editor's top inset matches the bar height exactly.
    func test_findBar_heightStableUnderZoom_andPushesContentDown() {
        let bar = container.showFindBar()
        container.view.layoutSubtreeIfNeeded()
        let originalHeight = bar.frame.height

        // the editor's top inset equals the
        // find-bar height while the bar is open. The persistent tab bar
        // sits above the find bar, so
        // the editor's top inset is `tabBar.height + findBar.height`.
        let tabBarHeight = container.tabBarView?.frame.height ?? 0
        let sourceVC = container.sourceViewController!
        let sourceFrameInContainer = sourceVC.view.convert(sourceVC.view.bounds, to: container.view)
        let topInset = container.view.bounds.height - sourceFrameInContainer.maxY
        XCTAssertEqual(
            topInset, originalHeight + tabBarHeight, accuracy: 0.5,
            "Editor top inset (\(topInset)) must equal tab bar height (\(tabBarHeight)) plus find bar height (\(originalHeight))"
        )

        container.zoomIn()
        container.zoomIn()
        container.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(bar.frame.height, originalHeight, accuracy: 0.5,
                       "Find bar height must not change with zoom")
        XCTAssertEqual(originalHeight, EditorioFindBar.preferredHeight, accuracy: 0.5,
                       "Find bar height must equal the spec-defined preferred height")

        // Closing the find bar must restore the editor's top inset to
        // the tab bar height (the bar persists; only the find bar
        // contribution disappears).
        container.hideFindBar()
        container.view.layoutSubtreeIfNeeded()
        let restoredFrame = sourceVC.view.convert(sourceVC.view.bounds, to: container.view)
        let restoredInset = container.view.bounds.height - restoredFrame.maxY
        XCTAssertEqual(
            restoredInset, tabBarHeight, accuracy: 0.5,
            "Hiding the find bar must restore editor top inset to tab bar height (\(tabBarHeight))"
        )
    }

    /// §1.5 — the find bar's frame does not overlap any of the gutter,
    /// minimap, or scrollers.
    func test_findBar_doesNotIntersectGutterMinimapOrScrollers() {
        let bar = container.showFindBar()
        container.view.layoutSubtreeIfNeeded()

        // explicitly check the named views.
        // The gutter is a child of SourceViewController.view; minimap and
        // scrollers are direct children of the container hierarchy.
        if let sourceVC = container.sourceViewController,
           let gutter = sourceVC.view.subviews.first(where: { $0 !== sourceVC.scrollView }) {
            // Convert the gutter's frame into container coordinates.
            let gutterInContainer = gutter.convert(gutter.bounds, to: container.view)
            XCTAssertFalse(
                bar.frame.intersects(gutterInContainer),
                "Find bar must not intersect gutter view (gutter @ \(gutterInContainer), bar @ \(bar.frame))"
            )
        }

        if let minimap = container.minimapView {
            let minimapInContainer = minimap.convert(minimap.bounds, to: container.view)
            XCTAssertFalse(
                bar.frame.intersects(minimapInContainer),
                "Find bar must not intersect minimap (minimap @ \(minimapInContainer))"
            )
        }

        // Vertical scroller of the source scroll view (if any).
        if let sourceVC = container.sourceViewController,
           let scroller = sourceVC.scrollView.verticalScroller {
            let scrollerInContainer = scroller.convert(scroller.bounds, to: container.view)
            XCTAssertFalse(
                bar.frame.intersects(scrollerInContainer),
                "Find bar must not intersect vertical scroller (@ \(scrollerInContainer))"
            )
        }
    }
}

// MARK: - Preview Replace-Interface Validation Tests
//
// NSTextView.usesFindBar is now `false`, so the built-in
// find-and-replace actions (`showFindInterface`, `showReplaceInterface`)
// are gated by AppKit and inactive. The custom EditorioFindBar handles
// find; replace is intentionally out of scope for this defect (replace
// will be reintroduced as a future feature on the same custom bar).
//
// We retain a single regression check: the read-only preview must still
// reject `showReplaceInterface` (so the menu item is properly disabled
// regardless of which UI handles search).

final class PreviewReplaceInterfaceValidationTests: XCTestCase {

    var sut: PreviewViewController!

    override func setUp() {
        super.setUp()
        sut = PreviewViewController()
        _ = sut.view
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    private final class StubItem: NSObject, NSValidatedUserInterfaceItem {
        let action: Selector?
        let tag: Int
        init(action: Selector?, tag: Int) {
            self.action = action
            self.tag = tag
        }
    }

    func test_previewTextView_rejectsShowReplaceInterface() {
        guard let textView = sut.textView else {
            XCTFail("textView should exist after view is loaded")
            return
        }
        let stub = StubItem(
            action: #selector(NSTextView.performTextFinderAction(_:)),
            tag: Int(NSTextFinder.Action.showReplaceInterface.rawValue)
        )
        XCTAssertFalse(
            textView.validateUserInterfaceItem(stub),
            "Read-only preview must invalidate showReplaceInterface"
        )
    }
}
