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
        // The attributes of a symbolic link are those of the link, not of the file behind it.
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.resolvingSymlinksInPath().path),
              let modified = attributes[.modificationDate] as? Date else { return nil }
        self.modified = modified
        size = attributes[.size] as? Int ?? 0
    }
}

/// The question when both the file and the text in the window are new. Tests put their own here.
enum DiskConflict {
    static var read = FileEncodingDetector.decodeFile(at:)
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

    private var isFileGone: Bool { fileURL.flatMap(DiskStamp.init) == nil }

    /// Reads the file. The stamp is from before the read, and a version that cannot be shown stays unseen.
    func rememberingVersion(of url: URL, _ read: () throws -> Void) throws {
        let stamp = DiskStamp(of: url)
        try read()
        lastKnownDiskStamp = stamp
    }

    /// The text in the window and this version agree from here on, or the person decided that they need not.
    /// `stamp` is from before the version was read: one that came after that is still unseen.
    private func remember(_ stamp: DiskStamp) {
        lastKnownDiskStamp = stamp
        // NSDocument compares this on each save and would warn about the version we just took in.
        fileModificationDate = stamp.modified
    }

    /// The one place that writes the file. Autosave looks again right before it: the save may have waited.
    func writeToDisk(_ data: Data, at url: URL) throws {
        if isAutosaving, hasUnseenDiskVersion || isFileGone { throw CocoaError(.userCancelled) }
        // Our own write tells the file presenter too. It is no news.
        isPerformingInternalSave = true
        defer { isPerformingInternalSave = false }
        try data.write(to: url, options: .atomic)
        lastKnownDiskStamp = DiskStamp(of: url)
        isMissingOnDisk = false
        // Every save comes through here. AppKit may still have to put the file in its place.
        DispatchQueue.main.async { [weak self] in NotificationCenter.default.post(name: .documentDidSave, object: self) }
    }

    /// NSDocument refuses to save a file that was deleted. The text is still here, so it is written again.
    override func save(withDelegate delegate: Any?, didSave didSaveSelector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let url = fileURL, let fileType, isFileGone,
              FileManager.default.fileExists(atPath: url.deletingLastPathComponent().path) else {
            return super.save(withDelegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
        }
        save(to: url, ofType: fileType, for: .saveOperation, delegate: delegate, didSave: didSaveSelector, contextInfo: contextInfo)
    }

    /// Looks at the file and brings the document in line with it. Cheap when nothing changed.
    func checkDisk() {
        guard !isPerformingInternalSave, !isAskingAboutDisk, let url = fileURL else { return }
        guard let stamp = DiskStamp(of: url) else { return noteMissingFile() }
        guard isMissingOnDisk || (stamp != lastKnownDiskStamp && stamp != unreadableDiskStamp) else { return }
        // A file that went away and came back: the document counts as edited, the text may still be the saved one.
        let hasOwnText = isMissingOnDisk ? !AutosaveManager.shared.hasSavedText(self)
                                         : AutosaveManager.shared.needsSave(self)
        isMissingOnDisk = false

        if isMemoryMappedMode { return reload(from: url, stamp: stamp) }
        guard let (text, _) = try? DiskConflict.read(url) else { return reload(from: url, stamp: stamp) }
        if (text as NSString).isEqual(to: markdownContent) {
            settle(stamp)
        } else if hasOwnText {
            askAboutConflict(stamp)
        } else {
            reload(from: url, stamp: stamp, text: text)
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

    private func askAboutConflict(_ stamp: DiskStamp) {
        // Without a window there is nobody to ask: the text stays, and autosave stays off.
        guard let window = hostController?.window else { return }
        isAskingAboutDisk = true
        DiskConflict.ask(self, window) { [weak self] reload in
            guard let self else { return }
            isAskingAboutDisk = false
            // The answer is about the version from the question. A newer one brings a new question.
            guard fileURL.flatMap(DiskStamp.init) == stamp else { return checkDisk() }
            if reload, let url = fileURL { self.reload(from: url, stamp: stamp) } else { remember(stamp) }
        }
    }

    // MARK: Reloading

    private func reload(from url: URL, stamp: DiskStamp, text: String? = nil) {
        if let text, replaceInPlace(with: text) { return finishReload(stamp) }
        do {
            // The old undo steps point into the old text.
            undoManager?.removeAllActions()
            controllers.forEach { $0.contentContainer?.sourceViewController?.forgetLoadedText(of: self) }
            try read(from: url, ofType: fileType ?? Self.plainTextTypeName)
            finishReload(stamp)
            if let controller = hostController, controller.activeMarkdownDocument === self { controller.redisplayActiveDocument() }
            NotificationCenter.default.post(name: .documentContentDidChange, object: self, userInfo: ["content": markdownContent])
        } catch {
            // Not remembered: autosave must not put the old text over it. Saving by hand asks first.
            unreadableDiskStamp = stamp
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
        guard asClosedUndoStep({ source.replaceAsUser(change.range, with: change.text) }) else { return false }
        if let clip, let origin { clip.scroll(to: clip.constrainBoundsRect(NSRect(origin: origin, size: clip.bounds.size)).origin) }
        fileByteSize = stamp.size
        return (markdownContent as NSString).isEqual(to: text)
    }

    private func finishReload(_ stamp: DiskStamp) {
        settle(stamp)
        if let controller = hostController, controller.activeMarkdownDocument === self {
            controller.contentContainer?.statusBar?.showFlashMessage("Reloaded: the file changed on disk", duration: 4)
        }
    }

    /// Text and file are the same: clean, with a fresh baseline for autosave.
    private func settle(_ stamp: DiskStamp) {
        remember(stamp)
        updateChangeCount(.changeCleared)
        AutosaveManager.shared.recordSavedState(self)
    }

    /// Another app is about to delete the file, or to replace it: `fileWatcher` waits and tells.
    override func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        completionHandler(nil)
    }

    // MARK: Windows

    private var controllers: [DocumentWindowController] {
        NSApp.windows.compactMap { $0.windowController as? DocumentWindowController }
    }

    /// The window that has this document in a tab.
    var hostController: DocumentWindowController? {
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
