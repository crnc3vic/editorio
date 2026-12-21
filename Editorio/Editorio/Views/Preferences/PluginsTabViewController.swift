//
//  PluginsTabViewController.swift
//  Editorio
//
//  Preferences > Plugins: the list with a switch per plugin, and the details of the
//  selected one.
//

import Cocoa

final class PluginsTabViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    private let manager: PluginManager
    private let tools: PluginsMenuController
    private let table = NSTableView()
    private let detail = PluginDetailView()
    private var selectedID: String?

    init(manager: PluginManager = .shared, tools: PluginsMenuController = .shared) {
        self.manager = manager
        self.tools = tools
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 540))

        let intro = NSTextField(wrappingLabelWithString:
            "Plugins add commands to Editorio. A plugin can read and change the document you run it on. "
            + "It has no network and cannot open other files. Turn on only plugins that you trust.")
        intro.textColor = .secondaryLabelColor
        intro.font = .systemFont(ofSize: 12)

        table.headerView = nil
        table.rowHeight = 52
        table.dataSource = self
        table.delegate = self
        table.style = .inset
        table.addTableColumn(NSTableColumn(identifier: .init("plugin")))
        table.setAccessibilityLabel("Plugins")
        let list = NSScrollView()
        list.documentView = table
        list.hasVerticalScroller = true
        list.borderType = .lineBorder

        detail.onEdit = { [weak self] in self?.withSelection { self?.tools.edit($0.source) } }
        detail.onRemove = { [weak self] in self?.removeSelected() }

        let buttons = NSStackView(views: [
            NSButton(title: "New Plugin…", target: tools, action: #selector(PluginsMenuController.newPlugin(_:))),
            NSButton(title: "Install from Folder…", target: tools, action: #selector(PluginsMenuController.installPlugin(_:))),
            NSButton(title: "Open Plugins Folder", target: tools, action: #selector(PluginsMenuController.openPluginsFolder(_:))),
            NSButton(title: "Plugin Guide", target: tools, action: #selector(PluginsMenuController.openPluginGuide(_:)))
        ])
        for item in [intro, list, detail, buttons] {
            item.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(item)
        }
        let inset: CGFloat = 24
        NSLayoutConstraint.activate([
            intro.topAnchor.constraint(equalTo: view.topAnchor, constant: inset),
            intro.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            intro.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            list.topAnchor.constraint(equalTo: intro.bottomAnchor, constant: 16),
            list.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            list.widthAnchor.constraint(equalToConstant: 360),
            list.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -16),
            detail.topAnchor.constraint(equalTo: list.topAnchor),
            detail.leadingAnchor.constraint(equalTo: list.trailingAnchor, constant: 24),
            detail.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -inset),
            detail.bottomAnchor.constraint(equalTo: list.bottomAnchor),
            buttons.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: inset),
            buttons.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -inset)
        ])
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: .pluginsDidChange, object: manager)
        refresh()
    }

    @objc private func refresh() {
        table.reloadData()
        let row = manager.plugins.firstIndex { $0.id == selectedID } ?? (manager.plugins.isEmpty ? nil : 0)
        if let row { table.selectRowIndexes([row], byExtendingSelection: false) }
        showSelection()
    }

    private func withSelection(_ work: (Plugin) -> Void) {
        if manager.plugins.indices.contains(table.selectedRow) { work(manager.plugins[table.selectedRow]) }
    }

    private func showSelection() {
        let plugin = manager.plugins.indices.contains(table.selectedRow) ? manager.plugins[table.selectedRow] : nil
        selectedID = plugin?.id
        detail.show(plugin)
    }

    private func removeSelected() {
        withSelection { plugin in
            guard let window = view.window else { return }
            let alert = NSAlert()
            alert.messageText = "Move “\(plugin.name)” to the Trash?"
            alert.informativeText = "Its settings are deleted."
            alert.addButton(withTitle: "Move to Trash")
            alert.addButton(withTitle: "Cancel")
            alert.beginSheetModal(for: window) { [manager] response in
                guard response == .alertFirstButtonReturn else { return }
                do { try manager.store.remove(plugin.source) } catch { NSApp.presentError(error) }
                manager.reload()
            }
        }
    }

    @objc private func toggled(_ sender: NSSwitch) {
        let row = table.row(for: sender)
        guard manager.plugins.indices.contains(row) else { return }
        selectedID = manager.plugins[row].id
        manager.setEnabled(sender.state == .on, id: manager.plugins[row].id)
    }

    // MARK: Table

    func numberOfRows(in tableView: NSTableView) -> Int { manager.plugins.count }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let plugin = manager.plugins[row]
        let name = NSTextField(labelWithString: plugin.name)
        name.font = .systemFont(ofSize: 13, weight: .medium)
        let state = NSTextField(labelWithString: Self.describe(plugin))
        state.font = .systemFont(ofSize: 11)
        state.textColor = .secondaryLabelColor
        for label in [name, state] { label.lineBreakMode = .byTruncatingTail }
        let labels = NSStackView(views: [name, state])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let toggle = NSSwitch()
        toggle.controlSize = .small
        toggle.state = manager.store.isEnabled(plugin.source) ? .on : .off
        toggle.isEnabled = plugin.manifest != nil
        toggle.target = self
        toggle.action = #selector(toggled(_:))
        toggle.setAccessibilityLabel("Turn on \(plugin.name)")
        let cell = NSView()
        for item in [labels, toggle] {
            item.translatesAutoresizingMaskIntoConstraints = false
            cell.addSubview(item)
        }
        NSLayoutConstraint.activate([
            labels.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 6),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            labels.trailingAnchor.constraint(lessThanOrEqualTo: toggle.leadingAnchor, constant: -8),
            toggle.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -6),
            toggle.centerYAnchor.constraint(equalTo: cell.centerYAnchor)
        ])
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) { showSelection() }

    static func describe(_ plugin: Plugin) -> String {
        switch plugin.state {
        case .off: return "Off"
        case .loading: return "Starting…"
        case .on: return plugin.commands.count == 1 ? "1 command" : "\(plugin.commands.count) commands"
        case .failed: return "Has a problem"
        }
    }
}

