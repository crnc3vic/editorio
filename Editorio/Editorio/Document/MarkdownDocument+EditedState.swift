//
//  MarkdownDocument+EditedState.swift
//  Editorio
//
//  Tells the rest of the app when a document becomes dirty, clean or saved.
//

import Cocoa

extension Notification.Name {
    /// The text of the posting document reached the disk.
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
        NotificationCenter.default.post(name: .documentDidSave, object: self)
    }
}
