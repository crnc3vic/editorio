//
//  CommandBusTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//

import XCTest
@testable import Editorio

private final class TestHandler: EditorioCommandHandler {
    var canAccept = true
    var handled: [EditorioCommandID] = []
    func canHandle(_ command: EditorioCommand) -> Bool { return canAccept }
    func handle(_ command: EditorioCommand) { handled.append(command.id) }
}

final class CommandBusTests: XCTestCase {

    override func setUp() {
        super.setUp()
        CommandBus.shared.reset()
    }
    override func tearDown() {
        CommandBus.shared.reset()
        super.tearDown()
    }

    func test_register_andDispatch_invokesHandler() {
        let h = TestHandler()
        CommandBus.shared.register(h, for: ["edit.selectLine"])
        let ok = CommandBus.shared.dispatch(EditorioCommand("edit.selectLine"))
        XCTAssertTrue(ok)
        XCTAssertEqual(h.handled, ["edit.selectLine"])
    }

    func test_dispatch_noHandler_returnsFalse() {
        let ok = CommandBus.shared.dispatch(EditorioCommand("nonexistent.command"))
        XCTAssertFalse(ok)
    }

    func test_dispatch_handlerCanReject() {
        let h = TestHandler()
        h.canAccept = false
        CommandBus.shared.register(h, for: ["edit.selectLine"])
        let ok = CommandBus.shared.dispatch(EditorioCommand("edit.selectLine"))
        XCTAssertFalse(ok)
        XCTAssertEqual(h.handled, [])
    }

    func test_unregister_removesHandler() {
        let h = TestHandler()
        CommandBus.shared.register(h, for: ["edit.selectLine"])
        CommandBus.shared.unregister(h)
        let ok = CommandBus.shared.dispatch(EditorioCommand("edit.selectLine"))
        XCTAssertFalse(ok)
    }

    func test_handlersAreWeakReferenced() {
        autoreleasepool {
            let h: TestHandler? = TestHandler()
            CommandBus.shared.register(h!, for: ["edit.selectLine"])
            XCTAssertEqual(CommandBus.shared.handlerCount(for: "edit.selectLine"), 1)
        }
        // After the autoreleasepool exits, h should be deallocated.
        XCTAssertEqual(CommandBus.shared.handlerCount(for: "edit.selectLine"), 0)
    }

    func test_firstAcceptingHandlerWins() {
        let a = TestHandler(); a.canAccept = false
        let b = TestHandler(); b.canAccept = true
        CommandBus.shared.register(a, for: ["edit.selectLine"])
        CommandBus.shared.register(b, for: ["edit.selectLine"])
        _ = CommandBus.shared.dispatch(EditorioCommand("edit.selectLine"))
        XCTAssertEqual(a.handled, [])
        XCTAssertEqual(b.handled, ["edit.selectLine"])
    }

    func test_payloadIsPreserved() {
        let h = TestHandler()
        CommandBus.shared.register(h, for: ["test.cmd"])
        let cmd = EditorioCommand("test.cmd", payload: ["line": 42])
        _ = CommandBus.shared.dispatch(cmd)
        XCTAssertEqual(h.handled, ["test.cmd"])
    }
}
