//
//  SidebarViewController.swift
//  Editorio
//
//  The sidebar: the files of a folder, or the outline of the document in front.
//  The file tree and its commands are in `SidebarViewController+Files.swift`.
//

import Cocoa

protocol SidebarViewControllerDelegate: AnyObject {
    /// `keeps` is false for one click: the next file may take the tab over.
    func sidebar(_ controller: SidebarViewController, didOpenFileAt url: URL, keeps: Bool)
    /// The button for a folder that the app may not read yet, or for no folder at all.
    func sidebarWantsAccess(_ controller: SidebarViewController)
    func sidebarOutline(_ controller: SidebarViewController, deliver: @escaping ([OutlineEntry]) -> Void)
    func sidebar(_ controller: SidebarViewController, didChoose entry: OutlineEntry, takesFocus: Bool)
    /// The scroll view that the outline follows.
    func sidebarOutlineScrollView(_ controller: SidebarViewController) -> NSScrollView?
    func sidebarOutlineIndex(_ controller: SidebarViewController, in entries: [OutlineEntry]) -> Int?
}

final class SidebarViewController: NSViewController {
    enum Mode: Int { case files, outline }

    weak var delegate: SidebarViewControllerDelegate?

    /// The folder that the tree shows.
    private(set) var rootURL: URL?
    /// The folder that the person opened. Nil: the tree shows the folder of the document in front.
    var chosenFolder: URL?
    /// The folder that the person opened a file from, by the tree. It stays while the document in front is in it.
    var browsedFolder: URL?
    /// The file that one click opened, and that the next click closes again.
    weak var peekedDocument: MarkdownDocument?
    /// The app may not read `rootURL`.
    private(set) var isBlocked = false

    let outlineView = SidebarTreeView()
    var rootNodes: [SidebarNode] = []
    /// The children of each folder that was opened in the tree, by path.
    var knownContents: [String: [SidebarNode]] = [:]

    private let scrollView = NSScrollView()
    private let modeControl = NSSegmentedControl(labels: ["Files", "Outline"], trackingMode: .selectOne, target: nil, action: nil)
    private let header = NSView()
    private let headerLabel = NSTextField(labelWithString: "")
    private let folderButton = NSButton()
    private let headings = OutlineListView()
    private let hint = SidebarHintView()
    private var watcher: FolderWatcher?
    private var isVisible = false
    private var outlineUpdate: DispatchWorkItem?
    private var scrollObserver: NSObjectProtocol?
    private var entries: [OutlineEntry] = []
    private var isFollowingScroll = false

    private static let modeKey = "SidebarShowsOutline"

