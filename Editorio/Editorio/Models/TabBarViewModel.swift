//
//  TabBarViewModel.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Owns the tab list and the
//  display-mode state for the persistent in-window tab bar. Subscribes
//  to the host window's `tabGroup`, the active theme, and per-document
//  edit notifications so the view's `refresh` callback always carries
//  the latest `tabs` / `activeTabID` snapshot.
//

import Cocoa

// MARK: - TabBarViewModelDelegate

/// Renderer-side hook. The view re-renders whenever `tabsDidChange` or
/// `activeTabDidChange` fires. Both signals coalesce into a single redraw
/// per turn of the run loop so rapid document mutations don't thrash.
protocol TabBarViewModelDelegate: AnyObject {
    /// Tabs collection changed — add/remove/reorder/title/dirty etc.
    func tabBarViewModelDidChangeTabs(_ viewModel: TabBarViewModel)

    /// Active tab changed (the one whose document is now key).
    func tabBarViewModelDidChangeActiveTab(_ viewModel: TabBarViewModel)
}

// MARK: - TabBarViewModel

/// Pure view-model: observes `window.tabGroup.windows` and exposes a
/// snapshot of `TabModel`s plus the current active-tab id and display
/// mode. All side effects (close/reorder/tear-off) flow through here so
/// the view stays dumb.
final class TabBarViewModel {

    // MARK: Public properties

    /// Snapshot of all tabs in the host window's tab group, ordered as
    /// they appear in the bar. When the group is empty (zero documents),
    /// the array contains a single placeholder model.
    private(set) var tabs: [TabModel] = [TabModel.placeholder()]

    /// `id` of the currently focused tab, or the placeholder's id when
    /// the window has no documents.
    private(set) var activeTabID: String = "placeholder"

    /// Display mode of the active tab. Mirrors `tabs[activeTab].displayMode`
    /// but kept as a separate property so the segmented control can bind
    /// to it directly without searching the array on every redraw.
    var displayMode: TabDisplayMode {
        return tabs.first(where: { $0.id == activeTabID })?.displayMode
            ?? .source
    }

    /// Whether the active tab's document supports preview rendering.
    /// Reads from `PreviewCapabilityRegistry` — the single source of
    /// truth (spec follow-up §4). Falls back to the underlying
    /// `TabModel.supportsPreview` only when the active tab's title
    /// can't be mapped to a file extension (placeholder, untitled).
    var activeTabSupportsPreview: Bool {
        return isPreviewable
    }

    /// Spec follow-up §9: `isPreviewable` is the canonical name
    /// the view binds against. Computed from the active tab's
    /// underlying file extension via `PreviewCapabilityRegistry`.
    ///
    /// **Bug 3 fix (2026-05-21):** Markdown documents above the 10 MB
    /// `markdownPreviewSizeCeiling` are forced into source-only mode
    /// — return `false` even though the registry would otherwise
    /// say they're previewable. Disables the segmented control on
    /// the tab pill so the user cannot accidentally trigger a
    /// freeze-inducing parse.
    var isPreviewable: Bool {
        // Phase 6 — workspace-driven path. Read directly from the
        // active document.
        if let workspace = workspace, let active = workspace.activeDocument {
            // Size clamp — wins over registry capability for Markdown.
            if active.markdownPreviewDisabledForSize { return false }
            if let url = active.fileURL {
                return PreviewCapabilityRegistry.shared.isPreviewable(
                    fileURL: url,
                    languageID: active.documentKind.highlightLanguage
                )
            }
            // Untitled / no fileURL: title may carry a hint.
            let nsTitle = active.displayName as NSString
            let ext = nsTitle.pathExtension
            if !ext.isEmpty {
                return PreviewCapabilityRegistry.shared.isPreviewable(extension: ext)
            }
            return active.documentKind.supportsPreview
        }
        // Legacy fall-back — registry-driven.
        guard let active = tabs.first(where: { $0.id == activeTabID }),
              !active.isPlaceholder else {
            return false
        }
        if let window = window(for: active.id),
           let document = (window.windowController as? DocumentWindowController)?.document as? MarkdownDocument,
           let url = document.fileURL {
            // Size clamp also for legacy fallback path.
            if document.markdownPreviewDisabledForSize { return false }
            return PreviewCapabilityRegistry.shared.isPreviewable(
                fileURL: url,
                languageID: document.documentKind.highlightLanguage
            )
        }
        let nsTitle = active.title as NSString
        let ext = nsTitle.pathExtension
        if !ext.isEmpty {
            return PreviewCapabilityRegistry.shared.isPreviewable(extension: ext)
        }
        return false
    }

