//
//  DocumentWindowController+Save.swift
//  Editorio
//
//  Extracted from DocumentWindowController.swift on 2026-08-24 (CONTRIBUTING.md, "File size limits"
//  ratchet — that file is grandfathered at 857 code lines and may not grow, and
//  the UX-15 title fix had to add to it).
//
//  The save surface is a clean seam: ⌘S / ⇧⌘S, the NSSavePanel configuration,
//  and the file-type accessory view it presents. It touches only
//  `workspace.activeDocument`, `window`, and its own `saveFileTypeHandler`.
//
//  Pure code motion; behavioural changes for UX-15 live in
//  `MarkdownDocument.fileURL`'s setter and in `refreshDocumentIdentity()`.
//

import Cocoa
import UniformTypeIdentifiers

extension DocumentWindowController {

    /// Custom Save handler — unique selector to avoid shadowing.
    /// Targets `workspace.activeDocument` so Cmd+S saves the
    /// currently visible tab, not the AppKit-bound original. Falls
    /// back to `self.document` only when no workspace is attached.
    @objc func editorioSave(_ sender: Any?) {
        // IMMEDIATE feedback - shows even if everything else fails
        #if DEBUG
        NSLog("[SAVE] editorioSave CALLED!")
        #endif

        guard let doc = workspace.activeDocument ?? (document as? MarkdownDocument) else {
            #if DEBUG
            NSLog("[SAVE] editorioSave - no document")
            #endif
            return
        }
        #if DEBUG
        NSLog("[SAVE] editorioSave - calling doc.save")
        #endif
        // **UX-15 follow-up (2026-08-24).** An UNTITLED document has no
        // `fileURL`, so `NSDocument.save(_:)` runs AppKit's own save panel and
        // assigns `fileURL` internally — it never passes through
        // `editorioSaveAs`, which is where the window-title and tab-pill
        // refresh lives. That is why "⌘S a new document" left the title on
        // "Untitled" (AX, CGWindowList and the Window menu all agreed) while
        // ⇧⌘S was correct. Routing untitled saves through our own Save-As
        // handler gives both paths one refresh, one file-type accessory view,
        // and one place to keep correct.
        if doc.fileURL == nil {
            editorioSaveAs(sender)
            return
        }
        doc.save(sender)
        // A titled save cannot rename, but the pill's dirty dot and the
        // window's edited state both change — announce it so the bar redraws.
        workspace.noteDocumentMetadataChanged()
    }
    
