//
//  SidebarViewController+Files.swift
//  Editorio
//
//  The file tree: opening, new files, new names, the Trash.
//

import Cocoa

extension SidebarViewController: NSOutlineViewDataSource, NSOutlineViewDelegate, NSMenuDelegate, NSTextFieldDelegate {
    func setupTree() {
        outlineView.headerView = nil
        outlineView.indentationPerLevel = 14
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.target = self
        outlineView.action = #selector(rowClicked)
        outlineView.doubleAction = #selector(rowDoubleClicked)
        outlineView.onReturn = { [weak self] in self?.open(row: self?.outlineView.selectedRow ?? -1, keeps: true) }
        outlineView.intercellSpacing = .zero
        outlineView.rowHeight = 22
        outlineView.style = .sourceList
        outlineView.setAccessibilityLabel("Files")
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 80
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column
        let menu = NSMenu()
        menu.delegate = self
        outlineView.menu = menu
    }

    // MARK: Data

    private func contents(of item: Any?) -> [SidebarNode] {
        guard let node = item as? SidebarNode else { return rootNodes }
        if let known = knownContents[node.path] { return known }
        let found = (try? SidebarNode.contents(of: node.url)) ?? []
        knownContents[node.path] = found
        return found
    }

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int { contents(of: item).count }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any { contents(of: item)[index] }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool { (item as? SidebarNode)?.isDirectory ?? false }

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("FileCell")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? SidebarCellView ?? SidebarCellView()
        cell.identifier = identifier
        cell.title.stringValue = node.name
        cell.color = ThemeManager.shared.currentTheme.textColor
        cell.title.delegate = self
        cell.icon.image = NSWorkspace.shared.icon(forFile: node.path)
        cell.toolTip = node.path
        return cell
    }

    /// Selects the file and opens the folders above it. Nothing happens when the tree does not have it.
    func revealFile(at file: URL) {
        guard let root = rootURL?.standardizedFileURL.path else { return }
        let path = file.standardizedFileURL.path
        guard path.hasPrefix(root == "/" ? root : root + "/") else { return outlineView.deselectAll(nil) }
        var parent: SidebarNode?
        while let node = contents(of: parent).first(where: { path == $0.path || path.hasPrefix($0.path + "/") }) {
            if node.path == path {
                let row = outlineView.row(forItem: node)
                guard row >= 0 else { return }
                outlineView.selectRowIndexes([row], byExtendingSelection: false)
                return outlineView.scrollRowToVisible(row)
            }
            outlineView.expandItem(node)
            parent = node
        }
        outlineView.deselectAll(nil)
    }

    // MARK: Opening

    @objc private func rowClicked() { open(row: outlineView.clickedRow, keeps: false) }

    @objc private func rowDoubleClicked() {
        // The first click opened or closed a folder already.
        guard let node = outlineView.item(atRow: outlineView.clickedRow) as? SidebarNode, !node.isDirectory else { return }
        open(row: outlineView.clickedRow, keeps: true)
    }

    private func open(row: Int, keeps: Bool) {
        guard row >= 0, let node = outlineView.item(atRow: row) as? SidebarNode else { return }
        guard node.isDirectory else {
            delegate?.sidebar(self, didOpenFileAt: node.url, keeps: keeps)
            return
        }
        outlineView.isItemExpanded(node) ? outlineView.collapseItem(node) : outlineView.expandItem(node)
    }

    /// ⌃Tab and ⌃⇧Tab: the next file, over folders.
    func selectNext() { step(1) }
    func selectPrevious() { step(-1) }

    private func step(_ offset: Int) {
        let count = outlineView.numberOfRows
        var row = outlineView.selectedRow >= 0 ? outlineView.selectedRow : (offset > 0 ? -1 : count)
        for _ in 0..<count {
            row = (row + offset + count) % count
            if let node = outlineView.item(atRow: row) as? SidebarNode, !node.isDirectory {
                outlineView.selectRowIndexes([row], byExtendingSelection: false)
                outlineView.scrollRowToVisible(row)
                delegate?.sidebar(self, didOpenFileAt: node.url, keeps: false)
                return
            }
        }
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard rootURL != nil, !isBlocked else { return }
        let node = outlineView.item(atRow: outlineView.clickedRow) as? SidebarNode
        if let node, !node.isDirectory {
            menu.addItem(ActionMenuItem("Open") { [weak self] in
                guard let self else { return }
                self.delegate?.sidebar(self, didOpenFileAt: node.url, keeps: true)
            })
            menu.addItem(.separator())
        }
        menu.addItem(ActionMenuItem("New File") { [weak self] in self?.newFile(in: node) })
        guard let node else { return }
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([node.url]) })
        menu.addItem(ActionMenuItem("Copy Path") { NSPasteboard.general.setPlainText(node.path) })
        menu.addItem(.separator())
        menu.addItem(ActionMenuItem("Rename") { [weak self] in self?.startRenaming(node) })
        menu.addItem(ActionMenuItem("Move to Trash") { [weak self] in self?.moveToTrash(node) })
    }

    /// Makes `Untitled.md`, or the next free name, in the folder of `node`, and lets the person type its name.
    func newFile(in node: SidebarNode?) {
        guard let folder = node.map({ $0.isDirectory ? $0.url : $0.url.deletingLastPathComponent() }) ?? rootURL else { return }
        for number in 1...999 {
            let url = folder.appendingPathComponent(number == 1 ? "Untitled.md" : "Untitled \(number).md")
            do {
                try Data().write(to: url, options: .withoutOverwriting)
            } catch CocoaError.fileWriteFileExists {
                continue
            } catch {
                return report(error)
            }
            refresh()
            revealFile(at: url)
            guard let made = outlineView.item(atRow: outlineView.selectedRow) as? SidebarNode, made.path == url.standardizedFileURL.path else { return }
            outlineView.opensAfterRenaming = true
            return startRenaming(made)
        }
    }

    private func moveToTrash(_ node: SidebarNode) {
        NSWorkspace.shared.recycle([node.url]) { [weak self] _, error in
            if let error { self?.report(error) }
            self?.refresh()
        }
    }

    private func report(_ error: Error) {
        guard !AppEnvironment.isRunningTests else { return }
        if let window = view.window { NSAlert(error: error).beginSheetModal(for: window) }
    }

    // MARK: Names

    private func startRenaming(_ node: SidebarNode) {
        let row = outlineView.row(forItem: node)
        guard row >= 0, let cell = outlineView.view(atColumn: 0, row: row, makeIfNecessary: true) as? SidebarCellView else { return }
        outlineView.isRenaming = true
        cell.title.isEditable = true
        cell.title.textColor = .textColor
        cell.title.drawsBackground = true
        view.window?.makeFirstResponder(cell.title)
        // Like the Finder: the name is selected, the extension is not.
        let name = (node.name as NSString).deletingPathExtension
        cell.title.currentEditor()?.selectedRange = NSRange(location: 0, length: node.isDirectory ? node.name.utf16.count : name.utf16.count)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard selector == #selector(NSResponder.cancelOperation(_:)), let field = control as? NSTextField else { return false }
        let node = outlineView.item(atRow: outlineView.row(for: field)) as? SidebarNode
        field.abortEditing()
        stopRenaming(field)
        if let node { openNew(node.url) }
        return true
    }

    func controlTextDidEndEditing(_ note: Notification) {
        guard let field = note.object as? NSTextField, outlineView.isRenaming,
              let node = outlineView.item(atRow: outlineView.row(for: field)) as? SidebarNode else { return }
        let name = field.stringValue
        stopRenaming(field)
        rename(node, to: name) { [weak self] in self?.openNew($0) }
    }

    private func openNew(_ url: URL) {
        guard outlineView.opensAfterRenaming else { return }
        outlineView.opensAfterRenaming = false
        delegate?.sidebar(self, didOpenFileAt: url, keeps: true)
    }

    private func stopRenaming(_ field: NSTextField) {
        outlineView.isRenaming = false
        field.isEditable = false
        field.drawsBackground = false
        refresh()
    }

    /// Gives the file its new name. Open documents go along, also those in a folder. A file of that name is never replaced.
    /// - Parameter then: gets the place of the file afterwards, also when it kept its name.
    func rename(_ node: SidebarNode, to name: String, then: @escaping (URL) -> Void = { _ in }) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "/", with: ":")
        guard !name.isEmpty, name != node.name, name != ".", name != ".." else { return then(node.url) }
        let target = node.url.deletingLastPathComponent().appendingPathComponent(name)
        let done = { [weak self] (error: Error?) in
            if let error { self?.report(error) }
            self?.refresh()
            if error == nil { self?.revealFile(at: target) }
            then(error == nil ? target : node.url)
        }
        // `readme.md` to `README.md` is the same file on most disks.
        let isSameFile = name.lowercased() == node.name.lowercased()
        guard isSameFile || !FileManager.default.fileExists(atPath: target.path) else {
            return done(CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: target.path]))
        }
        if let document = NSDocumentController.shared.documents.first(where: { $0.fileURL?.standardizedFileURL.path == node.path }) {
            return document.move(to: target, completionHandler: done)
        }
        // Not on the main thread: an open document in the folder answers there.
        DispatchQueue.global(qos: .userInitiated).async {
            let coordinator = NSFileCoordinator()
            var refusal: NSError?, failure: Error?
            coordinator.coordinate(writingItemAt: node.url, options: .forMoving, writingItemAt: target, options: [], error: &refusal) { from, to in
                do {
                    // Refuses when a file has that name by now.
                    try FileManager.default.moveItem(at: from, to: to)
                    coordinator.item(at: from, didMoveTo: to)
                } catch { failure = error }
            }
            let error = refusal ?? failure
            DispatchQueue.main.async { done(error) }
        }
    }
}

/// A file or folder in the tree. Two nodes for the same path are equal, so the tree keeps what is open.
final class SidebarNode: NSObject {
    let url: URL
    let path: String
    let isDirectory: Bool
    let name: String

    init(url: URL) {
        self.url = url
        path = url.standardizedFileURL.path
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .nameKey])
        isDirectory = values?.isDirectory == true && values?.isPackage != true
        name = values?.name ?? url.lastPathComponent
    }

    override func isEqual(_ object: Any?) -> Bool { (object as? SidebarNode)?.path == path }
    override var hash: Int { path.hashValue }

    /// Folders, then the files that Editorio can edit. Throws when the app may not read the folder.
    static func contents(of folder: URL) throws -> [SidebarNode] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .nameKey],
                                                    options: [.skipsHiddenFiles])
            .map(SidebarNode.init)
            .filter { $0.isDirectory || FileTypeDescriptor.isEditableFile(at: $0.url) }
            .sorted {
                $0.isDirectory != $1.isDirectory ? $0.isDirectory : $0.name.localizedStandardCompare($1.name) == .orderedAscending
            }
    }
}
