//
//  DocumentWindowController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import UniformTypeIdentifiers

/// Window controller for markdown document windows.
/// Manages the window configuration and its content view controller.
class DocumentWindowController: NSWindowController, NSWindowDelegate {
    
    // MARK: - Constants
    
    /// Minimum acceptable window width. Windows restored below this are expanded.
    static let minimumWidth: CGFloat = 700
    /// Minimum acceptable window height. Windows restored below this are expanded.
    static let minimumHeight: CGFloat = 500
    
    // MARK: - Properties
    
    /// `private(set)` rather than `private` so same-module extensions
    /// (e.g. `DocumentWindowController+Minimap.swift`) can read it while
    /// assignment stays confined to this file.
    private(set) var contentContainer: ContentContainerViewController?
    /// TODO: Remove if dead. `KeyboardHandler.handleKeyDown(_:)` is never invoked
    /// — the keyDown override that routed through it was removed (see comment at
    /// "Keyboard Handling" MARK below). The instance is currently constructed
    /// but its public API is unused. Tests reference the class for existence only.
    private var keyboardHandler: KeyboardHandler?

    /// The per-window workspace. Owns the list of open documents
    /// in this window plus the active-tab index. The tab bar's
    /// view-model reads from this; `EditorioDocumentController`
    /// routes `openDocument(...)` and `newDocument(_:)` through it.
    /// Single source of truth for "which documents are open in this
    /// window".
    let workspace = WorkspaceController()
    
    /// Retains the file-type handler while the Save As panel is open.
    /// Retains the save panel's file-type popup handler for the panel's
    /// lifetime. Internal (not private) because the save surface now lives in
    /// `DocumentWindowController+Save.swift` and `private` is file-scoped
    /// (extracted 2026-08-24, CONTRIBUTING.md, "File size limits").
    var saveFileTypeHandler: SavePanelFileTypeHandler?
    
    /// Flag to prevent update loops when syncing content.
    private var isUpdatingContent = false
    
    /// Whether the container has been configured for the current document's kind.
    private var hasConfiguredForDocument = false

    /// Short-lived timer that polls `tabGroup?.isTabBarVisible` every
    /// 100 ms for the first 5 s after `windowDidLoad` to suppress the
    /// macOS NSWindow native tab bar. See
    /// `startSystemTabBarSuppressionPolling()`.
    private var systemTabBarPollingTimer: Timer?
    
    // MARK: - Initialization
    
    convenience init() {
        // Create window programmatically with the shared default size
        let defaultSize = Self.defaultWindowSize()
        
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        
        self.init(window: window)
        
        configureWindow()
    }
    
    // MARK: - Window Configuration
    
    private func configureWindow() {
        guard let window = window else { return }
        
        // Window appearance
        window.titlebarAppearsTransparent = false
        window.titleVisibility = .visible
        window.isMovableByWindowBackground = false

        // Responsive scrolling §G — let AppKit draw multiple views
        // concurrently in the same frame. Required for the editor
        // document view's async-drawing layer to actually run on a
        // background thread; otherwise Core Animation falls back to
        // serial main-thread drawing. One-line, no downside on macOS 13+.
        window.allowsConcurrentViewDrawing = true
        
        // Disable macOS NSWindow native tabbing entirely (only one tab bar in
        // the window). With
        // `.disallowed`, AppKit never groups windows into tabs, so the
        // system-drawn tab bar never appears. Multi-document UI is
        // instead handled by our custom `TabBarView`, which reads from
        // the global `OpenDocumentRegistry` singleton.
        window.tabbingMode = .disallowed
        window.tabbingIdentifier = "com.editorio.document.\(ObjectIdentifier(window).hashValue)"
        
        // **UX-18:** opt into native fullscreen. Without `.fullScreenPrimary`
        // AppKit greys out View → Enter Full Screen, disables ⌃⌘F, and turns
        // the green traffic light into a plain zoom button — the window could
        // never go fullscreen at all. `.disallowed` tabbing above only
        // suppresses *window* tabbing and does not imply this.
        //
        // Safe to combine with distraction-free mode: that controller only
        // toggles `titleVisibility` / `titlebarAppearsTransparent` and
        // deliberately performs no style-mask surgery (see
        // `DistractionFreeController.applyTitlebarChrome`), so there is no
        // fullscreen interaction to reconcile.
        window.collectionBehavior.insert(.fullScreenPrimary)

        // D-076 (2026-09-28): opt out of AppKit Resume. A titled window is restorable by
        // default and `NSWindowController.document` makes `NSDocumentController` its
        // restoration class, so after a force-kill/crash/logout AppKit reopened the previous
        // session's documents next to the file the user actually opened (GUI report D1).
        // Frame memory is `WindowStateManager` (below) and unsaved-work recovery is
        // `CrashRecoveryManager` — neither depends on Resume. Set before any showWindow.
        window.isRestorable = false
        
        // Minimum size
        window.minSize = NSSize(width: 400, height: 300)
        FullScreenFrameKeeper.attach(to: window)
        
        // Restore saved window frame if available, fits on current screen,
        // and meets minimum size requirements; otherwise center with the default size.
        if let savedFrame = WindowStateManager.shared.restoreWindowFrame(),
           let screen = NSScreen.main,
           screen.visibleFrame.contains(savedFrame),
           savedFrame.width >= Self.minimumWidth,
           savedFrame.height >= Self.minimumHeight {
            window.setFrame(savedFrame, display: true)
        } else {
            window.center()
        }
        
        // Observe theme changes to trigger re-render
        observeThemeChanges()
        
        // Create content container
        let container = ContentContainerViewController()
        contentContainer = container
        container.delegate = self // Set up delegate for edit notifications
        window.contentViewController = container

        // Bind the persistent tab bar to this window's workspace.
        // The bar's view-model now reads from the workspace's
        // documents/activeIndex (Phase 6) instead of the global
        // OpenDocumentRegistry.
        workspace.hostWindow = window
        container.tabBarView?.attach(to: workspace)

        // Observe workspace changes so the editor pane swaps and
        // window title update on every activation / open / close
        // (Phase 5).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(workspaceDidChange(_:)),
            name: .workspaceDidChange,
            object: workspace
        )

