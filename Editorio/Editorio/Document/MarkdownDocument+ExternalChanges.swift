//
//  MarkdownDocument+ExternalChanges.swift
//  Editorio
//
//  Extracted from MarkdownDocument.swift on 2026-08-24 (CONTRIBUTING.md, "File size limits" ratchet —
//  that file is grandfathered at 911 code lines and may not grow, and the UX-03
//  close-path flush had to add to it).
//
//  Clean seam: everything here answers one question — "the file changed under
//  us, now what?" It is reached only from the three `NSFilePresenter` callbacks
//  (`presentedItemDidChange`, `presentedItemDidMove`,
//  `accommodatePresentedItemDeletion`), touches only `fileURL`, `fileType`,
//  `lastKnownModificationDate` and `markdownContent`, and owns the two alerts
//  plus the reload. Nothing on the open / edit / save hot paths calls into it.
//
//  Pure code motion. The only behavioural change in this commit lives in
//  `MarkdownDocument.close()`.
//

import Cocoa

extension MarkdownDocument {

    // MARK: - External Change Resolution

    /// Handles a detected external file modification. Runs on main thread.
    func handleExternalFileChange() {
        guard let url = fileURL else { return }

        // Verify the file still exists (could have been deleted between
        // the notification and this handler running).
        guard FileManager.default.fileExists(atPath: url.path) else {
            handleExternalFileDeletion()
            return
        }

        if isDocumentEdited {
            // Document has unsaved in-app changes — ask the user.
            presentExternalChangeConflictAlert()
        } else {
            // No unsaved changes — silently reload.
            reloadFromDisk()
        }
    }

    /// Handles the case where the file was deleted externally.
    func handleExternalFileDeletion() {
        guard let window = resolveDocumentWindow() else { return }

        let alert = NSAlert()
        alert.messageText = "File Deleted"
        alert.informativeText = "\"\(fileDisplayName)\" was deleted from disk."
        alert.alertStyle = .critical
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Close")

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                // Save As…
                self.saveAs(nil)
            case .alertSecondButtonReturn:
                // Close without saving — clear edited state first
                // so NSDocument doesn't show its own "save changes?" sheet.
                self.updateChangeCount(.changeCleared)
                self.close()
            default:
                break
            }
        }
    }

    /// Presents a conflict alert when the file changed on disk AND
    /// the document has unsaved in-app edits.
    private func presentExternalChangeConflictAlert() {
        guard let window = resolveDocumentWindow() else {
            // No window available — fall back to silent reload
            // (better than losing the notification entirely).
            reloadFromDisk()
            return
        }

        let alert = NSAlert()
        alert.messageText = "File Changed on Disk"
        alert.informativeText = "\"\(fileDisplayName)\" was modified by another application. You have unsaved changes."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Keep My Changes")   // First button = default (Return key)
        alert.addButton(withTitle: "Reload from Disk")  // Second button = destructive action

        alert.beginSheetModal(for: window) { [weak self] response in
            guard let self = self else { return }
            switch response {
            case .alertFirstButtonReturn:
                // Keep My Changes — update our stored mod date so we
                // don't re-alert for the same external change.
                if let url = self.fileURL {
                    let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
                    self.lastKnownModificationDate = attrs?[.modificationDate] as? Date
                }
            case .alertSecondButtonReturn:
                // Reload from Disk — discard in-app changes.
                self.reloadFromDisk()
            default:
                break
            }
        }
    }

    /// Reloads the document content from disk. Posts a notification
    /// so the status bar can show "File reloaded from disk" briefly.
    private func reloadFromDisk() {
        guard let url = fileURL, let typeName = fileType else { return }

        do {
            try read(from: url, ofType: typeName)

            // Update the stored modification date.
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            lastKnownModificationDate = attrs?[.modificationDate] as? Date

            // Clear the edited state — content now matches disk.
            updateChangeCount(.changeCleared)
            // Same reason as ⇧⌘S: document and disk now agree, so the autosave
            // hash baseline must agree too. Left stale, the next sweep — or the
            // close-path flush added in c6a2a1a — would compare live content
            // against the PRE-reload hash, see a difference, and write the
            // reloaded content straight back out, undoing the user's
            // "Reload from Disk" choice.
            AutosaveManager.shared.recordSavedState(self)

            // Notify observers that content has been reloaded externally.
            NotificationCenter.default.post(
                name: .documentDidReloadFromDisk,
                object: self,
                userInfo: ["content": markdownContent]
            )
        } catch {
            // If reload fails, log and ignore — the user's in-memory
            // content is still valid.
            #if DEBUG
            NSLog("[FILE-PRESENTER] Failed to reload from disk: %@", error.localizedDescription)
            #endif
        }
    }

    /// Resolves the window that should host alerts for this document.
    /// Handles both the direct-ownership model (document has window
    /// controllers) and the workspace model (shared window controller).
    private func resolveDocumentWindow() -> NSWindow? {
        // Path A: document owns a window controller directly.
        if let window = windowControllers.first?.window {
            return window
        }
        // Path B: workspace model — find the window whose workspace
        // has this document active or open.
        for window in NSApp.windows {
            guard let docWC = window.windowController as? DocumentWindowController else { continue }
            if docWC.workspace.documents.contains(where: { $0 === self }) {
                return window
            }
        }
        return nil
    }
}
