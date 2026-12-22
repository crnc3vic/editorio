//
//  PluginManager.swift
//  Editorio
//
//  Owns the running plugins: finds them, starts the ones that are on, runs their
//  commands and feeds them events. Everything here is main-thread only.
//
//  Two promises. A plugin that is off never runs: `start` is the only place that
//  creates a runtime, and it asks the store first. A command changes only the
//  document it was given: `PluginHost.apply` compares the document and its text
//  with the snapshot before it writes.
//

import EditorioCoreFFI
import Foundation

extension Notification.Name {
    /// The list, a plugin's commands or its state changed.
    static let pluginsDidChange = Notification.Name("EditorioPluginsDidChange")
    /// A plugin's status text changed.
    static let pluginStatusDidChange = Notification.Name("EditorioPluginStatusDidChange")
}

/// The app side of a plugin: the window in front.
protocol PluginHost: AnyObject {
    /// Nil when no document can be handed to a plugin; `reason` says why.
    func pluginDocument() -> (document: AnyObject, snapshot: PluginSnapshot)?
    var pluginRefusal: String { get }
    /// False when the document is no longer the one in `snapshot`; then nothing was written.
    func apply(_ result: PluginResult, to document: AnyObject, from snapshot: PluginSnapshot) -> Bool
    func show(message: String)
    func ask(_ question: String, initial: String, from plugin: String, reply: @escaping (String?) -> Void)
    func choose(_ question: String, options: [String], from plugin: String, reply: @escaping (Int?) -> Void)
    func copy(_ text: String)
}

final class Plugin {
    enum State: Equatable {
        case off
        case loading
        case on
        case failed(String)
    }

    let source: PluginSource
    let manifest: PluginManifest?
    fileprivate(set) var state: State = .off
    fileprivate(set) var commands: [PluginCommand] = []
    fileprivate(set) var status = ""
    fileprivate(set) var log: [String] = []
    fileprivate var events: Set<String> = []
    fileprivate var runtime: PluginRuntime?

    var id: String { source.id }
    var name: String { manifest?.name ?? source.folder.lastPathComponent }

    init(source: PluginSource) {
        self.source = source
        do {
            manifest = try PluginManifest.read(from: source.folder)
        } catch {
            manifest = nil
            state = .failed(error.localizedDescription)
        }
    }

    fileprivate func note(_ line: String) {
        log.append(String(line.prefix(2000)))
        if log.count > 200 { log.removeFirst(log.count - 200) }
    }
}

final class PluginManager {
    static let shared = PluginManager(store: .standard())

    /// Longer texts are not handed to a plugin.
    static let commandTextLimit = 20_000_000
    static let eventTextLimit = 1_000_000

    let store: PluginStore
    weak var host: PluginHost?
    private(set) var plugins: [Plugin] = []
    private let timeLimit: TimeInterval
    private var stamp: [String: Date] = [:]
    private var changeTimer: Timer?

    init(store: PluginStore, timeLimit: TimeInterval = 5) {
        self.store = store
        self.timeLimit = timeLimit
    }

    // MARK: Loading

    func reload() {
        plugins.forEach { $0.runtime?.close() }
        plugins = store.sources().map(Plugin.init)
        stamp = currentStamp()
        plugins.forEach(start)
        changed()
    }

    /// Reloads one plugin after its files changed; its log starts empty.
    func reload(id: String) {
        guard let index = plugins.firstIndex(where: { $0.id == id }) else { return reload() }
        plugins[index].runtime?.close()
        plugins[index] = Plugin(source: plugins[index].source)
        stamp = currentStamp()
        start(plugins[index])
        changed()
    }

    /// Reloads when a plugin file was added, changed or removed outside Editorio.
    func reloadIfFilesChanged() {
        if currentStamp() != stamp { reload() }
    }

    private func currentStamp() -> [String: Date] {
        var result: [String: Date] = [:]
        for source in store.sources() where !source.isBuiltIn {
            for name in [PluginManifest.fileName, PluginManifest.scriptName] {
                let url = URL(fileURLWithPath: source.folder.appendingPathComponent(name).path)  // no cached date
                result[url.path] = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            }
        }
        return result
    }

    private func start(_ plugin: Plugin) {
        guard store.isEnabled(plugin.source), plugin.manifest != nil else { return }
        let script: String
        do {
            script = try store.script(of: plugin.source)
        } catch {
            plugin.state = .failed("main.lua could not be read. \(error.localizedDescription)")
            return
        }
        let runtime = PluginRuntime(id: plugin.id, dataFile: store.dataFile(of: plugin.source), timeLimit: timeLimit)
        plugin.runtime = runtime
        plugin.state = .loading
        runtime.start(script: script) { [weak self, weak plugin] outcome in
            guard let self, let plugin, isCurrent(plugin, runtime) else { return }
            guard let reply = receive(outcome, from: plugin) else {
                // Half a plugin is worse than none: a script that failed gives no commands.
                if plugin.runtime != nil, case .loading = plugin.state { plugin.state = .failed(plugin.log.last ?? "") }
                plugin.runtime = nil
                return changed()
            }
            plugin.commands = reply.commands.enumerated().map {
                PluginCommand(index: $0.offset, title: $0.element.title, shortcut: $0.element.shortcut.flatMap(PluginShortcut.init))
            }
            for command in reply.commands where command.shortcut != nil && PluginShortcut(command.shortcut ?? "") == nil {
                plugin.note("The shortcut “\(command.shortcut ?? "")” is not valid. Write it like \"ctrl+alt+u\".")
            }
            plugin.events = Set(reply.events)
            plugin.state = .on
            changed()
            emit("open", to: [plugin])
        }
    }