        // A document that acquires a file identity (untitled ⌘S, ⇧⌘S, move,
        // rename) needs the window title, tab pill and tooltip re-derived.
        // Observed with `object: nil` and filtered in the handler, because the
        // document is not necessarily this controller's `document` — it may be
        // any tab in this window's workspace (UX-15 follow-up, 2026-08-24).
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentFileURLDidChange(_:)),
            name: .documentFileURLDidChange,
            object: nil
        )

        // Set window delegate for close handling
        window.delegate = self
        
        // Setup keyboard handler
        keyboardHandler = KeyboardHandler(windowController: self)
        
        // Make window accept key events
        window.makeFirstResponder(container.view)
    }
    
    // MARK: - Theme Change
    
    private func observeThemeChanges() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
    }
    
    @objc private func themeDidChange() {
        // Theme switch is the single most expensive UI event for big
        // documents — re-rendering EVERY open tab synchronously froze
        // the app for multi-second stretches. Fix (2026-05-21):
        //   • Only the active tab gets an immediate re-render, and
        //     even that runs on the document's background `parseQueue`
        //     (see `MarkdownDocument.rerender()`).
        //   • Every other tab is marked stale via
        //     `markRenderStale()`. The next `applyDocument(_:)` for
        //     that tab takes the placeholder + async-parse branch and
        //     produces a freshly themed render at activation time —
        //     amortised, never on the theme-switch hot path.
        // Use async to ensure all view-level themeDidChange handlers
        // (which reset their content hashes) run first.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            let active = self.workspace.activeDocument
            for document in self.workspace.documents {
                if document === active {
                    document.rerender()
                } else {
                    document.markRenderStale()
                }
            }
            // Explicitly push the active document's content to the UI.
            // Required because the active workspace document may not be
            // the AppKit-bound `self.document` and thus won't trigger
            // documentDidRerender() on this window controller.
            self.updateContent()
        }
    }
    
    // MARK: - Window Display
    
    /// Belt-and-suspenders: check the window size at show time, which catches any
    /// code path where the window would appear below the minimum size.
    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        enforceMinimumWindowSize()
    }
    
    // MARK: - NSWindowController
    
    deinit {
        // Clean up our owned subscriptions / timers.
        systemTabBarPollingTimer?.invalidate()
        systemTabBarPollingTimer = nil
        // Blanket removeObserver covers the system-tab-bar observers
        // installed in `installSystemTabBarObserver()`. The scoped
        // `removeObserver(self, name:object:)` calls elsewhere in this
        // file remove specific document/theme bindings; this catches
        // anything still attached to `self`.
        NotificationCenter.default.removeObserver(self)
    }
    
    override func windowDidLoad() {
        super.windowDidLoad()
        
        // Update window title when document is set
        if let document = document as? MarkdownDocument {
            window?.title = Self.windowTitle(for: document)
        }

        // NOTE: Registration in the open-document registry happens in
        // `MarkdownDocument.makeWindowControllers()` AFTER
        // `addWindowController(_:)` — that's the only point where both
        // the window exists AND its `document` is wired up. Registering
        // here would race with AppKit's lifecycle and leave the
        // controller's document nil at refresh time, which is why the
        // tab bar would otherwise show the "No file open" placeholder.

        // Suppress the macOS NSWindow native tab bar — defence in
        // depth. The primary fix is `tabbingMode = .disallowed` plus
        // a unique `tabbingIdentifier` per window. The polling +
        // observers here catch any path that might still try to reveal
        // the bar (e.g. third-party automation).
        startSystemTabBarSuppressionPolling()
        installSystemTabBarObserver()
    }

    /// Programmatically hides the macOS-drawn `NSWindow` tab bar so it
    /// doesn't stack above our custom `TabBarView`. `toggleTabBar(_:)`
    /// is the only public hook for this — it's a no-op when the bar
    /// isn't visible, and a hide when it is.
    private func suppressSystemTabBarWhenVisible() {
        guard let window = window else { return }
        if window.tabGroup?.isTabBarVisible == true {
            window.toggleTabBar(nil)
        }
    }

    /// Starts a short-lived polling loop that calls
    /// `suppressSystemTabBarWhenVisible()` every 100 ms for 5 seconds.
    /// Necessary because AppKit's tab-grouping flow happens
    /// asynchronously after `windowDidLoad`, and the system tab bar's
    /// initial appearance is not reliably announced via any public
    /// notification we can observe directly.
    private func startSystemTabBarSuppressionPolling() {
        // Replace any in-flight timer.
        systemTabBarPollingTimer?.invalidate()
        var elapsed: TimeInterval = 0
        let interval: TimeInterval = 0.1
        let maxDuration: TimeInterval = 5.0
        let timer = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] timer in
            guard let self = self, let window = self.window else {
                timer.invalidate()
                return
            }
            self.suppressSystemTabBarWhenVisible()
            // Bonus belt-and-braces: the documented public way to
            // *prevent* tab-bar visibility is to keep the window's
            // tab group in a state where AppKit doesn't show the bar.
            // We can't read isTabBarVisible reliably across all
            // macOS versions, so we just keep calling toggleTabBar
            // when it tells us the bar is visible.
            _ = window
            elapsed += interval
            if elapsed >= maxDuration {
                timer.invalidate()
                self.systemTabBarPollingTimer = nil
            }
        }
        // Run on common modes so the timer fires even during modal
        // sheets / menu tracking that may follow document open.
        RunLoop.current.add(timer, forMode: .common)
        systemTabBarPollingTimer = timer
    }

    /// Long-term observer — the 5-second polling window catches the
    /// initial tab-bar appearance, but a later document open could
    /// trigger a re-show. Observe key/occlusion changes scoped to our
    /// own window and re-suppress on each one.
    private func installSystemTabBarObserver() {
        guard let window = window else { return }
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(systemTabBarMayHaveAppeared(_:)),
            name: NSWindow.didChangeOcclusionStateNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(systemTabBarMayHaveAppeared(_:)),
            name: NSWindow.didBecomeKeyNotification,
            object: window
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(systemTabBarMayHaveAppeared(_:)),
            name: NSWindow.didBecomeMainNotification,
            object: window
        )
    }

    @objc private func systemTabBarMayHaveAppeared(_ notification: Notification) {
        // Run on the next run-loop turn so AppKit has finished its
        // own tab-bar-show animation before we hide it.
        DispatchQueue.main.async { [weak self] in
            self?.suppressSystemTabBarWhenVisible()
        }
    }
    
    override var document: AnyObject? {
        didSet {
            // Phase 2: AppKit assigns the document to the window
            // controller for the first document only (on app launch
            // when the workspace is empty). Route it into the
            // workspace so the tab bar lists it. Subsequent documents
            // are routed via `EditorioDocumentController.openDocument
            // (withContentsOf:display:completionHandler:)` which
            // calls `workspace.open(_:)` directly and short-circuits
            // the AppKit "addWindowController -> wc.document = doc"
            // path via `suppressWindowCreation`.
            if let doc = document as? MarkdownDocument {
                workspace.open(doc, activate: true)
            }
            updateContent()
            observeDocumentChanges()
        }
    }

    /// Phase 5 — refresh the editor pane and window title when the
    /// active document changes. Reads strictly from the workspace —
    /// `self.document` may still point at the original AppKit-bound
    /// document, but the user-visible state mirrors `workspace
    /// .activeDocument`.
    @objc private func workspaceDidChange(_ notification: Notification) {
        applyActiveDocument()
    }

    /// A document in this window's workspace was renamed (or saved for the
    /// first time). Re-derive the URL-dependent chrome. Ignored when the
    /// document belongs to a different window, so sibling windows do not
    /// repaint on each other's saves.
    @objc private func documentFileURLDidChange(_ notification: Notification) {
        guard let doc = notification.object as? MarkdownDocument,
              workspace.index(of: doc) != nil || doc === (document as? MarkdownDocument) else {
            return
        }
        refreshDocumentIdentity()
    }

    /// **Bug 1/2 fix (2026-05-21):** Tracks the document most
    /// recently passed to `applyDocument`. Used by
    /// `applyActiveDocument` to short-circuit when called multiple
    /// times for the same active document during a single tab swap
    /// (`workspace.close` posts `.workspaceDidChange` AND
    /// `transferWindowControllers` triggers `document.didSet` which
    /// calls `updateContent` → `applyActiveDocument` again — without
    /// this guard, `applyDocument` ran 2-3 times per close,
    /// stacking `reconfigure` + `adoptDocument` work).
    private weak var lastAppliedActiveDocument: MarkdownDocument?

    /// Push the workspace's active document into the editor pane and
    /// window chrome. Same NSTextView, same gutter, same scroll
    /// view — only the text storage content is replaced (acceptance
    /// test D). Window title is set directly; `synchronizeWindow
    /// TitleWithDocumentName()` is never invoked (spec).
    private func applyActiveDocument() {
        let active = workspace.activeDocument

        // Idempotency guard — skip if the active document is the
        // same instance we already applied. Window title + tooltip
        // are still kept fresh because they're cheap and reflect any
        // displayName changes (e.g. "Recovered: …" prefix on crash
        // recovery flows).
        window?.title = Self.windowTitle(for: active)
        updateTabTooltip()
        if active === lastAppliedActiveDocument {
            return
        }
        lastAppliedActiveDocument = active

        // Hand off to the container — same source/preview/sidebar VCs,
        // only their content swaps (acceptance test B).
        contentContainer?.applyDocument(active)
    }

    /// The window title for a document: the file's own name once it has one,
    /// otherwise `displayName`.
    ///
    /// **UX-15 follow-up (2026-08-24).** This used to be `displayName` alone.
    /// `NSDocument.displayName` normally tracks `fileURL`, but it is a settable
    /// property, and once anything assigns it (this app does, in
    /// `CrashRecoveryManager`, to prefix "Recovered: …") it becomes a custom
    /// name that no longer follows a later rename. Preferring the URL's own
    /// last path component makes the title correct after any save-as/rename no
    /// matter which code path performed it, and the `displayName` fallback
    /// keeps "Untitled" and the recovery prefixes working for documents that
    /// genuinely have no file yet. The rule itself lives on the document as
    /// `fileDisplayName`, shared with the external-change alerts.
    private static func windowTitle(for document: MarkdownDocument?) -> String {
        return document?.fileDisplayName ?? "Editorio"
    }

    /// Re-derive everything that is keyed off the active document's file URL:
    /// window title, tab tooltip, and the tab pill (via the workspace).
    ///
    /// Called by `MarkdownDocument.save(to:ofType:for:completionHandler:)` after
    /// a save that gave the document a NEW identity — an untitled ⌘S or an
    /// explicit ⇧⌘S. That funnel is the only place all save routes converge, so
    /// putting the refresh there is what makes both keystrokes behave the same
    /// (UX-15 follow-up, 2026-08-24; before this, ⌘S on a new document left the
    /// window title on "Untitled" while the file itself saved correctly).
    /// The document the user is actually looking at.
    ///
    /// The workspace is the source of truth for which tab is active; AppKit's
    /// `document` is only a fallback for the very-early window-controller state
    /// before the first `workspace.open(_:)` has run (and for the single
    /// document AppKit binds directly). This exact `??` pair was written out at
    /// ten call sites — collapsed 2026-08-24 (§7 in-file cleanup, no behaviour
    /// change) so "which document is active" has one answer.
    var activeMarkdownDocument: MarkdownDocument? {
        return workspace.activeDocument ?? (document as? MarkdownDocument)
    }

    func refreshDocumentIdentity() {
        window?.title = Self.windowTitle(for: activeMarkdownDocument)
        updateTabTooltip()
        // Repost so the tab bar re-reads `fileURL.lastPathComponent`.
        workspace.noteDocumentMetadataChanged()
    }
    
    // MARK: - Content Management
    
    private func updateContent() {
        // Phase 5 — read from the workspace, not from `self.document`.
        // The workspace is the single source of truth for which
        // document is currently active. Falls back to `self.document`
        // only when the workspace hasn't been populated yet (e.g.
        // during very-early window-controller setup before the first
        // workspace.open call has run).
        applyActiveDocument()
    }
    
    /// Updates the preview content after document changes from editing.
    /// Reads from `workspace.activeDocument` so edits in the active
    /// tab refresh the editor pane regardless of which document AppKit
    /// originally bound to `self.document`.
    private func updatePreviewFromDocument() {
        guard !isUpdatingContent else { return }
        guard let document = activeMarkdownDocument else { return }
        
        guard document.documentKind.isMarkdown else {
            // Code files: update source view directly
            contentContainer?.displayCodeContent(document.markdownContent)
            return
        }
        if let renderedContent = document.renderedContent {
            contentContainer?.updatePreviewContent(renderedContent,
                                                   rawMarkdown: document.markdownContent)
            return
        }
        // **SV-2 (2026-08-24):** a nil render used to end the update here,
        // silently. This is the live-preview pipeline's only delivery point, so
        // whenever `renderedContent` was nil the preview simply stopped
        // tracking the editor — no error, no spinner, indistinguishable from
        // broken sync.
        //
        // nil is reachable while the user is actively typing:
        // `MarkdownDocument.willDeactivate()` drops the render to reclaim
        // memory, `markRenderStale()` drops it on a theme change, and
        // `performAsyncParse`'s completion discards its result outright when
        // the content hash moved while it was parsing (i.e. the user typed
        // during the parse). In each case the *next* notification is what must
        // recover, and asking for a parse is what makes one arrive.
        //
        // `performAsyncParseIfNeeded()` is the right request: idempotent,
        // no-ops when a render already exists, and stays off the main thread —
        // so this cannot become a synchronous-parse freeze.
        document.performAsyncParseIfNeeded()
    }
    
    /// Observes document content changes for syncing.
    /// Subscribes to changes on ALL documents (not just `self.document`)
    /// so edits in any workspace tab can trigger a refresh when that
    /// tab is the active one.
    private func observeDocumentChanges() {
        NotificationCenter.default.removeObserver(
            self,
            name: .documentContentDidChange,
            object: nil
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentContentDidChange(_:)),
            name: .documentContentDidChange,
            object: nil
        )
    }
    
    @objc private func documentContentDidChange(_ notification: Notification) {
        // Only forward edits from the currently-active workspace
        // document — edits in inactive tabs don't repaint the editor.
        guard let changed = notification.object as? MarkdownDocument else {
            updatePreviewFromDocument()
            return
        }
        if changed === workspace.activeDocument {
            updatePreviewFromDocument()
        }
    }
    
    /// Called when the document re-renders (e.g., theme change).
    func documentDidRerender() {
        updateContent()
    }
    
    /// Called when the document's kind changes (e.g., after Save As with a new extension).
    /// Reconfigures the content container for the new document kind.
    func documentKindDidChange() {
        guard let document = activeMarkdownDocument else { return }
        
        // Reset the configuration flag so configure() logic can be reapplied
        hasConfiguredForDocument = false
        
        // Reconfigure the container for the new kind
        contentContainer?.reconfigure(for: document.documentKind)
        contentContainer?.sourceViewController?.highlightLanguage = document.documentKind.highlightLanguage
        hasConfiguredForDocument = true
        
        // Update content display for the new kind
        updateContent()
    }
    
    /// Updates the tab tooltip with the full file path or "Untitled".
    /// Reads from `workspace.activeDocument` so it tracks the active
    /// tab rather than the original AppKit-bound document.
    func updateTabTooltip() {
        guard let window = window else { return }
        let document = activeMarkdownDocument
        window.tab.toolTip = document?.fileURL?.path ?? "Untitled"
    }
    
    // MARK: - View Mode Toggle

    /// **Bug 3 (2026-05-23):** Toggles side-by-side split view (source
    /// pane on the left, preview pane on the right, draggable divider
    /// between them). Wired to ⌘\ via the View menu / responder
    /// chain. No-op for documents that don't support preview.
    ///
    /// **Naming note (2026-05-23):** The action is prefixed
    /// `editorio…` (matching `editorioToggleSidebar`,
    /// `editorioToggleFindBar`, etc.) so the selector cannot collide
    /// with any AppKit standard action. The earlier name
    /// `toggleSplitView:` was being intercepted by AppKit's
    /// auto-generated split-view machinery on the responder chain
    /// before reaching this implementation, which prevented
    /// `validateMenuItem(_:)` from running and left the menu item
    /// permanently enabled regardless of `documentKind`.
    @objc func editorioToggleSplitView(_ sender: Any?) {
        // Markdown only — split is meaningless on plain-text / source code.
        guard let activeDoc = activeMarkdownDocument,
              activeDoc.documentKind.supportsPreview else { return }
        // **Bug 3 (preview-size ceiling):** if the document is past the
        // 10 MB markdown ceiling, the preview is unavailable. Don't
        // open a split view that would be permanently empty on the
        // right.
        if activeDoc.markdownPreviewDisabledForSize { return }
        contentContainer?.toggleSplitView()
    }

    /// Whether split view is currently active.
    var isShowingSplitView: Bool {
        return contentContainer?.isSplitView ?? false
    }

    /// Toggles between preview and source view.
    @objc func toggleSourceView() {
        // Toggle is bound to the active workspace tab (non-markdown can't toggle).
        guard activeMarkdownDocument?.documentKind.supportsPreview == true else { return }
        // When switching from source to preview, sync the content first with synchronous parsing
        if contentContainer?.isShowingSource == true {
            syncSourceToDocumentSync()
        }
        contentContainer?.toggleSourceView()
    }
    
    /// Syncs the current source view content to the document synchronously.
    /// This ensures the preview has the latest rendered content when switching views.
    ///
    /// **Bug 2 fix (2026-05-23):** the previous implementation relied on
    /// `MarkdownDocument.updateContent(_:immediately:)` to trigger a sync
    /// re-parse. That method early-returns when `currentText ==
    /// markdownContent`, which is *always* true on this path because
    /// `applyIncrementalEdit(_:)` keeps the document's text in sync with
    /// the editor on every keystroke. As a result `parseContentSync()`
    /// was never called and `renderedContent` stayed at whatever the
    /// last debounced background parse produced — usually the stale
    /// pre-edit version. The user only ever saw their changes after
    /// saving (which forced a fresh parse via the save path).
    /// Fix: bypass the equality guard and call
    /// `flushPendingParseSync()` directly so the preview is always
    /// fresh on the next paint.
    private func syncSourceToDocumentSync() {
        guard let source = contentContainer?.sourceViewController else { return }
        let currentText = source.currentText
        
        // CRITICAL: Use workspace.activeDocument (the currently visible tab),
        // NOT self.document (the first document ever opened in this window).
        guard let document = activeMarkdownDocument else {
            return
        }
        isUpdatingContent = true
        defer { isUpdatingContent = false }
        // Belt-and-suspenders: if the editor's text and the document's
        // canonical text differ for any reason (e.g. an in-flight
        // incremental edit hasn't been applied yet), flush them
        // through the canonical funnel before parsing.
        if currentText != document.markdownContent {
            document.applyReplaceAll(currentText)
        }
        // Force a parse + render so `renderedContent` reflects every keystroke
        // since the last debounced parse. Size-gated inside
        // `flushPendingParseSync` (UX-07A) — sync when cheap, async otherwise.
        document.flushPendingParseSync()
        // **UX-07A fix (2026-08-24):** the preview push that used to live here
        // was removed. `toggleSourceView()` calls this method and then
        // immediately calls `contentContainer?.toggleSourceView()`, whose
        // `performViewSwitch(toSource: false)` pushes `doc.renderedContent`
        // itself — so pushing here made every toggle pay two full
        // `EditorTextView.setString` calls over the same string (~250 ms per MB
        // each on a 5 MB document). The switch is the single owner of the push.
    }
    
    /// Returns whether source view is currently visible.
    var isShowingSource: Bool {
        return contentContainer?.isShowingSource ?? false
    }
    
    /// Returns the current editor text for syncing before save.
    /// In source mode, reads from the source editor. In preview mode,
    /// the source editor still holds the canonical text.
    var currentSourceText: String? {
        return contentContainer?.sourceViewController?.currentText
    }
    
    // MARK: - Minimap Toggle
    //
    // The minimap actions and their menu validation live in
    // `DocumentWindowController+Minimap.swift` (extracted 2026-09-16): this
    // file is over the CONTRIBUTING.md, "File size limits" cap and may not grow.
    
    // MARK: - Zoom Controls
    
    @objc func zoomIn() {
        contentContainer?.zoomIn()
    }
    
    @objc func zoomOut() {
        contentContainer?.zoomOut()
    }
    
    @objc func resetZoom() {
        contentContainer?.resetZoom()
    }
    
    // MARK: - Touch Bar
    
    /// Build a Touch Bar for the document window. Spec §18.
    /// Provides quick access to View Source toggle, Save, and Find.
    override func makeTouchBar() -> NSTouchBar? {
        let bar = NSTouchBar()
        bar.delegate = self
        bar.customizationIdentifier = NSTouchBar.CustomizationIdentifier("com.editorio.document.touchbar")
        bar.defaultItemIdentifiers = [
            .editorioToggleSource, .editorioSave, .editorioFind, .otherItemsProxy,
        ]
        bar.customizationAllowedItemIdentifiers = bar.defaultItemIdentifiers
        return bar
    }
    
    // MARK: - Navigation Actions
    
    /// Shared modal panels (lazy-init).
    private static let goToLinePanel = GoToLinePanel()
    private static let palettePanel  = FuzzyPalettePanel()
    
    /// Wired to ⌃G via the menu — prompts for a line number and jumps to it.
    @objc func showGoToLinePanel(_ sender: Any?) {
        guard let source = contentContainer?.sourceViewController else {
            NSSound.beep()
            return
        }
        Self.goToLinePanel.prompt(over: window) { line, col in
            source.jumpTo(line: line, column: col)
        }
    }
    
    /// Wired to ⌘P via the menu — fuzzy file picker over open + recent files.
    @objc func showQuickOpenPanel(_ sender: Any?) {
        var items: [PaletteItem] = []
        var seen = Set<URL>()
        // Open documents.
        for doc in NSDocumentController.shared.documents {
            guard let url = doc.fileURL else { continue }
            if seen.insert(url).inserted {
                items.append(PaletteItem(
                    id: url.absoluteString,
                    title: url.lastPathComponent,
                    subtitle: url.deletingLastPathComponent().path,
                    action: { _ = NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
                ))
            }
        }
        // Recent documents.
        for url in NSDocumentController.shared.recentDocumentURLs {
            if seen.insert(url).inserted {
                items.append(PaletteItem(
                    id: url.absoluteString,
                    title: url.lastPathComponent,
                    subtitle: url.deletingLastPathComponent().path,
                    action: { _ = NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
                ))
            }
        }
        // Sibling files of the current document (1 level deep).
        if let currentURL = (document as? MarkdownDocument)?.fileURL {
            let dir = currentURL.deletingLastPathComponent()
            if let entries = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles]) {
                for url in entries where (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                    if seen.insert(url).inserted {
                        items.append(PaletteItem(
                            id: url.absoluteString,
                            title: url.lastPathComponent,
                            subtitle: dir.path,
                            action: { _ = NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in } }
                        ))
                    }
                }
            }
        }
        Self.palettePanel.show(title: "Quick Open", placeholder: "Search files…", items: items, over: window)
    }
    
    /// Wired to ⌘⇧P via the menu — fuzzy command palette over the menu hierarchy.
    @objc func showCommandPalette(_ sender: Any?) {
        let commands = CommandRegistry.collectAllCommands(from: NSApp.mainMenu)
        Self.palettePanel.show(title: "Command Palette", placeholder: "Search commands…", items: commands, over: window)
    }
    
    /// Wired to ⌘⇧F via the menu — project-wide cancellable text search.
    /// Search root is the directory of the current document (sidebar root).
    @objc func showProjectSearchPanel(_ sender: Any?) {
        guard let docURL = (document as? MarkdownDocument)?.fileURL else {
            // Fallback: prompt for a directory.
            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.title = "Choose Project Folder for Search"
            panel.beginSheetModal(for: window!) { [weak self] response in
                guard response == .OK, let dir = panel.url else { return }
                self?.runProjectSearchQueryPrompt(in: dir)
            }
            return
        }
        runProjectSearchQueryPrompt(in: docURL.deletingLastPathComponent())
    }
    
    private func runProjectSearchQueryPrompt(in root: URL) {
        let alert = NSAlert()
        alert.messageText = "Project Search"
        alert.informativeText = "Search for text in: \(root.path)"
        let input = NSTextField(frame: NSRect(x: 0, y: 0, width: 300, height: 24))
        input.placeholderString = "Query (use /pattern/ for regex)"
        alert.accessoryView = input
        alert.addButton(withTitle: "Search")
        alert.addButton(withTitle: "Cancel")
        guard let window = window else { return }
        alert.beginSheetModal(for: window) { [weak self] response in
            guard response == .alertFirstButtonReturn else { return }
            let raw = input.stringValue
            guard !raw.isEmpty else { return }
            let isRegex = raw.hasPrefix("/") && raw.hasSuffix("/") && raw.count > 2
            let query = isRegex ? String(raw.dropFirst().dropLast()) : raw
            self?.runProjectSearch(query: query, regex: isRegex, in: root)
        }
    }
    
    private func runProjectSearch(query: String, regex: Bool, in root: URL) {
        let token = ProjectSearchToken()
        var hits: [ProjectSearchHit] = []
        let queue = DispatchQueue(label: "com.editorio.search", qos: .userInitiated)
        queue.async {
            ProjectSearchEngine.search(query: query, in: root, regex: regex, token: token) { hit in
                hits.append(hit)
                if hits.count >= 500 { token.cancel() }
            }
            DispatchQueue.main.async { [weak self] in
                self?.presentSearchResults(hits, query: query)
            }
        }
    }
    
    private func presentSearchResults(_ hits: [ProjectSearchHit], query: String) {
        let items = hits.map { hit in
            PaletteItem(
                id: "\(hit.url.path):\(hit.lineNumber)",
                title: hit.preview.trimmingCharacters(in: .whitespaces),
                subtitle: "\(hit.url.lastPathComponent):\(hit.lineNumber)",
                action: { [weak self] in
                    NSDocumentController.shared.openDocument(withContentsOf: hit.url, display: true) { doc, _, _ in
                        guard let docWC = (doc as? MarkdownDocument)?.windowControllers.first as? DocumentWindowController else { return }
                        DispatchQueue.main.async {
                            docWC.contentContainer?.sourceViewController?.jumpTo(line: hit.lineNumber)
                        }
                    }
                    _ = self
                }
            )
        }
        Self.palettePanel.show(
            title: "Search results — \(hits.count) hit(s) for \(query)",
            placeholder: "Filter results…",
            items: items,
            over: window
        )
    }
    
    // MARK: - Sidebar
    
    /// Wired to ⌘B / ⌘\ via the View menu.
    /// Toggle the project sidebar visibility. Wired to ⌘B via the
    /// View menu (responder chain). Renamed from `toggleSidebar(_:)`
    /// to avoid clashing with AppKit's built-in
    /// `NSSplitViewController.toggleSidebar(_:)` and
    /// `NSWindow.toggleSidebar(_:)` selectors — both of which are
    /// auto-validated by AppKit and disable themselves when no
    /// sidebar split-item is present (which produced the
    /// "permanently greyed-out" View menu the user reported on
    /// 2026-05-21). With a unique selector the responder chain
    /// dispatch lands directly on this method and our
    /// `validateMenuItem(_:)` returns true unconditionally.
    @objc func editorioToggleSidebar(_ sender: Any?) {
        contentContainer?.toggleSidebar()
    }
    
    // MARK: - Find Bar
    
    /// Wired to ⌘F via the Find submenu. Toggles the custom EditorioFindBar.
    @objc func toggleEditorioFindBar(_ sender: Any?) {
        contentContainer?.toggleFindBar(sender)
    }

    /// Wired to ⌥⌘F via the Find submenu. Opens the EditorioFindBar
    /// with the replace row expanded so the user gets a full
    /// find-and-replace UI.
    @objc func toggleEditorioFindReplaceBar(_ sender: Any?) {
        contentContainer?.toggleFindReplaceBar(sender)
    }
    
    /// Wired to ⌘G — advances to the next match in the active find session.
    @objc func editorioFindNext(_ sender: Any?) {
        guard let bar = contentContainer?.findBar else {
            // No find bar open — open it so ⌘G has somewhere to go.
            contentContainer?.showFindBar()
            return
        }
        contentContainer?.findBarDidRequestNext(bar)
    }
    
    /// Wired to ⇧⌘G — advances to the previous match.
    @objc func editorioFindPrevious(_ sender: Any?) {
        guard let bar = contentContainer?.findBar else {
            contentContainer?.showFindBar()
            return
        }
        contentContainer?.findBarDidRequestPrevious(bar)
    }
    
    /// Wired to ⌘⇧O — show the document symbol outline in the palette.
    @objc func showSymbolOutline(_ sender: Any?) {
        guard let source = contentContainer?.sourceViewController else { return }
        let language = (document as? MarkdownDocument)?.documentKind.highlightLanguage ?? "plaintext"
        let symbols = SymbolOutline.symbols(in: source.textView.string, language: language)
        let items: [PaletteItem] = symbols.map { sym in
            let prefix: String
            switch sym.kind {
            case .heading(let level): prefix = String(repeating: "#", count: level) + " "
            case .function:           prefix = "ƒ "
            case .type:               prefix = "T "
            case .unknown:            prefix = ""
            }
            return PaletteItem(
                id: "\(sym.lineNumber):\(sym.name)",
                title: prefix + sym.name,
                subtitle: "Line \(sym.lineNumber)",
                action: { [weak source] in
                    source?.jumpTo(line: sym.lineNumber)
                }
            )
        }
        Self.palettePanel.show(
            title: "Symbol Outline",
            placeholder: "Search symbols…",
            items: items,
            over: window
        )
    }
    
    /// Wired to ⌃Tab / ⌃⇧Tab via the View menu — cycle to next/previous file in the sidebar.
    @objc func sidebarSelectNext(_ sender: Any?) {
        contentContainer?.sidebarViewController?.selectNext()
    }
    
    @objc func sidebarSelectPrevious(_ sender: Any?) {
        contentContainer?.sidebarViewController?.selectPrevious()
    }
    
    // MARK: - Split View (⌘⇧L)
    
    /// Opens the current document URL in a brand-new window/tab.
    /// True multi-pane split-view editing is out of scope for this milestone;
    /// duplicating the window achieves the spec's user-visible goal of
    /// "Split-view editor panes" by giving the user two independent viewports.
    @objc func splitEditorPane(_ sender: Any?) {
        guard let url = (document as? MarkdownDocument)?.fileURL else {
            // Fall back to a brand-new untitled document.
            NSDocumentController.shared.newDocument(nil)
            return
        }
        // Force a separate window (not a tab) so the user gets a real second viewport.
        if let newWindow = window?.tabGroup?.windows.first {
            _ = newWindow
        }
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
    }
    
    // MARK: - Distraction-free mode (⌘⇧D)

    /// Owns the snapshot / apply / restore state machine. Extracted to
    /// `Views/Components/DistractionFreeController.swift` — this file is
    /// over the CONTRIBUTING.md, "File size limits" cap and may not grow.
    private let distractionFree = DistractionFreeController()

    /// Whether distraction-free mode is currently active.
    var isDistractionFree: Bool { distractionFree.isActive }

    /// Hides every piece of chrome around the editor: sidebar, minimap,
    /// bottom status bar, in-window tab bar, and the window's title text.
    /// Pressing ⌘⇧D again restores exactly what was visible beforehand.
    ///
    /// **Restore rule:** the pre-entry snapshot wins. Toggling something
    /// manually while distraction-free is active (⌘B for a peek at the
    /// sidebar, say) does *not* rewrite the baseline — exiting always
    /// returns the window to how it looked before entering, so ⌘⇧D is
    /// exactly reversible without the user having to remember what they
    /// touched in between.
    ///
    /// The titlebar is intentionally only *dimmed* (title text hidden,
    /// titlebar transparent), not removed — see
    /// `DistractionFreeController.applyTitlebarChrome` for why stripping
    /// `.titled` is unsafe in this window.
    @objc func toggleDistractionFree(_ sender: Any?) {
        distractionFree.toggle(container: contentContainer, window: window)
    }
    
    // MARK: - Tab Bar

    /// Toggle the active tab's display mode (Source ↔ Preview). Wired
    /// to ⌘⇧V via the menu / responder chain. No-op if the active
    /// document doesn't support preview rendering.
    @objc func toggleTabBarDisplayMode(_ sender: Any?) {
        contentContainer?.tabBarView?.toggleDisplayMode()
    }

    /// Cycle to the next tab in the bar (wraps). Wired to ⌘⇧]. Falls
    /// through to AppKit's `selectNextTab(_:)` when only one window is
    /// in the group, mirroring the system shortcut.
    @objc func selectNextTabBarTab(_ sender: Any?) {
        contentContainer?.tabBarView?.viewModel.cycleActiveTab(by: 1)
    }

    /// Cycle to the previous tab in the bar (wraps). Wired to ⌘⇧[.
    @objc func selectPreviousTabBarTab(_ sender: Any?) {
        contentContainer?.tabBarView?.viewModel.cycleActiveTab(by: -1)
    }

    /// Activate the Nth tab (1-indexed). Sender is expected to be an
    /// NSMenuItem whose `tag` carries the 1-based index; passing 0
    /// activates the last tab (Cmd+0 parity).
    @objc func activateTabBarTab(_ sender: Any?) {
        let index = (sender as? NSMenuItem)?.tag ?? 1
        contentContainer?.tabBarView?.viewModel.activateTab(at: index)
    }

    // MARK: - Tab / Window Close (Part III)

    /// **Close the active tab.** Wired to `Cmd+W` via the File menu
    /// (responder chain). Per-tab state architecture:
    ///
    ///   * Asks the active document to confirm close (NSDocument's
    ///     standard save sheet runs when `isDocumentEdited == true`).
    ///   * Removes the document from the workspace.
    ///   * **Last-tab rule (2026-05-21 update):** If the workspace
    ///     would be left with zero real documents, close the entire
    ///     window instead of inserting a placeholder. This means
    ///     `Cmd+W` on the last tab closes the window — and on macOS,
    ///     when the last window closes, the app terminates (see
    ///     `applicationShouldTerminateAfterLastWindowClosed`). This
    ///     replaces the previous behaviour where `Cmd+W` on the last
    ///     tab would create an `Untitled` placeholder, and pressing
    ///     `Cmd+W` again would create another `Untitled 2`, etc.,
    ///     with no way to actually quit the app via `Cmd+W`.
    @objc func closeActiveTab(_ sender: Any?) {
        guard !workspace.documents.isEmpty,
              let activeDoc = workspace.activeDocument else {
            // Nothing to close — silent no-op (acceptance test 30).
            return
        }
        // Last-tab rule: closing the only remaining tab closes the
        // entire window. We still ask `canClose` first so dirty-doc
        // save sheets run — but on confirm, route to `closeWindow`
        // instead of the per-tab close path so the placeholder rule
        // never fires.
        if workspace.documents.count == 1 {
            activeDoc.canClose(
                withDelegate: self,
                shouldClose: #selector(workspaceDocumentDidConfirmCloseLastTab(_:shouldClose:contextInfo:)),
                contextInfo: nil
            )
            return
        }
        activeDoc.canClose(
            withDelegate: self,
            shouldClose: #selector(workspaceDocumentDidConfirmClose(_:shouldClose:contextInfo:)),
            contextInfo: nil
        )
    }

    /// `NSDocument.canClose(...)` callback for the **last-tab** path
    /// (2026-05-21 update). On confirm, close the document and the
    /// host window — relying on `applicationShouldTerminateAfterLast
    /// WindowClosed` returning true to terminate the app when this
    /// is the only window. This produces the natural Mac behaviour:
    /// `Cmd+W` on the last tab quits the app instead of looping
    /// through `Untitled`/`Untitled 2`/`Untitled 3` placeholders.
    @objc func workspaceDocumentDidConfirmCloseLastTab(
        _ document: NSDocument,
        shouldClose: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        guard shouldClose else { return }
        guard let mdDoc = document as? MarkdownDocument else { return }
        // Remove the closing doc from the workspace WITHOUT relying
        // on the placeholder rule — set the active index to a sentinel
        // and remove the document directly via the workspace's
        // close-without-placeholder helper.
        workspace.removeWithoutPlaceholder(mdDoc)
        document.close()
        NSDocumentController.shared.removeDocument(document)
        // Close the host window. With
        // `applicationShouldTerminateAfterLastWindowClosed = true`,
        // the app exits cleanly when this was the only window; if
        // the user had a second tear-off window open, only this one
        // closes and the app stays alive.
        window?.close()
    }

    /// `NSDocument.canClose(...)` callback — finalise the close once
    /// the user confirms (or always, when there's nothing dirty).
    /// Internal (not private) so the regression test for the
    /// "closing leftmost tab kills window" bug can drive the exact
    /// same callback path the UI uses without standing up a real
    /// modal save sheet.
    @objc func workspaceDocumentDidConfirmClose(
        _ document: NSDocument,
        shouldClose: Bool,
        contextInfo: UnsafeMutableRawPointer?
    ) {
        guard shouldClose else { return }
        guard let mdDoc = document as? MarkdownDocument,
              let idx = workspace.index(of: mdDoc) else { return }
        workspace.close(at: idx)
        // Transfer any window controllers hosted by the closing doc
        // onto the new active document BEFORE `document.close()` so
        // closing the AppKit-bound (leftmost) tab doesn't tear down
        // this window. See `WorkspaceController.transferWindowControllers
        // (from:)`.
        workspace.transferWindowControllers(from: mdDoc)
        document.close()
        NSDocumentController.shared.removeDocument(document)
    }

    /// **Close the entire window.** Wired to `Cmd+Shift+W` via File →
    /// Close Window. Asks every document in the workspace to close
    /// (with save sheets if dirty), then closes the host window. Per
    /// the Part III contract, the app does not terminate when the
    /// last window closes — `applicationShouldTerminateAfterLastWindow
    /// Closed(_:)` returns `false`.
    @objc func closeWindow(_ sender: Any?) {
        // Iterate a copy because `workspace.close(at:)` mutates the
        // backing array.
        let docs = workspace.documents
        var anyDirty = false
        for doc in docs where doc.isDocumentEdited {
            anyDirty = true
            break
        }
        // Fast path — nothing dirty: just close the window.
        if !anyDirty {
            workspaceCloseAllAndCloseWindow(docs)
            return
        }
        // Dirty path: route through `closeAllDocuments(...)` so the
        // standard save sheet sequence runs.
        NSDocumentController.shared.closeAllDocuments(
            withDelegate: self,
            didCloseAllSelector: #selector(allDocumentsDidClose(_:didCloseAll:contextInfo:)),
            contextInfo: nil
        )
    }

    @objc private func allDocumentsDidClose(_ controller: NSDocumentController,
                                             didCloseAll: Bool,
                                             contextInfo: UnsafeMutableRawPointer?) {
        guard didCloseAll else { return }
        window?.close()
    }

    /// Tear down a list of documents (close each, remove from
    /// `NSDocumentController`) and then close the host window.
    private func workspaceCloseAllAndCloseWindow(_ docs: [MarkdownDocument]) {
        for doc in docs {
            doc.close()
            NSDocumentController.shared.removeDocument(doc)
        }
        window?.close()
    }

    
    // MARK: - Keyboard Handling
    
    // NOTE: Removed keyDown override that was intercepting keyboard events.
    // Menu keyboard shortcuts should flow through the responder chain automatically.
    // Vim-style navigation is handled by PreviewViewController when it's first responder.
    
    // MARK: - Menu Validation
    
    @objc func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        let activeDoc = activeMarkdownDocument
        let isMarkdown = activeDoc?.documentKind.isMarkdown ?? false
        
        if menuItem.action == #selector(toggleSourceView) {
            menuItem.title = isShowingSource ? "View Preview" : "View Source"
            // **UX-05 fix (2026-08-24):** oversized Markdown no longer DISABLES
            // this item. Disabling it made AppKit swallow ⌘U entirely — the
            // keystroke never reached `toggleSourceView`, so the app could not
            // explain itself and the user got literal silence (measured: the
            // key_down was logged, no handler ran). The item stays enabled and
            // `ContentContainerViewController.toggleSourceView` refuses with a
            // beep plus a status-bar flash naming the 10 MB ceiling. The parse
            // storm the disable was protecting against is still prevented —
            // by that same guard, which is the authoritative one.
            return isMarkdown
        }
        // **Bug 3 (2026-05-23):** "Side by Side" — checkmark when active.
        // Disabled for non-Markdown / oversized markdown documents.
        if menuItem.action == #selector(editorioToggleSplitView(_:)) {
            menuItem.state = isShowingSplitView ? .on : .off
            let oversized = activeDoc?.markdownPreviewDisabledForSize ?? false
            return isMarkdown && !oversized
        }
        // "Hide Minimap" / "Show Minimap" title mirroring, plus the
        // behaviour-only `toggleMinimap` selector, are validated in
        // `DocumentWindowController+Minimap.swift`.
        if let handled = validateMinimapMenuItem(menuItem) { return handled }
        if menuItem.action == #selector(editorioToggleSidebar(_:)) {
            // Reflect current visibility so the View menu reads
            // "Hide Sidebar" / "Show Sidebar" matching state. Default
            // launch state is hidden, so the first appearance reads
            // "Show Sidebar" — see ContentContainerViewController
            // viewDidLoad (sidebar visibility default 2026-05-21).
            let visible = contentContainer?.isShowingSidebar ?? false
            menuItem.title = visible ? "Hide Sidebar" : "Show Sidebar"
            return true
        }
        // Disable ⌥⌘F (Find and Replace) when the read-only preview text view is
        // first responder. Replace can't function on a non-editable view, so the
        // command would be misleading. Plain Find (⌘F) and navigation remain
        // available. Note: PlainTextCopyTextView also returns false for this
        // action via validateUserInterfaceItem(_:); this WC-level check is a
        // belt-and-suspenders defence and a single place to find this rule.
        if menuItem.action == #selector(NSTextView.performTextFinderAction(_:)),
           menuItem.tag == NSTextFinder.Action.showReplaceInterface.rawValue {
            if let firstResponder = window?.firstResponder as? NSTextView,
               firstResponder.isEditable == false {
                return false
            }
        }
        // Find and Replace (⌥⌘F) — always enabled. Replace requires
        // the source view (preview is read-only); the handler in
        // `toggleEditorioFindReplaceBar(_:)` switches to source mode
        // if the current pane is preview, so the menu item never
        // needs to be greyed out for the user.
        if menuItem.action == #selector(toggleEditorioFindReplaceBar(_:)) {
            return true
        }
        // Pass unhandled items up the responder chain
        return true
    }
    
    // MARK: - NSWindowDelegate
    
    func windowShouldClose(_ sender: NSWindow) -> Bool {
        #if DEBUG
        NSLog("[DEBUG] windowShouldClose called - window: \(sender), document: \(String(describing: document))")
        #endif
        
        // IMPORTANT: For NSDocument-based apps, returning true allows the standard close mechanism.
        // NSDocument will handle dirty state, save dialogs, etc.
        return true
    }
    
    // Ensure the window can receive close events
    override func responds(to aSelector: Selector!) -> Bool {
        if aSelector == #selector(windowShouldClose(_:)) {
            #if DEBUG
            NSLog("[DEBUG] responds(to:) called for windowShouldClose - returning true")
            #endif
            return true
        }
        return super.responds(to: aSelector)
    }
    
    func windowWillClose(_ notification: Notification) {
        // Persist window frame for next launch
        if let frame = window?.frame {
            WindowStateManager.shared.saveWindowFrame(frame)
        }
        
        // Unregister from the open-document registry so other windows'
        // TabBarView instances stop showing this window as a tab.
        if let window = window {
            OpenDocumentRegistry.shared.unregister(window)
        }
        
        NotificationCenter.default.removeObserver(self, name: .documentContentDidChange, object: document)
        NotificationCenter.default.removeObserver(self, name: .themeDidChange, object: nil)
    }
}

