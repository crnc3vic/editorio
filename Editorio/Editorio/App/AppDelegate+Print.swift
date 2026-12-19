//
//  AppDelegate+Print.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  WHY THIS FILE EXISTS
//  --------------------
//  Customer report: "Export to PDF, from either Source or Preview view, just
//  creates an entirely blank/white PDF document."
//
//  Cause: File > Export as PDF… and File > Print… used the stock
//  `NSDocument.saveToPDF(_:)` / `printDocument(_:)` selectors with
//  `target = nil`. The responder chain resolves those on the window
//  controller's `document`, and in the tabbed workspace that is the FIRST
//  document ever bound to the window (see
//  `WorkspaceController.transferWindowControllers(from:)`), not the tab the
//  user is looking at. Launch → untitled window → open a file as a tab →
//  export: the empty untitled document was printed, giving a white page.
//  With two real files open, the wrong file was exported.
//
//  Save had the same trap and was already routed to the active workspace
//  document (`handleSave`); export and print now share that resolution.
//

import Cocoa

extension AppDelegate {

    /// The document the user is looking at in the key window: the active
    /// workspace tab, falling back to the AppKit-bound document only when
    /// the workspace has no active document.
    func keyWorkspaceDocument() -> MarkdownDocument? {
        guard let wc = NSApp.keyWindow?.windowController as? DocumentWindowController else {
            return nil
        }
        return wc.workspace.activeDocument ?? (wc.document as? MarkdownDocument)
    }

    /// File > Export as PDF… (⇧⌘E). AppKit's own PDF flow, on the visible tab.
    /// `windowForSheet` falls back to the main window for a tab document that
    /// owns no window controller, so the panel still attaches as a sheet.
    /// Preview images still undecoded are decoded off the main thread first (#68).
    @objc func handleExportPDFMenuClick(_ sender: Any?) {
        guard let doc = keyWorkspaceDocument() else { return }
        withImageAccess(doc, verb: "Export") { doc.withInlineImagesReady { $0.saveToPDF(sender) } }
    }

    /// File > Print… (⌥⌘P), on the visible tab.
    @objc func handlePrintMenuClick(_ sender: Any?) {
        guard let doc = keyWorkspaceDocument() else { return }
        withImageAccess(doc, verb: "Print") { doc.withInlineImagesReady { $0.printDocument(sender) } }
    }

    /// Images the sandbox cannot read yet were silently left out of the PDF
    /// and the print (VM sweep 2026-10-27: 2 of 6 images). Ask for the
    /// folder first; the user can also go on without them.
    private func withImageAccess(_ doc: MarkdownDocument, verb: String, then run: @escaping () -> Void) {
        guard let folder = ImageFolderAccessBar.blockedFolder(for: doc), let window = NSApp.keyWindow else { return run() }
        let alert = NSAlert()
        alert.messageText = "Some images can’t be included yet."
        alert.informativeText = "Editorio needs permission to read the folder “\((folder as NSString).lastPathComponent)” to include its images."
        alert.addButton(withTitle: "Allow…")
        alert.addButton(withTitle: "\(verb) Without Images")
        alert.addButton(withTitle: "Cancel")
        alert.beginSheetModal(for: window) { response in
            DispatchQueue.main.async {  // the next sheet after this one has gone
                switch response {
                case .alertFirstButtonReturn:
                    ImageFolderAccessBar.requestAccess(to: folder, from: window, visible: doc) { granted in
                        if granted { DispatchQueue.main.async(execute: run) }
                    }
                case .alertSecondButtonReturn: run()
                default: break
                }
            }
        }
    }
}