    weak var delegate: TabBarViewModelDelegate?

    // MARK: Private state

    /// The host window. Held as a weak ref so the view model never
    /// retains the window beyond its natural lifetime. May be nil
    /// when the view-model is constructed before the window is
    /// available (e.g. inside `loadView`); call `attach(to:)` once
    /// the window exists to bind it.
    private weak var hostWindow: NSWindow?

    /// The per-window workspace. Phase 6 of the in-window-tabs
    /// refactor — when set, the bar reads `tabs` and `activeTabID`
    /// from the workspace's `documents` / `activeIndex` instead of
    /// the global `OpenDocumentRegistry`. The registry is kept as
    /// a bookkeeping side-channel and used as a fall-back when no
    /// workspace is attached (e.g. the very first window before
    /// `attach(to:)` runs).
    weak var workspace: WorkspaceController?

    /// True while we're applying an edit ourselves to avoid feedback
    /// loops from notifications we just posted.
    private var isApplyingEdit = false

    /// Coalescing flag — the next refresh is scheduled for the next
    /// run-loop iteration.
    private var pendingRefresh = false

    // MARK: Init

    /// Construct without a window — the model shows the placeholder
    /// tab and waits for `attach(to:)` to be called.
    init() {
        self.hostWindow = nil
        installNotificationObservers()
        refreshNow()
    }

    /// Convenience initialiser for callers that already have a window.
    convenience init(hostWindow: NSWindow) {
        self.init()
        attach(to: hostWindow)
    }

    /// Bind the view-model to a window. Idempotent — repeated calls
    /// with the same window are no-ops; calling with a different
    /// window rebinds.
    func attach(to window: NSWindow) {
        guard hostWindow !== window else { return }
        hostWindow = window
        refreshNow()
    }

