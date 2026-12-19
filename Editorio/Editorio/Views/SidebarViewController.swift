//
//  SidebarViewController.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Project file tree sidebar.
//
//  Lazy-populated NSOutlineView rooted at a project URL. Selecting a file
//  notifies the delegate. File system changes are detected via DispatchSource
//  on the directory's file descriptor (one watcher per expanded folder).
//

import Cocoa

protocol SidebarViewControllerDelegate: AnyObject {
    func sidebar(_ controller: SidebarViewController, didOpenFileAt url: URL)
}

final class SidebarViewController: NSViewController, NSOutlineViewDataSource, NSOutlineViewDelegate {

    weak var delegate: SidebarViewControllerDelegate?

    /// Root directory the sidebar is showing.
    private(set) var rootURL: URL?

    private let scrollView = NSScrollView()
    private let outlineView = NSOutlineView()
    /// Header bar shown above the outline view. Displays the root
    /// folder's name in the active theme's text colour. Hidden when
    /// `rootURL == nil` (e.g. an `Untitled` placeholder document).
    /// Per the 2026-05-21 sidebar UX update: a project sidebar
    /// without a visible "what folder am I looking at" anchor feels
    /// disorienting — the header provides that anchor at minimal
    /// vertical cost (24 pt).
    private let headerLabel = NSTextField(labelWithString: "")
    private let headerContainer = NSView()
    /// Height constraint on `headerContainer` so we can collapse it
    /// to 0 pt when there is no `rootURL` (no header to draw).
    private var headerHeightConstraint: NSLayoutConstraint?
    /// Default header height. Matches a single row in the outline
    /// view (22 pt) plus 2 pt of vertical padding so the label
    /// reads as a header rather than another tree row.
    private let headerHeight: CGFloat = 24

    /// Cache of children per directory URL (lazy-loaded on expansion).
    private var childrenCache: [URL: [SidebarNode]] = [:]
    /// Cached root nodes.
    private var rootNodes: [SidebarNode] = []

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        setupUI()
        applyTheme()
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    private func setupUI() {
        // ─── Header ────────────────────────────────────────────────
        headerContainer.translatesAutoresizingMaskIntoConstraints = false
        headerContainer.wantsLayer = true
        headerLabel.translatesAutoresizingMaskIntoConstraints = false
        headerLabel.font = NSFont.systemFont(ofSize: 11, weight: .semibold)
        headerLabel.lineBreakMode = .byTruncatingMiddle
        headerLabel.maximumNumberOfLines = 1
        headerLabel.allowsDefaultTighteningForTruncation = true
        headerLabel.setContentHuggingPriority(.defaultHigh, for: .vertical)
        headerContainer.addSubview(headerLabel)
        view.addSubview(headerContainer)

        // ─── Outline view ──────────────────────────────────────────
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true

        outlineView.headerView = nil
        outlineView.indentationPerLevel = 14
        outlineView.allowsMultipleSelection = false
        outlineView.dataSource = self
        outlineView.delegate = self
        outlineView.doubleAction = #selector(rowDoubleClicked(_:))
        outlineView.target = self
        outlineView.intercellSpacing = NSSize(width: 0, height: 0)
        outlineView.rowHeight = 22
        outlineView.usesAlternatingRowBackgroundColors = false
        outlineView.style = .sourceList
        outlineView.setAccessibilityLabel("Project File Tree")

        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("name"))
        column.resizingMask = .autoresizingMask
        column.minWidth = 80
        outlineView.addTableColumn(column)
        outlineView.outlineTableColumn = column

        scrollView.documentView = outlineView
        view.addSubview(scrollView)

        let headerHeightAnchor = headerContainer.heightAnchor.constraint(equalToConstant: headerHeight)
        headerHeightConstraint = headerHeightAnchor

