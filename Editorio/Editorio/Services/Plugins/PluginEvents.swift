//
//  PluginEvents.swift
//  Editorio
//
//  Starts the plugins once the app has launched and turns the app's notifications
//  into plugin events.
//

import Cocoa

final class PluginEvents: NSObject {
    static let shared = PluginEvents(manager: .shared, host: WindowPluginHost())

    private let manager: PluginManager
    private let host: WindowPluginHost
    private weak var lastDocument: MarkdownDocument?

    init(manager: PluginManager, host: WindowPluginHost) {
        self.manager = manager
        self.host = host
    }

    func start() {
        manager.host = host
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(workspaceDidChange(_:)), name: .workspaceDidChange, object: nil)
        center.addObserver(self, selector: #selector(contentDidChange(_:)), name: .documentContentDidChange, object: nil)
        center.addObserver(self, selector: #selector(documentDidSave(_:)), name: .documentDidSave, object: nil)
        center.addObserver(self, selector: #selector(statusDidChange), name: .pluginStatusDidChange, object: manager)
        center.addObserver(self, selector: #selector(appDidBecomeActive), name: NSApplication.didBecomeActiveNotification,
                           object: nil)
        manager.reload()
    }

    @objc private func workspaceDidChange(_ note: Notification) {
        guard let document = (note.object as? WorkspaceController)?.activeDocument, document !== lastDocument else { return }
        lastDocument = document
        // After the window has taken the document in.
        DispatchQueue.main.async { [manager] in manager.documentDidOpen() }
        statusDidChange()
    }

    @objc private func contentDidChange(_ note: Notification) {
        if note.object as? MarkdownDocument === lastDocument { manager.documentDidChange() }
    }

    @objc private func documentDidSave(_ note: Notification) {
        guard let document = note.object as? MarkdownDocument else { return }
        if document === lastDocument { manager.documentDidSave() }
        guard let url = document.fileURL, let id = manager.store.pluginID(owning: url) else { return }
        manager.reload(id: id)
        if let plugin = manager.plugin(id), manager.store.isEnabled(plugin.source), plugin.manifest != nil {
            host.show(message: "\(plugin.name) reloaded.")
        }
    }

    @objc private func statusDidChange() {
        for window in NSApp.windows {
            (window.windowController as? DocumentWindowController)?.contentContainer?.statusBar?
                .updatePluginStatus(manager.statusTexts)
        }
    }

    @objc private func appDidBecomeActive() { manager.reloadIfFilesChanged() }
}
