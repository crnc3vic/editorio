//
//  PluginModels.swift
//  Editorio
//
//  The values that cross between the plugin engine and the app. Offsets are UTF-16.
//

import EditorioCoreFFI
import Foundation

/// One command that a plugin registered. `index` is its place in the plugin.
struct PluginCommand: Equatable {
    let index: Int
    let title: String
    let shortcut: PluginShortcut?
}

/// What a plugin sees of the open document.
struct PluginSnapshot: Equatable {
    var text: String
    var selections: [NSRange]
    var fileName: String
    var language: String

    var document: PluginDocument {
        PluginDocument(selections: selections.map { [$0.location, $0.length] }, fileName: fileName, language: language)
    }
}

/// What a command left behind: at most one replacement, and the selections after it.
struct PluginResult: Equatable {
    var range: NSRange?
    var replacement = ""
    var selections: [NSRange]

    init(range: NSRange? = nil, replacement: String = "", selections: [NSRange]) {
        self.range = range
        self.replacement = replacement
        self.selections = selections
    }

    /// Nil when the command has not ended.
    init?(_ reply: PluginReply) {
        guard let selections = reply.selections else { return nil }
        self.selections = selections.compactMap { $0.count == 2 ? NSRange(location: $0[0], length: $0[1]) : nil }
        if let edit = reply.edit {
            range = NSRange(location: edit.start, length: edit.length)
            replacement = edit.text
        }
    }
}
