//
//  ContentContainerViewController+StartEditing.swift
//  Editorio
//
//  From reading to writing: the preview hands over to the editor at the same place in the text.
//

import Cocoa

extension ContentContainerViewController {
    /// Shows the editor with the caret at the place that `selection` marks in the preview, and types `event` there.
    ///
    /// The key is typed only when that place was found exactly. Otherwise the caret is near it and nothing is written.
    /// - Returns: whether it was found exactly.
    @discardableResult
    func startEditing(at selection: NSRange, typing event: NSEvent?) -> Bool {
        guard let source = sourceViewController, let preview = previewViewController?.visibleTextView,
              let document = source.activeDocument, document.documentKind.isMarkdown,
              !document.markdownPreviewDisabledForSize, !isAnimatingViewSwitch else { return false }
        let text = document.markdownContent as NSString
        let place = Self.place(of: selection, in: preview.string as NSString, source: text, guess: { offset in
            self.toggleScrollAnchors?.sourceOffset(forPreviewOffset: offset)
                ?? offset * text.length / max(1, (preview.string as NSString).length)
        })
        if !isSplitView {
            startsEditingFromPreview = true
            toggleSourceView()
        }
        guard let editor = source.editableTextView() else { return false }
        editor.window?.makeFirstResponder(editor)
        source.select([place.range])
        if let event, place.isExact { editor.keyDown(with: event) }
        return place.isExact
    }

    /// The range in the source for a selection in the preview. A selection stays one only when both sides hold
    /// the same text: typing over `bold` must not take the `**` around it along.
    static func place(of selection: NSRange, in rendered: NSString, source: NSString,
                      guess: (Int) -> Int) -> (range: NSRange, isExact: Bool) {
        func offset(_ position: Int) -> Int? {
            PreviewSourceLocator.offset(of: position, in: rendered, source: source, guess: guess(position))
        }
        guard let start = offset(selection.location) else {
            let near = min(max(0, guess(selection.location)), source.length)
            return (NSRange(location: source.lineRange(for: NSRange(location: near, length: 0)).location, length: 0), false)
        }
        if selection.length > 0, let end = offset(NSMaxRange(selection)), end > start {
            // The marks of a bold or linked word are between the two places: `**bold**`.
            let between = NSRange(location: start, length: end - start), words = rendered.substring(with: selection)
            let found = source.range(of: words, options: .literal, range: between)
            if found.location != NSNotFound, source.range(of: words, options: [.literal, .backwards], range: between) == found {
                return (found, true)
            }
        }
        return (NSRange(location: start, length: 0), true)
    }

    /// Ticks or clears a task from the preview.
    func toggleTask(_ number: Int, isChecked: Bool) {
        let isTrial = sourceViewController?.activeDocument.map { GuideDocument.isGuide($0) && !$0.isDocumentEdited } ?? false
        guard let source = sourceViewController, let document = source.activeDocument,
              let change = TaskToggle.change(in: document.markdownContent, task: number, isChecked: isChecked),
              document.asClosedUndoStep({ source.replaceAsUser(change.range, with: change.text) }) else {
            NSSound.beep()
            return
        }
        // A box ticked on the welcome page is no work to save.
        if isTrial { document.updateChangeCount(.changeCleared) }
    }
}
