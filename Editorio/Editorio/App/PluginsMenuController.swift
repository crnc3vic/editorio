//
//  PluginsMenuController.swift
//  Editorio
//
//  The Plugins menu: one submenu per plugin that is on, then the tools to make and
//  manage plugins. The command palette reads the menu bar, so every plugin command
//  is in the palette too.
//

import Cocoa

final class PluginsMenuController: NSObject, NSMenuItemValidation {
    static let shared = PluginsMenuController(manager: .shared)

    let menu = NSMenu(title: "Plugins")
    private let manager: PluginManager
    private struct Target { let plugin: String, command: Int }
    private weak var holder: NSMenuItem?

    init(manager: PluginManager) {
        self.manager = manager
        super.init()
        NotificationCenter.default.addObserver(self, selector: #selector(rebuild), name: .pluginsDidChange, object: manager)
        rebuild()
    }

    /// A menu can hang under one item only, so the previous one lets go first.
    func attach(to item: NSMenuItem) {
        holder?.submenu = nil
        item.submenu = menu
        holder = item
        rebuild()
    }

    @objc func rebuild() {
        menu.removeAllItems()
        let active = manager.plugins.filter { !$0.commands.isEmpty }
        for plugin in active {
            let submenu = NSMenu(title: plugin.name)
            for command in plugin.commands {
                let item = submenu.addTargetedItem(command.title, #selector(runCommand(_:)), "", target: self)
                item.representedObject = Target(plugin: plugin.id, command: command.index)
                if let shortcut = command.shortcut, !shortcut.isTaken(in: NSApp?.mainMenu), !shortcut.isTaken(in: menu),
                   !shortcut.isTaken(in: submenu) {
                    item.keyEquivalent = shortcut.key
                    item.keyEquivalentModifierMask = shortcut.modifiers
                }
            }
            let item = NSMenuItem(title: plugin.name, action: nil, keyEquivalent: "")
            item.submenu = submenu
            menu.addItem(item)
        }
        if active.isEmpty { menu.addItem(NSMenuItem(title: "No Plugin Commands", action: nil, keyEquivalent: "")) }
        menu.addItem(.separator())
        menu.addTargetedItem("New Plugin…", #selector(newPlugin(_:)), "", target: self)
        menu.addTargetedItem("Install Plugin from Folder…", #selector(installPlugin(_:)), "", target: self)
        menu.addTargetedItem("Manage Plugins…", #selector(managePlugins(_:)), "", target: self)
        menu.addItem(.separator())
        menu.addTargetedItem("Open Plugins Folder", #selector(openPluginsFolder(_:)), "", target: self)
        menu.addTargetedItem("Reload Plugins", #selector(reloadPlugins(_:)), "", target: self)
        menu.addTargetedItem("Plugin Guide", #selector(openPluginGuide(_:)), "", target: self)
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool { true }

    // MARK: Actions

    @objc private func runCommand(_ sender: NSMenuItem) {
        guard let target = sender.representedObject as? Target else { return }
        manager.run(target.command, of: target.plugin)
    }

    @objc func newPlugin(_ sender: Any?) {
        guard !AppEnvironment.isRunningTests else { return }
        let alert = NSAlert()
        alert.messageText = "New Plugin"
        alert.informativeText = "Editorio makes a small working plugin and opens its code. Each time you save, the plugin reloads."
        let field = NSTextField(string: "My Plugin")
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "Create")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        attempt {
            let source = try manager.store.create(named: field.stringValue)
            manager.store.setEnabled(true, source)
            manager.reload()
            edit(source)
        }
    }

    @objc func installPlugin(_ sender: Any?) {
        guard !AppEnvironment.isRunningTests else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.message = "Choose a plugin folder. It holds a plugin.json and a main.lua."
        panel.prompt = "Install"
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        attempt {
            _ = try manager.store.install(from: folder)
            manager.reload()
            managePlugins(nil)
        }
    }

    /// Opens a plugin's code. One of Editorio's own is copied first, because the app bundle is read-only.
    func edit(_ source: PluginSource) {
        attempt {
            var target = source
            if source.isBuiltIn {
                let name = (manager.plugin(source.id)?.name ?? "Plugin") + " Copy"
                target = try manager.store.install(from: source.folder, named: name)
                manager.reload()
            }
            NSDocumentController.shared.openDocument(withContentsOf: target.scriptURL, display: true) { _, _, error in
                if let error { NSApp.presentError(error) }
            }
        }
    }

    @objc func managePlugins(_ sender: Any?) { PreferencesWindowController.shared.showPreferences(selectedTab: 2) }

    @objc func openPluginsFolder(_ sender: Any?) {
        attempt {
            try manager.store.createPluginsFolder()
            NSWorkspace.shared.open(manager.store.pluginsFolder)
        }
    }

    @objc func reloadPlugins(_ sender: Any?) {
        manager.reload()
        manager.host?.show(message: "Plugins reloaded.")
    }

    @objc func openPluginGuide(_ sender: Any?) { GuideDocument.open(.plugins) }

    private func attempt(_ work: () throws -> Void) {
        do { try work() } catch { NSApp.presentError(error) }
    }
}
