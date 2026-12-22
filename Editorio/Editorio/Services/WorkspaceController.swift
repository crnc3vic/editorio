//
//  WorkspaceController.swift
//  Editorio
//
//  Created on 2026-05-15 (in-window-tabs Phase 1).
//
//  Per-window owner of `[MarkdownDocument]` + `activeIndex`. The
//  `DocumentWindowController` holds one of these and routes all
//  open / activate / close / reorder operations through it. The
//  tab bar reads from `documents` / `activeIndex` and posts user
//  intents back. Nothing in this class touches AppKit windowing
//  beyond an optional weak reference to the host window for
//  callers that need it.
//
//  Lifecycle invariants (spec acceptance test E):
//    - `documents` is never empty after `close(at:)`. When the
//      last real document is closed, an untitled placeholder
//      document with `fileURL == nil` is inserted so the host
//      window stays alive.
//    - `activeIndex` is always within `0 ..< documents.count` (or
//      0 when documents.isEmpty == false because we never let it
//      become empty).
//    - Every public mutation posts `.workspaceDidChange` exactly
//      once on the main thread.
//

import Cocoa

extension Notification.Name {
    /// Posted whenever a `WorkspaceController` mutates its
    /// `documents` array or `activeIndex`. `object` is the
    /// workspace. The bar's view-model subscribes and refreshes.
    static let workspaceDidChange = Notification.Name("EditorioWorkspaceDidChange")
}

/// All access expected on the main thread (AppKit convention).
final class WorkspaceController {

    // MARK: - State

    /// Documents currently open in this workspace. Order = tab order.
    /// Always non-empty after the first `open(_:)` call (the
    /// placeholder rule on `close(at:)` preserves this).
    private(set) var documents: [MarkdownDocument] = []

    /// Index of the currently-active tab. Invalid (-1) only when
    /// `documents.isEmpty == true` — which shouldn't happen after
    /// the first open and is corrected by `close(at:)`'s placeholder
    /// rule.
    private(set) var activeIndex: Int = 0

    /// The active document, or nil when the workspace is empty.
    var activeDocument: MarkdownDocument? {
        guard activeIndex >= 0, activeIndex < documents.count else { return nil }
        return documents[activeIndex]
    }

    /// Optional weak reference to the host window. Set by
    /// `DocumentWindowController` after the workspace is created.
    weak var hostWindow: NSWindow?

    // MARK: - API

    /// Open a document and (optionally) activate it. Idempotent: if
    /// the same `MarkdownDocument` instance is already in the
    /// workspace, just activates its tab.
    func open(_ doc: MarkdownDocument, activate: Bool = true) {
        if let existing = documents.firstIndex(where: { $0 === doc }) {
            if activate, existing != activeIndex {
                let prev = activeDocument
                activeIndex = existing
                applyActivationLifecycle(previous: prev, current: doc)
                postChange()
                PerfLogger.action("tab_activate", [
                    "from": prev?.displayName ?? "<none>",
                    "to": doc.displayName,
                    "index": String(existing),
                    "via": "open_existing",
                ])
            }
            return
        }
        // An empty file is there to be written: it opens in the editor, not in an empty preview.
        if doc.preferredDisplayMode == nil, doc.markdownContent.isEmpty { doc.preferredDisplayMode = .source }
        documents.append(doc)
        if activate {
            let prev = activeDocument
            activeIndex = documents.count - 1
            applyActivationLifecycle(previous: prev, current: doc)
            PerfLogger.action("tab_open", [
                "doc": doc.displayName,
                "index": String(activeIndex),
                "size_bytes": String(doc.fileByteSize),
            ])
        }
        postChange()
    }

