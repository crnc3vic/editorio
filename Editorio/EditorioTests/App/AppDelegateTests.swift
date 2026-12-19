//
//  AppDelegateTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class AppDelegateTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: AppDelegate!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = AppDelegate()
    }
    
    override func tearDown() {
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_init_shouldNotBeNil() {
        // Given/When
        let appDelegate = AppDelegate()
        
        // Then
        XCTAssertNotNil(appDelegate, "AppDelegate should initialize")
    }
    
    // MARK: - Application Lifecycle Tests
    
    func test_applicationShouldOpenUntitledFile_returnsFalseInTestMode() {
        // Given/When
        let result = sut.applicationShouldOpenUntitledFile(NSApp)
        
        // Then — returns false during test runs because AppDelegate.isRunningTests is true,
        // preventing untitled documents from opening and interfering with the test host.
        // In production (isRunningTests == false) this returns true (standard text editor behavior).
        XCTAssertFalse(result, "Should return false in test mode to prevent untitled documents from interfering with tests")
    }
    
    func test_applicationShouldTerminateAfterLastWindowClosed_returnsFalseInTestMode() {
        // Given/When
        let result = sut.applicationShouldTerminateAfterLastWindowClosed(NSApp)
        
        // Then — returns false during test runs because AppDelegate.isRunningTests is true,
        // preventing the app host from terminating when test windows close.
        // In production (isRunningTests == false) this returns true.
        XCTAssertFalse(result, "Should return false in test mode to prevent app termination during test runs")
    }
    
    // MARK: - Menu Setup Tests (Bug Fix #1: Menu Bar Fix)
    
    func test_applicationWillFinishLaunching_createsMainMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        
        // When
        sut.applicationWillFinishLaunching(notification)
        
        // Then
        XCTAssertNotNil(NSApp.mainMenu, "Main menu should be created")
    }
    
    func test_mainMenu_hasApplicationMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let mainMenu = NSApp.mainMenu
        
        // Then - first item should be the app menu
        XCTAssertNotNil(mainMenu?.items.first, "Main menu should have items")
        XCTAssertNotNil(mainMenu?.items.first?.submenu, "First item should have submenu (app menu)")
    }
    
    func test_mainMenu_hasFileMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        
        // Then
        XCTAssertNotNil(fileMenu, "File menu should exist")
    }
    
    func test_mainMenu_hasEditMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        
        // Then
        XCTAssertNotNil(editMenu, "Edit menu should exist")
    }
    
    func test_mainMenu_hasViewMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        
        // Then
        XCTAssertNotNil(viewMenu, "View menu should exist")
    }
    
    func test_mainMenu_hasWindowMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let windowMenu = findMenu(titled: "Window")
        
        // Then
        XCTAssertNotNil(windowMenu, "Window menu should exist")
    }
    
    func test_mainMenu_hasHelpMenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let helpMenu = findMenu(titled: "Help")
        
        // Then
        XCTAssertNotNil(helpMenu, "Help menu should exist")
    }
    
    // MARK: - File Menu Items Tests
    
    func test_fileMenu_hasNewItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newItem = fileMenu?.items.first { $0.title == "New" }
        
        // Then
        XCTAssertNotNil(newItem, "File menu should have New item")
        XCTAssertEqual(newItem?.keyEquivalent, "n", "New should have ⌘N shortcut")
    }
    
    func test_fileMenu_hasOpenItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let openItem = fileMenu?.items.first { $0.title == "Open…" }
        
        // Then
        XCTAssertNotNil(openItem, "File menu should have Open item")
        XCTAssertEqual(openItem?.keyEquivalent, "o", "Open should have ⌘O shortcut")
    }
    
    func test_fileMenu_hasOpenRecentSubmenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let openRecentItem = fileMenu?.items.first { $0.title == "Open Recent" }
        
        // Then
        XCTAssertNotNil(openRecentItem, "File menu should have Open Recent item")
        XCTAssertNotNil(openRecentItem?.submenu, "Open Recent should have submenu")
    }
    
    func test_fileMenu_hasCloseItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let closeItem = fileMenu?.items.first { $0.title == "Close" }
        
        // Then
        XCTAssertNotNil(closeItem, "File menu should have Close item")
        XCTAssertEqual(closeItem?.keyEquivalent, "w", "Close should have ⌘W shortcut")
    }
    
    func test_fileMenu_hasSaveItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let saveItem = fileMenu?.items.first { $0.title == "Save" }
        
        // Then
        XCTAssertNotNil(saveItem, "File menu should have Save item")
        // Fix A3 (2026-08-23): the menu item carries "s" so the menu DISPLAYS ⌘S.
        // Execution still goes through the NSEvent local monitor in
        // applicationDidFinishLaunching (AppDelegate.swift), which consumes the
        // event before menu dispatch — the key equivalent here is the affordance.
        XCTAssertEqual(saveItem?.keyEquivalent, "s", "Save menu item should display ⌘S (Fix A3; execution via event monitor)")
    }
    
    func test_fileMenu_hasSaveAsItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let saveAsItem = fileMenu?.items.first { $0.title == "Save As…" }
        
        // Then
        XCTAssertNotNil(saveAsItem, "File menu should have Save As item")
        // Fix A3 (2026-08-23): the menu item carries "S" (uppercase = ⇧⌘S display).
        // Execution goes through the NSEvent local monitor; see test_fileMenu_hasSaveItem.
        XCTAssertEqual(saveAsItem?.keyEquivalent, "S", "Save As menu item should display ⇧⌘S (Fix A3; execution via event monitor)")
    }
    
    // MARK: - Edit Menu Items Tests
    
    func test_editMenu_hasUndoItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let undoItem = editMenu?.items.first { $0.title == "Undo" }
        
        // Then
        XCTAssertNotNil(undoItem, "Edit menu should have Undo item")
        XCTAssertEqual(undoItem?.keyEquivalent, "z", "Undo should have ⌘Z shortcut")
    }
    
    func test_editMenu_hasRedoItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let redoItem = editMenu?.items.first { $0.title == "Redo" }
        
        // Then
        XCTAssertNotNil(redoItem, "Edit menu should have Redo item")
        XCTAssertEqual(redoItem?.keyEquivalent, "z", "Redo should have Z key")
        XCTAssertTrue(redoItem?.keyEquivalentModifierMask.contains(.shift) ?? false, "Redo should have Shift modifier")
    }
    
    func test_editMenu_hasCutItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let cutItem = editMenu?.items.first { $0.title == "Cut" }
        
        // Then
        XCTAssertNotNil(cutItem, "Edit menu should have Cut item")
        XCTAssertEqual(cutItem?.keyEquivalent, "x", "Cut should have ⌘X shortcut")
    }
    
    func test_editMenu_hasCopyItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let copyItem = editMenu?.items.first { $0.title == "Copy" }
        
        // Then
        XCTAssertNotNil(copyItem, "Edit menu should have Copy item")
        XCTAssertEqual(copyItem?.keyEquivalent, "c", "Copy should have ⌘C shortcut")
    }
    
    func test_editMenu_hasPasteItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let pasteItem = editMenu?.items.first { $0.title == "Paste" }
        
        // Then
        XCTAssertNotNil(pasteItem, "Edit menu should have Paste item")
        XCTAssertEqual(pasteItem?.keyEquivalent, "v", "Paste should have ⌘V shortcut")
    }
    
    func test_editMenu_hasSelectAllItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let selectAllItem = editMenu?.items.first { $0.title == "Select All" }
        
        // Then
        XCTAssertNotNil(selectAllItem, "Edit menu should have Select All item")
        XCTAssertEqual(selectAllItem?.keyEquivalent, "a", "Select All should have ⌘A shortcut")
    }
    
    func test_editMenu_hasFindSubmenu() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let editMenu = findMenu(titled: "Edit")
        let findItem = editMenu?.items.first { $0.title == "Find" }
        
        // Then
        XCTAssertNotNil(findItem, "Edit menu should have Find item")
        XCTAssertNotNil(findItem?.submenu, "Find should have submenu")
    }
    
    // MARK: - View Menu Items Tests
    
    /// D-054 resolved (2026-09-16): the minimap View-menu item is back, now
    /// as a persisted user preference bound to ⇧⌘M. The title is
    /// state-dependent ("Hide Minimap" visible / "Show Minimap" hidden,
    /// mirrored by `DocumentWindowController.validateMenuItem`), so this
    /// accepts either — pinning one title is what made the old version stale.
    /// Deliberately dense: this file is over the §6 cap and may not grow, so
    /// the ⇧⌘M modifier check asserts the exact mask in one comparison
    /// (which also proves ⌥ is absent, i.e. the old ⌥⌘M binding is retired).
    func test_viewMenu_hasMinimapItem() {
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        let viewMenu = findMenu(titled: "View")
        let item = viewMenu?.items.first { $0.title == "Hide Minimap" || $0.title == "Show Minimap" }
        XCTAssertNotNil(item, "View menu should have a Show/Hide Minimap item")
        XCTAssertEqual(item?.keyEquivalent, "m", "Minimap item should use the M key")
        XCTAssertEqual(item?.keyEquivalentModifierMask, [.command, .shift], "Minimap item is ⇧⌘M")
    }
    
    func test_viewMenu_hasSourceItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let sourceItem = viewMenu?.items.first { $0.title == "View Source" }
        
        // Then
        XCTAssertNotNil(sourceItem, "View menu should have View Source item")
        XCTAssertEqual(sourceItem?.keyEquivalent, "u", "View Source should have ⌘U shortcut")
    }
    
    func test_viewMenu_hasZoomInItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let zoomInItem = viewMenu?.items.first { $0.title == "Zoom In" }
        
        // Then
        XCTAssertNotNil(zoomInItem, "View menu should have Zoom In item")
        XCTAssertEqual(zoomInItem?.keyEquivalent, "=", "Zoom In should have ⌘= shortcut")
        XCTAssertEqual(zoomInItem?.isHidden, false, "Primary Zoom In item must stay visible")
    }

    /// ⌘+ (⇧⌘= on a US layout) must zoom in too. AppKit matches key equivalents
    /// against `charactersIgnoringModifiers`, which keeps Shift, so "+" needs its
    /// own item — served by a hidden alias with `allowsKeyEquivalentWhenHidden`
    /// so exactly ONE "Zoom In" row is visible (cf. the 2026-05-21 duplicate
    /// sidebar-item incident).
    func test_viewMenu_hasHiddenZoomInPlusAlias() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)

        // When
        let viewMenu = findMenu(titled: "View")
        let zoomInItems = viewMenu?.items.filter { $0.title == "Zoom In" } ?? []
        let visible = zoomInItems.filter { !$0.isHidden }
        let alias = zoomInItems.first { $0.keyEquivalent == "+" }

        // Then
        XCTAssertEqual(zoomInItems.count, 2, "Expected the ⌘= item plus the hidden ⌘+ alias")
        XCTAssertEqual(visible.count, 1, "Only one Zoom In row may be visible in the View menu")
        XCTAssertEqual(visible.first?.keyEquivalent, "=", "The visible item is the ⌘= one")
        XCTAssertNotNil(alias, "A Zoom In item with keyEquivalent \"+\" must exist")
        XCTAssertTrue(alias?.isHidden ?? false, "The ⌘+ alias must be hidden")
        XCTAssertTrue(alias?.allowsKeyEquivalentWhenHidden ?? false,
                      "Hidden items are skipped for real key events without this flag (D-030)")
        XCTAssertEqual(alias?.action, #selector(DocumentWindowController.zoomIn),
                       "The alias must invoke the same zoomIn action")
        XCTAssertNil(alias?.target, "The alias routes through the responder chain")
    }
    
    func test_viewMenu_hasZoomOutItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let zoomOutItem = viewMenu?.items.first { $0.title == "Zoom Out" }
        
        // Then
        XCTAssertNotNil(zoomOutItem, "View menu should have Zoom Out item")
        XCTAssertEqual(zoomOutItem?.keyEquivalent, "-", "Zoom Out should have ⌘- shortcut")
    }
    
    func test_viewMenu_hasActualSizeItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let actualSizeItem = viewMenu?.items.first { $0.title == "Actual Size" }
        
        // Then
        XCTAssertNotNil(actualSizeItem, "View menu should have Actual Size item")
        XCTAssertEqual(actualSizeItem?.keyEquivalent, "0", "Actual Size should have ⌘0 shortcut")
    }
    
    // MARK: - Window Menu Items Tests
    
    func test_windowMenu_hasMinimizeItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let windowMenu = findMenu(titled: "Window")
        let minimizeItem = windowMenu?.items.first { $0.title == "Minimize" }
        
        // Then
        XCTAssertNotNil(minimizeItem, "Window menu should have Minimize item")
        XCTAssertEqual(minimizeItem?.keyEquivalent, "m", "Minimize should have ⌘M shortcut")
    }
    
    func test_windowMenu_hasZoomItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let windowMenu = findMenu(titled: "Window")
        let zoomItem = windowMenu?.items.first { $0.title == "Zoom" }
        
        // Then
        XCTAssertNotNil(zoomItem, "Window menu should have Zoom item")
    }
    
    func test_windowMenu_hasBringAllToFrontItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let windowMenu = findMenu(titled: "Window")
        let bringToFrontItem = windowMenu?.items.first { $0.title == "Bring All to Front" }
        
        // Then
        XCTAssertNotNil(bringToFrontItem, "Window menu should have Bring All to Front item")
    }
    
    // MARK: - Application Menu Items Tests
    
    func test_helpMenu_hasAboutItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When — About Editorio is in the Help menu (source: setupMainMenu)
        let helpMenu = findMenu(titled: "Help")
        let aboutItem = helpMenu?.items.first { $0.title.hasPrefix("About") }
        
        // Then
        XCTAssertNotNil(aboutItem, "Help menu should have About item")
    }
    
    func test_appMenu_hasServicesItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let servicesItem = appMenu?.items.first { $0.title == "Services" }
        
        // Then
        XCTAssertNotNil(servicesItem, "App menu should have Services item")
        XCTAssertNotNil(servicesItem?.submenu, "Services should have submenu")
    }
    
    func test_appMenu_hasHideItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let hideItem = appMenu?.items.first { $0.title.hasPrefix("Hide") && !$0.title.contains("Others") }
        
        // Then
        XCTAssertNotNil(hideItem, "App menu should have Hide item")
        XCTAssertEqual(hideItem?.keyEquivalent, "h", "Hide should have ⌘H shortcut")
    }
    
    func test_appMenu_hasQuitItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let appMenu = NSApp.mainMenu?.items.first?.submenu
        let quitItem = appMenu?.items.first { $0.title.hasPrefix("Quit") }
        
        // Then
        XCTAssertNotNil(quitItem, "App menu should have Quit item")
        XCTAssertEqual(quitItem?.keyEquivalent, "q", "Quit should have ⌘Q shortcut")
    }
    
    // MARK: - Services Menu Tests
    
    func test_servicesMenu_isRegistered() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // Then
        XCTAssertNotNil(NSApp.servicesMenu, "Services menu should be registered with NSApp")
    }
    
    // MARK: - Windows Menu Tests
    
    func test_windowsMenu_isRegistered() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // Then
        XCTAssertNotNil(NSApp.windowsMenu, "Windows menu should be registered with NSApp")
    }
    
    // MARK: - Help Menu Tests
    
    func test_helpMenu_isRegistered() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // Then
        XCTAssertNotNil(NSApp.helpMenu, "Help menu should be registered with NSApp")
    }
    
    // MARK: - Menu Order Tests
    
    func test_menus_areInCorrectOrder() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let menuTitles = NSApp.mainMenu?.items.map { $0.title } ?? []
        
        // Then - menus should be in standard macOS order
        XCTAssertGreaterThanOrEqual(menuTitles.count, 5, "Should have at least 5 menus")
        
        // Find indices of known menus
        let fileIndex = menuTitles.firstIndex(of: "File")
        let editIndex = menuTitles.firstIndex(of: "Edit")
        let viewIndex = menuTitles.firstIndex(of: "View")
        let windowIndex = menuTitles.firstIndex(of: "Window")
        let helpIndex = menuTitles.firstIndex(of: "Help")
        
        // Verify order: File < Edit < View < Window < Help
        if let file = fileIndex, let edit = editIndex {
            XCTAssertLessThan(file, edit, "File should come before Edit")
        }
        if let edit = editIndex, let view = viewIndex {
            XCTAssertLessThan(edit, view, "Edit should come before View")
        }
        if let view = viewIndex, let window = windowIndex {
            XCTAssertLessThan(view, window, "View should come before Window")
        }
        if let window = windowIndex, let help = helpIndex {
            XCTAssertLessThan(window, help, "Window should come before Help")
        }
    }
    
    // MARK: - Static Main Tests (Bug Fix #1)
    
    func test_staticMain_exists() {
        // The static main() function exists and can be called
        // We can't actually call it in a test because it runs the app loop
        // But we verify the class has the expected structure
        
        // Given/When
        let appDelegate = AppDelegate()
        
        // Then - AppDelegate exists and conforms to NSApplicationDelegate
        XCTAssertTrue(appDelegate is NSApplicationDelegate, "AppDelegate should conform to NSApplicationDelegate")
    }
    
    // MARK: - File Opening Tests
    
    func test_applicationOpenFile_returnsTrue() {
        // Given
        let filename = "/tmp/test.md"
        
        // When
        let result = sut.application(NSApp, openFile: filename)
        
        // Then - should return true (even if file doesn't exist, the handler accepts the request)
        XCTAssertTrue(result, "application:openFile: should return true")
    }
    
    func test_applicationOpenFiles_handlesMultipleFiles() {
        // Given
        let filenames = ["/tmp/test1.md", "/tmp/test2.md"]
        
        // When/Then - should not crash
        sut.application(NSApp, openFiles: filenames)
        
        XCTAssertTrue(true, "application:openFiles: should handle multiple files")
    }
    
    // MARK: - Tab Menu Item Tests (Tab System)
    
    func test_fileMenu_hasNewTabItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newTabItem = fileMenu?.items.first { $0.title == "New Tab" }
        
        // Then
        XCTAssertNotNil(newTabItem, "File menu should have New Tab item")
        XCTAssertEqual(newTabItem?.keyEquivalent, "t", "New Tab should have ⌘T shortcut")
    }
    
    func test_fileMenu_newTabItem_hasCorrectTarget() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newTabItem = fileMenu?.items.first { $0.title == "New Tab" }
        
        // Then
        XCTAssertTrue(newTabItem?.target === sut, "New Tab menu item target should be the AppDelegate")
    }
    
    func test_fileMenu_newTabItem_hasCommandModifier() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newTabItem = fileMenu?.items.first { $0.title == "New Tab" }
        
        // Then — default keyEquivalentModifierMask includes .command
        XCTAssertTrue(
            newTabItem?.keyEquivalentModifierMask.contains(.command) ?? false,
            "New Tab should have Command modifier"
        )
    }
    
    func test_fileMenu_newTabItem_hasCorrectAction() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newTabItem = fileMenu?.items.first { $0.title == "New Tab" }
        
        // Then — ⌘T is routed through the menu item's action, NOT through
        // the NSEvent local monitor. The action must be handleNewTabMenuClick(_:).
        XCTAssertEqual(
            newTabItem?.action,
            #selector(AppDelegate.handleNewTabMenuClick(_:)),
            "New Tab menu item action should be handleNewTabMenuClick(_:) — ⌘T routes through menu, not event monitor"
        )
    }
    
    func test_fileMenu_newTabItem_appearsAfterNew() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let fileMenu = findMenu(titled: "File")
        let newIndex = fileMenu?.items.firstIndex { $0.title == "New" }
        let newTabIndex = fileMenu?.items.firstIndex { $0.title == "New Tab" }
        
        // Then
        if let newIdx = newIndex, let tabIdx = newTabIndex {
            XCTAssertEqual(tabIdx, newIdx + 1, "New Tab should appear immediately after New in File menu")
        } else {
            XCTFail("Both New and New Tab items should exist in File menu")
        }
    }
    
    func test_viewMenu_hasShowAllTabsItem() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let showAllTabsItem = viewMenu?.items.first { $0.title == "Show All Tabs" }
        
        // Then
        XCTAssertNotNil(showAllTabsItem, "View menu should have Show All Tabs item")
    }
    
    func test_viewMenu_showAllTabs_hasCorrectAction() {
        // Given
        let notification = Notification(name: NSApplication.willFinishLaunchingNotification)
        sut.applicationWillFinishLaunching(notification)
        
        // When
        let viewMenu = findMenu(titled: "View")
        let showAllTabsItem = viewMenu?.items.first { $0.title == "Show All Tabs" }
        
        // Then
        XCTAssertEqual(
            showAllTabsItem?.action,
            #selector(NSWindow.toggleTabOverview(_:)),
            "Show All Tabs should use toggleTabOverview action"
        )
    }
    
    // MARK: - handleNewTabMenuClick Tests
    
    func test_handleNewTabMenuClick_isCallable() {
        // Given — sut created in setUp
        
        // Then — method exists and is callable
        XCTAssertTrue(
            sut.responds(to: #selector(AppDelegate.handleNewTabMenuClick(_:))),
            "AppDelegate should respond to handleNewTabMenuClick(_:)"
        )
    }
    
    func test_handleSaveMenuClick_isCallable() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(
            sut.responds(to: #selector(AppDelegate.handleSaveMenuClick(_:))),
            "AppDelegate should respond to handleSaveMenuClick(_:)"
        )
    }
    
    func test_handleSaveAsMenuClick_isCallable() {
        // Given — sut created in setUp
        
        // Then
        XCTAssertTrue(
            sut.responds(to: #selector(AppDelegate.handleSaveAsMenuClick(_:))),
            "AppDelegate should respond to handleSaveAsMenuClick(_:)"
        )
    }
    
    // MARK: - Save Handler Key Window Tests (Tab System Fix #4)
    
    func test_handleSaveMenuClick_doesNotCrash_withNoKeyWindow() {
        // Given — no key window (test environment typically has none)
        // handleSave() checks NSApp.keyWindow for a DocumentWindowController
        
        // When/Then — should silently return without crashing
        sut.handleSaveMenuClick(nil)
        
        XCTAssertTrue(true, "handleSaveMenuClick should not crash when no key window exists")
    }
    
    func test_handleSaveAsMenuClick_doesNotCrash_withNoKeyWindow() {
        // Given — no key window (test environment typically has none)
        // showSaveAsPanel() checks NSApp.keyWindow for a DocumentWindowController
        
        // When/Then — should silently return without crashing
        sut.handleSaveAsMenuClick(nil)
        
        XCTAssertTrue(true, "handleSaveAsMenuClick should not crash when no key window exists")
    }
    
    func test_handleNewTabMenuClick_doesNotCrash_withNoKeyWindow() {
        // Given — no key window; handleNewTab falls back to NSDocumentController.shared.newDocument
        // In test environment this may or may not create a document, but should not crash
        
        // When/Then — should not crash
        sut.handleNewTabMenuClick(nil)
        
        XCTAssertTrue(true, "handleNewTabMenuClick should not crash when no key window exists")
        
        // Cleanup — close any documents that may have been created by the fallback
        for doc in NSDocumentController.shared.documents {
            for wc in doc.windowControllers {
                wc.window?.orderOut(nil)
                wc.close()
            }
            doc.close()
        }
    }
    
    // MARK: - Helper Methods
    
    private func findMenu(titled title: String) -> NSMenu? {
        guard let mainMenu = NSApp.mainMenu else { return nil }
        
        for item in mainMenu.items {
            if item.title == title {
                return item.submenu
            }
        }
        return nil
    }
}
