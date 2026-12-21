//
//  PluginRuntime.swift
//  Editorio
//
//  Runs one plugin's engine away from the main thread, one call after the other.
//  The engine itself ends a script that takes too long, so a queue never stays stuck.
//

import EditorioCoreFFI
import Foundation

final class PluginRuntime {
    private let queue: DispatchQueue
    private let dataFile: URL
    private let timeLimit: TimeInterval
    /// Only on `queue`.
    private var engine: PluginEngine?

    init(id: String, dataFile: URL, timeLimit: TimeInterval) {
        queue = DispatchQueue(label: "com.editorio.plugin.\(id)", qos: .userInitiated)
        self.dataFile = dataFile
        self.timeLimit = timeLimit
    }

    typealias Completion = (Result<PluginReply, Error>) -> Void

    /// `completion` runs on the main thread, like every other here.
    func start(script: String, completion: @escaping Completion) {
        perform(completion) { [self] in
            // A missing or damaged file counts as empty.
            let storage = (try? String(contentsOf: dataFile, encoding: .utf8)) ?? ""
            do {
                let (engine, reply) = try PluginEngine.start(script: script, storage: storage, timeLimit: timeLimit)
                self.engine = engine
                return reply
            } catch let failure as PluginEngine.StartError {
                return failure.reply
            }
        }
    }

    func run(command index: Int, on snapshot: PluginSnapshot, completion: @escaping Completion) {
        perform(completion) { [self] in
            try running().run(command: index, text: snapshot.text, document: snapshot.document)
        }
    }

    func send(event name: String, _ snapshot: PluginSnapshot, completion: @escaping Completion) {
        perform(completion) { [self] in
            try running().send(event: name, text: snapshot.text, document: snapshot.document)
        }
    }

    func answer(_ answer: PluginAnswer, call: UInt64, completion: @escaping Completion) {
        perform(completion) { [self] in try running().answer(answer, call: call) }
    }

    /// Ends the engine once the running call is over.
    func close() { queue.async { self.engine = nil } }

    private struct Closed: LocalizedError { var errorDescription: String? { "The plugin is not running." } }

    private func running() throws -> PluginEngine {
        guard let engine else { throw Closed() }
        return engine
    }

    private func perform(_ completion: @escaping Completion, _ work: @escaping () throws -> PluginReply) {
        queue.async { [self] in
            let result = Result { try work() }
            if case .success(let reply) = result, let storage = reply.storage { save(storage) }
            DispatchQueue.main.async { completion(result) }
        }
    }

    private func save(_ storage: String) {
        try? FileManager.default.createDirectory(at: dataFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data(storage.utf8).write(to: dataFile, options: .atomic)
    }
}
