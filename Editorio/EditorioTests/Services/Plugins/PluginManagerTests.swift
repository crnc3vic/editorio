//
//  PluginManagerTests.swift
//  EditorioTests
//
//  Which plugins run, what reaches the document, and what a bad plugin can not do.
//

@testable import Editorio
import XCTest

/// A window that only records.
final class RecordingHost: PluginHost {
    final class Paper { var text = "" }

    var paper: Paper? = Paper()
    var selections = [NSRange(location: 0, length: 0)]
    var pluginRefusal = "Open a document first."
    var messages: [String] = []
    var copied: String?
    var results: [PluginResult] = []
    var answer: String?
    var choice: Int?
    /// Runs while a question is open.
    var duringQuestion: () -> Void = {}

    func pluginDocument() -> (document: AnyObject, snapshot: PluginSnapshot)? {
        guard let paper else { return nil }
        return (paper, PluginSnapshot(text: paper.text, selections: selections, fileName: "a.md", language: "markdown"))
    }

    func apply(_ result: PluginResult, to document: AnyObject, from snapshot: PluginSnapshot) -> Bool {
        guard let paper, document === paper, paper.text == snapshot.text else { return false }
        results.append(result)
        if let range = result.range {
            paper.text = (paper.text as NSString).replacingCharacters(in: range, with: result.replacement)
        }
        selections = result.selections
        return true
    }

    func show(message: String) { messages.append(message) }
    func ask(_ question: String, initial: String, from plugin: String, reply: @escaping (String?) -> Void) {
        duringQuestion()
        reply(answer)
    }
    func choose(_ question: String, options: [String], from plugin: String, reply: @escaping (Int?) -> Void) {
        duringQuestion()
        reply(choice)
    }
    func copy(_ text: String) { copied = text }
}

class PluginTestCase: XCTestCase {
    var root: URL!
    var defaults: UserDefaults!
    var store: PluginStore!
    var manager: PluginManager!
    var host: RecordingHost!
    private var suite = ""

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        suite = "PluginTests." + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)
        store = PluginStore(root: root, builtInFolder: nil, defaults: defaults)
        manager = PluginManager(store: store, timeLimit: 1)
        host = RecordingHost()
        manager.host = host
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        try? FileManager.default.removeItem(at: root)
        manager = nil
    }

    @discardableResult
    func add(_ id: String, _ script: String, on: Bool = true) throws -> PluginSource {
        let folder = store.pluginsFolder.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{\"name\": \"\(id)\"}".utf8).write(to: folder.appendingPathComponent("plugin.json"))
        try Data(script.utf8).write(to: folder.appendingPathComponent("main.lua"))
        let source = PluginSource(id: id, folder: folder, isBuiltIn: false)
        store.setEnabled(on, source)
        return source
    }

    func wait(for what: String, _ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        let end = Date().addingTimeInterval(8)
        while !condition(), Date() < end { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        XCTAssertTrue(condition(), what, file: file, line: line)
    }

    func start(file: StaticString = #filePath, line: UInt = #line) {
        manager.reload()
        wait(for: "every plugin starts", { !self.manager.plugins.contains { $0.state == .loading } }, file: file, line: line)
    }

    /// Lets everything that is queued run.
    func settle() { RunLoop.main.run(until: Date().addingTimeInterval(0.15)) }
}

final class PluginManagerTests: PluginTestCase {

    private let insert = "editorio.command({ title = 'Insert', run = function(e) e:insert('x') end })"

    func test_onlyPluginsThatAreOnRun() throws {
        try add("on", insert)
        try add("off", insert, on: false)
        start()
        XCTAssertEqual(manager.plugin("on")?.state, .on)
        XCTAssertEqual(manager.plugin("off")?.state, .off)
        XCTAssertEqual(manager.plugin("off")?.commands, [])
        manager.run(0, of: "off")
        settle()
        XCTAssertEqual(host.results, [])
    }

    func test_command_editsTheDocument() throws {
        try add("p", insert)
        start()
        host.paper?.text = "a😀b"
        host.selections = [NSRange(location: 3, length: 0)]
        manager.run(0, of: "p")
        wait(for: "the edit") { self.host.paper?.text == "a😀xb" }
        XCTAssertEqual(host.selections, [NSRange(location: 4, length: 0)])
    }

