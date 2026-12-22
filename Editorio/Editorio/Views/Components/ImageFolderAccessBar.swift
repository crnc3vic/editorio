//
//  ImageFolderAccessBar.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Board #68. The sandbox grants the opened .md file, not its folder, so
//  `![…](./diagram.png)` beside it cannot be read. `NSIsRelatedItemType`
//  only covers same-basename files, so the fix is a one-time folder grant:
//  this bar appears at the top of the preview when a render reports blocked
//  images (`.inlineImagesFolderBlocked`) for the visible document's folder,
//  and "Allow…" opens an NSOpenPanel preset to that folder. The grant is
//  stored with the app-scope bookmark the app already keeps for folders
//  (`SecurityScopedBookmarkManager`), so it survives relaunch; no
//  entitlement change.
//

import Cocoa

final class ImageFolderAccessBar: NSView {
    /// Folders with blocked images this session, and folders the user dismissed.
    private static var blockedFolders = Set<String>()
    private static var dismissedFolders = Set<String>()

    private var folder: String?
    static let height: CGFloat = 32

    /// Pins a hidden bar to the top of `container` (the preview's root view).
    @discardableResult
    static func install(in container: NSView) -> ImageFolderAccessBar {
        let bar = ImageFolderAccessBar()
        bar.isHidden = true
        bar.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(bar)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: container.topAnchor),
            bar.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            bar.heightAnchor.constraint(equalToConstant: height)
        ])
        return bar
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        build()
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(foldersBlocked(_:)), name: .inlineImagesFolderBlocked, object: nil)
        center.addObserver(self, selector: #selector(documentChanged(_:)), name: .documentContentDidChange, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit { NotificationCenter.default.removeObserver(self) }

    override var wantsUpdateLayer: Bool { true }
    override func updateLayer() { layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor }

    private static func path(_ path: String, isInside root: String) -> Bool {
        path == root || path.hasPrefix(root.hasSuffix("/") ? root : root + "/")
    }

    private func build() {
        wantsLayer = true
        setAccessibilityIdentifier("imageFolderAccessBar")
        let label = NSTextField(labelWithString: "Images in this folder need permission to display.")
        label.font = .systemFont(ofSize: 12)
        label.lineBreakMode = .byTruncatingTail
        let allow = NSButton(title: "Allow…", target: self, action: #selector(allow))
        allow.controlSize = .small
        allow.bezelStyle = .rounded
        allow.setAccessibilityIdentifier("imageFolderAccessAllow")
        let close = NSButton(title: "✕", target: self, action: #selector(dismiss))
        close.isBordered = false
        close.setAccessibilityLabel("Dismiss")
        let separator = NSBox()
        separator.boxType = .separator
        let row = NSStackView(views: [label, allow, close])
        row.spacing = 10
        for view in [row, separator] as [NSView] { view.translatesAutoresizingMaskIntoConstraints = false; addSubview(view) }
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            row.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -12),
            row.centerYAnchor.constraint(equalTo: centerYAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    /// The document shown in this bar's window (the visible workspace tab).
    private var visibleDocument: MarkdownDocument? {
        guard let wc = window?.windowController as? DocumentWindowController else { return nil }
        return wc.workspace.activeDocument ?? (wc.document as? MarkdownDocument)
    }

    @objc private func foldersBlocked(_ note: Notification) {
        guard let folder = note.userInfo?["folder"] as? String else { return }
        Self.blockedFolders.insert(folder)
        refresh()
    }

    /// Only the visible document matters (this fires on every render of every document).
    @objc private func documentChanged(_ note: Notification) {
        if let visible = visibleDocument, note.object as AnyObject? === visible { refresh() }
    }

    @objc private func refresh() {
        let current = visibleDocument?.imageBaseURL?.standardizedFileURL.path
        folder = current.flatMap { Self.blockedFolders.contains($0) && !Self.dismissedFolders.contains($0) ? $0 : nil }
        isHidden = folder == nil
        // The EditorTextView preview is added to the same container later; stay above it.
        if !isHidden, let container = superview, container.subviews.last !== self {
            container.sortSubviews({ a, b, _ in
                a is ImageFolderAccessBar ? .orderedDescending : (b is ImageFolderAccessBar ? .orderedAscending : .orderedSame)
            }, context: nil)
        }
        (superview?.nextResponder as? PreviewViewController)?.updateMargins()
    }

    @objc private func dismiss() {
        if let folder { Self.dismissedFolders.insert(folder) }
        refresh()
    }

    @objc private func allow() {
        guard let folder, let window else { return }
        Self.requestAccess(to: folder, from: window, visible: visibleDocument) { [weak self] _ in self?.refresh() }
    }

    /// The folder of `document`'s images when this session saw them blocked
    /// (Export and Print ask for it first, else the images are left out).
    static func blockedFolder(for document: MarkdownDocument) -> String? {
        guard let path = document.imageBaseURL?.standardizedFileURL.path else { return nil }
        return blockedFolders.contains(path) ? path : nil
    }

    /// The one-time folder grant: an open panel preset to `folder`. On a grant
    /// the documents there re-render; `done(true)` follows.
    static func requestAccess(to folder: String, from window: NSWindow, visible: MarkdownDocument?, message: String? = nil,
                              done: @escaping (Bool) -> Void) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true)
        panel.prompt = "Allow"
        panel.message = message ?? "To show the images in this document, choose the folder “\((folder as NSString).lastPathComponent)” and click Allow."
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let granted = panel.url else { return done(false) }
            let root = granted.standardizedFileURL.path
            SecurityScopedBookmarkManager.shared.storeBookmark(for: granted)
            blockedFolders = blockedFolders.filter { !path($0, isInside: root) }
            var docs = NSDocumentController.shared.documents.compactMap { $0 as? MarkdownDocument }
            if let visible, !docs.contains(where: { $0 === visible }) { docs.append(visible) }
            for doc in docs where doc.imageBaseURL.map({ path($0.standardizedFileURL.path, isInside: root) }) == true {
                doc.rerender()
            }
            done(true)
        }
    }
}
