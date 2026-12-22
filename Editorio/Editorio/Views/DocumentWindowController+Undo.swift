//
//  DocumentWindowController+Undo.swift
//  Editorio
//

import Cocoa

extension DocumentWindowController {
    /// ⌘Z works while the preview has the focus: a ticked task or a plugin's edit is undone in the active document.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { activeMarkdownDocument?.undoManager }
}
