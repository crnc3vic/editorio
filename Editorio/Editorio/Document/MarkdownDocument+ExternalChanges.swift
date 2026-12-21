//
//  MarkdownDocument+ExternalChanges.swift
//  Editorio
//
//  "The file changed under us, now what?"
//
//  Three promises:
//   - A version on disk that the person has not seen is never overwritten by autosave.
//   - Text that the person typed is never replaced without a question.
//   - Everything else reloads by itself and keeps the caret, the scroll position and undo.
//

import Cocoa

/// What tells one version of a file from the next.
struct DiskStamp: Equatable {
    let modified: Date
    let size: Int

    init?(of url: URL) {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        self.modified = modified
        size = attributes[.size] as? Int ?? 0
    }
}

/// The question when both the file and the text in the window are new. Tests put their own here.
enum DiskConflict {
    static var ask: (MarkdownDocument, NSWindow, @escaping (_ reload: Bool) -> Void) -> Void = { document, window, answer in
        let alert = NSAlert()
        alert.messageText = "“\(document.fileDisplayName)” Changed on Disk"
        alert.informativeText = "Another app changed the file, and you have changes that are not saved. Which version do you want to keep?"
        alert.addButton(withTitle: "Keep My Version")
        alert.addButton(withTitle: "Use the Version on Disk")
        alert.beginSheetModal(for: window) { answer($0 == .alertSecondButtonReturn) }
    }
}

extension MarkdownDocument {

    /// True when the file has a version that this document has not taken in.
    var hasUnseenDiskVersion: Bool {
        guard let url = fileURL, let stamp = DiskStamp(of: url) else { return false }
        return stamp != lastKnownDiskStamp
    }

    /// The text in the window and the file agree from here on, or the person decided that they need not.
    func rememberDiskStamp() {
        lastKnownDiskStamp = fileURL.flatMap(DiskStamp.init)
        // NSDocument compares this on each save and would warn about the version we just took in.
        if let modified = lastKnownDiskStamp?.modified { fileModificationDate = modified }
    }

    /// Looks at the file and brings the document in line with it. Cheap when nothing changed.
    func checkDisk() {
        guard !isPerformingInternalSave, !isAskingAboutDisk, let url = fileURL else { return }
        guard let stamp = DiskStamp(of: url) else { return noteMissingFile() }
        guard isMissingOnDisk || stamp != lastKnownDiskStamp else { return }
        // A file that went away and came back: the document counts as edited, the text may still be the saved one.
        let hasOwnText = isMissingOnDisk ? !AutosaveManager.shared.matchesSavedContent(self)
                                         : AutosaveManager.shared.needsSave(self)
        isMissingOnDisk = false

        if isMemoryMappedMode { return reload(from: url) }
        guard let (text, _) = try? FileEncodingDetector.decodeFile(at: url) else { return reload(from: url) }
        if (text as NSString).isEqual(to: markdownContent) {
            settle()
        } else if hasOwnText {
            askAboutConflict()
        } else {
            reload(from: url, text: text)
        }
    }

    /// The text stays, and closing the tab asks to save it.
    private func noteMissingFile() {
        guard !isMissingOnDisk else { return }
        isMissingOnDisk = true
        updateChangeCount(.changeDone)
        ToastView.show("“\(fileDisplayName)” was moved or deleted. Your text is still here. Press ⌘S to save it again.",
                       in: hostController?.window)
    }

    private func askAboutConflict() {
        // Without a window there is nobody to ask: the text stays, and autosave stays off.
        guard let window = hostController?.window else { return }
        isAskingAboutDisk = true
        DiskConflict.ask(self, window) { [weak self] reload in
            guard let self else { return }
            isAskingAboutDisk = false
            if reload, let url = fileURL { self.reload(from: url) } else { rememberDiskStamp() }
        }
    }

    // MARK: Reloading

    private func reload(from url: URL, text: String? = nil) {
        if let text, replaceInPlace(with: text) { return finishReload() }
        do {
            // The old undo steps point into the old text.
            undoManager?.removeAllActions()
            controllers.forEach { $0.contentContainer?.sourceViewController?.forgetLoadedText(of: self) }
            try read(from: url, ofType: fileType ?? Self.plainTextTypeName)
            finishReload()
            if let controller = hostController, controller.activeMarkdownDocument === self { controller.redisplayActiveDocument() }
            NotificationCenter.default.post(name: .documentContentDidChange, object: self, userInfo: ["content": markdownContent])
        } catch {
            rememberDiskStamp()
            updateChangeCount(.changeDone)
            ToastView.show("“\(fileDisplayName)” changed on disk, but Editorio cannot show the new version. \(error.localizedDescription)",
                           in: hostController?.window)
        }
    }

    /// Takes the new version in as one edit, so the caret, the scroll position and undo survive.
    /// False when the document is not in front or needs another kind of editor.
    private func replaceInPlace(with text: String) -> Bool {
        guard let source = hostController?.contentContainer?.sourceViewController, source.activeDocument === self,
              let url = fileURL, let stamp = DiskStamp(of: url),
              !markdownPreviewDisabledForSize, stamp.size <= 10 * 1024 * 1024,
              EOLDetector.detect(in: text) == lineEnding,
              (try? FileEncodingDetector.decodeFile(at: url).1) == fileEncoding else { return false }
        let limit = SourceViewController.largeFileHighlightThreshold
        guard ((text as NSString).length > limit) == ((markdownContent as NSString).length > limit),
              let change = TextReplacement(from: markdownContent, to: text) else { return false }
        let clip = source.editableTextView()?.enclosingScrollView?.contentView
        let origin = clip?.bounds.origin
        guard source.replaceAsUser(change.range, with: change.text) else { return false }
        if let clip, let origin { clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin) }
        fileByteSize = stamp.size
        return (markdownContent as NSString).isEqual(to: text)
    }

    private func finishReload() {
        settle()
        if let controller = hostController, controller.activeMarkdownDocument === self {
            controller.contentContainer?.statusBar?.showFlashMessage("Reloaded: the file changed on disk", duration: 4)
        }
    }

    /// Text and file are the same: clean, with a fresh baseline for autosave.
    private func settle() {
        rememberDiskStamp()
        updateChangeCount(.changeCleared)
        AutosaveManager.shared.recordSavedState(self)
    }

    // MARK: Windows

    private var controllers: [DocumentWindowController] {
        NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
    }

    /// The window that has this document in a tab.
    private var hostController: DocumentWindowController? {
        controllers.first { $0.workspace.documents.contains { $0 === self } }
            ?? windowControllers.lazy.compactMap { $0 as? DocumentWindowController }.first
    }
}

extension DocumentWindowController {
    /// Shows the active document again although it is the same one: its text was replaced.
    func redisplayActiveDocument() {
        if let document = activeMarkdownDocument, let source = contentContainer?.sourceViewController,
           !source.isUsingLargeFileEditor, let view = source.editableTextView(), let scroll = view.enclosingScrollView {
            EditorViewStateStore.shared.save(EditorViewState(selectedRange: view.selectedRange(),
                                                             scrollOrigin: scroll.contentView.bounds.origin), for: document)
        }
        lastAppliedActiveDocument = nil
        updateContent()
    }
}