    var mode: Mode = .files {
        didSet {
            UserDefaults.standard.set(mode == .outline, forKey: Self.modeKey)
            modeControl.selectedSegment = mode.rawValue
            updateContent()
            outlineNeedsUpdate()
        }
    }

    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        setupUI()
        applyTheme()
        mode = UserDefaults.standard.bool(forKey: Self.modeKey) ? .outline : .files
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(applyTheme), name: .themeDidChange, object: nil)
        center.addObserver(self, selector: #selector(outlineNeedsUpdate), name: .documentContentDidChange, object: nil)
    }

    deinit {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
    }

    private func setupUI() {
        modeControl.target = self
        modeControl.action = #selector(modeChanged)
        modeControl.segmentDistribution = .fillEqually
        modeControl.controlSize = .small
        headerLabel.font = .systemFont(ofSize: 11, weight: .semibold)
        headerLabel.lineBreakMode = .byTruncatingMiddle
        headerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        header.wantsLayer = true
        folderButton.image = NSImage(systemSymbolName: "folder.badge.gearshape", accessibilityDescription: "Choose Folder")
        folderButton.imagePosition = .imageOnly
        folderButton.isBordered = false
        folderButton.setContentHuggingPriority(.required, for: .horizontal)
        folderButton.toolTip = "Open another folder"
        folderButton.target = nil
        folderButton.action = #selector(DocumentWindowController.openFolder(_:))
        hint.button.target = self
        hint.button.action = #selector(hintClicked)
        headings.onChoose = { [weak self] entry, takesFocus in
            guard let self else { return }
            self.delegate?.sidebar(self, didChoose: entry, takesFocus: takesFocus)
        }
        setupTree()
        scrollView.documentView = outlineView
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder

        for subview in [header, modeControl, scrollView, headings, hint] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        for subview in [headerLabel, folderButton] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            header.addSubview(subview)
        }
        // The sidebar is 0 points wide while it is hidden: these give way then.
        let modeEnd = modeControl.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8)
        modeEnd.priority = .defaultHigh
        let labelEnd = headerLabel.trailingAnchor.constraint(equalTo: folderButton.leadingAnchor, constant: -4)
        labelEnd.priority = .defaultHigh
        NSLayoutConstraint.activate([
            modeControl.topAnchor.constraint(equalTo: view.topAnchor, constant: 6),
            modeControl.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 8),
            modeEnd,
            header.topAnchor.constraint(equalTo: modeControl.bottomAnchor, constant: 6),
            header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 24),
            headerLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 10),
            headerLabel.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            labelEnd,
            folderButton.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -8),
            folderButton.centerYAnchor.constraint(equalTo: header.centerYAnchor),
            hint.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            hint.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hint.trailingAnchor.constraint(equalTo: view.trailingAnchor),
        ])
        for list in [scrollView, headings] {
            NSLayoutConstraint.activate([
                list.topAnchor.constraint(equalTo: header.bottomAnchor),
                list.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                list.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                list.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])
        }
    }

    @objc private func modeChanged() { mode = Mode(rawValue: modeControl.selectedSegment) ?? .files }

    @objc private func hintClicked() { delegate?.sidebarWantsAccess(self) }

    func sidebarDidBecomeVisible(_ isVisible: Bool) {
        self.isVisible = isVisible
        watch()
        if isVisible, rootURL != nil { refresh() }
        outlineNeedsUpdate()
    }

    /// Shows the list of the mode, or a hint when it is empty.
    private func updateContent() {
        let showsFiles = mode == .files
        let folder = rootURL?.lastPathComponent ?? ""
        headerLabel.stringValue = showsFiles ? folder : view.window?.title ?? ""
        folderButton.isHidden = !showsFiles
        if showsFiles {
            hint.isHidden = !rootNodes.isEmpty
            if rootURL == nil {
                hint.show("Open a folder to see its files here.", button: "Open Folder…")
            } else if isBlocked {
                hint.show("Editorio needs your permission to show the files in “\(folder)”.", button: "Show Files…")
            } else {
                hint.show("This folder has no files to edit.", button: nil)
            }
        } else {
            hint.isHidden = !entries.isEmpty
            hint.show("Headings and symbols of the document show up here.", button: nil)
        }
        scrollView.isHidden = !showsFiles || !hint.isHidden
        headings.isHidden = showsFiles || !hint.isHidden
    }

    @objc private func applyTheme() {
        let theme = ThemeManager.shared.currentTheme
        view.layer?.backgroundColor = theme.sidebarBackgroundColor.cgColor
        scrollView.backgroundColor = theme.sidebarBackgroundColor
        outlineView.backgroundColor = theme.sidebarBackgroundColor
        let tint = theme.sidebarBackgroundColor.blended(withFraction: 0.06, of: theme.backgroundColor.isDark ? .white : .black) ?? theme.sidebarBackgroundColor
        header.layer?.backgroundColor = tint.cgColor
        headerLabel.textColor = theme.textColor
        folderButton.contentTintColor = theme.textColor.withAlphaComponent(0.7)
        hint.label.textColor = theme.textColor.withAlphaComponent(0.75)
        headings.applyTheme(theme)
        // The names in the tree take their colour from the theme too.
        outlineView.reloadData(forRowIndexes: IndexSet(0..<outlineView.numberOfRows), columnIndexes: [0])
    }

    // MARK: - Folder

    /// Shows another folder. `file` is selected in it.
    func setRoot(_ url: URL?, revealing file: URL? = nil) {
        rootURL = url
        knownContents.removeAll()
        isBlocked = false
        rootNodes = url.map { folder in
            do { return try SidebarNode.contents(of: folder) } catch {
                isBlocked = true
                return []
            }
        } ?? []
        outlineView.reloadData()
        updateContent()
        watch()
        if let file { revealFile(at: file) }
    }

    /// Reads the folder and the opened folders in it again. What is open, selected and scrolled to stays so.
    func refresh() {
        guard let rootURL else { return }
        let open = (0..<outlineView.numberOfRows).compactMap { outlineView.item(atRow: $0) as? SidebarNode }.filter(outlineView.isItemExpanded)
        let selected = outlineView.item(atRow: outlineView.selectedRow) as? SidebarNode
        let place = scrollView.contentView.bounds.origin
        setRoot(rootURL)
        for node in open { outlineView.expandItem(node) }
        if let selected, case let row = outlineView.row(forItem: selected), row >= 0 { outlineView.selectRowIndexes([row], byExtendingSelection: false) }
        scrollView.contentView.scroll(to: place)  // SCROLL-KERNEL-EXEMPT: the file tree, not an editor
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    private func watch() {
        guard isVisible, !isBlocked, let rootURL else {
            watcher = nil
            return
        }
        watcher = FolderWatcher(rootURL) { [weak self] changed in
            guard let self, !self.outlineView.isRenaming else { return }
            let shown = Set([rootURL.standardizedFileURL.path] + self.knownContents.keys)
            let paths = changed.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
            if changed.isEmpty || paths.contains(where: shown.contains) { self.refresh() }
        }
    }

    // MARK: - Outline

    /// Reads the outline again, a moment after the last change.
    @objc func outlineNeedsUpdate() {
        outlineUpdate?.cancel()
        guard isVisible, mode == .outline else { return }
        let update = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.delegate?.sidebarOutline(self) { [weak self] entries in
                guard let self else { return }
                self.entries = entries
                self.headings.show(entries)
                self.updateContent()
                self.followScroll()
            }
        }
        outlineUpdate = update
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: update)
    }

    /// Marks the section that the person reads, now and after each scroll.
    private func followScroll() {
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        guard let clip = delegate?.sidebarOutlineScrollView(self)?.contentView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { [weak self] _ in
            guard let self, !self.isFollowingScroll, self.isVisible, self.mode == .outline else { return }
            self.isFollowingScroll = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                self.isFollowingScroll = false
                self.markCurrent()
            }
        }
        markCurrent()
    }

    private func markCurrent() {
        headings.mark(delegate?.sidebarOutlineIndex(self, in: entries))
    }
}