/// The right half of the tab.
final class PluginDetailView: NSView {
    var onEdit: (() -> Void)?
    var onRemove: (() -> Void)?

    private let title = NSTextField(labelWithString: "")
    private let origin = NSTextField(labelWithString: "")
    private let summary = NSTextField(wrappingLabelWithString: "")
    private let problem = NSTextField(wrappingLabelWithString: "")
    private let commands = NSTextField(wrappingLabelWithString: "")
    private let logTitle = NSTextField(labelWithString: "Log")
    private let log = NSTextView()
    private let edit = NSButton(title: "Edit", target: nil, action: nil)
    private let remove = NSButton(title: "Remove…", target: nil, action: nil)

    override init(frame: NSRect) {
        super.init(frame: frame)
        title.font = .systemFont(ofSize: 16, weight: .semibold)
        origin.textColor = .secondaryLabelColor
        origin.font = .systemFont(ofSize: 11)
        problem.textColor = .systemRed
        problem.isSelectable = true
        logTitle.font = .systemFont(ofSize: 11, weight: .medium)
        logTitle.textColor = .secondaryLabelColor
        log.isEditable = false
        log.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        log.isVerticallyResizable = true
        log.autoresizingMask = [.width]
        let logScroll = NSScrollView()
        logScroll.documentView = log
        logScroll.hasVerticalScroller = true
        logScroll.borderType = .lineBorder
        edit.target = self
        edit.action = #selector(editTapped)
        remove.target = self
        remove.action = #selector(removeTapped)

        let buttons = NSStackView(views: [edit, remove])
        let stack = NSStackView(views: [title, origin, summary, problem, commands, buttons, logTitle, logScroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.detachesHiddenViews = true
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            logScroll.widthAnchor.constraint(equalTo: stack.widthAnchor),
            logScroll.heightAnchor.constraint(greaterThanOrEqualToConstant: 80)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func show(_ plugin: Plugin?) {
        isHidden = plugin == nil
        guard let plugin else { return }
        title.stringValue = plugin.name
        let version = plugin.manifest?.version.map { "Version \($0)" }
        let author = plugin.source.isBuiltIn ? "Comes with Editorio" : plugin.manifest?.author.map { "By \($0)" }
        origin.stringValue = [version, author].compactMap { $0 }.joined(separator: " · ")
        origin.isHidden = origin.stringValue.isEmpty
        summary.stringValue = plugin.manifest?.description ?? ""
        summary.isHidden = summary.stringValue.isEmpty
        if case .failed(let text) = plugin.state { problem.stringValue = text } else { problem.stringValue = "" }
        problem.isHidden = problem.stringValue.isEmpty
        commands.stringValue = plugin.commands.isEmpty ? "" : "Commands: " + plugin.commands.map(\.title).joined(separator: ", ")
        commands.isHidden = plugin.commands.isEmpty
        edit.title = plugin.source.isBuiltIn ? "Edit a Copy" : "Edit"
        remove.isHidden = plugin.source.isBuiltIn
        log.string = plugin.log.isEmpty ? "Nothing yet. print(…) writes here." : plugin.log.joined(separator: "\n")
        log.textColor = plugin.log.isEmpty ? .secondaryLabelColor : .labelColor
    }

    @objc private func editTapped() { onEdit?() }
    @objc private func removeTapped() { onRemove?() }
}
