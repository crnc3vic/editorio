//
//  PluginStoreTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class PluginStoreTests: PluginTestCase {

    func test_manifest() throws {
        let full = try PluginManifest.decode(Data(#"{"name":" A ","version":"2","description":"","author":"Me","more":1}"#.utf8))
        XCTAssertEqual(full, PluginManifest(name: "A", version: "2", description: nil, author: "Me"))
        for text in ["", "{", "[]", "null", "{}", #"{"name":""}"#, #"{"name":5}"#] {
            XCTAssertThrowsError(try PluginManifest.decode(Data(text.utf8)), text)
        }
    }

    func test_shortcut() {
        XCTAssertEqual(PluginShortcut("ctrl+alt+u"), PluginShortcut(key: "u", modifiers: [.control, .option]))
        XCTAssertEqual(PluginShortcut("Shift + CMD + K"), PluginShortcut(key: "k", modifiers: [.command, .shift]))
        for text in ["", "u", "alt+u", "shift+u", "ctrl", "ctrl+ab", "ctrl+a+b", "+", "ctrl+f5"] {
            XCTAssertNil(PluginShortcut(text), text)
        }
        let menu = NSMenu()
        menu.addItem(withTitle: "Save As", action: nil, keyEquivalent: "S").keyEquivalentModifierMask = .command
        XCTAssertTrue(PluginShortcut("cmd+shift+s")!.isTaken(in: menu), "an upper-case key means Shift")
        XCTAssertFalse(PluginShortcut("cmd+s")!.isTaken(in: menu))
    }

    func test_create_makesAWorkingPluginThatIsOff() throws {
        let source = try store.create(named: "  Mein Plügin! 2 ")
        XCTAssertEqual(source.id, "mein-plügin-2")
        XCTAssertFalse(store.isEnabled(source))
        XCTAssertThrowsError(try store.create(named: "Mein Plügin 2"), "never over an existing one")
        for name in ["", "  ", "../..", "///"] { XCTAssertThrowsError(try store.create(named: name), name) }
        store.setEnabled(true, source)
        start()
        XCTAssertEqual(manager.plugin(source.id)?.commands.map(\.title), ["Say Hello"])
        XCTAssertNotNil(manager.plugin(source.id)?.commands.first?.shortcut)
        host.paper?.text = "Ana"
        host.selections = [NSRange(location: 0, length: 3)]
        manager.run(0, of: source.id)
        wait(for: "the template works") { self.host.paper?.text == "Hello, Ana!" }
        XCTAssertEqual(host.messages, ["Your plugin works."])
    }

    func test_install_takesTwoFilesAndStaysOff() throws {
        let folder = root.appendingPathComponent("Shared")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        XCTAssertThrowsError(try store.install(from: folder), "no plugin.json")
        try Data(#"{"name":"Shared"}"#.utf8).write(to: folder.appendingPathComponent("plugin.json"))
        XCTAssertThrowsError(try store.install(from: folder), "no main.lua")
        try Data("print(1)".utf8).write(to: folder.appendingPathComponent("main.lua"))
        try Data("x".utf8).write(to: folder.appendingPathComponent("other.bin"))
        // A plugin with this id was on once.
        defaults.set(["shared"], forKey: "enabledPlugins")
        let source = try store.install(from: folder)
        XCTAssertFalse(store.isEnabled(source))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: source.folder.path).sorted(), ["main.lua", "plugin.json"])
        XCTAssertThrowsError(try store.install(from: folder), "it exists")
    }

    func test_aScriptThatIsTooLarge_isRefused() throws {
        let source = try add("big", String(repeating: "-", count: PluginStore.scriptLimit + 1))
        XCTAssertThrowsError(try store.script(of: source))
    }

    func test_builtIns_areOnUntilTurnedOff_andCannotBeImitated() throws {
        let builtIn = root.appendingPathComponent("App")
        let folder = builtIn.appendingPathComponent("tool")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"name":"Tool"}"#.utf8).write(to: folder.appendingPathComponent("plugin.json"))
        store = PluginStore(root: root, builtInFolder: builtIn, defaults: defaults)
        try add("tool", "", on: false)
        try add("builtin", "", on: false)
        let sources = store.sources()
        XCTAssertEqual(sources.map(\.id), ["builtin/tool", "builtin", "tool"])
        XCTAssertEqual(sources.map(store.isEnabled), [true, false, false])
        store.setEnabled(false, sources[0])
        XCTAssertEqual(store.sources().map(store.isEnabled), [false, false, false])
        XCTAssertNotEqual(store.dataFile(of: sources[0]), store.dataFile(of: sources[2]))
        try store.remove(sources[0])
        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path), "one of the app's own stays")
    }

    func test_ownerOfAFile() throws {
        let source = try add("p", "")
        XCTAssertEqual(store.pluginID(owning: source.scriptURL), "p")
        XCTAssertNil(store.pluginID(owning: store.pluginsFolder.appendingPathComponent("loose.lua")))
        XCTAssertNil(store.pluginID(owning: root.appendingPathComponent("PluginsX/p/main.lua")))
        XCTAssertNil(store.pluginID(owning: URL(fileURLWithPath: "/main.lua")))
    }
}