    /// Close the document at `index`. After removal:
    ///   - If `index` was active: pick the right neighbour, else
    ///     the left neighbour.
    ///   - If the workspace would become empty: insert an untitled
    ///     placeholder document so the host window stays alive.
    /// (Spec acceptance test E.)
    func close(at index: Int) {
        guard index >= 0, index < documents.count else { return }
        let wasActive = (index == activeIndex)
        let closingDoc = documents[index]
        let closingName: String = closingDoc.displayName ?? "<unknown>"
        documents.remove(at: index)

        if documents.isEmpty {
            // Last-tab placeholder rule. Use the document
            // controller's default type (typically the plain-text
            // type name).
            let typeName = NSDocumentController.shared.defaultType
                ?? MarkdownDocument.plainTextTypeName
            if let placeholder = try? MarkdownDocument(type: typeName) {
                // Mirror the suppress-window flag so AppKit doesn't
                // try to spin up a window for it.
                placeholder.suppressWindowCreation = true
                NSDocumentController.shared.addDocument(placeholder)
                documents = [placeholder]
                activeIndex = 0
                applyActivationLifecycle(previous: closingDoc, current: placeholder)
            } else {
                // Highly unlikely — keep activeIndex sane to avoid
                // out-of-bounds reads downstream.
                activeIndex = 0
            }
        } else if wasActive {
            // Clamp to the new array bounds — `min(index, count-1)`
            // gives us the right neighbour when one exists, else
            // the left neighbour (the last element).
            activeIndex = min(index, documents.count - 1)
            applyActivationLifecycle(previous: closingDoc, current: documents[activeIndex])
        } else if index < activeIndex {
            // The closed tab was to the LEFT of the active one;
            // shift the active index down so it still points at
            // the same document.
            activeIndex -= 1
        }
        // The closed document leaves the workspace; ensure its
        // activation state is reset so a subsequent `deinit` doesn't
        // think it's still the active tab.
        closingDoc.willDeactivate()
        PerfLogger.action("tab_close", [
            "doc": closingName,
            "index": String(index),
        ])
        postChange()
        // D-080: AFTER postChange — the activation it triggers runs
        // `adoptDocument`, which saves the OUTGOING (= closing) document's
        // caret; forgetting first would be undone and leave a dangling
        // ObjectIdentifier key that a later document could inherit.
        EditorViewStateStore.shared.forget(closingDoc)
    }

    /// Activate the tab at `index`. No-op when the index is invalid
    /// or already active.
    func activate(at index: Int) {
        guard index >= 0, index < documents.count, index != activeIndex else { return }
        let prev = activeDocument
        activeIndex = index
        applyActivationLifecycle(previous: prev, current: documents[index])
        PerfLogger.action("tab_activate", [
            "from": prev?.displayName ?? "<none>",
            "to": documents[index].displayName,
            "index": String(index),
            "via": "activate",
        ])
        postChange()
    }

    /// Move the document at `from` to position `to`. Adjusts
    /// `activeIndex` so the active document stays the same after
    /// the reorder. No-op when either index is invalid or `from == to`.
    func reorder(from: Int, to: Int) {
        guard from != to,
              from >= 0, from < documents.count,
              to >= 0, to < documents.count else { return }
        let doc = documents.remove(at: from)
        documents.insert(doc, at: to)
        if activeIndex == from {
            activeIndex = to
        } else if from < activeIndex && to >= activeIndex {
            activeIndex -= 1
        } else if from > activeIndex && to <= activeIndex {
            activeIndex += 1
        }
        postChange()
    }

    /// Find the index of `doc`, or nil if it isn't in the workspace.
    func index(of doc: MarkdownDocument) -> Int? {
        return documents.firstIndex { $0 === doc }
    }

