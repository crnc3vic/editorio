//
//  CommandBus.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Unified command/event bus.
//
//  Design:
//  - `EditorioCommand` is the single-source identifier for every action a user
//    can invoke (menu, palette, shortcut, future scripting API).
//  - Handlers register against a command ID. The first registered handler that
//    accepts the command wins (`canHandle` returns true).
//  - Bus dispatches synchronously on the main thread; handlers may schedule
//    async work themselves.
//

import Cocoa

/// A symbolic command identifier (action ID). Same vocabulary as
/// `KeyBindingRegistry`.
typealias EditorioCommandID = EditorioActionID

/// One command invocation with optional context.
struct EditorioCommand {
    let id: EditorioCommandID
    let payload: [String: Any]

    init(_ id: EditorioCommandID, payload: [String: Any] = [:]) {
        self.id = id
        self.payload = payload
    }
}

protocol EditorioCommandHandler: AnyObject {
    /// `true` when this handler can perform `command` in the current state.
    func canHandle(_ command: EditorioCommand) -> Bool
    /// Perform the command. Called only after `canHandle` returned `true`.
    func handle(_ command: EditorioCommand)
}

final class CommandBus {
    static let shared = CommandBus()

    private struct WeakHandler {
        weak var ref: EditorioCommandHandler?
    }
    private var handlers: [EditorioCommandID: [WeakHandler]] = [:]

    /// Register `handler` against one or more command IDs. Returns a token
    /// that must be retained by the caller to keep the registration alive
    /// (the handler is held weakly to avoid retain cycles).
    func register(_ handler: EditorioCommandHandler, for ids: [EditorioCommandID]) {
        for id in ids {
            var bucket = handlers[id] ?? []
            bucket.removeAll(where: { $0.ref == nil })
            bucket.append(WeakHandler(ref: handler))
            handlers[id] = bucket
        }
    }

    /// Unregister all entries for a handler.
    func unregister(_ handler: EditorioCommandHandler) {
        for (id, bucket) in handlers {
            handlers[id] = bucket.filter { $0.ref !== nil && $0.ref !== handler }
        }
    }

    /// Dispatch a command. Returns `true` if some handler accepted + handled it.
    @discardableResult
    func dispatch(_ command: EditorioCommand) -> Bool {
        var bucket = handlers[command.id] ?? []
        bucket.removeAll(where: { $0.ref == nil })
        handlers[command.id] = bucket
        for entry in bucket {
            guard let handler = entry.ref else { continue }
            if handler.canHandle(command) {
                handler.handle(command)
                return true
            }
        }
        return false
    }

    // MARK: - Diagnostics (for tests / palette)

    /// Returns the count of currently-registered handlers (live references) for `id`.
    func handlerCount(for id: EditorioCommandID) -> Int {
        var bucket = handlers[id] ?? []
        bucket.removeAll(where: { $0.ref == nil })
        handlers[id] = bucket
        return bucket.count
    }

    /// Reset all handlers — used in tests.
    func reset() {
        handlers.removeAll()
    }
}
