//
//  MDDocumentController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import UniformTypeIdentifiers

/// Custom document controller for Editorio.
/// Manages multiple document windows and prevents duplicate windows for the same file.
class MDDocumentController: NSDocumentController {
    
    // MARK: - Initialization
    
    override init() {
        super.init()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
    }
    
    // MARK: - Document Management
    
    // NOTE: No newDocument(_:) override needed.
    // With tabbingMode = .automatic, ⌘N creates a new window naturally (no auto-tabbing).
    // The removed override was fighting .preferred mode by toggling .disallowed/.preferred.
    
    /// Override the File → Open action to manually manage the open panel.
    /// The standard `NSDocumentController.openDocument(_:)` may not work correctly
    /// in a fully programmatic (no-nib) app, so we handle the open panel ourselves.
    @objc override func openDocument(_ sender: Any?) {
        // Hermetic-test guard: never present NSOpenPanel under XCTest.
        guard !AppEnvironment.isRunningTests else { return }

        #if DEBUG
        NSLog("[OPEN] openDocument(_:) called — showing open panel manually")
        #endif
        
        let openPanel = NSOpenPanel()
        openPanel.canChooseFiles = true
        openPanel.canChooseDirectories = false
        openPanel.allowsMultipleSelection = true
        
        // Configure allowed content types from our supported file types
        var contentTypes: [UTType] = []
        
        // Markdown types
        if let markdownType = UTType("net.daringfireball.markdown") {
            contentTypes.append(markdownType)
        }
        for ext in ["md", "markdown", "mdown", "mkdn"] {
            if let type = UTType(filenameExtension: ext) {
                contentTypes.append(type)
            }
        }
        
        // Source code and plain text
        contentTypes.append(.sourceCode)
        contentTypes.append(.plainText)
        
        // Common code file types by extension
        for ext in FileTypeDescriptor.allSupportedExtensions {
            if let type = UTType(filenameExtension: ext) {
                contentTypes.append(type)
            }
        }
        
        // De-duplicate
        let uniqueTypes = Array(Set(contentTypes))
        openPanel.allowedContentTypes = uniqueTypes
        openPanel.allowsOtherFileTypes = true  // Allow any file as fallback
        
        #if DEBUG
        NSLog("[OPEN] Open panel configured with %d content types, allowsOtherFileTypes=true", uniqueTypes.count)
        #endif
        
        openPanel.begin { [weak self] response in
            guard response == .OK else {
                #if DEBUG
                NSLog("[OPEN] User cancelled open panel")
                #endif
                return
            }
            
            // Store security-scoped bookmarks for parent directories
            // so the sidebar can access them without re-prompting.
            var bookmarkedDirs = Set<String>()
            for url in openPanel.urls {
                let parentDir = url.deletingLastPathComponent()
                if bookmarkedDirs.insert(parentDir.path).inserted {
                    SecurityScopedBookmarkManager.shared.storeBookmark(for: parentDir)
                }
            }
            
            for url in openPanel.urls {
                #if DEBUG
                NSLog("[OPEN] Opening file from panel: %@", url.path)
                #endif
                self?.openDocument(withContentsOf: url, display: true) { document, wasAlreadyOpen, error in
                    if let error = error {
                        #if DEBUG
                        NSLog("[OPEN] Error opening %@: %@", url.lastPathComponent, error.localizedDescription)
                        #endif
                        NSApp.presentError(error)
                    } else {
                        #if DEBUG
                        NSLog("[OPEN] Successfully opened: %@", url.lastPathComponent)
                        #endif
                        // Note recent document for Open Recent menu.
                        // Unguarded on purpose: this closure is inside
                        // `openPanel.begin`, and the hermetic guard at the top of
                        // `openDocument(_:)` means the panel is never shown — so
                        // this is unreachable under XCTest and cannot pollute the
                        // OS recent list the way the workspace path could.
                        if let doc = document {
                            self?.noteNewRecentDocument(doc)
                        }
                    }
                }
            }
        }
    }
    
    // MARK: - Recent Documents

    /// Register `url` with the OS "Open Recent" list, unless this process is a
    /// test or perf-harness run.
    ///
    /// **Phantom-document fix (2026-09-16).** `noteNewRecentDocumentURL` writes to
    /// LSSharedFileList, which is per-USER state that outlives the process. The
    /// Swift suite opens dozens of `NSTemporaryDirectory()` fixtures through
    /// `openDocument(withContentsOf:display:)`, so every test run injected its
    /// throwaway files into the developer's (and CI user's) real recent-documents
    /// list. From there they surface in Quick Open
    /// (`DocumentWindowController.swift:812` reads `recentDocumentURLs`) and can be
    /// opened and thereby captured into a persisted session — which is how a
    /// long-deleted test fixture came back as an unrequested tab. Same guard shape
    /// as the session-persist path of the pre-D-076 build had.
    ///
    /// Internal rather than private so the suite can assert the guard branch
    /// directly. Testing it through `openDocument(withContentsOf:)` would be
    /// unsound: `NSDocumentController`'s own implementation notes recent documents
    /// on the super path, so a passing assertion there would prove nothing about
    /// this guard.
    func noteRecentDocumentIfAppropriate(_ url: URL) {
        noteNewRecentDocumentURL(url)
    }

