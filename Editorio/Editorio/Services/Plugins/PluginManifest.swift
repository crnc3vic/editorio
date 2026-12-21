//
//  PluginManifest.swift
//  Editorio
//
//  The `plugin.json` beside a plugin's `main.lua`. The plugin's id is its folder
//  name, so two plugins can never claim the same id.
//

import Foundation

struct PluginManifest: Codable, Equatable {
    static let fileName = "plugin.json"
    static let scriptName = "main.lua"

    var name: String
    var version: String?
    var description: String?
    var author: String?

    enum ReadError: LocalizedError, Equatable {
        case missing
        case notJSON(String)
        case noName

        var errorDescription: String? {
            switch self {
            case .missing: return "The folder has no plugin.json."
            case .notJSON(let reason): return "plugin.json is not valid JSON. \(reason)"
            case .noName: return "plugin.json needs a \"name\"."
            }
        }
    }

    static func read(from folder: URL) throws -> PluginManifest {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(fileName)) else {
            throw ReadError.missing
        }
        return try decode(data)
    }

    static func decode(_ data: Data) throws -> PluginManifest {
        let object: Any
        do {
            object = try JSONSerialization.jsonObject(with: data)
        } catch {
            let detail = (error as NSError).userInfo[NSDebugDescriptionErrorKey] as? String
            throw ReadError.notJSON(detail ?? "")
        }
        guard let fields = object as? [String: Any] else { throw ReadError.notJSON("It must be an object.") }
        func text(_ key: String) -> String? {
            (fields[key] as? String).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let name = text("name") else { throw ReadError.noName }
        return PluginManifest(name: name, version: text("version"),
                              description: text("description"), author: text("author"))
    }
}