        NSLayoutConstraint.activate([
            // Header bar: pinned to top, full width, fixed height.
            headerContainer.topAnchor.constraint(equalTo: view.topAnchor),
            headerContainer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            headerContainer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            headerHeightAnchor,
            // Header label: padded inside the header container.
            headerLabel.leadingAnchor.constraint(equalTo: headerContainer.leadingAnchor, constant: 10),
            headerLabel.trailingAnchor.constraint(equalTo: headerContainer.trailingAnchor, constant: -10),
            headerLabel.centerYAnchor.constraint(equalTo: headerContainer.centerYAnchor),
            // Outline scroll view: fills the area below the header.
            scrollView.topAnchor.constraint(equalTo: headerContainer.bottomAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        // Initial state: no root → no header.
        updateHeaderVisibility()
    }

    /// Set or change the project root.
    ///
    /// - Parameters:
    ///   - url: Folder to display, or `nil` for the empty/`Untitled`
    ///     state.
    ///   - revealing: Optional file URL inside `url` whose row should
    ///     be selected and scrolled into view after the data reload.
    ///     This solves the 2026-05-22 bug where opening a file from a
    ///     densely populated folder (e.g. `~/Downloads`, with ~30
    ///     subfolders + hundreds of files) left the user staring at
    ///     a screen full of folders, with the file they actually
    ///     opened buried far below the fold. Auto-revealing the
    ///     active file makes the sidebar immediately useful as a
    ///     "where am I" anchor.
    func setRoot(_ url: URL?, revealing fileURL: URL? = nil) {
        rootURL = url
        childrenCache.removeAll()
        if let url = url {
            rootNodes = childNodes(at: url)
            // Display the leaf folder name in the header — keeps the
            // sidebar's anchor visible at all times. Falls back to
            // the URL's `lastPathComponent` if `nameKey` resolution
            // fails (e.g. unmounted volume).
            let resolvedName = (try? url.resourceValues(forKeys: [.nameKey]))?.name
            headerLabel.stringValue = (resolvedName?.isEmpty == false ? resolvedName : url.lastPathComponent) ?? ""
        } else {
            rootNodes = []
            headerLabel.stringValue = ""
        }
        updateHeaderVisibility()
        outlineView.reloadData()
        if let fileURL = fileURL {
            revealFile(at: fileURL)
        }
    }

    /// Select the row matching `fileURL` and scroll it into view.
    /// No-op when no matching node exists (e.g. file is filtered out
    /// by `FileTypeDescriptor.isEditableFile(at:)`, or it lives in a
    /// subdirectory we haven't lazy-expanded yet — the `Untitled`
    /// case).
    func revealFile(at fileURL: URL) {
        let standardized = fileURL.standardizedFileURL.path
        guard let node = rootNodes.first(where: {
            $0.url.standardizedFileURL.path == standardized
        }) else { return }
        let row = outlineView.row(forItem: node)
        guard row >= 0 else { return }
        outlineView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        outlineView.scrollRowToVisible(row)
    }

    /// Refresh contents (e.g. after a file system change).
    func refresh() {
        childrenCache.removeAll()
        if let url = rootURL {
            rootNodes = childNodes(at: url)
        }
        outlineView.reloadData()
    }

    /// Collapse the header to 0 pt when there is no `rootURL` so an
    /// `Untitled` placeholder document doesn't show an empty 24-pt
    /// strip above an empty file list. Restores the default height
    /// when a project root is present.
    private func updateHeaderVisibility() {
        let hasRoot = (rootURL != nil) && !headerLabel.stringValue.isEmpty
        headerHeightConstraint?.constant = hasRoot ? headerHeight : 0
        headerContainer.isHidden = !hasRoot
    }

    // MARK: - Theming

    @objc private func themeDidChange() { applyTheme() }

    private func applyTheme() {
        let theme = ThemeManager.shared.currentTheme
        view.layer?.backgroundColor = theme.sidebarBackgroundColor.cgColor
        scrollView.backgroundColor = theme.sidebarBackgroundColor
        outlineView.backgroundColor = theme.sidebarBackgroundColor
        // Header bar: subtly tinted relative to the sidebar
        // background so it reads as a section divider without using
        // a heavy border. The 0.06 black blend works in both light
        // and dark themes — light themes pick up a faint grey, dark
        // themes pick up a barely-visible darker patch.
        let tint = theme.sidebarBackgroundColor.blended(withFraction: 0.06, of: .black) ?? theme.sidebarBackgroundColor
        headerContainer.layer?.backgroundColor = tint.cgColor
        headerLabel.textColor = theme.textColor
    }

    // MARK: - NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = node(forItem: item) else {
            return rootNodes.count
        }
        if !node.isDirectory { return 0 }
        return children(of: node).count
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = node(forItem: item) else {
            return rootNodes[index]
        }
        return children(of: node)[index]
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        return (item as? SidebarNode)?.isDirectory ?? false
    }

