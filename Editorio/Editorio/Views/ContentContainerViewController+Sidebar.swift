//
//  ContentContainerViewController+Sidebar.swift
//  Editorio
//
//  What the sidebar shows and does: the folder, the outline, and opening files from it.
//

import Cocoa

extension ContentContainerViewController {
    // MARK: Folder

    /// The folder that was opened, else the folder of the document in front. Quick Open and Search in Folder use it too.
    var workFolder: URL? { workFolder(for: sourceViewController?.activeDocument?.fileURL) }

    private func workFolder(for file: URL?) -> URL? {
        if let chosen = sidebarViewController?.chosenFolder { return chosen }
        if let file, let browsed = sidebarViewController?.browsedFolder,
           file.standardizedFileURL.path.hasPrefix(browsed.standardizedFileURL.path + "/") { return browsed }
        return file?.deletingLastPathComponent()
    }

    /// The sidebar follows the document in front, unless a folder was opened.
    func sidebarFollowsDocument(_ file: URL?) {
        guard let sidebar = sidebarViewController else { return }
        let folder = workFolder(for: file)
        if let folder { SecurityScopedBookmarkManager.shared.accessDirectory(folder) }
        if folder?.standardizedFileURL != sidebar.rootURL?.standardizedFileURL || sidebar.isBlocked {
            sidebar.setRoot(folder, revealing: file)
        } else if let file {
            sidebar.revealFile(at: file)
        }
        sidebar.outlineNeedsUpdate()
    }

    func openFolder(_ folder: URL) {
        sidebarViewController?.chosenFolder = folder
        sidebarFollowsDocument(sourceViewController?.activeDocument?.fileURL)
        sidebarViewController?.mode = .files
        if !isShowingSidebar { toggleSidebar() }
    }

    /// Asks once for the folder in the sidebar. The sandbox gives the app only the files that the person opened.
    func allowFolder(then: @escaping () -> Void) {
        guard let folder = workFolder, let window = view.window else { return }
        ImageFolderAccessBar.requestAccess(
            to: folder.path, from: window, visible: sourceViewController?.activeDocument,
            message: "To show the files in “\(folder.lastPathComponent)”, click Allow. Editorio asks once for each folder.") { [weak self] granted in
            guard granted, let self else { return }
            self.sidebarFollowsDocument(self.sourceViewController?.activeDocument?.fileURL)
            // The sheet is still closing.
            DispatchQueue.main.async(execute: then)
        }
    }

    // MARK: Places in the document

    /// Shows a line in the editor, and selects `length` characters there.
    func reveal(line: Int, column: Int = 1, length: Int = 0) {
        if !isShowingSource, !isSplitView {
            startsEditingFromPreview = true
            toggleSourceView()
        }
        sourceViewController?.jumpTo(line: line, column: column, selecting: length)
        if let editor = sourceViewController?.editableTextView() { editor.window?.makeFirstResponder(editor) }
    }

    /// The pane that the outline belongs to. In Side by Side it is the source.
    private var outlinePane: SplitPane? {
        isShowingSource || isSplitView ? SplitPane.source(of: sourceViewController) : SplitPane.preview(of: previewViewController)
    }

    private var showsPreviewOutline: Bool { !isShowingSource && !isSplitView }

    /// Headings or declarations with their places in the pane that is on the screen.
    func outlineEntries() -> [OutlineEntry] {
        guard let document = sourceViewController?.activeDocument, !document.isMemoryMappedMode else { return [] }
        if showsPreviewOutline { return DocumentOutline.nested(previewViewController?.headings ?? []) }
        return DocumentOutline.entries(in: document.markdownContent, language: document.documentKind.highlightLanguage ?? "plaintext")
    }

    func show(_ entry: OutlineEntry, takesFocus: Bool = true) {
        guard let pane = outlinePane else { return }
        if showsPreviewOutline {
            previewViewController?.scrollToCharacter(entry.location)
            if takesFocus, let preview = previewViewController?.visibleTextView { view.window?.makeFirstResponder(preview) }
            return
        }
        guard let source = sourceViewController, let editor = source.editableTextView(),
              entry.location <= (editor.string as NSString).length else { return }
        source.select([NSRange(location: entry.location, length: 0)])
        SplitAnchorScroll.scroll(pane.scrollView, documentView: pane.documentView, toOffset: entry.location)
        if takesFocus { view.window?.makeFirstResponder(editor) }
    }
}

extension ContentContainerViewController: SidebarViewControllerDelegate {
    func sidebar(_ controller: SidebarViewController, didOpenFileAt url: URL, keeps: Bool) {
        guard let window = view.window?.windowController as? DocumentWindowController else { return }
        controller.browsedFolder = controller.rootURL
        let isOpen = window.workspace.documents.contains { $0.fileURL?.standardizedFileURL == url.standardizedFileURL }
        window.open(url) { [weak window, weak controller] container in
            guard let window, let controller, let document = container.sourceViewController?.activeDocument else { return }
            let last = controller.peekedDocument
            if keeps {
                if last === document { controller.peekedDocument = nil }
                return
            }
            guard !isOpen else { return }
            controller.peekedDocument = document
            // A look at ten files leaves one tab, not ten. A file that was changed keeps its tab.
            if let last, last !== document, !last.isDocumentEdited, last.undoManager?.canUndo != true,
               window.workspace.documents.contains(where: { $0 === last }) {
                window.workspaceDocumentDidConfirmClose(last, shouldClose: true, contextInfo: nil)
            }
        }
    }

    func sidebarWantsAccess(_ controller: SidebarViewController) {
        if controller.rootURL == nil {
            (view.window?.windowController as? DocumentWindowController)?.openFolder(nil)
        } else {
            allowFolder {}
        }
    }

    func sidebarOutline(_ controller: SidebarViewController, deliver: @escaping ([OutlineEntry]) -> Void) {
        guard !showsPreviewOutline, let document = sourceViewController?.activeDocument, !document.isMemoryMappedMode else {
            return deliver(outlineEntries())
        }
        let text = document.markdownContent, language = document.documentKind.highlightLanguage ?? "plaintext"
        DispatchQueue.global(qos: .userInitiated).async {
            let entries = DocumentOutline.entries(in: text, language: language)
            DispatchQueue.main.async { deliver(entries) }
        }
    }

    func sidebar(_ controller: SidebarViewController, didChoose entry: OutlineEntry, takesFocus: Bool) { show(entry, takesFocus: takesFocus) }

    func sidebarOutlineScrollView(_ controller: SidebarViewController) -> NSScrollView? { outlinePane?.scrollView }

    func sidebarOutlineIndex(_ controller: SidebarViewController, in entries: [OutlineEntry]) -> Int? {
        guard let pane = outlinePane, let view = pane.documentView as? NSTextView,
              let offset = SplitAnchorScroll.topVisibleOffset(in: pane.documentView, scrollView: pane.scrollView) else { return nil }
        return DocumentOutline.index(at: offset, in: entries, text: view.string as NSString)
    }
}