// MARK: - ContentContainerDelegate

extension DocumentWindowController: ContentContainerDelegate {

    func contentContainer(_ container: ContentContainerViewController, didChangeContent content: String) {
        guard !isUpdatingContent else { return }

        // **Per-tab edit funnel** — route edits to the workspace's
        // active document, not `self.document` (which is whatever
        // AppKit bound first and never changes for the lifetime of
        // the window). Routing through `self.document` was the root cause of
        // "tabs share content".
        let target = activeMarkdownDocument
        if let document = target {
            // **Cross-tab race guard (2026-05-21 — ISSUE-001):** when
            // the large-file editor's mirror still holds the previous
            // tab's content, `content` here is that previous tab's
            // text — pushing it into the active document would
            // overwrite its `markdownContent` wholesale (the original
            // ISSUE-001 corruption signature). Drop the update; the
            // pending `displayContent` will repopulate the editor and
            // genuine subsequent edits will route correctly. Mirrors
            // the matching guard on the incremental-edit path below.
            if let editor = container.sourceViewController?.largeFileEditor,
               editor.currentDocumentID != ObjectIdentifier(document) {
                PerfLogger.action("full_content_dropped", [
                    "reason": "editor_mirror_mismatch",
                    "active": document.displayName,
                    "incoming_len": String((content as NSString).length),
                    "doc_len": String((document.markdownContent as NSString).length),
                ])
                return
            }
            isUpdatingContent = true
            document.updateContent(content)
            isUpdatingContent = false
        }
    }

