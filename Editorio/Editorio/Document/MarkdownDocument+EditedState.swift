//
//  MarkdownDocument+EditedState.swift
//  Editorio
//
//  Tells the rest of the app when a document becomes dirty, clean or saved.
//

import Cocoa

extension Notification.Name {
    /// The text of the posting document reached the disk, whatever saved it: ⌘S, autosave, or quitting.
    static let documentDidSave = Notification.Name("EditorioDocumentDidSave")
}

extension MarkdownDocument {

    // MARK: - Edited-state notifications

    /// Override to broadcast NSDocument's edited-state transitions
    /// (typing → dirty, save → clean) to observers that care about
    /// the *dot in the tab pill*, not the underlying content. Posts
    /// `.documentEditedStateDidChange` AFTER `super` has applied the
    /// change so observers always see the new `isDocumentEdited`
    /// value. Fixes the "dirty dot doesn't clear on Cmd+S until
    /// focus changes" regression.
    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        CrashRecoveryManager.shared.documentEditedStateDidChange(self)  // N6
        NotificationCenter.default.post(name: .documentEditedStateDidChange, object: self)
    }

    /// Token-based variant. NSDocument's modern save / autosave
    /// pipeline clears the edited flag through this method (the
    /// completion of a save operation calls back with the token it
    /// stashed in `data(ofType:)`). Without overriding here as well,
    /// the simple `updateChangeCount(_:)` override above is bypassed
    /// on the standard Cmd+S path.
    override func updateChangeCount(withToken changeCountToken: Any,
                                    for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        NotificationCenter.default.post(name: .documentEditedStateDidChange, object: self)
    }

    /// ⌘S is over. Only a write that worked makes the text the saved one: after a failed one,
    /// a file that goes away and comes back would replace what the person typed.
    @objc func document(_ document: NSDocument, didSave: Bool, contextInfo: UnsafeMutableRawPointer?) {
        if didSave { AutosaveManager.shared.recordSavedState(self) }
    }

    /// Runs an edit as an undo step of its own that is closed here. AppKit counts a step when it
    /// closes, by default at the next key or click: after the change count was cleared.
    func asClosedUndoStep<Result>(_ edit: () -> Result) -> Result {
        guard let undo = undoManager, undo.groupsByEvent, !undo.isUndoing, !undo.isRedoing else { return edit() }
        if undo.groupingLevel == 1 { undo.endUndoGrouping() }
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        defer {
            undo.endUndoGrouping()
            undo.groupsByEvent = true
        }
        return edit()
    }
}