    /// Remove a document **without** inserting the empty-workspace
    /// placeholder. Used by the last-tab close path
    /// (`DocumentWindowController.closeActiveTab(_:)` →
    /// `workspaceDocumentDidConfirmCloseLastTab`) where we want the
    /// host window to close — and the app to terminate via
    /// `applicationShouldTerminateAfterLastWindowClosed` returning
    /// true — instead of creating an endless chain of `Untitled`
    /// stand-ins on every `Cmd+W`.
    ///
    /// **Contract:** caller is responsible for closing the host
    /// window after this returns. The workspace may legitimately be
    /// left empty for a brief moment between this call and the
    /// `window.close()` follow-up — `activeDocument` will be nil in
    /// that window. No `.workspaceDidChange` notification consumers
    /// run during that window, by design (the host window is being
    /// torn down).
    func removeWithoutPlaceholder(_ doc: MarkdownDocument) {
        guard let idx = documents.firstIndex(where: { $0 === doc }) else { return }
        documents.remove(at: idx)
        if documents.isEmpty {
            activeIndex = 0  // sentinel; activeDocument will return nil
        } else if idx == activeIndex {
            activeIndex = min(idx, documents.count - 1)
        } else if idx < activeIndex {
            activeIndex -= 1
        }
        doc.willDeactivate()
        PerfLogger.action("tab_close", [
            "doc": doc.displayName,
            "index": String(idx),
            "via": "last_tab_terminate",
        ])
        postChange()
        EditorViewStateStore.shared.forget(doc)  // D-080: after postChange, see close(at:)
    }

    /// Move every `NSWindowController` hosted by `closingDoc` onto
    /// the workspace's current `activeDocument`, so a subsequent
    /// `closingDoc.close()` does NOT tear down the host window.
    ///
    /// Fixes the "closing the AppKit-bound (leftmost) tab kills the
    /// window" regression: only the first document opened in a
    /// window is bound to the host `DocumentWindowController` via
    /// `addWindowController`. Closing that document propagates the
    /// close to its window controller, which destroys the window
    /// even though sibling documents still live in the workspace.
    /// Transferring the window controller(s) onto the new active
    /// document leaves `closingDoc` with zero window controllers, so
    /// `NSDocument.close()` becomes a clean teardown.
    ///
    /// AppKit's `addWindowController(_:)` automatically removes the
    /// controller from its previous owner, so a single call per WC
    /// suffices. Snapshot to an array first because mutation
    /// invalidates the live `windowControllers` collection.
    ///
    /// Called by `TabBarViewModel.workspaceDocument(_:shouldClose:contextInfo:)`
    /// and `DocumentWindowController.workspaceDocumentDidConfirmClose(...)`
    /// AFTER `shouldClose == true` and AFTER the workspace has
    /// removed `closingDoc` from `documents` (so `activeDocument`
    /// already points at the surviving owner — typically a sibling
    /// real document, occasionally the placeholder rule's stand-in).
    func transferWindowControllers(from closingDoc: MarkdownDocument) {
        guard let newOwner = activeDocument, newOwner !== closingDoc else { return }
        for wc in Array(closingDoc.windowControllers) {
            newOwner.addWindowController(wc)
        }
    }

    /// Announce that a document's *metadata* changed while its position in
    /// the workspace did not — its `fileURL`, `displayName` or
    /// `documentKind`. The documents array and `activeIndex` are untouched;
    /// this only re-posts `.workspaceDidChange` so the tab pills
    /// (`TabModel` reads `fileURL.lastPathComponent`) and the window title
    /// re-derive from the document.
    ///
    /// UX-15: Save-As assigns `doc.fileURL` and set the window title
    /// directly, but nothing told the tab bar, so the pill kept reading
    /// "Untitled" until the next unrelated workspace mutation. Callers that
    /// rename a document must go through here rather than posting the
    /// notification themselves — `postChange()` stays private so the
    /// "exactly once, on the main thread" invariant has one owner.
    func noteDocumentMetadataChanged() {
        postChange()
    }

    // MARK: - Private

    private func postChange() {
        NotificationCenter.default.post(name: .workspaceDidChange, object: self)
    }

    /// Drives the per-document activation lifecycle (memory mgmt,
    /// 2026-05-21). Called every time the active slot changes.
    /// `previous` is the doc the user just left; `current` is the
    /// doc they just landed on. Either may be nil during workspace
    /// boot. Same-document calls are no-ops because
    /// `MarkdownDocument.willDeactivate()` / `didActivate()` are
    /// idempotent w.r.t. their `isActiveTab` flag.
    private func applyActivationLifecycle(previous: MarkdownDocument?,
                                          current: MarkdownDocument?) {
        if let previous = previous, previous !== current {
            previous.willDeactivate()
        }
        current?.didActivate()
    }
}
