//
//  GuideDocument.swift
//  Editorio
//
//  Opens one of the bundled guides as an ordinary tab. It has no file behind it, so
//  the reader can try things in it, and nothing is saved unless they ask for it.
//

import Cocoa

enum GuideDocument: String {
    case welcome = "Welcome"
    case plugins = "PluginGuide"
    case shortcuts = "Shortcuts"

    var title: String {
        switch self {
        case .welcome: return "Welcome to Editorio"
        case .plugins: return "Plugin Guide"
        case .shortcuts: return "Keyboard Shortcuts"
        }
    }

    var text: String? {
        Bundle.main.url(forResource: rawValue, withExtension: "md", subdirectory: "Guides")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) }
    }

    /// A clean document in preview mode.
    func makeDocument() throws -> MarkdownDocument {
        let document = try MarkdownDocument(type: MarkdownDocument.markdownTypeName)
        try document.read(from: Data((text ?? "").utf8), ofType: MarkdownDocument.markdownTypeName)
        document.displayName = title
        document.updateChangeCount(.changeCleared)
        TabModel.persistDisplayMode(.preview, for: document)
        return document
    }

    static func open(_ guide: GuideDocument) {
        do {
            let front = NSApp.mainWindow?.windowController as? DocumentWindowController
            let controller = front ?? NSApp.orderedWindows.lazy.compactMap { $0.windowController as? DocumentWindowController }.first
            if let workspace = controller?.workspace,
               let index = workspace.documents.firstIndex(where: { $0.fileURL == nil && $0.displayName == guide.title }) {
                workspace.activate(at: index)
            } else {
                let document = try guide.makeDocument()
                NSDocumentController.shared.addDocument(document)
                if let controller {
                    document.suppressWindowCreation = true
                    controller.workspace.open(document)
                } else {
                    document.makeWindowControllers()
                    document.showWindows()
                }
            }
            controller?.window?.makeKeyAndOrderFront(nil)
        } catch {
            NSApp.presentError(error)
        }
    }
}
