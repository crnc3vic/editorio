//
//  FuzzyPalettePanel.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Reusable modal panel for command palette / quick open. Spec §11.
//

import Cocoa

/// Finds the rows for a text by itself, for lists that are too long to be ready beforehand.
protocol PaletteSource: AnyObject {
    /// Called on the main thread for each change of the text. `deliver` takes the rows and the title of the palette;
    /// it can be called more than once, on the main thread. Rows for an older text are ignored.
    func paletteResults(for query: String, deliver: @escaping ([PaletteItem], String) -> Void)
    func paletteDidClose()
}

/// Generic palette: title field + filtered list. Reused for `Cmd+P` (quick open)
/// and `Cmd+Shift+P` (command palette).
final class FuzzyPalettePanel: NSPanel, NSTextFieldDelegate, NSTableViewDelegate, NSTableViewDataSource {

    private let titleLabel = NSTextField(labelWithString: "")
    private let searchField = NSTextField()
    private let scrollView = NSScrollView()
    private let tableView = NSTableView()

    private var allItems: [PaletteItem] = []
    private var source: PaletteSource?
    /// Goes up with each change of the text.
    private var generation = 0
    /// Called once when the panel closes without a choice.
    private var onCancel: (() -> Void)?
    private var filtered: [(item: PaletteItem, match: FuzzyMatch)] = []

    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 360),
            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.title = "Palette"
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isFloatingPanel = true
        self.hidesOnDeactivate = true
        self.isReleasedWhenClosed = false
        self.center()
        setupUI()
    }

    private func setupUI() {
        guard let content = self.contentView else { return }

        titleLabel.font = .systemFont(ofSize: 11, weight: .medium)
        titleLabel.textColor = .secondaryLabelColor
        titleLabel.translatesAutoresizingMaskIntoConstraints = false

        searchField.translatesAutoresizingMaskIntoConstraints = false
        searchField.delegate = self
        searchField.font = .systemFont(ofSize: 16)
        searchField.bezelStyle = .roundedBezel

        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .noBorder

        tableView.headerView = nil
        tableView.delegate = self
        tableView.dataSource = self
        tableView.target = self
        tableView.action = #selector(rowClicked(_:))
        tableView.intercellSpacing = NSSize(width: 0, height: 0)
        // **2026-05-21 fix:** previous row height was 32 pt, but the
        // two-line cell needs ~44 pt (4 pt padding + 18 pt title +
        // 2 pt spacing + 16 pt subtitle + 4 pt padding) to actually
        // render the path under the title. With 32 pt the
        // `subtitleField`'s `bottomAnchor.lessThanOrEqualTo` clamp
        // collapsed it to ~10 pt and the path text was clipped to a
        // single descender-less stripe — exactly the "path is cut
        // off" behaviour the user reported in Quick Open.
        tableView.rowHeight = 44
        tableView.usesAutomaticRowHeights = false
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("title"))
        column.resizingMask = .autoresizingMask
        tableView.addTableColumn(column)
        scrollView.documentView = tableView

        content.addSubview(titleLabel)
        content.addSubview(searchField)
        content.addSubview(scrollView)

        NSLayoutConstraint.activate([
            titleLabel.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 14),
            titleLabel.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -14),
            titleLabel.topAnchor.constraint(equalTo: content.topAnchor, constant: 8),

            searchField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            searchField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            searchField.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            searchField.heightAnchor.constraint(equalToConstant: 28),

            scrollView.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 0),
            scrollView.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: 0),
            scrollView.topAnchor.constraint(equalTo: searchField.bottomAnchor, constant: 8),
            scrollView.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: 0),
        ])
    }

    /// Configure and show the panel.
    func show(title: String, placeholder: String, items: [PaletteItem], over window: NSWindow?,
              text: String = "", source: PaletteSource? = nil, onCancel: (() -> Void)? = nil) {
        guard !isVisible else { return }
        self.onCancel = onCancel
        self.source = source
        self.titleLabel.stringValue = title
        self.searchField.placeholderString = placeholder
        self.searchField.stringValue = text
        self.allItems = items
        applyFilter(text)

        if let window = window {
            window.beginSheet(self) { _ in }
        } else {
            self.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.async { [weak self] in
            self?.makeFirstResponder(self?.searchField)
            if !(self?.filtered.isEmpty ?? true) {
                self?.tableView.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            }
        }
    }

    private func applyFilter(_ query: String) {
        generation += 1
        guard let source else { return showRows(FuzzyMatcher.search(query, in: allItems) { $0.title }) }
        let generation = self.generation
        var hasRows = false
        source.paletteResults(for: query) { [weak self] items, title in
            guard let self, generation == self.generation else { return }
            // More rows for the same text: the chosen one stays chosen.
            let chosen = hasRows ? self.tableView.selectedRow : 0
            hasRows = true
            self.titleLabel.stringValue = title
            self.showRows(items.map { ($0, FuzzyMatch(score: 0, matchedIndices: [])) }, selecting: max(0, chosen))
        }
    }

    private func showRows(_ rows: [(item: PaletteItem, match: FuzzyMatch)], selecting row: Int = 0) {
        filtered = rows
        tableView.reloadData()
        guard !rows.isEmpty else { return }
        tableView.selectRowIndexes(IndexSet(integer: min(row, rows.count - 1)), byExtendingSelection: false)
    }

    private func dismiss() {
        onCancel?()
        onCancel = nil
        generation += 1
        source?.paletteDidClose()
        source = nil
        if let parent = sheetParent {
            parent.endSheet(self)
        } else {
            self.orderOut(nil)
        }
    }

    private func activateSelectedRow() {
        let index = tableView.selectedRow
        guard isVisible, index >= 0, index < filtered.count else { return }
        let item = filtered[index].item
        onCancel = nil
        dismiss()
        DispatchQueue.main.async {
            item.action?()
        }
    }

    @objc private func rowClicked(_ sender: Any?) {
        if tableView.clickedRow >= 0 { activateSelectedRow() }
    }

    override func cancelOperation(_ sender: Any?) {
        dismiss()
    }

    // MARK: - NSTextFieldDelegate

    func controlTextDidChange(_ obj: Notification) {
        applyFilter(searchField.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            activateSelectedRow()
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            dismiss()
            return true
        case #selector(NSResponder.moveDown(_:)):
            let next = min(tableView.selectedRow + 1, filtered.count - 1)
            if next >= 0 {
                tableView.selectRowIndexes(IndexSet(integer: next), byExtendingSelection: false)
                tableView.scrollRowToVisible(next)
            }
            return true
        case #selector(NSResponder.moveUp(_:)):
            let prev = max(tableView.selectedRow - 1, 0)
            tableView.selectRowIndexes(IndexSet(integer: prev), byExtendingSelection: false)
            tableView.scrollRowToVisible(prev)
            return true
        default:
            return false
        }
    }

    // MARK: - NSTableView Data Source / Delegate

    func numberOfRows(in tableView: NSTableView) -> Int {
        return filtered.count
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let identifier = NSUserInterfaceItemIdentifier("PaletteCell")
        let cell = tableView.makeView(withIdentifier: identifier, owner: nil) as? PaletteCellView ?? PaletteCellView()
        cell.identifier = identifier
        guard row < filtered.count else { return cell }
        let item = filtered[row].item
        cell.titleField.attributedStringValue = item.styledTitle(font: cell.titleField.font ?? .systemFont(ofSize: 13))
        cell.subtitleField.stringValue = item.subtitle ?? ""
        cell.subtitleField.isHidden = (item.subtitle ?? "").isEmpty
        return cell
    }
}