    /// Custom Save As handler — unique selector to avoid shadowing.
    @objc func editorioSaveAs(_ sender: Any?) {
        // Hermetic-test guard: never present NSSavePanel or NSAlert under XCTest.
        guard !AppEnvironment.isRunningTests else { return }

        #if DEBUG
        NSLog("[SAVE] editorioSaveAs CALLED!")
        #endif

        guard let doc = workspace.activeDocument ?? (document as? MarkdownDocument),
              let window = window else {
            let alert = NSAlert()
            alert.messageText = "Save As - No Document"
            alert.informativeText = "document: \(String(describing: document))\nwindow: \(String(describing: window))"
            alert.runModal()
            return
        }
        
        let savePanel = NSSavePanel()
        
        // Determine current file extension. Untitled documents default
        // to "md" (2026-08-23, fix A2): new documents are markdown-first,
        // so ⇧⌘S must pre-fill "Untitled.md" rather than "Untitled.txt".
        // The accessory dropdown still lets the user pick any type.
        let currentExt = doc.fileURL?.pathExtension.lowercased()
            ?? (doc.documentKind.isUntitled ? "md" : FileTypeDescriptor.primaryExtension(for: doc.documentKind.highlightLanguage))
        
        // Set initial allowed content type
        if let utType = UTType(filenameExtension: currentExt) {
            savePanel.allowedContentTypes = [utType]
        } else {
            savePanel.allowedContentTypes = [.plainText]
        }
        
        savePanel.allowsOtherFileTypes = true
        savePanel.isExtensionHidden = false
        savePanel.canSelectHiddenExtension = true
        savePanel.nameFieldStringValue = doc.fileURL?.lastPathComponent ?? "Untitled.\(currentExt)"
        if let folder = doc.fileURL?.deletingLastPathComponent() { savePanel.directoryURL = folder }
        
        // Attach file-type accessory view with dropdown
        let handler = SavePanelFileTypeHandler()
        handler.savePanel = savePanel
        saveFileTypeHandler = handler
        savePanel.accessoryView = createFileTypeAccessoryView(
            for: savePanel,
            handler: handler,
            currentExtension: currentExt
        )
        
        savePanel.beginSheetModal(for: window) { [weak self] response in
            // Release handler after panel dismissal
            self?.saveFileTypeHandler = nil
            
            guard response == .OK, let url = savePanel.url else { return }
            do {
                // Determine type name from the chosen extension
                let chosenExt = url.pathExtension.lowercased()
                let typeName: String
                if FileTypeDescriptor.isMarkdownExtension(chosenExt) {
                    typeName = MarkdownDocument.markdownTypeName
                } else if FileTypeDescriptor.isCodeExtension(chosenExt) {
                    typeName = MarkdownDocument.sourceCodeTypeName
                } else {
                    typeName = MarkdownDocument.plainTextTypeName
                }
                try doc.write(to: url, ofType: typeName)
                doc.fileURL = url
                doc.updateChangeCount(.changeCleared)
                // Record what we just wrote as the on-disk state. Every other
                // write path does this (`MarkdownDocument.save(_:)`, the sweep,
                // the terminate/close flush); ⇧⌘S was the one that did not, so
                // the hash baseline still described the PREVIOUS file and the
                // next sweep saw a difference and fired a redundant autosave of
                // content already on disk.
                AutosaveManager.shared.recordSavedState(doc)
                window.title = url.lastPathComponent
                
                // Detect the new document kind from the saved extension
                // and update the document if the kind changed (e.g., untitled → markdown)
                let newKind = FileTypeDescriptor.detect(from: url)
                if newKind != doc.documentKind {
                    doc.setDocumentKind(newKind)
                }
                
                // **UX-15:** the tab pill derives its label from
                // `fileURL.lastPathComponent`, so renaming the document is
                // invisible to it until the workspace announces the change.
                // Without this the pill stays "Untitled" after ⇧⌘S even
                // though the window title is already correct.
                self?.workspace.noteDocumentMetadataChanged()
                
            } catch {
                #if DEBUG
                NSLog("[SAVE] Save As FAILED: %@", error.localizedDescription)
                #endif
                doc.presentError(error)
            }
        }
    }
    
    // MARK: - Save Panel Accessory View
    
    /// Creates an accessory view for NSSavePanel with a file-type popup button.
    /// Lists all supported languages from `FileTypeDescriptor.supportedLanguages`.
    private func createFileTypeAccessoryView(
        for savePanel: NSSavePanel,
        handler: SavePanelFileTypeHandler,
        currentExtension: String
    ) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 36))
        
        let label = NSTextField(labelWithString: "File Format:")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 13)
        container.addSubview(label)
        
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(popup)
        
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            popup.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 8),
            popup.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -12),
            popup.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            popup.widthAnchor.constraint(greaterThanOrEqualToConstant: 200)
        ])
        
        // Populate with supported languages
        var selectedIndex = 0
        let languages = FileTypeDescriptor.supportedLanguages
        for (index, lang) in languages.enumerated() {
            let primaryExt = lang.extensions.first ?? ""
            let title = "\(lang.name) (.\(primaryExt))"
            popup.addItem(withTitle: title)
            popup.lastItem?.representedObject = primaryExt
            
            if lang.extensions.contains(currentExtension) {
                selectedIndex = index
            }
        }
        popup.selectItem(at: selectedIndex)
        
        // Wire up target-action
        popup.target = handler
        popup.action = #selector(SavePanelFileTypeHandler.fileTypeChanged(_:))
        
        return container
    }
}
