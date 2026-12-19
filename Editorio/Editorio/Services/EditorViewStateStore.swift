//
//  EditorViewStateStore.swift
//  Editorio
//
//  Created on 2026-09-29 for D-080.
//
//  Per-document caret + scroll memory for the shared Source editor.
//
//  There is exactly ONE `NSTextView` / `NSScrollView` for source editing; a tab
//  switch swaps its text storage (`SourceViewController.adoptDocument`). Nothing
//  used to remember where the user was in the tab they left, so the caret was
//  reset and then pushed to end-of-document by the re-highlight, while the
//  viewport stayed wherever the previous tab had scrolled it. Tabs must
//  preserve scroll and caret position. This store is that memory.
//
//  Keyed by `ObjectIdentifier` of a live `MarkdownDocument`; entries MUST be
//  dropped when the document leaves the workspace (`forget`), or a recycled
//  address could hand a new document another document's caret.
//
//  Main thread only, like everything that reads the editor's selection.
//

import Cocoa

struct EditorViewState: Equatable {
    var selectedRange: NSRange
    var scrollOrigin: CGPoint
}

struct RememberedCaret {
    let range: NSRange
    let signature: Int
}

final class EditorViewStateStore {

    static let shared = EditorViewStateStore()

    /// Entries carry a weak reference to their document and are only returned
    /// for THAT object: `ObjectIdentifier` is an address, and a document freed
    /// without `forget` (a test tearing a workspace down) let a new document at
    /// the recycled address inherit its caret (RC 6b28a95 full suite).
    private struct Entry<Value> {
        weak var owner: AnyObject?
        let value: Value
    }

    private var states: [ObjectIdentifier: Entry<EditorViewState>] = [:]
    /// RC-6: carets for the shared large-file editor (a separate view, so a
    /// separate slot). Pruned by the same `forget`.
    private var largeEditorCarets: [ObjectIdentifier: Entry<RememberedCaret>] = [:]

    init() {}

    func save(_ state: EditorViewState, for document: MarkdownDocument) {
        states[ObjectIdentifier(document)] = Entry(owner: document, value: state)
    }

    func state(for document: MarkdownDocument) -> EditorViewState? {
        states[ObjectIdentifier(document)].flatMap { $0.owner === document ? $0.value : nil }
    }

    func forget(_ document: MarkdownDocument) {
        states.removeValue(forKey: ObjectIdentifier(document))
        largeEditorCarets.removeValue(forKey: ObjectIdentifier(document))
    }

    func saveLargeEditorCaret(_ caret: RememberedCaret, for document: AnyObject) {
        largeEditorCarets[ObjectIdentifier(document)] = Entry(owner: document, value: caret)
    }

    func largeEditorCaret(for document: AnyObject) -> RememberedCaret? {
        largeEditorCarets[ObjectIdentifier(document)].flatMap { $0.owner === document ? $0.value : nil }
    }

    /// Clamp a remembered range to a storage of `length` characters — the
    /// document may have been edited or replaced while another tab was active.
    static func clamp(_ range: NSRange, toLength length: Int) -> NSRange {
        let location = max(0, min(range.location, length))
        return NSRange(location: location, length: max(0, min(range.length, length - location)))
    }
}
