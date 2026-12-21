//
//  SidebarParts.swift
//  Editorio
//
//  The pieces of the sidebar: the tree, its cells, the list of headings and the hint for an empty list.
//

import Cocoa

final class SidebarTreeView: NSOutlineView {
    var onReturn: (() -> Void)?
    var isRenaming = false
    /// The name is for a new file: it opens when the name is there.
    var opensAfterRenaming = false

    override func keyDown(with event: NSEvent) {
        if event.keyCode == 36 || event.keyCode == 76 { onReturn?() } else { super.keyDown(with: event) }
    }

    /// The first click in a window behind others opens the file at once.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Theme colours on the sidebar, white on the blue row that has the focus.
class SidebarTextCellView: NSTableCellView {
    let title = NSTextField(labelWithString: "")
    var color = NSColor.labelColor { didSet { updateColor() } }
    override var backgroundStyle: NSView.BackgroundStyle { didSet { updateColor() } }
    private func updateColor() { title.textColor = backgroundStyle == .emphasized ? .alternateSelectedControlTextColor : color }
}

final class SidebarCellView: SidebarTextCellView {
    let icon = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 12)
        title.lineBreakMode = .byTruncatingTail
        title.cell?.sendsActionOnEndEditing = true
        for view in [icon, title] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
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

    required init?(coder: NSCoder) { nil }
}

/// Text in the middle of an empty list, with a button when there is something to do.
final class SidebarHintView: NSStackView {
    let label = NSTextField(wrappingLabelWithString: "")
    let button = NSButton(title: "", target: nil, action: nil)

    init() {
        super.init(frame: .zero)
        orientation = .vertical
        spacing = 10
        edgeInsets = NSEdgeInsets(top: 0, left: 14, bottom: 0, right: 14)
        label.font = .systemFont(ofSize: 12)
        label.alignment = .center
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        button.bezelStyle = .rounded
        button.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addArrangedSubview(label)
        addArrangedSubview(button)
    }

    required init?(coder: NSCoder) { nil }

    func show(_ text: String, button title: String?) {
        label.stringValue = text
        button.title = title ?? ""
        button.isHidden = title == nil
    }
}

/// The headings of the document. The section on the screen is marked.
final class OutlineListView: NSScrollView, NSTableViewDataSource, NSTableViewDelegate {
    /// `takesFocus` is false while the person goes through the list with the arrow keys.
    var onChoose: ((OutlineEntry, _ takesFocus: Bool) -> Void)?

    private let table = NSTableView()
    private(set) var entries: [OutlineEntry] = []
    private var color = NSColor.labelColor
    private var isMarking = false

    init() {
        super.init(frame: .zero)
        table.headerView = nil
        table.rowHeight = 22
        table.intercellSpacing = .zero
        table.style = .sourceList
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(rowClicked)
        table.setAccessibilityLabel("Outline")
        table.addTableColumn(NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title")))
        documentView = table
        hasVerticalScroller = true
        autohidesScrollers = true
        borderType = .noBorder
    }

    required init?(coder: NSCoder) { nil }

    var markedIndex: Int? { table.selectedRow >= 0 ? table.selectedRow : nil }

    func show(_ entries: [OutlineEntry]) {
        guard entries != self.entries else { return }
        let hasSameTitles = entries.map(\.title) == self.entries.map(\.title) && entries.map(\.level) == self.entries.map(\.level)
        self.entries = entries
        // While a person types, only the places move.
        if !hasSameTitles { table.reloadData() }
    }

    func mark(_ index: Int?) {
        isMarking = true
        defer { isMarking = false }
        guard let index, index < entries.count else { return table.deselectAll(nil) }
        guard index != table.selectedRow else { return }
        table.selectRowIndexes([index], byExtendingSelection: false)
        table.scrollRowToVisible(index)
    }

    func applyTheme(_ theme: Theme) {
        color = theme.textColor
        backgroundColor = theme.sidebarBackgroundColor
        table.backgroundColor = theme.sidebarBackgroundColor
        table.reloadData()
    }

    @objc private func rowClicked() {
        if entries.indices.contains(table.clickedRow) { onChoose?(entries[table.clickedRow], true) }
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isMarking, NSApp.currentEvent?.type == .keyDown, entries.indices.contains(table.selectedRow) else { return }
        onChoose?(entries[table.selectedRow], false)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { entries.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("OutlineCell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? OutlineCellView ?? OutlineCellView()
        cell.identifier = identifier
        cell.show(entries[row], color: color)
        return cell
    }
}

private final class OutlineCellView: SidebarTextCellView {
    private var indent: NSLayoutConstraint!

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.lineBreakMode = .byTruncatingTail
        title.translatesAutoresizingMaskIntoConstraints = false
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        addSubview(title)
        indent = title.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            indent,
            title.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -4),
            title.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) { nil }

    func show(_ entry: OutlineEntry, color: NSColor) {
        title.stringValue = entry.title
        title.font = .systemFont(ofSize: 12, weight: entry.level == 0 ? .semibold : .regular)
        self.color = entry.level == 0 ? color : color.withAlphaComponent(0.8)
        indent.constant = 4 + CGFloat(min(entry.level, 8)) * 12
        toolTip = entry.title
    }
}