    /// A reply that arrives after a reload or a switch-off belongs to nobody.
    private func isCurrent(_ plugin: Plugin, _ runtime: PluginRuntime) -> Bool {
        plugin.runtime === runtime && plugins.contains { $0 === plugin }
    }

    func setEnabled(_ enabled: Bool, id: String) {
        guard let plugin = plugin(id) else { return }
        store.setEnabled(enabled, plugin.source)
        reload(id: id)
    }

    func plugin(_ id: String) -> Plugin? { plugins.first { $0.id == id } }

    // MARK: Commands

    func run(_ command: Int, of pluginID: String) {
        guard let plugin = plugin(pluginID), let runtime = plugin.runtime, let host else { return }
        guard let (document, snapshot) = host.pluginDocument() else {
            return host.show(message: host.pluginRefusal)
        }
        guard snapshot.text.utf16.count <= Self.commandTextLimit else {
            return host.show(message: "This document is too large for plugins.")
        }
        runtime.run(command: command, on: snapshot) { [weak self, weak plugin] outcome in
            guard let self, let plugin, isCurrent(plugin, runtime) else { return }
            proceed(outcome, of: plugin, runtime, document, snapshot)
        }
    }

    /// Asks the plugin's question, or writes its result.
    private func proceed(_ outcome: Result<PluginReply, Error>, of plugin: Plugin, _ runtime: PluginRuntime,
                         _ document: AnyObject, _ snapshot: PluginSnapshot) {
        guard let reply = receive(outcome, from: plugin), let host else { return }
        if let question = reply.question {
            let answer: (PluginAnswer) -> Void = { [weak self, weak plugin] answer in
                guard let self, let plugin, isCurrent(plugin, runtime) else { return }
                runtime.answer(answer, call: reply.call) { [weak self, weak plugin] outcome in
                    guard let self, let plugin, isCurrent(plugin, runtime) else { return }
                    proceed(outcome, of: plugin, runtime, document, snapshot)
                }
            }
            switch question.kind {
            case .ask:
                host.ask(question.title, initial: question.initial ?? "", from: plugin.name) {
                    answer($0.map(PluginAnswer.text) ?? .cancel)
                }
            case .choose:
                host.choose(question.title, options: question.options ?? [], from: plugin.name) {
                    answer($0.map(PluginAnswer.choice) ?? .cancel)
                }
            }
        } else if let result = PluginResult(reply), !host.apply(result, to: document, from: snapshot) {
            host.show(message: "The document changed while \(plugin.name) ran. Nothing was replaced.")
        }
    }

    // MARK: Events

    func documentDidOpen() { emit("open", to: plugins) }
    func documentDidSave() { emit("save", to: plugins) }

    /// Waits for a pause in the typing.
    func documentDidChange() {
        guard plugins.contains(where: { $0.events.contains("change") }) else { return }
        changeTimer?.invalidate()
        changeTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: false) { [weak self] _ in
            guard let self else { return }
            emit("change", to: plugins)
        }
    }

    private func emit(_ event: String, to receivers: [Plugin]) {
        let listeners = receivers.filter { $0.runtime != nil && $0.events.contains(event) }
        guard !listeners.isEmpty else { return }
        guard let snapshot = host?.pluginDocument()?.snapshot, snapshot.text.utf16.count <= Self.eventTextLimit else {
            // A status about another document would be wrong here.
            listeners.forEach { $0.status = "" }
            return NotificationCenter.default.post(name: .pluginStatusDidChange, object: self)
        }
        for plugin in listeners {
            guard let runtime = plugin.runtime else { continue }
            runtime.send(event: event, snapshot) { [weak self, weak plugin] outcome in
                guard let self, let plugin, isCurrent(plugin, runtime) else { return }
                _ = receive(outcome, from: plugin)
            }
        }
    }

    var statusTexts: [String] { plugins.map(\.status).filter { !$0.isEmpty } }

    // MARK: Replies

    /// Shows what the script did besides editing. Nil when it failed.
    private func receive(_ outcome: Result<PluginReply, Error>, from plugin: Plugin) -> PluginReply? {
        let reply: PluginReply
        switch outcome {
        case .success(let value): reply = value
        case .failure(let error):
            report(error.localizedDescription, plugin)
            return nil
        }
        reply.log.forEach(plugin.note)
        if let status = reply.status, status != plugin.status {
            plugin.status = status
            NotificationCenter.default.post(name: .pluginStatusDidChange, object: self)
        }
        if reply.timedOut {
            turnOffAfterTimeout(plugin)
            return nil
        }
        if let error = reply.error {
            report(error, plugin)
            return nil
        }
        reply.messages.forEach { host?.show(message: $0) }
        if let text = reply.copy { host?.copy(text) }
        return reply
    }

    private func turnOffAfterTimeout(_ plugin: Plugin) {
        plugin.runtime?.close()
        plugin.runtime = nil
        plugin.commands = []
        plugin.events = []
        plugin.status = ""
        store.setEnabled(false, plugin.source)
        let problem = "It did not finish within \(Int(max(1, timeLimit))) seconds, so Editorio turned it off."
        plugin.state = .failed(problem)
        report(problem, plugin)
    }

    private func report(_ problem: String, _ plugin: Plugin) {
        plugin.note(problem)
        host?.show(message: "\(plugin.name): \(problem)")
        changed()
    }

    private func changed() {
        NotificationCenter.default.post(name: .pluginsDidChange, object: self)
        NotificationCenter.default.post(name: .pluginStatusDidChange, object: self)
    }
}