    /// Incremental edit hook — called per keystroke / IME / paste / undo.
    /// Routes the `TextEdit` directly to
    /// `MarkdownDocument.applyIncrementalEdit(_:)`, bypassing the
    /// per-edit O(N) full-string handoff that caused the source-mode
    /// editing slowdown (`docs/design/source-editing-performance.md`).
    ///
    /// `fullText` is *not* invoked on the document path — that is the
    /// whole point. It stays in the protocol as the safety net for
    /// fallback callers (tests, future adopters).
    ///
    /// **Cross-tab race fix (2026-05-21 — ISSUE-001):** When the user
    /// cycles tabs faster than the source pane can repopulate (for
    /// large markdown files, `displayContent` is dispatched async on
    /// the main runloop after `applyDocument`), there is a window
    /// where:
    ///   • `workspace.activeDocument` already points at the NEW tab's
    ///     document.
    ///   • The shared `LargeFileEditor` still holds the PREVIOUS
    ///     tab's content (`currentDocumentID` lags behind).
    /// A keystroke that lands during this window fires
    /// `willChangeTextIn` against the previous tab's mirror — its
    /// `TextEdit.range` is in stale coordinates. Forwarding that edit
    /// to `workspace.activeDocument.applyIncrementalEdit(_:)` would
    /// splice the typed character into the WRONG document at an
    /// arbitrary offset and dirty it for autosave / save. The bug
    /// surfaces as silent file corruption on the next save (sibling
    /// tab gets typed garbage, or full-content replacement when the
    /// `setContent` path was straddling the gap).
    /// Guard: drop the edit when the editor's `currentDocumentID`
    /// does not match the workspace's active document's identity.
    /// The next `displayContent` will repopulate the editor for the
    /// active doc and the user will see their typing on the
    /// (correct) tab they intended.
    func contentContainer(_ container: ContentContainerViewController,
                          didApplyEdit edit: TextEdit,
                          fullText: () -> String) {
        guard !isUpdatingContent else { return }
        let target = activeMarkdownDocument
        guard let document = target else {
            // No document — fall back to the legacy hook so the rest of
            // the pipeline (find-bar, tab dirty dot, etc.) still gets
            // wired up. This branch should not fire in production.
            contentContainer(container, didChangeContent: fullText())
            return
        }
        // Cross-tab race guard: bail if the editor is showing a
        // different document. See doc-comment above.
        if let editor = container.sourceViewController?.largeFileEditor,
           editor.currentDocumentID != ObjectIdentifier(document) {
            PerfLogger.action("incremental_edit_dropped", [
                "reason": "editor_mirror_mismatch",
                "active": document.displayName,
                "loc": String(edit.range.location),
                "ins_len": String((edit.replacement as NSString).length),
            ])
            return
        }
        isUpdatingContent = true
        document.applyIncrementalEdit(edit)
        isUpdatingContent = false
    }
}