    private func node(forItem item: Any?) -> SidebarNode? {
        return item as? SidebarNode
    }

    private func children(of node: SidebarNode) -> [SidebarNode] {
        if let cached = childrenCache[node.url] { return cached }
        let kids = childNodes(at: node.url)
        childrenCache[node.url] = kids
        return kids
    }

    private func childNodes(at url: URL) -> [SidebarNode] {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: url,
            includingPropertiesForKeys: [.isDirectoryKey, .nameKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }
        // Sidebar filter contract (2026-05-21):
        //   * Always show directories — the user navigates the
        //     project through them, and a folder may legitimately
        //     contain only subfolders.
        //   * For files: keep those Editorio can actually open
        //     (markdown, plain-text, source code, common config /
        //     scripting / web formats — see
        //     `FileTypeDescriptor.isEditableFile(at:)`). Filter out
        //     binary formats (PDFs, images, archives, executables)
        //     so the sidebar is a "files I can edit here" view, not
        //     a Finder mirror cluttered with non-editable artifacts.
        let filtered: [SidebarNode] = entries.compactMap { entryURL in
            let node = SidebarNode(url: entryURL)
            if node.isDirectory { return node }
            return FileTypeDescriptor.isEditableFile(at: entryURL) ? node : nil
        }
        return filtered.sorted { (a, b) -> Bool in
            if a.isDirectory != b.isDirectory { return a.isDirectory && !b.isDirectory }
            return a.name.localizedCaseInsensitiveCompare(b.name) == .orderedAscending
        }
    }

    // MARK: - NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        let identifier = NSUserInterfaceItemIdentifier("FileCell")
        let cell = outlineView.makeView(withIdentifier: identifier, owner: nil) as? SidebarCellView ?? SidebarCellView()
        cell.identifier = identifier
        cell.configure(with: node)
        return cell
    }

    @objc private func rowDoubleClicked(_ sender: Any?) {
        let row = outlineView.clickedRow
        guard row >= 0,
              let node = outlineView.item(atRow: row) as? SidebarNode else { return }
        if node.isDirectory {
            if outlineView.isItemExpanded(node) {
                outlineView.collapseItem(node)
            } else {
                outlineView.expandItem(node)
            }
            return
        }
        delegate?.sidebar(self, didOpenFileAt: node.url)
    }

    /// Move keyboard selection up/down in the sidebar (used by Ctrl+Tab routing).
    func selectNext() { selectByOffset(1) }
    func selectPrevious() { selectByOffset(-1) }

    private func selectByOffset(_ delta: Int) {
        let total = outlineView.numberOfRows
        guard total > 0 else { return }
        let row = outlineView.selectedRow
        let next = (row + delta + total) % total
        outlineView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
        outlineView.scrollRowToVisible(next)
        if let node = outlineView.item(atRow: next) as? SidebarNode, !node.isDirectory {
            delegate?.sidebar(self, didOpenFileAt: node.url)
        }
    }
}

// MARK: - SidebarNode

/// Minimal AppKit-friendly wrapper for a file URL with display metadata.
final class SidebarNode: NSObject {
    let url: URL
    let isDirectory: Bool
    let name: String

    init(url: URL) {
        self.url = url
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .nameKey])
        self.isDirectory = values?.isDirectory ?? false
        self.name = values?.name ?? url.lastPathComponent
        super.init()
    }
}

// MARK: - SidebarCellView

private final class SidebarCellView: NSTableCellView {
    private let icon = NSImageView()
    private let title = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }

    private func setup() {
        icon.translatesAutoresizingMaskIntoConstraints = false
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.translatesAutoresizingMaskIntoConstraints = false
        title.font = .systemFont(ofSize: 12)
        title.lineBreakMode = .byTruncatingTail
        addSubview(icon)
        addSubview(title)
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 4),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),
            title.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            title.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    func configure(with node: SidebarNode) {
        title.stringValue = node.name
        icon.image = NSWorkspace.shared.icon(forFile: node.url.path)
    }
}
