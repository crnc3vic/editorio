//
//  DocumentOpenQueue.swift
//  Editorio
//
//  Created on 2026-09-16 for the phantom-tab fix.
//
//  Serialises Dock / Finder / `open`-command document opens AND publishes what
//  is still queued or in flight, so session restore can see opens that have not
//  landed in `NSDocumentController.shared.documents` yet.
//  That `pendingPaths` consumer is the opt-in launch restore (ticket 437); the
//  serialisation in `enqueue` is load-bearing on its own (D-E multi-file open).
//
//  Why one type does both jobs: the previous design had `AppDelegate` own the
//  chain privately, which left `SessionRestoreManager` blind. Restore
//  de-duplicated against the document controller's `documents` array, and a file
//  the chain had accepted but not yet finished opening was absent from it — so
//  restore opened a second copy of the file the user had just double-clicked
//  (the "one document, two tabs" report). A queue that reports its own backlog
//  cannot desynchronise from the opens it is driving; a separate registry that
//  every caller must remember to update can, and would rot the first time
//  someone added a new open path.
//
//  Threading: main thread only, like `OpenDocumentRegistry`. `NSDocumentController`
//  requires it, and the value of `pendingPaths` is precisely a snapshot coherent
//  with the runloop pass the restore code runs on — a lock would buy nothing here
//  and could only mask a main-thread violation elsewhere.
//

import Cocoa

final class DocumentOpenQueue {

    static let shared = DocumentOpenQueue()

    /// Standardised paths accepted for opening whose open has not completed yet.
    /// Read by `SessionRestoreManager` so an in-flight file is never re-opened.
    private(set) var pendingPaths: Set<String> = []

    init() {}

    /// True when `url` is queued or mid-open.
    func isPending(_ url: URL) -> Bool {
        pendingPaths.contains(url.standardizedFileURL.path)
    }

    /// Register an open driven by someone else (session restore) as in flight.
    ///
    /// Keeps the invariant honest in BOTH directions: without this, restore's own
    /// in-flight opens would be invisible to this queue, so a Dock open arriving
    /// mid-restore for the same file would open a second copy — the phantom-tab
    /// bug with the two actors swapped. Paired with `endPending`.
    func beginPending(_ url: URL) {
        pendingPaths.insert(url.standardizedFileURL.path)
    }

    /// Release an open registered with `beginPending`. Safe to call for a path
    /// that is not registered.
    func endPending(_ url: URL) {
        pendingPaths.remove(url.standardizedFileURL.path)
    }

    /// Open `urls` one at a time, each starting only after the previous one has
    /// finished, then call `completion`.
    ///
    /// **D-E fix (2026-08-24), moved here from `AppDelegate` 2026-09-16.** This
    /// used to be a plain `for` loop, and `open -a Editorio f1 f2 f3 f4` opened
    /// exactly ONE document (reproduced 2/2).
    /// `MDDocumentController.openDocument(withContentsOf:display:)` routes into
    /// the active workspace when one exists, but at launch there is none yet, so
    /// the first URL takes the bootstrap path — which creates the window and its
    /// workspace ASYNCHRONOUSLY. The loop's remaining iterations all ran before
    /// that completed, so every one of them also saw "no workspace", also took
    /// the bootstrap path, and raced over the same not-yet-registered document
    /// state. Opening the same files 2.5 s apart always worked, which is exactly
    /// the signature of a missing serialisation point.
    ///
    /// Chaining on each completion handler makes the second URL onwards find the
    /// workspace the first one created, so they become tabs in order. Opening a
    /// URL that is already open is idempotent in the controller (it activates the
    /// existing tab), so a file listed twice cannot produce a duplicate tab.
    func enqueue(_ urls: [URL], completion: @escaping () -> Void) {
        // Registered up front, i.e. from the runloop pass that ACCEPTED the
        // request, because that is the pass session restore is dispatched on.
        // Registering lazily per step would leave URLs 2..n invisible for as
        // long as URL 1 takes to open — which is the window the bug lived in.
        for url in urls { pendingPaths.insert(url.standardizedFileURL.path) }
        var remaining = urls
        func step() {
            guard !remaining.isEmpty else {
                completion()
                return
            }
            let url = remaining.removeFirst()
            NSDocumentController.shared.openDocument(withContentsOf: url,
                                                    display: true) { [weak self] _, _, error in
                if let error = error, !AppEnvironment.isRunningTests {
                    NSApp.presentError(error)
                }
                // Cleared only now: by this point the document is registered
                // with the controller, so restore's own check of
                // `NSDocumentController.shared.documents` covers this file from
                // here on. There is no pass in which it is invisible to both.
                self?.pendingPaths.remove(url.standardizedFileURL.path)
                // Next runloop turn so the window/workspace the bootstrap path
                // just created is fully installed before the next URL asks for
                // it. Without the hop the chain can still outrun window setup.
                DispatchQueue.main.async { step() }
            }
        }
        step()
    }
}