// MARK: - SavePanelFileTypeHandler

/// Bridges NSPopUpButton selection changes to NSSavePanel updates.
/// Retained by `DocumentWindowController.saveFileTypeHandler` while the
/// Save As sheet is open, then released when the panel dismisses.
class SavePanelFileTypeHandler: NSObject {
    weak var savePanel: NSSavePanel?
    
    @objc func fileTypeChanged(_ sender: NSPopUpButton) {
        guard let panel = savePanel,
              let ext = sender.selectedItem?.representedObject as? String,
              let utType = UTType(filenameExtension: ext) else { return }
        
        panel.allowedContentTypes = [utType]
        
        // Update the filename extension in the name field
        let currentName = panel.nameFieldStringValue
        let nameWithoutExt = (currentName as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(nameWithoutExt).\(ext)"
    }
}

// MARK: - Touch Bar Identifiers

extension NSTouchBarItem.Identifier {
    static let editorioToggleSource = NSTouchBarItem.Identifier("com.editorio.touchbar.toggleSource")
    static let editorioSave         = NSTouchBarItem.Identifier("com.editorio.touchbar.save")
    static let editorioFind         = NSTouchBarItem.Identifier("com.editorio.touchbar.find")
}

extension DocumentWindowController: NSTouchBarDelegate {
    func touchBar(_ touchBar: NSTouchBar, makeItemForIdentifier identifier: NSTouchBarItem.Identifier) -> NSTouchBarItem? {
        switch identifier {
        case .editorioToggleSource:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(image: NSImage(systemSymbolName: "doc.plaintext", accessibilityDescription: "Toggle Source")
                                      ?? NSImage(named: NSImage.actionTemplateName)!,
                                  target: self,
                                  action: #selector(toggleSourceView))
            item.view = button
            item.customizationLabel = "Toggle Source"
            return item
        case .editorioSave:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(image: NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Save")
                                      ?? NSImage(named: NSImage.refreshTemplateName)!,
                                  target: self,
                                  action: #selector(editorioSave(_:)))
            item.view = button
            item.customizationLabel = "Save"
            return item
        case .editorioFind:
            let item = NSCustomTouchBarItem(identifier: identifier)
            let button = NSButton(image: NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: "Find")
                                      ?? NSImage(named: NSImage.actionTemplateName)!,
                                  target: nil,
                                  action: #selector(NSTextView.performFindPanelAction(_:)))
            (button.cell as? NSButtonCell)?.tag = Int(NSFindPanelAction.showFindPanel.rawValue)
            item.view = button
            item.customizationLabel = "Find"
            return item
        default:
            return nil
        }
    }
}