private extension PaletteItem {
    func styledTitle(font: NSFont) -> NSAttributedString {
        let styled = NSMutableAttributedString(string: title, attributes: [.font: font])
        if let highlight, NSMaxRange(highlight) <= styled.length {
            styled.addAttribute(.font, value: NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask), range: highlight)
            styled.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: highlight)
        }
        return styled
    }
}

/// Two-line cell view for palette rows.
private final class PaletteCellView: NSTableCellView {
    let titleField = NSTextField(labelWithString: "")
    let subtitleField = NSTextField(labelWithString: "")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setup()
    }
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    private func setup() {
        titleField.font = .systemFont(ofSize: 13)
        titleField.translatesAutoresizingMaskIntoConstraints = false
        titleField.lineBreakMode = .byTruncatingMiddle
        titleField.maximumNumberOfLines = 1
        subtitleField.font = .systemFont(ofSize: 11)
        subtitleField.textColor = .secondaryLabelColor
        subtitleField.translatesAutoresizingMaskIntoConstraints = false
        // The path field is the line that was being clipped; force
        // single-line truncate-middle so a long
        // `~/Documents/long/sub/path/file.md` keeps both endpoints
        // visible. `lineBreakMode = .byTruncatingMiddle` is the
        // standard convention for path display in macOS apps.
        subtitleField.lineBreakMode = .byTruncatingMiddle
        subtitleField.maximumNumberOfLines = 1
        addSubview(titleField)
        addSubview(subtitleField)
        NSLayoutConstraint.activate([
            titleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            titleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            titleField.topAnchor.constraint(equalTo: topAnchor, constant: 4),
            subtitleField.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            subtitleField.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            // 2 pt gap between the bold title and the secondary
            // path line — visually distinct without wasting
            // vertical space.
            subtitleField.topAnchor.constraint(equalTo: titleField.bottomAnchor, constant: 2),
            subtitleField.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -4),
        ])
    }
}
