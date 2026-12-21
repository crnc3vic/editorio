//
//  AppDelegate+Menu.swift
//  Editorio
//
//  Extracted from AppDelegate.swift on 2026-08-24 (CONTRIBUTING.md, "File size limits" ratchet —
//  AppDelegate was 498 code lines, over the 300 "Never" cap for a service, and
//  the D-E multi-file-open fix had to add to it).
//
//  This app has no MainMenu.nib, so the entire menu bar is built in code. That
//  construction is a clean, self-contained seam: it only reads `Bundle.main`
//  and targets two already-`@objc` action methods on the delegate
//  (`showAboutWindow`, `showPreferences`). Nothing here participates in the
//  application lifecycle or document opening.
//
//  Pure code motion; no behavioural change.
//

import Cocoa

extension AppDelegate {

    /// Creates the main application menu programmatically.
    /// Required because this app doesn't use a MainMenu.nib file.
    func setupMainMenu() {
        // Always create a fresh main menu to ensure proper setup
        // This is necessary because without a nib, we must build the entire menu hierarchy
        let mainMenu = NSMenu()
        NSApp.mainMenu = mainMenu
        
        let appName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "Editorio"
        
        // Application menu (required - must be first item)
        // The title of the menu item is ignored; macOS uses the app name automatically
        let appMenuItem = NSMenuItem(title: appName, action: nil, keyEquivalent: "")
        let appMenu = NSMenu(title: appName)
        appMenuItem.submenu = appMenu
        mainMenu.addItem(appMenuItem)

        // **D-F fix (2026-08-24): "About <App>" belongs FIRST in the
        // application menu.** It was only in the Help menu, which is
        // non-standard — every macOS app puts About at the top of the app menu
        // and users look for it there. The Help entry is deliberately KEPT: it
        // is harmless, some users have learned it, and both items call the same
        // action so there is one window and one code path.
        appMenu.addTargetedItem("About \(appName)", #selector(showAboutWindow), "", target: self)
        appMenu.addItem(NSMenuItem.separator())

        // Preferences (⌘,) — opens the Preferences window
        appMenu.addTargetedItem("Preferences…", #selector(showPreferences), ",", target: self)
        
        appMenu.addItem(NSMenuItem.separator())
        
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        let servicesMenu = NSMenu(title: "Services")
        servicesItem.submenu = servicesMenu
        NSApp.servicesMenu = servicesMenu
        appMenu.addItem(servicesItem)
        
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Hide \(appName)", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        let hideOthersItem = NSMenuItem(title: "Hide Others", action: #selector(NSApplication.hideOtherApplications(_:)), keyEquivalent: "h")
        hideOthersItem.keyEquivalentModifierMask = [.command, .option]
        appMenu.addItem(hideOthersItem)
        appMenu.addItem(NSMenuItem(title: "Show All", action: #selector(NSApplication.unhideAllApplications(_:)), keyEquivalent: ""))
        appMenu.addItem(NSMenuItem.separator())
        appMenu.addItem(NSMenuItem(title: "Quit \(appName)", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        
        // File menu
        let fileMenuItem = NSMenuItem(title: "File", action: nil, keyEquivalent: "")
        mainMenu.addItem(fileMenuItem)
        let fileMenu = NSMenu(title: "File")
        fileMenuItem.submenu = fileMenu
        
        // New Document (⌘N) — opens a new separate window
        fileMenu.addItem(NSMenuItem(title: "New", action: #selector(NSDocumentController.newDocument(_:)), keyEquivalent: "n"))
        
        // New Tab (⌘T) — opens a new tab in the current window
        fileMenu.addTargetedItem("New Tab", #selector(handleNewTabMenuClick(_:)), "t", target: self)
        
        // Open (⌘O)
        fileMenu.addItem(NSMenuItem(title: "Open…", action: #selector(NSDocumentController.openDocument(_:)), keyEquivalent: "o"))
        
        // Open Recent submenu
        let openRecentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        let openRecentMenu = NSMenu(title: "Open Recent")
        openRecentMenu.delegate = RecentFilesMenu.shared
        openRecentItem.submenu = openRecentMenu
        fileMenu.addItem(openRecentItem)
        
        fileMenu.addItem(NSMenuItem.separator())
        
        // Close (⌘W) — closes the **active tab** in the workspace, not
        // the window. Bound to `DocumentWindowController.closeActiveTab(_:)`
        // via the responder chain. This replaces
        // the previous binding to `NSWindow.performClose(_:)` which
        // (with our single-window-with-tabs model) terminated the app
        // on every Cmd+W.
        let closeTabItem = NSMenuItem(
            title: "Close",
            action: #selector(DocumentWindowController.closeActiveTab(_:)),
            keyEquivalent: "w"
        )
        closeTabItem.target = nil   // route through responder chain
        fileMenu.addItem(closeTabItem)

        // Close Window (⇧⌘W) — closes every tab in the workspace, then
        // closes the window. Replaces the previous "Close All" binding.
        let closeAllItem = NSMenuItem(
            title: "Close Window",
            action: #selector(DocumentWindowController.closeWindow(_:)),
            keyEquivalent: "w"
        )
        closeAllItem.keyEquivalentModifierMask = [.command, .shift]
        closeAllItem.target = nil
        fileMenu.addItem(closeAllItem)
        
        // Save (⌘S) and Save As (⇧⌘S).
        //
        // The key equivalents here are for DISPLAY — they render the
        // "⌘S" / "⇧⌘S" hint in the File menu. Execution still goes
        // through the NSEvent local monitor installed in
        // `applicationDidFinishLaunching`. That is not a double-fire:
        // AppKit dispatches `sendEvent:` → local monitors → window /
        // first-responder `performKeyEquivalent:` → menu
        // `performKeyEquivalent:`, and the monitor returns `nil`
        // (consuming the event), so the menu's key equivalent is never
        // reached by the keyboard path. Clicking the menu item still
        // routes here via `action`/`target`.
        //
        // Fix A3 (2026-08-23): these were previously `keyEquivalent: ""`,
        // so the menu showed no shortcut at all and users reported that
        // Editorio "has no ⌘S". The shortcut always worked; only the
        // affordance was missing.
        //
        // If the monitor is ever removed, verify ⌘S still saves before
        // shipping — the comment on the monitor claims menu dispatch of
        // these custom selectors was unreliable in this no-nib app.
        // `.command` is the implicit modifier for `keyEquivalent:`, so
        // Save needs no explicit mask; Save As adds `.shift`.
        fileMenu.addTargetedItem("Save", #selector(handleSaveMenuClick(_:)), "s", target: self)
        
        fileMenu.addTargetedItem("Save As…", #selector(handleSaveAsMenuClick(_:)), "S", target: self)
        
        // Revert to Saved
        fileMenu.addItem(NSMenuItem(title: "Revert to Saved", action: #selector(NSDocument.revertToSaved(_:)), keyEquivalent: ""))
        
        fileMenu.addItem(NSMenuItem.separator())
        
        // Export as PDF (⇧⌘E) and Print (⌥⌘P; ⌘P is Quick Open per spec §3).
        // Targeted at the delegate, not the responder chain: the chain resolves
        // `wc.document`, the window's first-bound document, not the visible
        // tab (blank-PDF report). See AppDelegate+Print.swift.
        let exportPDFItem = fileMenu.addTargetedItem("Export as PDF…", #selector(handleExportPDFMenuClick(_:)),
                                                     "e", target: self)
        exportPDFItem.keyEquivalentModifierMask = [.command, .shift]
        let printItem = fileMenu.addTargetedItem("Print…", #selector(handlePrintMenuClick(_:)), "p", target: self)
        printItem.keyEquivalentModifierMask = [.command, .option]
        
        // Edit menu - CRITICAL: All items must have target = nil to route through responder chain
        let editMenuItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        mainMenu.addItem(editMenuItem)
        let editMenu = NSMenu(title: "Edit")
        editMenuItem.submenu = editMenu
        
        // Undo (⌘Z) / Redo (⇧⌘Z). `target = nil` on every item here routes the
        // action through the responder chain, which is what lets the focused
        // text view handle it.
        editMenu.addResponderItem("Undo", Selector(("undo:")), "z")
        editMenu.addResponderItem("Redo", Selector(("redo:")), "z", [.command, .shift])

        editMenu.addItem(NSMenuItem.separator())

        editMenu.addResponderItem("Cut", #selector(NSText.cut(_:)), "x")
        editMenu.addResponderItem("Copy", #selector(NSText.copy(_:)), "c")
        editMenu.addResponderItem("Paste", #selector(NSText.paste(_:)), "v")
        editMenu.addResponderItem("Delete", #selector(NSText.delete(_:)), "")
        editMenu.addResponderItem("Select All", #selector(NSText.selectAll(_:)), "a")

        editMenu.addItem(NSMenuItem.separator())
        
        // Find submenu
        let findItem = NSMenuItem(title: "Find", action: nil, keyEquivalent: "")
        let findMenu = NSMenu(title: "Find")
        
        // ⌘F now toggles the custom EditorioFindBar
        // (positioned at the container level, above gutter/minimap z-order).
        findMenu.addResponderItem("Find…",
                                  #selector(DocumentWindowController.toggleEditorioFindBar(_:)), "f")
        findMenu.addResponderItem("Find and Replace…",
                                  #selector(DocumentWindowController.toggleEditorioFindReplaceBar(_:)), "f",
                                  [.command, .option])
        findMenu.addResponderItem("Find Next",
                                  #selector(DocumentWindowController.editorioFindNext(_:)), "g")
        findMenu.addResponderItem("Find Previous",
                                  #selector(DocumentWindowController.editorioFindPrevious(_:)), "g",
                                  [.command, .shift])
        let useSelectionItem = NSMenuItem(title: "Use Selection for Find", action: #selector(NSTextView.performFindPanelAction(_:)), keyEquivalent: "e")
        useSelectionItem.target = nil
        useSelectionItem.tag = Int(NSFindPanelAction.setFindString.rawValue)
        findMenu.addItem(useSelectionItem)
        
        findItem.submenu = findMenu
        editMenu.addItem(findItem)
        
        editMenu.addItem(NSMenuItem.separator())
        
        // Go To Line (⌃G) — uses the responder chain to reach DocumentWindowController.
        let goToLineItem = NSMenuItem(
            title: "Go To Line…",
            action: #selector(DocumentWindowController.showGoToLinePanel(_:)),
            keyEquivalent: "g"
        )
        goToLineItem.keyEquivalentModifierMask = [.control]
        goToLineItem.target = nil
        editMenu.addItem(goToLineItem)
        
        // Quick Open (⌘P)
        let quickOpenItem = NSMenuItem(
            title: "Quick Open…",
            action: #selector(DocumentWindowController.showQuickOpenPanel(_:)),
            keyEquivalent: "p"
        )
        quickOpenItem.target = nil
        editMenu.addItem(quickOpenItem)
        
        // Command Palette (⇧⌘P)
        let cmdPaletteItem = NSMenuItem(
            title: "Command Palette…",
            action: #selector(DocumentWindowController.showCommandPalette(_:)),
            keyEquivalent: "p"
        )
        cmdPaletteItem.keyEquivalentModifierMask = [.command, .shift]
        cmdPaletteItem.target = nil
        editMenu.addItem(cmdPaletteItem)
        
        // Project Search (⇧⌘F)
        let projectSearchItem = NSMenuItem(
            title: "Search in Project…",
            action: #selector(DocumentWindowController.showProjectSearchPanel(_:)),
            keyEquivalent: "f"
        )
        projectSearchItem.keyEquivalentModifierMask = [.command, .shift]
        projectSearchItem.target = nil
        editMenu.addItem(projectSearchItem)
        
        editMenu.addItem(NSMenuItem.separator())
        
        // Toggle Comment (⌘/) — routes through responder chain to SourceViewController
        let toggleCommentItem = NSMenuItem(
            title: "Toggle Comment",
            action: #selector(SourceViewController.toggleLineComment(_:)),
            keyEquivalent: "/"
        )
        toggleCommentItem.target = nil
        editMenu.addItem(toggleCommentItem)
        
        // Toggle Block Comment (⇧⌘/) — routes through responder chain to SourceViewController
        let toggleBlockCommentItem = NSMenuItem(
            title: "Toggle Block Comment",
            action: #selector(SourceViewController.toggleBlockComment(_:)),
            keyEquivalent: "/"
        )
        toggleBlockCommentItem.keyEquivalentModifierMask = [.command, .shift]
        toggleBlockCommentItem.target = nil
        editMenu.addItem(toggleBlockCommentItem)
        
        editMenu.addItem(NSMenuItem.separator())
        
        // Select Line (⌘L)
        let selectLineItem = NSMenuItem(
            title: "Select Line",
            action: #selector(SourceViewController.editorioSelectLine(_:)),
            keyEquivalent: "l"
        )
        selectLineItem.target = nil
        editMenu.addItem(selectLineItem)
        
        // Select Word / Next Occurrence (⌘D)
        let selectNextItem = NSMenuItem(
            title: "Select Word / Next Occurrence",
            action: #selector(SourceViewController.editorioSelectNextOccurrence(_:)),
            keyEquivalent: "d"
        )
        selectNextItem.target = nil
        editMenu.addItem(selectNextItem)
        
        FormatMenuController.shared.install(in: mainMenu)

        // View menu (will be populated by setupViewMenu)
        let viewMenuItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
        mainMenu.addItem(viewMenuItem)
        let viewMenu = NSMenu(title: "View")
        viewMenuItem.submenu = viewMenu
        
        // Window menu
        let pluginsMenuItem = NSMenuItem(title: "Plugins", action: nil, keyEquivalent: "")
        mainMenu.addItem(pluginsMenuItem)
        PluginsMenuController.shared.attach(to: pluginsMenuItem)

        let windowMenuItem = NSMenuItem(title: "Window", action: nil, keyEquivalent: "")
        mainMenu.addItem(windowMenuItem)
        let windowMenu = NSMenu(title: "Window")
        windowMenuItem.submenu = windowMenu
        NSApp.windowsMenu = windowMenu
        
        windowMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        windowMenu.addItem(NSMenuItem(title: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: ""))
        windowMenu.addItem(NSMenuItem.separator())
        windowMenu.addItem(NSMenuItem(title: "Bring All to Front", action: #selector(NSApplication.arrangeInFront(_:)), keyEquivalent: ""))

        // Tab navigation (keyboard parity with Safari and Finder tabs).
        windowMenu.addItem(NSMenuItem.separator())

        // Toggle Source / Preview (⌘⇧V), Next / Previous tab (⌘⇧] / ⌘⇧[).
        windowMenu.addResponderItem("Toggle Source / Preview",
                                    #selector(DocumentWindowController.toggleTabBarDisplayMode(_:)), "v",
                                    [.command, .shift])
        windowMenu.addResponderItem("Next Tab",
                                    #selector(DocumentWindowController.selectNextTabBarTab(_:)), "]",
                                    [.command, .shift])
        windowMenu.addResponderItem("Previous Tab",
                                    #selector(DocumentWindowController.selectPreviousTabBarTab(_:)), "[",
                                    [.command, .shift])

        // Activate Nth tab (⌘1…9). ⌘0 is reserved by the existing
        // "Actual Size" zoom reset binding — the spec calls for ⌘0 to
        // mean "activate last tab" but we keep zoom-reset to avoid a
        // user-facing regression.
        for n in 1...9 {
            let item = NSMenuItem(
                title: "Activate Tab \(n)",
                action: #selector(DocumentWindowController.activateTabBarTab(_:)),
                keyEquivalent: String(n)
            )
            item.keyEquivalentModifierMask = .command
            item.tag = n
            item.target = nil
            item.isHidden = true   // Visible via key equivalent only.
            // **D-030 fix (2026-08-24):** `isHidden = true` alone makes AppKit
            // skip the item when matching a *real* key-equivalent event, so
            // ⌘1…⌘9 were silently dead — the keystroke arrived (logged by
            // `EditorioApplication.sendEvent`) and nothing ran. Proven by A/B
            // in a bundled 30-line harness with this exact item shape:
            // hidden → no fire; visible → fires; hidden + this flag → fires.
            // (A *synthetic* event matched a hidden item, which is why earlier
            // investigations mis-cleared `isHidden`; only real events are
            // filtered.) Apple's own hidden items do the same — the injected
            // "Start Dictation…" / "Emoji & Symbols" items in this app's Edit
            // menu all carry `allowsKeyEquivalentWhenHidden = true`.
            item.allowsKeyEquivalentWhenHidden = true
            windowMenu.addItem(item)
        }
        
        
        // Help menu
        let helpMenuItem = NSMenuItem(title: "Help", action: nil, keyEquivalent: "")
        mainMenu.addItem(helpMenuItem)
        let helpMenu = NSMenu(title: "Help")
        helpMenuItem.submenu = helpMenu
        NSApp.helpMenu = helpMenu
        
        // Retained alongside the canonical application-menu entry added by the
        // D-F fix — same action, so one window and one code path.
        helpMenu.addTargetedItem("About Editorio", #selector(showAboutWindow), "", target: self)
    }
    
    func setupViewMenu() {
        // Find the View menu
        guard let mainMenu = NSApp.mainMenu else { return }
        
        var viewMenu: NSMenu?
        
        // Look for existing View menu
        for item in mainMenu.items {
            if item.title == "View" {
                viewMenu = item.submenu
                break
            }
        }
        
        // Create View menu if it doesn't exist
        if viewMenu == nil {
            let viewMenuItem = NSMenuItem(title: "View", action: nil, keyEquivalent: "")
            let newViewMenu = NSMenu(title: "View")
            viewMenuItem.submenu = newViewMenu
            
            // Insert after Edit menu or at position 3
            let insertIndex = min(3, mainMenu.items.count)
            mainMenu.insertItem(viewMenuItem, at: insertIndex)
            viewMenu = newViewMenu
        }
        
        guard let menu = viewMenu else { return }
        
        // Add separator if menu has items
        if menu.items.count > 0 {
            menu.addItem(NSMenuItem.separator())
        }
        
        // Show / Hide Minimap (⇧⌘M). Title is mutated to match state by
        // `DocumentWindowController.validateMenuItem`. `target = nil` routes
        // through the responder chain to the active window controller, which
        // calls the *user-level* entry point — the one that persists the
        // preference globally and propagates it to other windows. (The
        // behaviour-only `toggleMinimap()` remains for distraction-free
        // bracketing; wiring the menu to it would let ⇧⌘D rewrite the pref.)
        let minimapItem = NSMenuItem(
            title: "Hide Minimap",
            action: #selector(DocumentWindowController.userToggleMinimap),
            keyEquivalent: "m"
        )
        minimapItem.keyEquivalentModifierMask = [.command, .shift]
        minimapItem.target = nil
        menu.addItem(minimapItem)
        
        // Show All Tabs (native macOS tab overview)
        let showAllTabsItem = NSMenuItem(
            title: "Show All Tabs",
            action: #selector(NSWindow.toggleTabOverview(_:)),
            keyEquivalent: ""
        )
        menu.addItem(showAllTabsItem)
        
        // Add separator
        menu.addItem(NSMenuItem.separator())
        
        // Add View Source item with ⌘U shortcut
        let sourceItem = NSMenuItem(
            title: "View Source",
            action: #selector(DocumentWindowController.toggleSourceView),
            keyEquivalent: "u"
        )
        sourceItem.keyEquivalentModifierMask = .command
        menu.addItem(sourceItem)

        // **Bug 3 (2026-05-23):** Side-by-side split view — source on
        // the left, preview on the right, with a draggable divider.
        // ⌘\ toggles split on / off. The action routes through the
        // responder chain so whichever DocumentWindowController is
        // currently key receives the call.
        //
        // **Selector naming (2026-05-23):** `editorioToggleSplitView:`
        // (rather than `toggleSplitView:`) — the legacy name was
        // colliding with AppKit's auto-generated NSSplitView/window
        // selectors and silently bypassing our `validateMenuItem(_:)`,
        // which left the menu item permanently enabled on
        // non-Markdown tabs.
        let splitItem = NSMenuItem(
            title: "Side by Side",
            action: #selector(DocumentWindowController.editorioToggleSplitView(_:)),
            keyEquivalent: "\\"
        )
        splitItem.keyEquivalentModifierMask = .command
        splitItem.target = nil   // route through responder chain
        menu.addItem(splitItem)
        
        // Add separator
        menu.addItem(NSMenuItem.separator())
        
        // Add Zoom items.
        //
        // Zoom In needs TWO bindings, not one. The previous comment here claimed
        // ⌘= "triggers the same physical key as ⌘+" and therefore covered both —
        // that is false and was the whole bug. AppKit matches a key equivalent
        // against `charactersIgnoringModifiers`, which *keeps* Shift: pressing
        // ⌘+ on a US layout sends "+" with mask [.command, .shift], so it never
        // matches the "=" item and zoom-in was silently dead for anyone trained
        // on Safari / Chrome / VS Code.
        //
        // Fix: keep "=" as the single VISIBLE item (menu shows a clean ⌘=), and
        // add a hidden companion carrying "+". Per the D-030 finding above, a
        // hidden item is skipped for *real* key events unless it also sets
        // `allowsKeyEquivalentWhenHidden`. Hidden-alias (not NSMenuItem
        // alternate) is deliberate: the 2026-05-21 sidebar incident below shows
        // alternate-item coalescing does not apply to same-modifier pairs and
        // leaves two identical visible rows.
        menu.addResponderItem("Zoom In", #selector(DocumentWindowController.zoomIn), "=")
        let zoomInAlt = menu.addResponderItem("Zoom In", #selector(DocumentWindowController.zoomIn), "+")
        zoomInAlt.isHidden = true
        zoomInAlt.allowsKeyEquivalentWhenHidden = true
        menu.addResponderItem("Zoom Out", #selector(DocumentWindowController.zoomOut), "-")
        menu.addResponderItem("Actual Size", #selector(DocumentWindowController.resetZoom), "0")
        
        menu.addItem(NSMenuItem.separator())
        
        // Toggle Sidebar (⌘B). The title is rewritten dynamically to
        // "Show Sidebar" / "Hide Sidebar" by
        // `DocumentWindowController.validateMenuItem`. The default
        // string here matches the launch state (sidebar hidden).
        //
        // **2026-05-21 update:** removed the duplicate alternate
        // `Show Sidebar` item with key equivalent `\\`. The original
        // intent was to expose ⌘\ as a secondary binding, but the
        // alternate-item rules require the alternate share the
        // PRIMARY's modifier mask AND have a different key — AppKit
        // never coalesced the two and the View menu showed two
        // identical "Show Sidebar" entries, both validated against
        // the same selector and (when the responder chain hadn't
        // yet reached `DocumentWindowController`) both greyed out.
        // Single canonical item is the correct fix; the ⌘\ shortcut
        // can be re-added later via `EditorioApplication.sendEvent`
        // if a user actually requests it.
        let sidebarItem = NSMenuItem(
            title: "Show Sidebar",
            action: #selector(DocumentWindowController.editorioToggleSidebar(_:)),
            keyEquivalent: "b"
        )
        sidebarItem.keyEquivalentModifierMask = .command
        // Explicit nil target so the menu item routes through the
        // responder chain — `DocumentWindowController` lives in the
        // chain after `windowDidBecomeMain` and its
        // `validateMenuItem` returns true.
        sidebarItem.target = nil
        menu.addItem(sidebarItem)
        // ⌃⌘S works in every document; ⌘B only where it is not Bold (FormatMenuController).
        let sidebarAlt = menu.addResponderItem("Show Sidebar", #selector(DocumentWindowController.editorioToggleSidebar(_:)), "s", [.command, .control])
        sidebarAlt.isHidden = true
        sidebarAlt.allowsKeyEquivalentWhenHidden = true
        
        // Cycle next / previous file in sidebar (⌃Tab / ⌃⇧Tab — substituting
        // for ⌘Tab, which the OS reserves).
        menu.addResponderItem("Next File in Sidebar",
                              #selector(DocumentWindowController.sidebarSelectNext(_:)), "\t",
                              [.control])
        menu.addResponderItem("Previous File in Sidebar",
                              #selector(DocumentWindowController.sidebarSelectPrevious(_:)), "\t",
                              [.control, .shift])
        
        menu.addItem(NSMenuItem.separator())
        
        // NOTE: a "Split Editor" item used to live here. The split-pane
        // implementation duplicated the document into a new window and
        // shipped behind ⌘⇧L; it never reached parity with native
        // multi-pane editing and was confusing in practice. Removed
        // from the menu — `splitEditorPane(_:)` stays as dead code in
        // `DocumentWindowController` for now, no UI surface exposes it.
        
        // Distraction-free (⌘⇧D)
        menu.addResponderItem("Distraction-Free Mode",
                              #selector(DocumentWindowController.toggleDistractionFree(_:)), "d",
                              [.command, .shift])

        // Symbol outline (⌘⇧O) — opens the palette pre-populated with document symbols.
        menu.addResponderItem("Symbol Outline…",
                              #selector(DocumentWindowController.showSymbolOutline(_:)), "o",
                              [.command, .shift])

        // Full Screen (⌃⌘F) — **D-032 fix (2026-08-24).**
        //
        // UX-18 added `.fullScreenPrimary`, which makes AppKit inject its own
        // "Enter Full Screen" item into this menu. That item works when
        // clicked, but it declares `keyEquivalentModifierMask = .function`
        // (fn+F, the modern macOS default — verified at runtime: maskRaw
        // 8388608) and *nothing* in the app declared ⌃⌘F. So the documented
        // shortcut was dead by omission, not by interception: the keystroke
        // reached the app and matched no menu item.
        //
        // `toggleFullScreen:` routes through the responder chain to the key
        // window, so `target = nil` is correct and the item works for whichever
        // window is focused.
        //
        // AppKit MERGES this item with its own injected one rather than showing
        // two: the live View menu ends up with a single "Enter Full Screen"
        // entry (AppKit's title, which it keeps in sync with the state) that
        // carries OUR ⌃⌘F key equivalent. Verified against the running app —
        // ⌃⌘F enters fullscreen (frame 820x1000 → 1080x1890) and exits back to
        // the exact prior frame. So declaring it here is what revives the
        // shortcut, and the menu still reads correctly to the user.
        let fullScreenItem = NSMenuItem(
            title: "Toggle Full Screen",
            action: #selector(NSWindow.toggleFullScreen(_:)),
            keyEquivalent: "f"
        )
        fullScreenItem.keyEquivalentModifierMask = [.command, .control]
        fullScreenItem.target = nil
        menu.addItem(fullScreenItem)
    }
}

// The `addTargetedItem` / `addResponderItem` helpers used throughout this file
// live in NSMenu+MenuBuilding.swift (moved out 2026-08-25 for the §6 cap).