    func test_command_withoutDocument_saysWhy() throws {
        try add("p", insert)
        start()
        host.paper = nil
        manager.run(0, of: "p")
        XCTAssertEqual(host.messages, ["Open a document first."])
    }

    func test_aDocumentThatChangedMeanwhile_isNotTouched() throws {
        try add("p", "editorio.command({ title = 'T', run = function(e) e:set_text(editorio.ask('?')) end })")
        start()
        host.paper?.text = "before"
        host.answer = "plugin"
        host.duringQuestion = { self.host.paper?.text = "typed by the person" }
        manager.run(0, of: "p")
        wait(for: "the refusal") { !self.host.messages.isEmpty }
        XCTAssertEqual(host.paper?.text, "typed by the person")
        XCTAssertTrue(host.messages[0].contains("Nothing was replaced"))
    }

    func test_anotherDocumentInFront_isNotTouched() throws {
        try add("p", "editorio.command({ title = 'T', run = function(e) e:set_text(editorio.ask('?')) end })")
        start()
        host.answer = "plugin"
        let first = host.paper
        host.duringQuestion = { self.host.paper = RecordingHost.Paper() }
        manager.run(0, of: "p")
        wait(for: "the refusal") { !self.host.messages.isEmpty }
        XCTAssertEqual(first?.text, "")
        XCTAssertEqual(host.paper?.text, "")
    }

    func test_questions_reachThePersonAndBack() throws {
        try add("p", """
        editorio.command({ title = 'T', run = function(e)
          local name = editorio.ask('Name?')
          local color = editorio.choose('Color?', { 'red', 'blue' })
          e:insert(tostring(name) .. tostring(color))
          editorio.copy('c') editorio.message('m')
        end })
        """)
        start()
        host.answer = "Ana"
        host.choice = 1
        manager.run(0, of: "p")
        wait(for: "the text") { self.host.paper?.text == "Anablue" }
        XCTAssertEqual(host.copied, "c")
        XCTAssertEqual(host.messages, ["m"])
        host.paper?.text = ""
        host.answer = nil
        host.choice = nil
        manager.run(0, of: "p")
        wait(for: "nil for both") { self.host.paper?.text == "nilnil" }
    }

    func test_reloadWhileAQuestionIsOpen_dropsTheCommand() throws {
        try add("p", "editorio.command({ title = 'T', run = function(e) e:set_text(editorio.ask('?')) end })")
        start()
        host.answer = "late"
        host.duringQuestion = { self.manager.reload() }
        manager.run(0, of: "p")
        settle()
        XCTAssertEqual(host.paper?.text, "")
        XCTAssertEqual(manager.plugin("p")?.state, .on)
    }

    func test_brokenScripts_failAlone() throws {
        try add("bad", "local x = nil + 1")
        try add("good", insert)
        let folder = store.pluginsFolder.appendingPathComponent("nojson")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("{".utf8).write(to: folder.appendingPathComponent("plugin.json"))
        try add("noscript", "")
        try FileManager.default.removeItem(at: store.pluginsFolder.appendingPathComponent("noscript/main.lua"))
        start()
        guard case .failed(let problem) = manager.plugin("bad")?.state else { return XCTFail("bad must fail") }
        XCTAssertTrue(problem.hasPrefix("main.lua:1:"), problem)
        guard case .failed = manager.plugin("nojson")?.state else { return XCTFail("nojson must fail") }
        guard case .failed = manager.plugin("noscript")?.state else { return XCTFail("noscript must fail") }
        XCTAssertEqual(manager.plugin("good")?.state, .on)
    }

    func test_anErrorInACommand_keepsThePluginOn() throws {
        try add("p", "editorio.command({ title = 'T', run = function(e) e:set_text('x') error('stop') end })")
        start()
        host.paper?.text = "keep"
        manager.run(0, of: "p")
        wait(for: "the message") { !self.host.messages.isEmpty }
        XCTAssertEqual(host.messages, ["p: main.lua:1: stop"])
        XCTAssertEqual(host.paper?.text, "keep")
        XCTAssertEqual(manager.plugin("p")?.state, .on)
        XCTAssertEqual(manager.plugin("p")?.log, ["main.lua:1: stop"])
    }

