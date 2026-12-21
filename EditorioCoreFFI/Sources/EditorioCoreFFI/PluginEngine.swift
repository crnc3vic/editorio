// EditorioCoreFFI — one running plugin
//
// Each call blocks until the script ends or runs into the time limit, so the app
// calls it from a queue of its own, one call at a time.

import CEditorioCore
import Foundation

public struct PluginDocument: Encodable, Equatable, Sendable {
    /// UTF-16 `[start, length]` pairs.
    public var selections: [[Int]]
    public var fileName: String
    public var language: String

    public init(selections: [[Int]], fileName: String, language: String) {
        self.selections = selections
        self.fileName = fileName
        self.language = language
    }
}

public enum PluginAnswer: Equatable, Sendable {
    case text(String)
    /// Counts from 0.
    case choice(Int)
    case cancel
}

public struct PluginReply: Decodable, Equatable, Sendable {
    public struct Command: Decodable, Equatable, Sendable {
        public let title: String
        public let shortcut: String?
    }

    /// One replacement in the text that the request carried, in UTF-16 units.
    public struct Edit: Decodable, Equatable, Sendable {
        public let start: Int
        public let length: Int
        public let text: String
    }

    public struct Question: Decodable, Equatable, Sendable {
        public enum Kind: String, Decodable, Sendable { case ask, choose }
        public let kind: Kind
        public let title: String
        public let initial: String?
        public let options: [String]?
    }

    public let commands: [Command]
    public let events: [String]
    public let edit: Edit?
    public let selections: [[Int]]?
    public let question: Question?
    /// Goes back with the answer to `question`.
    public let call: UInt64
    public let messages: [String]
    public let status: String?
    public let copy: String?
    public let log: [String]
    public let storage: String?
    public let error: String?
    public let timedOut: Bool
}

public final class PluginEngine {
    public struct StartError: Error {
        public let reply: PluginReply
    }

    private let handle: OpaquePointer

    /// The first reply lists the plugin's commands and events.
    public static func start(script: String, storage: String, timeLimit: TimeInterval) throws -> (PluginEngine, PluginReply) {
        var buffer = EditorioBuffer()
        let handle = bytes(of: script) { script in
            bytes(of: storage) { storage in
                editorio_plugin_open(script.baseAddress, UInt64(script.count),
                                     storage.baseAddress, UInt64(storage.count),
                                     UInt64(max(0.001, timeLimit) * 1000), &buffer)
            }
        }
        let engine = handle.map(PluginEngine.init)
        let reply = try decode(buffer)
        guard let engine else { throw StartError(reply: reply) }
        return (engine, reply)
    }

    private init(handle: OpaquePointer) { self.handle = handle }
    deinit { editorio_plugin_close(handle) }

    public func run(command index: Int, text: String, document: PluginDocument) throws -> PluginReply {
        try call(Request(kind: "command", index: index, document: document), text: text)
    }

    public func send(event name: String, text: String, document: PluginDocument) throws -> PluginReply {
        try call(Request(kind: "event", name: name, document: document), text: text)
    }

    public func answer(_ answer: PluginAnswer, call id: UInt64) throws -> PluginReply {
        try call(Request(kind: "answer", call: id, answer: answer), text: "")
    }

    private struct Request: Encodable {
        let kind: String
        var index: Int?
        var name: String?
        var document: PluginDocument?
        var call: UInt64?
        var answer: PluginAnswer?
    }

    private func call(_ request: Request, text: String) throws -> PluginReply {
        let json = try JSONEncoder().encode(request)
        let buffer = json.withUnsafeBytes { raw in
            let request = raw.bindMemory(to: UInt8.self)
            return Self.bytes(of: text) { text in
                editorio_plugin_call(handle, request.baseAddress, UInt64(request.count), text.baseAddress, UInt64(text.count))
            }
        }
        return try Self.decode(buffer)
    }

    private static func bytes<T>(of text: String, _ work: (UnsafeBufferPointer<UInt8>) -> T) -> T {
        var text = text
        return text.withUTF8(work)
    }

    private static func decode(_ buffer: EditorioBuffer) throws -> PluginReply {
        defer { editorio_buffer_free(buffer) }
        guard let bytes = buffer.bytes else { throw CocoaError(.coderReadCorrupt) }
        let data = Data(bytesNoCopy: bytes, count: Int(buffer.len), deallocator: .none)
        return try JSONDecoder().decode(PluginReply.self, from: data)
    }
}

extension PluginAnswer: Encodable {
    private enum Key: String, CodingKey { case text, choice }

    public func encode(to encoder: Encoder) throws {
        if case .cancel = self {
            var container = encoder.singleValueContainer()
            return try container.encode("cancel")
        }
        var container = encoder.container(keyedBy: Key.self)
        switch self {
        case .text(let text): try container.encode(text, forKey: .text)
        case .choice(let index): try container.encode(index, forKey: .choice)
        case .cancel: break
        }
    }
}
