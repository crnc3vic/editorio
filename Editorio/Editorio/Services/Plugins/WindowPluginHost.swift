//
//  WindowPluginHost.swift
//  Editorio
//
//  Hands the front window's document to a plugin and writes the result back.
//

import Cocoa

final class WindowPluginHost: PluginHost {
    private(set) var pluginRefusal = ""
    private let palette = FuzzyPalettePanel()

    private var controller: DocumentWindowController? {
        let front = NSApp.mainWindow?.windowController ?? NSApp.keyWindow?.windowController
        if let front = front as? DocumentWindowController { return front }
        return NSApp.orderedWindows.lazy.compactMap { $0.windowController as? DocumentWindowController }.first
    }

    func pluginDocument() -> (document: AnyObject, snapshot: PluginSnapshot)? {
        guard let controller, let document = controller.activeMarkdownDocument else {
            pluginRefusal = "Open a document first."
            return nil
        }
        guard let snapshot = controller.pluginSnapshot() else {
            pluginRefusal = "This document is read-only, so plugins cannot use it."
            return nil
        }
        return (document, snapshot)
    }

    func apply(_ result: PluginResult, to document: AnyObject, from snapshot: PluginSnapshot) -> Bool {
        let controllers = NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
        guard let target = controllers.first(where: { $0.activeMarkdownDocument === document }) else { return false }
        return target.applyPluginResult(result, from: snapshot)
    }

    func show(message: String) { ToastView.show(message, in: controller?.window) }

    func ask(_ question: String, initial: String, from plugin: String, reply: @escaping (String?) -> Void) {
        guard let window = controller?.window, !AppEnvironment.isRunningTests else { return reply(nil) }
        let alert = NSAlert()
        alert.messageText = question
        alert.informativeText = "Asked by the plugin “\(plugin)”."
        let field = NSTextField(string: initial)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: "OK")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        alert.beginSheetModal(for: window) { reply($0 == .alertFirstButtonReturn ? field.stringValue : nil) }
    }

    func choose(_ question: String, options: [String], from plugin: String, reply: @escaping (Int?) -> Void) {
        guard let window = controller?.window, !AppEnvironment.isRunningTests else { return reply(nil) }
        let items = options.enumerated().map { index, title in
            PaletteItem(id: String(index), title: title, subtitle: nil, action: { reply(index) })
        }
        palette.show(title: "\(plugin): \(question)", placeholder: "Search…", items: items, over: window,
                     onCancel: { reply(nil) })
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

extension DocumentWindowController {

    /// Nil when the document cannot be edited.
    func pluginSnapshot() -> PluginSnapshot? {
        guard let document = activeMarkdownDocument, !document.isMemoryMappedMode,
              let source = contentContainer?.sourceViewController, source.activeDocument === document else { return nil }
        let text = document.markdownContent
        let length = (text as NSString).length
        let selections = source.editableTextView()?.selectedRanges.map(\.rangeValue) ?? []
        return PluginSnapshot(text: text,
                              selections: selections.map { EditorViewStateStore.clamp($0, toLength: length) },
                              fileName: document.fileDisplayName,
                              language: document.documentKind.highlightLanguage)
    }

    /// Writes only when the document still holds the text that the plugin was given.
    func applyPluginResult(_ result: PluginResult, from snapshot: PluginSnapshot) -> Bool {
        guard let document = activeMarkdownDocument,
              let source = contentContainer?.sourceViewController, source.activeDocument === document,
              (document.markdownContent as NSString).isEqual(to: snapshot.text) else { return false }
        guard let range = result.range else {
            if result.selections != snapshot.selections { source.select(result.selections) }
            return true
        }
        return source.replaceAsUser(range, with: result.replacement, selecting: result.selections)
    }
}