    func test_anEndlessCommand_turnsThePluginOff() throws {
        let source = try add("p", "editorio.status('s') editorio.command({ title = 'T', run = function() while true do end end })")
        start()
        XCTAssertEqual(manager.statusTexts, ["s"])
        manager.run(0, of: "p")
        wait(for: "the plugin is off") { !self.store.isEnabled(source) }
        guard case .failed(let problem) = manager.plugin("p")?.state else { return XCTFail("must fail") }
        XCTAssertTrue(problem.contains("turned it off"))
        XCTAssertEqual(manager.plugin("p")?.commands, [])
        XCTAssertEqual(manager.statusTexts, [])
    }

    func test_events_setTheStatus() throws {
        try add("p", "for _, n in { 'open', 'change', 'save' } do editorio.on(n, function(e) editorio.status(n .. e:text()) end) end")
        host.paper?.text = "1"
        start()
        wait(for: "open runs at the start") { self.manager.statusTexts == ["open1"] }
        host.paper?.text = "2"
        manager.documentDidChange()
        manager.documentDidChange()
        XCTAssertEqual(manager.statusTexts, ["open1"], "waits for a pause")
        wait(for: "change") { self.manager.statusTexts == ["change2"] }
        manager.documentDidSave()
        wait(for: "save") { self.manager.statusTexts == ["save2"] }
        host.paper = nil
        manager.documentDidOpen()
        XCTAssertEqual(manager.statusTexts, [], "no document, no status")
    }

    func test_storage_survivesAReload() throws {
        try add("p", """
        print(editorio.storage.get('n', 0))
        editorio.command({ title = 'T', run = function(e) editorio.storage.set('n', 7) e:insert('.') end })
        """)
        start()
        XCTAssertEqual(manager.plugin("p")?.log, ["0"])
        manager.run(0, of: "p")
        wait(for: "the command") { self.host.paper?.text == "." }
        manager.reload(id: "p")
        wait(for: "the new start") { self.manager.plugin("p")?.log == ["7"] }
    }

    func test_filesThatChangedOutside_reload() throws {
        let source = try add("p", insert)
        start()
        let before = manager.plugin("p")
        manager.reloadIfFilesChanged()
        XCTAssertTrue(manager.plugin("p") === before, "nothing changed, nothing reloads")
        try Data("editorio.command({ title = 'New', run = print })".utf8).write(to: source.scriptURL)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(5)], ofItemAtPath: source.scriptURL.path)
        manager.reloadIfFilesChanged()
        wait(for: "the new command") { self.manager.plugin("p")?.commands.first?.title == "New" }
        try add("second", insert)
        manager.reloadIfFilesChanged()
        wait(for: "a new folder") { self.manager.plugin("second")?.state == .on }
        try FileManager.default.removeItem(at: source.folder)
        manager.reloadIfFilesChanged()
        XCTAssertNil(manager.plugin("p"))
    }

    func test_aWrongShortcut_isExplainedInTheLog() throws {
        try add("p", "editorio.command({ title = 'T', shortcut = 'u', run = print })")
        start()
        XCTAssertNil(manager.plugin("p")?.commands.first?.shortcut)
        XCTAssertEqual(manager.plugin("p")?.log.count, 1)
    }

    func test_menu_listsCommandsAndKeepsTakenShortcuts() throws {
        try add("p", """
        editorio.command({ title = 'Free', shortcut = 'ctrl+alt+cmd+9', run = print })
        editorio.command({ title = 'Twice', shortcut = 'ctrl+alt+cmd+9', run = print })
        """)
        let controller = PluginsMenuController(manager: manager)
        XCTAssertEqual(controller.menu.items.first?.title, "No Plugin Commands")
        start()
        let submenu = try XCTUnwrap(controller.menu.items.first?.submenu)
        XCTAssertEqual(submenu.items.map(\.title), ["Free", "Twice"])
        XCTAssertEqual(submenu.items.map(\.keyEquivalent), ["9", ""])
        for title in ["New Plugin…", "Install Plugin from Folder…", "Manage Plugins…", "Plugin Guide"] {
            XCTAssertNotNil(controller.menu.item(withTitle: title), title)
        }
    }

    func test_menu_movesBetweenMenuBars() {
        let controller = PluginsMenuController(manager: manager)
        let first = NSMenuItem(), second = NSMenuItem()
        controller.attach(to: first)
        controller.attach(to: second)
        XCTAssertNil(first.submenu)
        XCTAssertTrue(second.submenu === controller.menu)
    }
}