    /// The guard itself. Overriding the AppKit entry point also covers the super
    /// open path, which on macOS 15 notes recents on its own (suite failed there).
    override func noteNewRecentDocumentURL(_ url: URL) {
        guard !AppEnvironment.isRunningTests, !AppEnvironment.isRunningPerfHarness else { return }
        super.noteNewRecentDocumentURL(url)
    }

    /// Opens a file in the window of `workspace`, whichever window is in front.
    func openDocument(withContentsOf url: URL, in workspace: WorkspaceController, completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void) {
        targetWorkspace = workspace
        defer { targetWorkspace = nil }
        openDocument(withContentsOf: url, display: true, completionHandler: completionHandler)
    }

    private weak var targetWorkspace: WorkspaceController?

    /// Returns the workspace of the currently-active document
    /// window, if any. Tries the key window first, then the main
    /// window, then any DocumentWindowController in `NSApp.windows`.
    /// Phase 9 of the in-window-tabs refactor.
    private func activeWorkspace() -> WorkspaceController? {
        if let target = targetWorkspace { return target }
        // A panel or a sheet can be the key window; it has no workspace, the window under it does.
        return ([NSApp.keyWindow, NSApp.keyWindow?.sheetParent, NSApp.mainWindow] + NSApp.orderedWindows)
            .lazy.compactMap { ($0?.windowController as? DocumentWindowController)?.workspace }.first
    }