    /// Bind the view-model to a per-window workspace (Phase 6).
    /// Once attached, the bar reads tabs from `workspace.documents`
    /// and intent calls (`activate`, `close`, `reorder`) flow into
    /// the workspace.
    func attach(to workspace: WorkspaceController) {
        guard self.workspace !== workspace else { return }
        self.workspace = workspace
        if let hostWindow = workspace.hostWindow {
            self.hostWindow = hostWindow
        }
        refreshNow()
    }
    private func installNotificationObservers() {
        let nc = NotificationCenter.default

        // Window order / focus changes drive activeTabID.
        nc.addObserver(self,
                       selector: #selector(handleKeyWindowChanged(_:)),
                       name: NSWindow.didBecomeKeyNotification,
                       object: nil)
        nc.addObserver(self,
                       selector: #selector(handleKeyWindowChanged(_:)),
                       name: NSWindow.didResignKeyNotification,
                       object: nil)
        // Open-document set composition changes (cleanup §1 round 3:
        // we no longer rely on `NSWindow.tabbedWindows`; the global
        // registry is the source of truth).
        nc.addObserver(self,
                       selector: #selector(handleRegistryChanged(_:)),
                       name: .openDocumentRegistryDidChange,
                       object: nil)
        // Document edit / kind / save state changes.
        nc.addObserver(self,
                       selector: #selector(handleDocumentChanged(_:)),
                       name: .documentContentDidChange,
                       object: nil)
        // Edited-state transitions (typing → dirty, save → clean).
        // Distinct from `.documentContentDidChange` so the preview
        // pipeline doesn't churn on save; needed because NSDocument
        // clears the edited flag through `updateChangeCount(...)` and
        // does NOT re-emit `.documentContentDidChange`. Fixes the
        // "dirty dot doesn't clear on Cmd+S" regression.
        nc.addObserver(self,
                       selector: #selector(handleDocumentChanged(_:)),
                       name: .documentEditedStateDidChange,
                       object: nil)
        // Theme switch — we don't redraw colors here, but the view's
        // delegate callback gives downstream components a convenient
        // point to repaint. Add the observer so we forward the signal.
        nc.addObserver(self,
                       selector: #selector(handleThemeChanged(_:)),
                       name: .themeDidChange,
                       object: nil)
        // Phase 6 — workspace-driven refresh. Posted by
        // `WorkspaceController.postChange()` whenever the workspace's
        // documents/activeIndex change.
        nc.addObserver(self,
                       selector: #selector(handleWorkspaceChanged(_:)),
                       name: .workspaceDidChange,
                       object: nil)
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: Notification handlers

    @objc private func handleKeyWindowChanged(_ notification: Notification) {
        // The active tab tracks whichever document window is key — if
        // any. With the registry-based model, key changes anywhere in
        // the open-document set affect us.
        let changedWindow = notification.object as? NSWindow
        if let changed = changedWindow,
           !OpenDocumentRegistry.shared.windows.contains(where: { $0 === changed }) {
            return
        }
        scheduleRefresh()
    }

    @objc private func handleRegistryChanged(_ notification: Notification) {
        scheduleRefresh()
    }

    @objc private func handleDocumentChanged(_ notification: Notification) {
        scheduleRefresh()
    }

    @objc private func handleThemeChanged(_ notification: Notification) {
        // No state to mutate, but trigger a redraw so colors update.
        delegate?.tabBarViewModelDidChangeTabs(self)
    }

    @objc private func handleWorkspaceChanged(_ notification: Notification) {
        // Only refresh when our attached workspace changed — otherwise
        // a sibling window's workspace change would also trigger us.
        if let posted = notification.object as? WorkspaceController,
           posted !== workspace {
            return
        }
        scheduleRefresh()
    }

    // MARK: Refresh

    /// Schedules a refresh on the next run-loop turn. Repeated calls
    /// within a single tick coalesce to a single recompute.
    private func scheduleRefresh() {
        guard !pendingRefresh else { return }
        pendingRefresh = true
        DispatchQueue.main.async { [weak self] in
            self?.pendingRefresh = false
            self?.refreshNow()
        }
    }

    /// Synchronous recompute. Public so tests can drive the model
    /// without waiting on the run loop.
    func refreshNow() {
        let oldTabs = tabs
        let oldActive = activeTabID

        // Phase 6 — when a workspace is attached, read from it
        // directly. This is the single source of truth for the
        // window's open documents.
        if let workspace = workspace {
            if workspace.documents.isEmpty {
                tabs = [TabModel.placeholder()]
                activeTabID = "placeholder"
            } else {
                tabs = workspace.documents.enumerated().map { _, doc in
                    TabModel(document: doc)
                }
                let safeIndex = max(0, min(workspace.activeIndex, workspace.documents.count - 1))
                activeTabID = tabs[safeIndex].id
            }
        } else {
            // Fall-back path — registry-driven. Used when the bar
            // is constructed before its workspace is attached. Same
            // logic as before Phase 6.
            let groupWindows: [NSWindow] = OpenDocumentRegistry.shared.windows
            let validWindows = groupWindows.filter { window in
                (window.windowController as? DocumentWindowController)?.document != nil
            }
            if validWindows.isEmpty {
                tabs = [TabModel.placeholder()]
                activeTabID = "placeholder"
            } else {
                tabs = validWindows.map { TabModel(window: $0) }
                let key = NSApp.keyWindow
                let activeWindow = validWindows.first { $0 === key }
                    ?? (hostWindow.flatMap { host in validWindows.first { $0 === host } })
                    ?? validWindows.first!
                activeTabID = TabModel(window: activeWindow).id
            }
        }

        // D-079: `!=` here also fired on a mode-only change, and the delegate
        // tears down and rebuilds every tab pill — which never render the mode.
        if TabModel.pillContentDiffers(oldTabs, tabs) {
            delegate?.tabBarViewModelDidChangeTabs(self)
        }
        if oldActive != activeTabID {
            delegate?.tabBarViewModelDidChangeActiveTab(self)
        }
    }

    // MARK: Intents — activate / close / tear-off

    /// Activate the tab with the given id. With a workspace attached,
    /// translate the id to a document index and call
    /// `workspace.activate(at:)`. Without one, fall back to the
    /// legacy registry-based "make this window the only visible one"
    /// behaviour.
    func activate(id: String) {
        guard id != "placeholder" else { return }
        if let workspace = workspace {
            guard let idx = tabIndex(for: id) else { return }
            workspace.activate(at: idx)
            return
        }
        if let window = window(for: id) {
            OpenDocumentRegistry.shared.makeOnlyVisible(window)
        }
    }

    /// Close the tab. With a workspace attached, ask the active
    /// document to confirm dirty close (NSDocument's standard save
    /// sheet) before invoking `workspace.close(at:)`. Without one,
    /// fall through to `NSWindow.performClose(_:)`.
    ///
    /// **Last-tab rule (2026-05-21 update):** when the workspace
    /// only holds one document and the user clicks the `×` on its
    /// tab pill, route the request to `NSWindow.performClose(_:)`
    /// so the entire window closes instead of triggering the
    /// `WorkspaceController` placeholder rule. Mirrors
    /// `DocumentWindowController.closeActiveTab(_:)`'s last-tab
    /// branch — the X button must produce the same outcome as ⌘W.
    func closeTab(id: String) {
        guard id != "placeholder" else { return }
        if let workspace = workspace, let idx = tabIndex(for: id) {
            if workspace.documents.count == 1, let host = hostWindow {
                // performClose runs the standard NSWindow close
                // path — dirty-doc save sheets fire from
                // `MarkdownDocument.canClose(...)` via
                // `DocumentWindowController.closeWindow(_:)`.
                host.performClose(nil)
                return
            }
            let doc = workspace.documents[idx]
            // Ask NSDocument to confirm the close — the standard save
            // sheet runs here when `isDocumentEdited == true`. The
            // continuation closure removes the document from the
            // workspace once the user confirms.
            doc.canClose(
                withDelegate: self,
                shouldClose: #selector(workspaceDocument(_:shouldClose:contextInfo:)),
                contextInfo: Unmanaged.passRetained(WorkspaceCloseContext(workspace: workspace, index: idx)).toOpaque()
            )
            return
        }
        if let window = window(for: id) {
            window.performClose(nil)
        }
    }

    /// Selector target for `MarkdownDocument.canClose(...)` — pulls
    /// the workspace + index from `contextInfo` and removes the doc
    /// when the user confirms (or always, when there's nothing
    /// dirty).
    @objc private func workspaceDocument(_ document: NSDocument,
                                          shouldClose: Bool,
                                          contextInfo: UnsafeMutableRawPointer?) {
        guard let raw = contextInfo else { return }
        let ctx = Unmanaged<WorkspaceCloseContext>.fromOpaque(raw).takeRetainedValue()
        guard shouldClose else { return }
        // If the workspace's document order shifted between the
        // canClose call and this callback, find the doc by identity
        // rather than by stored index.
        if let current = ctx.workspace.documents.firstIndex(where: { $0 === document as? MarkdownDocument }) {
            ctx.workspace.close(at: current)
        } else {
            ctx.workspace.close(at: min(ctx.index, ctx.workspace.documents.count - 1))
        }
        // Transfer any window controllers hosted by the closing doc
        // onto the new active document BEFORE `document.close()` so
        // closing the AppKit-bound tab doesn't tear down the host
        // window. See `WorkspaceController.transferWindowControllers
        // (from:)`.
        if let mdDoc = document as? MarkdownDocument {
            ctx.workspace.transferWindowControllers(from: mdDoc)
        }
        // Tell NSDocument to clean itself up — without this, the
        // doc lingers in `NSDocumentController.documents`.
        document.close()
        NSDocumentController.shared.removeDocument(document)
    }

    /// Close every tab except the one with the given id (matches Sublime
    /// "Close Other Tabs"). Each underlying window is asked to close;
    /// dirty-state confirmations still apply.
    func closeOtherTabs(id: String) {
        let group = OpenDocumentRegistry.shared.windows
        for window in group {
            let candidateID = TabModel(window: window).id
            if candidateID != id {
                window.performClose(nil)
            }
        }
    }

    /// Close every tab to the right of the one with the given id.
    func closeTabsToRight(id: String) {
        let group = OpenDocumentRegistry.shared.windows
        guard let pivot = group.firstIndex(where: { TabModel(window: $0).id == id }) else { return }
        // Close right-to-left so indices stay stable.
        for window in group.suffix(from: pivot + 1).reversed() {
            window.performClose(nil)
        }
    }

    /// Close every tab in the bar. Each underlying window goes through
    /// the standard close path.
    func closeAllTabs() {
        let group = OpenDocumentRegistry.shared.windows
        for window in group {
            window.performClose(nil)
        }
    }

    /// Reveal the tab's underlying file in Finder.
    func revealInFinder(id: String) {
        guard id != "placeholder" else { return }
        // Phase 6: workspace-driven path — IDs are "doc-<hash>" keyed on
        // the MarkdownDocument. The legacy `window(for:)` helper uses
        // `TabModel(window:)` IDs (no prefix) and will never match.
        if let workspace = workspace {
            guard let doc = workspace.documents.first(where: { TabModel(document: $0).id == id }),
                  let url = doc.fileURL else { return }
            NSWorkspace.shared.activateFileViewerSelecting([url])
            return
        }
        // Legacy fall-back (registry-driven path).
        guard let url = window(for: id).flatMap({
            ($0.windowController as? DocumentWindowController)?.document as? MarkdownDocument
        })?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Copy the tab's full file path to the clipboard.
    func copyPath(id: String) {
        guard id != "placeholder" else { return }
        // Phase 6: workspace-driven path.
        if let workspace = workspace {
            guard let doc = workspace.documents.first(where: { TabModel(document: $0).id == id }),
                  let path = doc.fileURL?.path else { return }
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(path, forType: .string)
            return
        }
        // Legacy fall-back (registry-driven path).
        guard let path = window(for: id).flatMap({
            ($0.windowController as? DocumentWindowController)?.document as? MarkdownDocument
        })?.fileURL?.path else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(path, forType: .string)
    }

    /// Copy the tab's project-relative path. Currently the same as the
    /// full path until a project root concept exists; written as a
    /// separate intent so it's a one-line change later.
    func copyRelativePath(id: String) {
        copyPath(id: id)
    }

    /// Tear off the tab into a new window. With cleanup §1 round 3 the
    /// windows are already separate at the system level, so "tear off"
    /// is just a no-op (each tab is already its own window). Kept as
    /// a stub for binary-compat with the existing context-menu wiring.
    func tearOff(id: String) {
        // Cleanup §1 round 3: every document window is already its
        // own NSWindow; tearing off is implicit. The window already
        // is the "torn-off" window — make it key as a UX nicety.
        if let window = window(for: id) {
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Reorder tabs. With a workspace attached, route through
    /// `workspace.reorder(from:to:)`. Without one, fall back to the
    /// legacy registry permutation.
    func reorder(fromIndex: Int, toIndex: Int) {
        if let workspace = workspace {
            workspace.reorder(from: fromIndex, to: toIndex)
            return
        }
        let group = OpenDocumentRegistry.shared.windows
        guard fromIndex >= 0, fromIndex < group.count,
              toIndex >= 0, toIndex < group.count,
              fromIndex != toIndex else { return }
        OpenDocumentRegistry.shared.reorder(fromIndex: fromIndex, toIndex: toIndex)
    }

    // MARK: Intents — display mode

    /// Set the display mode for the active tab. Persists the choice on
    /// the underlying document so subsequent renders see it. The view
    /// is responsible for actually swapping editor surfaces.
    func setDisplayMode(_ mode: TabDisplayMode) {
        // Phase 6 — workspace path.
        if let workspace = workspace, let active = workspace.activeDocument {
            guard isPreviewable || mode == .source else { return }
            TabModel.persistDisplayMode(mode, for: active)
            refreshNow()
            return
        }
        // Legacy fall-back.
        guard let id = tabs.first(where: { $0.id == activeTabID })?.id,
              !tabs.first(where: { $0.id == id })!.isPlaceholder,
              let window = window(for: id),
              let document = (window.windowController as? DocumentWindowController)?.document as? MarkdownDocument else {
            return
        }
        guard isPreviewable || mode == .source else {
            return
        }
        TabModel.persistDisplayMode(mode, for: document)
        refreshNow()
    }

    /// Toggle the display mode for the active tab (Source ↔ Preview).
    /// Returns `true` if the toggle was applied (the active tab supports
    /// preview), `false` if it was a no-op.
    @discardableResult
    func toggleDisplayMode() -> Bool {
        guard isPreviewable else { return false }
        setDisplayMode(displayMode == .preview ? .source : .preview)
        return true
    }

    // MARK: Helpers

    /// Look up the underlying NSWindow for a given tab id. Returns nil
    /// when the id no longer matches any open document window
    /// (e.g. the document was closed). Searches the global registry,
    /// not just the host window's tab group.
    func window(for id: String) -> NSWindow? {
        let group = OpenDocumentRegistry.shared.windows
        return group.first { TabModel(window: $0).id == id }
    }

    /// Map a tab `id` to its index in the workspace's `documents`
    /// array. Returns nil for the placeholder or when no workspace
    /// is attached.
    private func tabIndex(for id: String) -> Int? {
        guard let workspace = workspace else { return nil }
        return workspace.documents.firstIndex { TabModel(document: $0).id == id }
    }

    /// Index of the active tab inside `tabs`, or `nil` for the placeholder.
    var activeTabIndex: Int? {
        guard let idx = tabs.firstIndex(where: { $0.id == activeTabID }),
              !tabs[idx].isPlaceholder else { return nil }
        return idx
    }

    /// Cycle the active tab by `delta` positions, wrapping at the
    /// edges. Used by Cmd+Shift+[ / Cmd+Shift+].
    func cycleActiveTab(by delta: Int) {
        guard tabs.count > 1, delta != 0 else { return }
        let realTabs = tabs.filter { !$0.isPlaceholder }
        guard !realTabs.isEmpty else { return }
        let idx = realTabs.firstIndex { $0.id == activeTabID } ?? 0
        let count = realTabs.count
        let next = ((idx + delta) % count + count) % count
        activate(id: realTabs[next].id)
    }

    /// Activate the Nth tab (1-indexed). `n == 0` activates the last
    /// tab — matches the standard Cmd+0 shortcut.
    func activateTab(at oneBasedIndex: Int) {
        let realTabs = tabs.filter { !$0.isPlaceholder }
        guard !realTabs.isEmpty else { return }
        let idx: Int
        if oneBasedIndex == 0 {
            idx = realTabs.count - 1
        } else {
            idx = min(oneBasedIndex - 1, realTabs.count - 1)
        }
        activate(id: realTabs[idx].id)
    }

    // MARK: - Test seam

    /// Test-only seam used by the headless tab-bar tests. Production
    /// code never calls this — `tabs` is computed from
    /// `NSWindow.tabGroup.windows` via `refreshNow()`. Tests inject a
    /// synthetic state directly so we can assert layout / visibility
    /// without spinning up real documents and windows.
    func seedForTesting(tabs: [TabModel], activeIndex: Int) {
        self.tabs = tabs.isEmpty ? [TabModel.placeholder()] : tabs
        if self.tabs.isEmpty {
            self.activeTabID = "placeholder"
        } else {
            let safe = max(0, min(activeIndex, self.tabs.count - 1))
            self.activeTabID = self.tabs[safe].id
        }
    }
}

// MARK: - WorkspaceCloseContext

/// Carries the workspace + closed-tab index across the
/// `MarkdownDocument.canClose(...)` callback boundary so the dirty-
/// state save sheet runs unchanged and the workspace can finalise
/// the close once the user confirms.
private final class WorkspaceCloseContext {
    let workspace: WorkspaceController
    let index: Int
    init(workspace: WorkspaceController, index: Int) {
        self.workspace = workspace
        self.index = index
    }
}
