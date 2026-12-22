//
//  SourceViewController+Replace.swift
//  Editorio
//
//  One edit from outside the keyboard (a Format command, a plugin, a ticked box):
//  it takes the same path as typing, so undo, the line index, autosave and the
//  preview all see it, in both editor tiers and while the preview is in front.
//

import Cocoa

extension SourceViewController {

    /// The text view that holds the active document, loaded with its text. Nil for a read-only document.
    func editableTextView() -> NSTextView? {
        guard let document = activeDocument, !document.isMemoryMappedMode else { return nil }
        let length = (document.markdownContent as NSString).length
        if length > Self.largeFileHighlightThreshold,
           largeFileEditor?.currentDocumentID != ObjectIdentifier(document) {
            // The preview is in front and the large editor was never filled for this document.
            displayContent(document.markdownContent)
        }
        if let editor = largeFileEditor {
            return editor.currentDocumentID == ObjectIdentifier(document) && editor.editorView.isEditable
                ? editor.editorView : nil
        }
        return textView
    }

    /// Replaces `range` as one undo step and selects `selections` afterwards. False when nothing was written.
    @discardableResult
    func replaceAsUser(_ range: NSRange, with replacement: String, selecting selections: [NSRange] = []) -> Bool {
        guard let view = editableTextView(), NSMaxRange(range) <= (view.string as NSString).length else { return false }
        view.breakUndoCoalescing()
        if view === textView {
            guard view.shouldChangeText(in: range, replacementString: replacement) else { return false }
            view.textStorage?.replaceCharacters(in: range, with: replacement)
            view.didChangeText()
        } else {
            view.insertText(replacement, replacementRange: range)
        }
        view.breakUndoCoalescing()
        select(selections)
        return true
    }

    /// The large editor keeps a copy per document; without this it would show the old one again.
    func forgetLoadedText(of document: MarkdownDocument) {
        if largeFileEditor?.currentDocumentID == ObjectIdentifier(document) { largeFileEditor?.currentDocumentID = nil }
    }

    func select(_ selections: [NSRange]) {
        guard let view = editableTextView(), !selections.isEmpty else { return }
        let length = (view.string as NSString).length
        let ranges = selections.map { EditorViewStateStore.clamp($0, toLength: length) }
        view.setSelectedRanges(ranges.map { NSValue(range: $0) }, affinity: .downstream, stillSelecting: false)
        if !self.view.isHidden { view.scrollRangeToVisible(ranges[0]) }
    }
}
