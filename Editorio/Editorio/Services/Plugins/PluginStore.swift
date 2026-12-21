//
//  PluginStore.swift
//  Editorio
//
//  Where plugins live and which ones are on.
//
//  Two places: the app bundle (Editorio's own plugins, on until turned off) and the
//  Plugins folder (everything else, off until the user turns it on). Editorio never
//  downloads a plugin.
//

import Foundation

struct PluginSource: Equatable {
    /// The folder name; `builtin/<name>` for the app's own. A folder name cannot hold a slash,
    /// so a plugin in the Plugins folder can never pass for one of the app's.
    let id: String
    let folder: URL
    let isBuiltIn: Bool

    var scriptURL: URL { folder.appendingPathComponent(PluginManifest.scriptName) }
}

final class PluginStore {
    enum StoreError: LocalizedError {
        case notAPlugin
        case exists(String)
        case badName
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .notAPlugin: return "Choose a folder that holds a plugin.json and a main.lua."
            case .exists(let name): return "A plugin named “\(name)” is already in the Plugins folder."
            case .badName: return "The name needs at least one letter or digit."
            case .tooLarge: return "main.lua is larger than 2 MB."
            }
        }
    }

    static let scriptLimit = 2_000_000
    private static let enabledKey = "enabledPlugins"
    private static let disabledBuiltInKey = "disabledBuiltInPlugins"

    let pluginsFolder: URL
    private let dataFolder: URL
    private let builtInFolder: URL?
    private let defaults: UserDefaults
    private let files = FileManager.default

    init(root: URL, builtInFolder: URL?, defaults: UserDefaults) {
        pluginsFolder = root.appendingPathComponent("Plugins", isDirectory: true)
        dataFolder = root.appendingPathComponent("PluginData", isDirectory: true)
        self.builtInFolder = builtInFolder
        self.defaults = defaults
    }

    static func standard() -> PluginStore {
        let root = EditorioSettings.url.deletingLastPathComponent()
        return PluginStore(root: root, builtInFolder: Bundle.main.url(forResource: "Plugins", withExtension: nil),
                           defaults: .standard)
    }

    // MARK: Finding

    func sources() -> [PluginSource] {
        let own = folders(in: builtInFolder).map {
            PluginSource(id: "builtin/" + $0.lastPathComponent, folder: $0, isBuiltIn: true)
        }
        return own + folders(in: pluginsFolder).map {
            PluginSource(id: $0.lastPathComponent, folder: $0, isBuiltIn: false)
        }
    }

    private func folders(in parent: URL?) -> [URL] {
        guard let parent,
              let entries = try? files.contentsOfDirectory(at: parent, includingPropertiesForKeys: [.isDirectoryKey],
                                                           options: .skipsHiddenFiles) else { return [] }
        return entries.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    func script(of source: PluginSource) throws -> String {
        let size = (try? source.scriptURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size <= Self.scriptLimit else { throw StoreError.tooLarge }
        return try String(contentsOf: source.scriptURL, encoding: .utf8)
    }

    func dataFile(of source: PluginSource) -> URL {
        let owner = dataFolder.appendingPathComponent(source.isBuiltIn ? "BuiltIn" : "User", isDirectory: true)
        return owner.appendingPathComponent(source.folder.lastPathComponent + ".json")
    }

    /// The plugin that owns `file`, when it lies in the Plugins folder.
    func pluginID(owning file: URL) -> String? {
        let base = pluginsFolder.resolvingSymlinksInPath().pathComponents
        let path = file.resolvingSymlinksInPath().pathComponents
        guard path.count > base.count + 1, Array(path.prefix(base.count)) == base else { return nil }
        return path[base.count]
    }

    // MARK: On and off

    func isEnabled(_ source: PluginSource) -> Bool {
        source.isBuiltIn ? !names(Self.disabledBuiltInKey).contains(source.id)
                         : names(Self.enabledKey).contains(source.id)
    }

    func setEnabled(_ enabled: Bool, _ source: PluginSource) {
        let key = source.isBuiltIn ? Self.disabledBuiltInKey : Self.enabledKey
        var set = names(key)
        if enabled == source.isBuiltIn { set.remove(source.id) } else { set.insert(source.id) }
        defaults.set(set.sorted(), forKey: key)
    }

    private func names(_ key: String) -> Set<String> { Set(defaults.stringArray(forKey: key) ?? []) }

    // MARK: Adding and removing

    func createPluginsFolder() throws {
        try files.createDirectory(at: pluginsFolder, withIntermediateDirectories: true)
    }

    /// A new plugin from the template. It stays off until the caller turns it on.
    func create(named name: String) throws -> PluginSource {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = try newFolder(for: title)
        let manifest = PluginManifest(name: title, version: "1.0", description: "What this plugin does", author: nil)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        try encoder.encode(manifest).write(to: folder.appendingPathComponent(PluginManifest.fileName))
        try Self.template.write(to: folder.appendingPathComponent(PluginManifest.scriptName), atomically: true, encoding: .utf8)
        return PluginSource(id: folder.lastPathComponent, folder: folder, isBuiltIn: false)
    }

    /// Copies a plugin folder in. Only `plugin.json` and `main.lua` are taken.
    func install(from folder: URL, named name: String? = nil) throws -> PluginSource {
        guard var manifest = try? PluginManifest.read(from: folder) else { throw StoreError.notAPlugin }
        let candidate = PluginSource(id: "", folder: folder, isBuiltIn: false)
        guard let script = try? self.script(of: candidate) else { throw StoreError.notAPlugin }
        if let name { manifest.name = name }
        let target = try newFolder(for: name ?? folder.lastPathComponent)
        try files.createDirectory(at: target, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(manifest).write(to: target.appendingPathComponent(PluginManifest.fileName))
        try script.write(to: target.appendingPathComponent(PluginManifest.scriptName), atomically: true, encoding: .utf8)
        // A folder that once held a plugin with this name must not hand its "on" to the newcomer.
        let source = PluginSource(id: target.lastPathComponent, folder: target, isBuiltIn: false)
        setEnabled(false, source)
        return source
    }

    func remove(_ source: PluginSource) throws {
        guard !source.isBuiltIn else { return }
        try files.trashItem(at: source.folder, resultingItemURL: nil)
        setEnabled(false, source)
        try? files.removeItem(at: dataFile(of: source))
    }

    private func newFolder(for name: String) throws -> URL {
        let slug = name.lowercased().map { $0.isLetter || $0.isNumber ? $0 : "-" }
        let folderName = String(slug).split(separator: "-").joined(separator: "-")
        guard !folderName.isEmpty else { throw StoreError.badName }
        try createPluginsFolder()
        let url = pluginsFolder.appendingPathComponent(folderName, isDirectory: true)
        guard !files.fileExists(atPath: url.path) else { throw StoreError.exists(folderName) }
        return url
    }

    static let template = """
    -- Save this file and Editorio reloads the plugin at once.
    -- The full guide: Plugins > Plugin Guide.

    editorio.command({
      title = "Say Hello",
      shortcut = "ctrl+alt+h",
      run = function(editor)
        local name = editor:selection().text
        if name == "" then name = "world" end
        editor:replace_selections("Hello, " .. name .. "!")
        editorio.message("Your plugin works.")
      end,
    })

    """
}
