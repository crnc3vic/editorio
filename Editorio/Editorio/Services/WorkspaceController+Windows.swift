//
//  WorkspaceController+Windows.swift
//  Editorio
//
//  Closing several tabs of a window, and moving a tab to a window of its own.
//

import AppKit

extension WorkspaceController {
    /// Closes `closing` one after another. An edited document comes to the front
    /// and asks about its changes; Cancel stops the rest. `done` gets true when
    /// all are closed.
    func close(_ closing: [MarkdownDocument], done: @escaping (Bool) -> Void = { _ in }) {
        guard let document = closing.first else { return done(true) }
        let rest = Array(closing.dropFirst())
        guard let index = index(of: document) else { return close(rest, done: done) }
        if document.isDocumentEdited { activate(at: index) }
        CloseQuestion.ask(document) { [self] confirmed in
            guard confirmed else { return done(false) }
            if let index = self.index(of: document) { close(at: index) }
            transferWindowControllers(from: document)
            document.close()
            close(rest, done: done)
        }
    }

    /// Moves `document` out of this window into a new one of the same size, with
    /// its title bar at `point` (screen coordinates).
    func moveToNewWindow(_ document: MarkdownDocument, at point: NSPoint) {
        guard documents.count > 1, let index = index(of: document) else { return }
        let size = hostWindow?.frame.size
        close(at: index)
        transferWindowControllers(from: document)
        // The undo steps work on the editor of this window, which now holds another document.
        document.undoManager?.removeAllActions()
        document.suppressWindowCreation = false
        document.makeWindowControllers()
        guard let window = document.windowControllers.first?.window else { return }
        if let size { window.setFrame(NSRect(origin: window.frame.origin, size: size), display: false) }
        window.setFrameTopLeftPoint(NSPoint(x: point.x - 100, y: point.y + 14))
        window.setFrame(window.constrainFrameRect(window.frame, to: window.screen ?? NSScreen.main), display: false)
        document.showWindows()
        window.makeKeyAndOrderFront(nil)
    }
}

extension MarkdownDocument {
    /// AppKit asks only the document it bound to the window. The other tabs of
    /// that window hold documents too, so each edited one is asked first.
    override func shouldCloseWindowController(_ windowController: NSWindowController, delegate: Any?,
                                              shouldClose shouldCloseSelector: Selector?,
                                              contextInfo: UnsafeMutableRawPointer?) {
        let workspace = (windowController as? DocumentWindowController)?.workspace
        let others = workspace?.documents.filter { $0 !== self && $0.isDocumentEdited } ?? []
        guard let workspace, !others.isEmpty else {
            super.shouldCloseWindowController(windowController, delegate: delegate,
                                              shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            return
        }
        workspace.close(others) { closed in
            if closed {
                super.shouldCloseWindowController(windowController, delegate: delegate,
                                                  shouldClose: shouldCloseSelector, contextInfo: contextInfo)
            } else {
                CloseQuestion.answer(false, for: self, to: delegate, selector: shouldCloseSelector, contextInfo: contextInfo)
            }
        }
    }
}

/// `NSDocument.canClose` with a closure for its delegate and selector.
final class CloseQuestion: NSObject {
    private let answered: (Bool) -> Void

    private init(_ answered: @escaping (Bool) -> Void) { self.answered = answered }

    static func ask(_ document: NSDocument, answered: @escaping (Bool) -> Void) {
        let question = CloseQuestion(answered)
        document.canClose(withDelegate: question, shouldClose: #selector(document(_:shouldClose:contextInfo:)),
                          contextInfo: Unmanaged.passRetained(question).toOpaque())
    }

    @objc private func document(_ document: NSDocument, shouldClose: Bool, contextInfo: UnsafeMutableRawPointer?) {
        contextInfo.map { Unmanaged<CloseQuestion>.fromOpaque($0).release() }
        answered(shouldClose)
    }

    /// Calls a `document:shouldClose:contextInfo:` selector.
    static func answer(_ shouldClose: Bool, for document: NSDocument, to delegate: Any?,
                       selector: Selector?, contextInfo: UnsafeMutableRawPointer?) {
        guard let delegate = delegate as? NSObject, let selector, let method = delegate.method(for: selector) else { return }
        typealias Answer = @convention(c) (NSObject, Selector, NSDocument, Bool, UnsafeMutableRawPointer?) -> Void
        unsafeBitCast(method, to: Answer.self)(delegate, selector, document, shouldClose, contextInfo)
    }
}
