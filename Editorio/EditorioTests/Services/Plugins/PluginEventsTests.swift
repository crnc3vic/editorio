//
//  PluginEventsTests.swift
//  EditorioTests
//
//  What the app tells the plugins, from a real document that is saved to a real file.
//

@testable import Editorio
import XCTest

final class PluginEventsTests: DiskTestCase {
    private var manager: PluginManager!
    private var events: PluginEvents!
    private var defaults: UserDefaults!
    private let suite = "PluginEventsTests"

    /// A plugin in its folder, open in a window like any other document.
    private func openPlugin(_ code: String) throws -> MarkdownDocument {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { [suite, defaults] in defaults?.removePersistentDomain(forName: suite) }
        let store = PluginStore(root: folder, builtInFolder: nil, defaults: defaults)
        try FileManager.default.createDirectory(at: store.pluginsFolder.appendingPathComponent("p"), withIntermediateDirectories: true)
        try Data(#"{ "name": "P" }"#.utf8).write(to: store.pluginsFolder.appendingPathComponent("p/plugin.json"))
        let (document, _) = try open(code, name: "Plugins/p/main.lua")
        store.setEnabled(true, try XCTUnwrap(store.sources().first))
        manager = PluginManager(store: store)
        events = PluginEvents(manager: manager, host: WindowPluginHost())
        events.start()
        return document
    }

    private var titles: [String] { manager.plugin("p")?.commands.map(\.title) ?? [] }
    private func code(_ title: String) -> String { "editorio.command({ title = '\(title)', run = print })\n" }

    func test_save_reloadsThePluginThatTheFileBelongsTo() throws {
        let document = try openPlugin(code("One"))
        wait("the plugin runs") { titles == ["One"] }
        type(code("Two"))
        document.save(nil)
        wait("⌘S loads the new code") { titles == ["Two", "One"] }
    }

    func test_everyOtherSave_reloadsItToo() throws {
        let document = try openPlugin(code("One"))
        wait("the plugin runs") { titles == ["One"] }
        type(code("Two"))
        AutosaveManager.shared.autosaveNow(document)
        wait("autosave") { titles == ["Two", "One"] }
        type(code("Three"))
        AutosaveManager.shared.flushAllPendingSaves()
        wait("the save before quitting") { titles == ["Three", "Two", "One"] }
    }
}