    /// NSDocument cannot save through a symbolic link, and looks at the date of the link and not of the
    /// file: a document is always the file behind it. A link to a folder on the way is no problem.
    private static func fileBehindLink(_ url: URL) -> URL {
        let isLink = (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink ?? false
        return isLink ? url.resolvingSymlinksInPath() : url
    }

    override func makeDocument(withContentsOf url: URL, ofType typeName: String) throws -> NSDocument {
        try super.makeDocument(withContentsOf: Self.fileBehindLink(url), ofType: typeName)
    }

    /// Opens a document. Phase 9: when an active workspace exists,
    /// route the document into it (in-window tab) instead of
    /// spinning up a fresh `NSWindow`. The new tab "slides into the
    /// strip" and the editor pane swaps in place — zero new window,
    /// zero flicker.
    /// Includes the same dirty-state safety as before.
    override func openDocument(
        withContentsOf url: URL,
        display displayDocument: Bool,
        completionHandler: @escaping (NSDocument?, Bool, Error?) -> Void
    ) {
        #if DEBUG
        NSLog("[OPEN] openDocument(withContentsOf: %@, display: %@) CALLED",
              url.lastPathComponent, displayDocument ? "true" : "false")
        #endif
        let url = Self.fileBehindLink(url)

        // Workspace path (Phase 9).
        if let workspace = activeWorkspace() {
            // Already open in this workspace? Activate its tab.
            if let existingDoc = workspace.documents.first(where: { $0.fileURL == url }) {
                if let idx = workspace.documents.firstIndex(where: { $0 === existingDoc }) {
                    workspace.activate(at: idx)
                }
                completionHandler(existingDoc, true, nil)
                return
            }
            // Open in another window: show it there. One document in two
            // windows would have two editors on one text.
            if let existingDoc = document(for: url) as? MarkdownDocument,
               let other = NSApp.windows.lazy.compactMap({ $0.windowController as? DocumentWindowController })
                .first(where: { $0.workspace.index(of: existingDoc) != nil }) {
                other.workspace.open(existingDoc)
                other.window?.makeKeyAndOrderFront(nil)
                completionHandler(existingDoc, true, nil)
                return
            }
            // Open, but in no window — adopt it into this workspace.
            if let existingDoc = document(for: url) as? MarkdownDocument {
                workspace.open(existingDoc)
                completionHandler(existingDoc, true, nil)
                return
            }
            // Brand new — instantiate the document, suppress its
            // window, route into the workspace.
            do {
                let typeName = try typeForContents(of: url)
                let doc = try makeDocument(withContentsOf: url, ofType: typeName)
                if let mdDoc = doc as? MarkdownDocument {
                    mdDoc.suppressWindowCreation = true
                    addDocument(mdDoc)
                    workspace.open(mdDoc)
                    noteRecentDocumentIfAppropriate(url)
                    completionHandler(mdDoc, false, nil)
                    // Counts genuine use for the App Store review prompt.
                    // Deliberately AFTER completionHandler so it can never sit
                    // between the open finishing and the caller resuming; the
                    // call itself is two UserDefaults integer writes and the
                    // sheet (App Store builds only) is deferred inside the
                    // manager — nothing new runs
                    // synchronously on the open path.
                    ReviewPromptManager.shared.recordSuccessfulDocumentOpen()
                } else {
                    addDocument(doc)
                    completionHandler(doc, false, nil)
                }
            } catch {
                completionHandler(nil, false, error)
            }
            return
        }

        // Legacy path — no workspace yet (very first launch).
        // Check if document is already open elsewhere.
        if let existingDocument = document(for: url) {
            #if DEBUG
            NSLog("[OPEN] Document already open for %@, bringing to front", url.lastPathComponent)
            #endif
            if let window = existingDocument.windowControllers.first?.window {
                window.makeKeyAndOrderFront(nil)
            } else {
                existingDocument.showWindows()
            }
            completionHandler(existingDocument, true, nil)
            return
        }

        // Standard path — let AppKit instantiate the doc and create
        // its window. This is the bootstrap case at app launch.
        super.openDocument(
            withContentsOf: url,
            display: displayDocument,
            completionHandler: completionHandler
        )
    }

    /// Phase 9 — `Cmd+N` (new untitled document). Routes through the
    /// active workspace when one exists; falls back to the standard
    /// NSDocumentController path (which creates a new window) when
    /// the app is launching with no document window.
    override func newDocument(_ sender: Any?) {
        if let workspace = activeWorkspace() {
            do {
                let typeName = defaultType ?? MarkdownDocument.plainTextTypeName
                let doc = try makeUntitledDocument(ofType: typeName)
                if let mdDoc = doc as? MarkdownDocument {
                    mdDoc.suppressWindowCreation = true
                    addDocument(mdDoc)
                    workspace.open(mdDoc)
                    return
                }
            } catch {
                #if DEBUG
                NSLog("[TAB] Failed to create untitled doc for workspace: %@", error.localizedDescription)
                #endif
            }
        }
        super.newDocument(sender)
    }
    
    // MARK: - Tab Support
    
    /// Creates a new untitled document inside the active workspace
    /// (Phase 9). Falls back to the legacy "open in standalone
    /// window" behaviour only when no document window exists yet.
    /// 
    /// - Parameter window: The window the menu action originated from.
    ///   Retained as a parameter for binary-compat with the existing
    ///   `⌘T` wiring.
    func openNewTab(in window: NSWindow) {
        _ = window
        #if DEBUG
        NSLog("[TAB] ===== openNewTab(in:) CALLED =====")
        #endif

        // Prefer the workspace of the passed-in window if it has one;
        // otherwise fall through to `activeWorkspace()`.
        let workspace = (window.windowController as? DocumentWindowController)?.workspace
            ?? activeWorkspace()

        if let workspace = workspace {
            do {
                let typeName = defaultType ?? MarkdownDocument.plainTextTypeName
                let doc = try makeUntitledDocument(ofType: typeName)
                if let mdDoc = doc as? MarkdownDocument {
                    mdDoc.suppressWindowCreation = true
                    addDocument(mdDoc)
                    workspace.open(mdDoc)
                    return
                }
            } catch {
                #if DEBUG
                NSLog("[TAB] Failed to create untitled doc for workspace: %@", error.localizedDescription)
                #endif
            }
        }

        // Legacy bootstrap path — first launch, no workspace yet.
        do {
            let untitledDoc = try openUntitledDocumentAndDisplay(true)
            untitledDoc.windowControllers.first?.window?.makeKeyAndOrderFront(nil)
        } catch {
            super.newDocument(nil)
        }
    }
    
    // MARK: - Type Resolution
    
    override func documentClass(forType typeName: String) -> AnyClass? {
        // Always use MarkdownDocument — same document class handles all file types
        return MarkdownDocument.self
    }
    
    override func typeForContents(of url: URL) throws -> String {
        let ext = url.pathExtension.lowercased()
        
        // 1. Markdown files
        if FileTypeDescriptor.isMarkdownExtension(ext) {
            return MarkdownDocument.markdownTypeName
        }
        
        // 2. Known code file extensions
        if FileTypeDescriptor.isCodeExtension(ext) {
            return MarkdownDocument.sourceCodeTypeName
        }
        
        // 3. Known plain text extensions
        if FileTypeDescriptor.isPlainTextExtension(ext) {
            return MarkdownDocument.plainTextTypeName
        }
        
        // 4. Check filename-based types (Makefile, Dockerfile — no extension)
        let filename = url.lastPathComponent
        if filename == "Makefile" || filename == "Dockerfile" {
            return MarkdownDocument.sourceCodeTypeName
        }
        
        // 5. Fallback: treat unknown extensions as plain text
        return MarkdownDocument.plainTextTypeName
    }
}
