//
//  FormatMenuController.swift
//  Editorio
//
//  The Format menu. Its commands work on the front window's Markdown document; with the
//  preview in front they first go to the same place in the editor.
//

import Cocoa

final class FormatMenuController: NSObject, NSMenuItemValidation {
    static let shared = FormatMenuController()

    private static let entries: [(command: FormatCommand, title: String, key: String, modifiers: NSEvent.ModifierFlags)?] = [
        (.bold, "Bold", "b", .command), (.italic, "Italic", "i", .command), (.strikethrough, "Strikethrough", "x", [.command, .shift]),
        (.code, "Inline Code", "c", [.command, .option]), (.link, "Link", "k", .command), nil,
        (.heading1, "Heading 1", "1", [.command, .option]), (.heading2, "Heading 2", "2", [.command, .option]),
        (.heading3, "Heading 3", "3", [.command, .option]), (.body, "Body Text", "0", [.command, .option]), nil,
        (.bullets, "Bulleted List", "u", [.command, .option]), (.numbers, "Numbered List", "o", [.command, .option]),
        (.tasks, "Task List", "t", [.command, .option]), nil,
        (.quote, "Quote", "b", [.command, .option]), (.codeBlock, "Code Block", "c", [.command, .option, .shift]),
    ]

    private var bold: NSMenuItem?

    enum SaveShortcut { case save, saveAs }

    /// ⌘S and ⇧⌘S, and nothing else: ⌃⌘S is the sidebar.
    static func saveShortcut(_ event: NSEvent) -> SaveShortcut? {
        guard event.charactersIgnoringModifiers?.lowercased() == "s" else { return nil }
        switch event.modifierFlags.intersection([.command, .shift, .option, .control]) {
        case .command: return .save
        case [.command, .shift]: return .saveAs
        default: return nil
        }
    }

    override init() {
        super.init()
        for name in [Notification.Name.workspaceDidChange, NSWindow.didBecomeMainNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(refreshShortcuts), name: name, object: nil)
        }
    }

    func install(in mainMenu: NSMenu) {
        let menu = NSMenu(title: "Format")
        for entry in Self.entries {
            guard let entry else {
                menu.addItem(.separator())
                continue
            }
            let item = menu.addTargetedItem(entry.title, #selector(run(_:)), entry.key, target: self)
            item.keyEquivalentModifierMask = entry.modifiers
            item.tag = entry.command.rawValue
            if entry.command == .bold { bold = item }
        }
        menu.addItem(.separator())
        menu.addTargetedItem("Copy as HTML", #selector(copyAsHTML), "", target: self)
        let holder = NSMenuItem(title: "Format", action: nil, keyEquivalent: "")
        holder.submenu = menu
        mainMenu.addItem(holder)
    }

    private var controller: DocumentWindowController? {
        (NSApp.mainWindow ?? NSApp.keyWindow)?.windowController as? DocumentWindowController
    }

    private var isMarkdown: Bool { controller?.activeMarkdownDocument?.documentKind.isMarkdown ?? false }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        isMarkdown && controller?.activeMarkdownDocument?.isMemoryMappedMode == false
    }

    @objc private func copyAsHTML() { controller?.contentContainer?.copyAsHTML() }

    @objc private func run(_ sender: NSMenuItem) {
        guard let command = FormatCommand(rawValue: sender.tag), let container = controller?.contentContainer else { return }
        if container.format(command) != true { NSSound.beep() }
    }

    /// ⌘B is Bold in a Markdown document. In code it shows the sidebar, as in other code editors; ⌃⌘S does so everywhere.
    @objc func refreshShortcuts() {
        guard let bold, let sidebar = NSApp?.mainMenu?.item(withTitle: "View")?.submenu?.items.first(where: {
            $0.action == #selector(DocumentWindowController.editorioToggleSidebar(_:)) && !$0.isHidden
        }) else { return }
        bold.keyEquivalent = isMarkdown ? "b" : ""
        sidebar.keyEquivalent = isMarkdown ? "s" : "b"
        sidebar.keyEquivalentModifierMask = isMarkdown ? [.command, .control] : .command
    }
}

extension ContentContainerViewController {
    /// Formats the selection in the editor. From the preview, the selection there is found in the source first.
    func format(_ command: FormatCommand) -> Bool {
        guard let source = sourceViewController else { return false }
        if !isShowingSource, !isSplitView {
            guard let preview = previewViewController else { return false }
            guard preview.hasChosenPlace || preview.visibleTextView.selectedRange().length > 0 else {
                statusBar?.showFlashMessage("Select the text to format first.", duration: 4)
                return true
            }
            return startEditing(at: preview.visibleTextView.selectedRange(), typing: nil) && source.format(command)
        }
        return source.format(command)
    }
}

/// File ▸ Open Recent. A menu built in code does not get its files from AppKit.
final class RecentFilesMenu: NSObject, NSMenuDelegate {
    static let shared = RecentFilesMenu()

    /// AppKit puts an Open Recent of its own after Open… while the app launches.
    func removeSystemMenu(from bar: NSMenu?) {
        for menu in bar?.items.compactMap(\.submenu) ?? [] {
            for item in menu.items where item.submenu?.delegate !== self
                && item.submenu?.items.contains(where: { $0.action == #selector(NSDocumentController.clearRecentDocuments(_:)) }) == true {
                menu.removeItem(item)
            }
        }
    }

    /// No file here has a shortcut. Without this, AppKit fills the menu at each ⌘ key, and macOS can take minutes
    /// for the address of a file that was deleted or is on a drive that does not answer.
    func menuHasKeyEquivalent(_ menu: NSMenu, for event: NSEvent, target: AutoreleasingUnsafeMutablePointer<AnyObject?>,
                              action: UnsafeMutablePointer<Selector?>) -> Bool { false }

    func menuNeedsUpdate(_ menu: NSMenu) { fill(menu, with: NSDocumentController.shared.recentDocumentURLs) }

    /// Files of the same name show their folder too.
    func fill(_ menu: NSMenu, with urls: [URL]) {
        menu.removeAllItems()
        let names = Dictionary(grouping: urls, by: \.lastPathComponent)
        for url in urls {
            let name = url.lastPathComponent
            let isDouble = (names[name]?.count ?? 0) > 1
            let item = menu.addTargetedItem(isDouble ? "\(name) — \(url.deletingLastPathComponent().lastPathComponent)" : name,
                                            #selector(open(_:)), "", target: self)
            item.representedObject = url
            item.toolTip = url.path
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            icon.size = NSSize(width: 16, height: 16)
            item.image = icon
        }
        if !urls.isEmpty { menu.addItem(.separator()) }
        let clear = NSMenuItem(title: "Clear Menu", action: #selector(NSDocumentController.clearRecentDocuments(_:)), keyEquivalent: "")
        clear.target = NSDocumentController.shared
        clear.isEnabled = !urls.isEmpty
        menu.addItem(clear)
    }

    @objc private func open(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        if DocumentWindowController.isFolder(url) { return DocumentWindowController.openFolderInFront(url) }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, error in
            if let error, !AppEnvironment.isRunningTests { NSApp.presentError(error) }
        }
    }
}
