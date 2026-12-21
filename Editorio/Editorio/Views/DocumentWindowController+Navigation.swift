//
//  DocumentWindowController+Navigation.swift
//  Editorio
//
//  Quick Open, Search in Folder, the symbol list and Open Folder.
//

import Cocoa

extension DocumentWindowController {
    /// ⌘P: the open files, the recent ones and all files in the folder.
    @objc func showQuickOpenPanel(_ sender: Any?) {
        guard let container = contentContainer else { return }
        let documents = NSDocumentController.shared.documents.filter { $0 !== activeMarkdownDocument }.compactMap(\.fileURL)
        let current = activeMarkdownDocument?.fileURL.map { [$0] } ?? []
        let folder = container.workFolder
        let isBlocked = folder.map { !Self.canRead($0) } ?? false
        let allow = folder.flatMap { folder in
            !isBlocked ? nil : PaletteItem(id: "allow", title: "Show the files in “\(folder.lastPathComponent)”…",
                                           subtitle: "Editorio needs your permission once.") { [weak self] in
                container.allowFolder { self?.showQuickOpenPanel(nil) }
            }
        }
        let source = QuickOpen(known: documents + NSDocumentController.shared.recentDocumentURLs.filter { !Self.isFolder($0) } + current,
                               folder: isBlocked ? nil : folder, lastRow: allow) { [weak self] url, line in
            self?.open(url) { container in line.map { container.reveal(line: $0) } }
        }
        Self.palettePanel.show(title: "Quick Open", placeholder: "File name, or name:line", items: [], over: window, source: source)
    }

    /// ⇧⌘F: text in all files of the folder, those with unsaved changes included.
    @objc func showProjectSearchPanel(_ sender: Any?) {
        guard let container = contentContainer else { return }
        guard let folder = container.workFolder else { return chooseFolder { [weak self] in self?.showProjectSearchPanel(nil) } }
        guard Self.canRead(folder) else { return container.allowFolder { [weak self] in self?.showProjectSearchPanel(nil) } }
        let source = FolderSearch(folder: folder, openTexts: {
            var texts: [String: String] = [:]
            for case let document as MarkdownDocument in NSDocumentController.shared.documents where !document.isMemoryMappedMode {
                if let path = document.fileURL?.standardizedFileURL.path { texts[path] = document.markdownContent }
            }
            return texts
        }, choose: { [weak self] hit in
            self?.open(hit.url) { $0.reveal(line: hit.lineNumber, column: hit.matchRange.location + 1, length: hit.matchRange.length) }
        })
        Self.palettePanel.show(title: "Search in “\(folder.lastPathComponent)”", placeholder: "Text, or /pattern/ for a regular expression",
                               items: [], over: window, text: selectedWords ?? FolderSearch.lastQuery, source: source)
    }

    /// The selection, when it is a part of one line.
    private var selectedWords: String? {
        guard let view = window?.firstResponder as? NSTextView, 1...200 ~= view.selectedRange().length else { return nil }
        let text = (view.string as NSString).substring(with: view.selectedRange())
        return text.contains(where: \.isNewline) ? nil : text
    }

    /// Opens a file in this window. `then` runs when its text is there.
    func open(_ url: URL, then: @escaping (ContentContainerViewController) -> Void = { _ in }) {
        let opened = { [weak self] (document: NSDocument?, _: Bool, error: Error?) in
            if let error, !AppEnvironment.isRunningTests { NSApp.presentError(error) }
            guard let document = document as? MarkdownDocument else { return }
            // One turn later the container has taken the document over.
            DispatchQueue.main.async {
                if self?.activeMarkdownDocument === document, let container = self?.contentContainer { then(container) }
            }
        }
        guard let shared = NSDocumentController.shared as? MDDocumentController else {
            return NSDocumentController.shared.openDocument(withContentsOf: url, display: true, completionHandler: opened)
        }
        shared.openDocument(withContentsOf: url, in: workspace, completionHandler: opened)
    }

    static func canRead(_ folder: URL) -> Bool {
        SecurityScopedBookmarkManager.shared.accessDirectory(folder)
        return (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) != nil
    }

    /// ⇧⌘O: headings or declarations of the document in front.
    @objc func showSymbolOutline(_ sender: Any?) {
        guard let container = contentContainer else { return }
        let items = container.outlineEntries().map { entry in
            PaletteItem(id: "\(entry.location)", title: String(repeating: "    ", count: entry.level) + entry.title, subtitle: nil) {
                container.show(entry)
            }
        }
        Self.palettePanel.show(title: items.isEmpty ? "This document has no headings or symbols" : "Symbol Outline",
                               placeholder: "Search symbols…", items: items, over: window)
    }

    // MARK: - Folder

    /// ⌃⌘O
    @objc func openFolder(_ sender: Any?) { chooseFolder {} }

    private func chooseFolder(then: @escaping () -> Void) {
        guard let window, !AppEnvironment.isRunningTests else { return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.directoryURL = contentContainer?.workFolder
        panel.prompt = "Open Folder"
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let folder = panel.url else { return }
            SecurityScopedBookmarkManager.shared.storeBookmark(for: folder)
            self?.showFolder(folder)
            // The sheet is still closing.
            DispatchQueue.main.async(execute: then)
        }
    }

    static func isFolder(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }

    /// A folder from the Finder, the Dock or Open Recent: in the front window, or in a new one.
    static func openFolderInFront(_ folder: URL) {
        SecurityScopedBookmarkManager.shared.storeBookmark(for: folder)
        func front() -> DocumentWindowController? {
            ([NSApp.mainWindow] + NSApp.orderedWindows).lazy.compactMap { $0?.windowController as? DocumentWindowController }.first
        }
        if let window = front() { return window.showFolder(folder) }
        NSDocumentController.shared.newDocument(nil)
        DispatchQueue.main.async { front()?.showFolder(folder) }
    }

    /// The sidebar shows `folder` until another one is opened, whatever file is in front.
    func showFolder(_ folder: URL) {
        SecurityScopedBookmarkManager.shared.accessDirectory(folder)
        NSDocumentController.shared.noteNewRecentDocumentURL(folder)
        contentContainer?.openFolder(folder)
    }
}
