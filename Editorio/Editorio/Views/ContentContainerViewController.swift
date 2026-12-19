//
//  ContentContainerViewController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

/// Notification posted when minimap visibility changes
extension Notification.Name {
    static let minimapVisibilityDidChange = Notification.Name("EditorioTextMinimapVisibilityDidChange")
    /// Notification posted when split-view visibility changes (Bug 3 — 2026-05-23).
    /// `userInfo["enabled"]` is a `Bool`. Posted on the main thread.
    static let splitViewVisibilityDidChange = Notification.Name("EditorioTextSplitViewVisibilityDidChange")
}

// NOTE: `SplitDividerView` lives in
// `Views/Components/SplitDividerView.swift` (extracted 2026-08-23).

/// Delegate protocol for content container changes.
protocol ContentContainerDelegate: AnyObject {
    /// Called when the user edits the markdown content.
    func contentContainer(_ container: ContentContainerViewController, didChangeContent content: String)

    /// Incremental edit notification — forwarded from
    /// `SourceViewController` per keystroke / IME / paste / undo. Default
    /// implementation falls back to `didChangeContent` with the lazily
    /// materialised full text so existing conformers stay source
    /// compatible. The live conformer (`DocumentWindowController`) routes
    /// the edit straight to `MarkdownDocument.applyIncrementalEdit(_:)`,
    /// avoiding the per-edit O(N) full-string handoff. See
    /// `docs/design/source-editing-performance.md`.
    func contentContainer(_ container: ContentContainerViewController,
                          didApplyEdit edit: TextEdit,
                          fullText: () -> String)
}

extension ContentContainerDelegate {
    func contentContainer(_ container: ContentContainerViewController,
                          didApplyEdit edit: TextEdit,
                          fullText: () -> String) {
        contentContainer(container, didChangeContent: fullText())
    }
}

/// Container view controller that manages preview and source views.
/// Handles switching between views and manages the minimap.
/// Performance optimizations:
/// - Lazy view initialization
/// - Smart content update skipping
/// - Efficient view switching without redundant updates
class ContentContainerViewController: NSViewController {
    
    // MARK: - Properties
    
    private(set) var previewViewController: PreviewViewController?
    private(set) var sourceViewController: SourceViewController?
    private(set) var sidebarViewController: SidebarViewController?
    
    /// Delegate to notify of content changes.
    weak var delegate: ContentContainerDelegate?
    private(set) var minimapView: MinimapView?
    private(set) var statusBar: StatusBarView?

    /// The UNIFIED minimap (replaces the old MinimapView for all documents).
    private(set) var editorMinimap: EditorMinimapView?

    /// Persistent in-window tab bar.
    /// Always visible regardless of how many documents are open. Hosts
    /// the Source/Preview segmented control on its right side, replacing
    /// the floating `ViewModeToggle` that previously overlapped editor
    /// content.
    private(set) var tabBarView: TabBarView?
    
    /// Cached content to avoid redundant updates.
    private var currentContent: NSAttributedString?
    private var currentRawMarkdown: String = ""
    private var contentHash: Int = 0
    
    /// The kind of document being displayed. Controls view routing.
    /// Defaults to `.markdown` to match the initial view layout (preview visible, source hidden).
    /// `configure(for:)` is called by the window controller to set the actual kind.
    private(set) var documentKind: DocumentKind = .markdown
    
    private(set) var isShowingSource = false
    private(set) var isShowingMinimap = true  // Minimap visible by default
    private(set) var isShowingSidebar = false // Sidebar hidden by default; toggled via ⌘B / ⌘\

    /// **Side-by-side split view (Bug 3 — 2026-05-23).** When `true`,
    /// both the source and preview panes are visible side-by-side,
    /// separated by a draggable divider. The user toggles split via
    /// View → Side by Side or ⌘⇧V (TODO: ⌘\ — see AppDelegate).
    /// While split is active, source/preview hide-toggle paths and
    /// the segmented mode toggle in the tab bar are bypassed —
    /// `isShowingSource` is "logical only" and does not gate
    /// visibility. Live preview update happens via the existing
    /// `.documentContentDidChange` observer wiring (the document's
    /// debounced parser pushes new `renderedContent` to the preview
    /// pane on every keystroke + 150 ms).
    private(set) var isSplitView: Bool = false

    /// User-controlled fraction of the content area's width devoted to
    /// the source pane in split view (0.1…0.9). Default 0.5. Mutated
    /// only by `splitDividerDragged(_:)` and the public
    /// `setSplitFraction(_:)` API. Persisted app-level (not per
    /// document) via `SplitViewPreferences` on divider drag *end*.
    private(set) var splitFraction: CGFloat = SplitViewPreferences.defaultFraction
    
    private var mainContentView: NSView?
    private var minimapWidthConstraint: NSLayoutConstraint?
    private(set) var sidebarHostView: NSView?
    private var sidebarWidthConstraint: NSLayoutConstraint?
    /// Last user-set sidebar width (persisted via settings.json).
    private var sidebarPreferredWidth: CGFloat = 220

    // MARK: - Split View State

    /// Cached fill constraints for the source pane — activated when
    /// the editor is in single-pane mode and deactivated while split
    /// view is active.
    private var sourceFillConstraints: [NSLayoutConstraint] = []
    /// Cached fill constraints for the preview pane — same role as
    /// `sourceFillConstraints` for the preview side.
    private var previewFillConstraints: [NSLayoutConstraint] = []
    /// Constraints applied while split view is active. Activated by
    /// `setSplitView(true)` and deactivated by `setSplitView(false)`.
    private var splitConstraints: [NSLayoutConstraint] = []
    /// Width constraint that controls the source pane's share of the
    /// content area while split is active. Constant is updated on
    /// every divider drag.
    private var splitSourceWidthConstraint: NSLayoutConstraint?
    /// Draggable divider view between source (left) and preview
    /// (right) when split is active. Created lazily.
    private var splitDividerView: SplitDividerView?

    /// **Issue 1 fix (2026-05-23):** dedicated minimap that tracks the
    /// **source pane's** scroll position while split view is active.
    /// In single-pane mode the right-edge `editorMinimap` is rewired
    /// to whichever pane is currently visible; in split view both
    /// panes need their own minimap so the user can see (and drag)
    /// each pane's viewport independently. This minimap lives
    /// between the source pane and the divider; the existing
    /// `editorMinimap` (which sits to the right of the entire
    /// content area) becomes the **preview pane's** minimap while
    /// split is on. Created lazily in `enterSplitLayout()` and
    /// removed in `exitSplitLayout()`.
    private var splitSourceMinimap: EditorMinimapView?

    /// Drives the preview pane's scroll position from the source pane's
    /// while split is active (source is master). Created in
    /// `enterSplitLayout()`, invalidated + released in
    /// `exitSplitLayout()` — same lifecycle as `splitSourceMinimap`.
    /// See `Views/Components/SplitScrollSyncController.swift`.
    private var splitScrollSync: SplitScrollSyncController?
    /// Heading anchors for the current render; the ⌘U carry maps through them.
    private var toggleScrollAnchors: SplitAnchorMap?

    /// True while `applyDocument(_:)` is force-exiting split because the
    /// newly activated document cannot show a preview. Suppresses the
    /// settings write so a document-driven exit is not mistaken for the
    /// user turning the feature off.
    private var isForcingSplitExitForDocument = false

    /// One-shot latch: the persisted split preference is applied on the
    /// first document that can support it, never again for the lifetime
    /// of this container.
    private var hasRestoredSplitPreference = false
    
    /// Bottom edge constraint of the editor content area. Normally
    /// pinned to the status bar's top; pushed up by the oversize
    /// banner's height when the banner is visible. Kept as a
    /// property so the banner show/hide methods can mutate it.
    private var contentBottomConstraint: NSLayoutConstraint?

    // MARK: - Source Loading Overlay (Performance UX, 2026-05-21)

    /// Centered "Loading…" overlay shown during heavy source-pane
    /// operations (e.g. populating `LargeFileEditorView.editorView.text`
    /// with 15+ MB of content on a tab switch — synchronously blocks
    /// main thread for 50-100 ms). The spinner uses Core Animation so
    /// it keeps spinning during the main-thread block, giving the user
    /// "loading" feedback instead of a frozen UI.
    private var sourceLoadingOverlay: NSView?
    private var sourceLoadingSpinner: NSProgressIndicator?

    /// Hover-line reporting for the status bar. Owns its own tracking area;
    /// see `MouseLineTracker`.
    private let mouseLineTracker = MouseLineTracker()

    /// Re-entrancy guard for the source/preview switch animation (Bug 2,
    /// 2026-05-21): `toggleSourceView` drops requests while it is true.
    /// Readable so tests can wait for a switch to settle (ModePillSyncTests).
    private(set) var isAnimatingViewSwitch = false


    // MARK: - Find bar
    
    /// Custom find bar — full-width, sibling of editor, never occluded by gutter/minimap.
    /// nil when the find bar is closed.
    private(set) var findBar: EditorioFindBar?
    
    /// Top constraint of the editor content area. Pushed down by the find bar
    /// height while the bar is open and restored to 0 when it closes.
    private var contentTopConstraint: NSLayoutConstraint?
    
    /// Constraint applied to the find bar so we can update its leading anchor
    /// to follow sidebar visibility changes within one frame.
    private var findBarLeadingConstraint: NSLayoutConstraint?
    /// Trailing edge of the find bar — bound to minimap.leadingAnchor (or
    /// view.trailingAnchor when minimap is hidden).
    private var findBarTrailingConstraint: NSLayoutConstraint?
    /// Height of the find bar — pinned to `findBar.currentPreferredHeight`,
    /// which grows when the user expands the replace row.
    private var findBarHeightConstraint: NSLayoutConstraint?
    
    // MARK: - Constants
    
    private let minimapWidth: CGFloat = 120
    private let statusBarHeight: CGFloat = 22
    private let animationDuration: TimeInterval = 0.2

    /// Height constraints for the two chrome bars, retained so
    /// distraction-free mode can collapse them to zero and restore them.
    /// See `setStatusBarHidden(_:)` / `setTabBarHidden(_:)`.
    private var statusBarHeightConstraint: NSLayoutConstraint?
    private var tabBarHeightConstraint: NSLayoutConstraint?
    
    // MARK: - Lifecycle
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        
        setupViews()
        setupConstraints()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Apply initial theme
        updateTheme()
        
        // Apply persisted sidebar width from settings.json. Visibility
        // is *not* persisted: per user feedback (2026-05-21), the sidebar
        // must ALWAYS open hidden. The user toggles it explicitly with
        // ⌘B (or via View → Toggle Sidebar). Width still survives across
        // sessions so a re-show pops back to the user's preferred size.
        if let width = SettingsStore.shared.current.sidebarWidth, width > 0 {
            sidebarPreferredWidth = CGFloat(width)
        }
        isShowingSidebar = false
        sidebarWidthConstraint?.constant = 0
        
        // Sidebar delegate forwards file-open events.
        sidebarViewController?.delegate = self
        
        syncScrollersWithMinimap()

        // Apply the persisted global minimap preference and subscribe to
        // sibling windows (see ContentContainerViewController+Minimap.swift).
        restoreAndObserveMinimapVisibility()
        
        // Listen for theme changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
        
        // Listen for clip view frame changes to adjust toggle when find bar appears/disappears.
        // Both preview and source scroll views need monitoring since the active one changes.
        if let previewClipView = previewViewController?.scrollView.contentView {
            previewClipView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(contentClipViewFrameDidChange),
                name: NSView.frameDidChangeNotification,
                object: previewClipView
            )
        }
        if let sourceClipView = sourceViewController?.scrollView.contentView {
            sourceClipView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(contentClipViewFrameDidChange),
                name: NSView.frameDidChangeNotification,
                object: sourceClipView
            )
        }
        
        // Listen for autosave completions to flash "Autosaved" in the status bar.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(documentDidAutosave(_:)),
            name: .documentDidAutosave,
            object: nil
        )
    }
    
    override func viewDidAppear() {
        super.viewDidAppear()
        
        // Enable mouse-moved events on the window so we can track cursor position
        view.window?.acceptsMouseMovedEvents = true
        
        // Install the tracking area for mouse line detection
        installMouseTrackingArea()
    }
    
    override func viewDidLayout() {
        super.viewDidLayout()
        // Tracking area uses .inVisibleRect — auto-adjusts to bounds changes.
        // No need to reinstall on every layout pass.
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
    }
    
    // MARK: - Setup
    
    private func setupViews() {
        // Tab bar (always at the very top).
        // Created without a host window; `viewWillAppear` (or earlier
        // window-controller hooks) call `tabBarView.attach(to:)` once
        // the window is available.
        let tabBar = TabBarView()
        tabBar.delegate = self
        view.addSubview(tabBar)
        tabBarView = tabBar
        // Defense in depth: ensure the tab bar always renders above all
        // editor content (including the gutter canvas) regardless of
        // subview order. Pair with FlippedClippingView.makeBackingLayer()
        // which fixes the root-cause masksToBounds issue.
        tabBar.wantsLayer = true
        tabBar.layer?.zPosition = 1000

        // Sidebar host (leftmost). Width is 0 when collapsed; otherwise
        // `sidebarPreferredWidth`. Hidden by default.
        let sidebarHost = NSView()
        sidebarHost.translatesAutoresizingMaskIntoConstraints = false
        sidebarHost.wantsLayer = true
        view.addSubview(sidebarHost)
        sidebarHostView = sidebarHost
        
        let sidebar = SidebarViewController()
        sidebarViewController = sidebar
        addChild(sidebar)
        sidebar.view.translatesAutoresizingMaskIntoConstraints = false
        sidebarHost.addSubview(sidebar.view)
        
        // Main content container (for preview/source)
        let contentView = NSView()
        contentView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(contentView)
        mainContentView = contentView
        
        // Preview view controller
        let preview = PreviewViewController()
        previewViewController = preview
        addChild(preview)
        preview.view.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(preview.view)
        
        // Source view controller (hidden initially)
        let source = SourceViewController()
        sourceViewController = source
        source.delegate = self // Set up delegate for edit notifications
        addChild(source)
        source.view.translatesAutoresizingMaskIntoConstraints = false
        source.view.isHidden = true
        contentView.addSubview(source.view)
        
        // Old MinimapView is DEAD — not added to view hierarchy at all.
        // All references to minimapView will be nil and no-op.
        // The unified EditorMinimapView below replaces it completely.

        // NEW unified minimap — opaque, dedicated space at right edge.
        let em = EditorMinimapView(frame: .zero)
        em.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(em)
        editorMinimap = em
        
        // Status bar (always visible at bottom)
        let bar = StatusBarView()
        bar.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(bar)
        statusBar = bar
        
        // Wire zoom button closures
        bar.onZoomIn = { [weak self] in self?.zoomIn() }
        bar.onZoomOut = { [weak self] in self?.zoomOut() }
        
        // Set initial document type
        bar.updateDocumentType(documentKind.displayName)
        bar.updateZoomLevel(1.0)

        // Tab bar — created lazily in `viewWillAppear` once the host
        // window is known so the view-model can subscribe to the
        // correct `tabGroup`. We add a placeholder NSView at the top
        // for now to anchor constraints.
    }
    
    private func setupConstraints() {
        guard let contentView = mainContentView,
              let preview = previewViewController,
              let source = sourceViewController,
              let bar = statusBar,
              let sidebarHost = sidebarHostView,
              let sidebar = sidebarViewController,
              let tabBar = tabBarView else { return }
        
        // Tab bar — always pinned to the top, full width, slim.
        // Height is held in a stored constraint so distraction-free mode
        // can collapse it to zero (`setTabBarHidden(_:)`).
        let tabBarHeight = tabBar.heightAnchor.constraint(equalToConstant: TabBarView.preferredHeight)
        tabBarHeightConstraint = tabBarHeight
        NSLayoutConstraint.activate([
            tabBar.topAnchor.constraint(equalTo: view.topAnchor),
            tabBar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            tabBar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            tabBarHeight,
        ])
        
        // Status bar constraints (bottom). Height is a stored constraint
        // for the same reason as the tab bar above.
        let barHeight = bar.heightAnchor.constraint(equalToConstant: statusBarHeight)
        statusBarHeightConstraint = barHeight
        NSLayoutConstraint.activate([
            bar.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            bar.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            barHeight
        ])
        
        // Sidebar host: leading edge, full height between tab bar and status bar.
        // Width = 0 when collapsed, restored width when shown.
        sidebarWidthConstraint = sidebarHost.widthAnchor.constraint(equalToConstant: isShowingSidebar ? sidebarPreferredWidth : 0)
        NSLayoutConstraint.activate([
            sidebarHost.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            sidebarHost.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            sidebarHost.bottomAnchor.constraint(equalTo: bar.topAnchor),
            sidebarWidthConstraint!,
            sidebar.view.topAnchor.constraint(equalTo: sidebarHost.topAnchor),
            sidebar.view.leadingAnchor.constraint(equalTo: sidebarHost.leadingAnchor),
            sidebar.view.trailingAnchor.constraint(equalTo: sidebarHost.trailingAnchor),
            sidebar.view.bottomAnchor.constraint(equalTo: sidebarHost.bottomAnchor),
        ])
        
        // Old minimap constraints — collapsed to zero (permanently hidden).
        // EditorMinimapView constraints — dedicated space at right edge.
        guard let editorMinimapView = editorMinimap else { return }
        NSLayoutConstraint.activate([
            editorMinimapView.topAnchor.constraint(equalTo: tabBar.bottomAnchor),
            editorMinimapView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            editorMinimapView.bottomAnchor.constraint(equalTo: bar.topAnchor),
            editorMinimapView.widthAnchor.constraint(equalToConstant: EditorMinimapView.minimapWidth),
        ])

        // Main content constraints — trailing anchored to new minimap's leading.
        let topConstraint = contentView.topAnchor.constraint(equalTo: tabBar.bottomAnchor)
        contentTopConstraint = topConstraint
        let bottomConstraint = contentView.bottomAnchor.constraint(equalTo: bar.topAnchor)
        contentBottomConstraint = bottomConstraint
        NSLayoutConstraint.activate([
            topConstraint,
            contentView.leadingAnchor.constraint(equalTo: sidebarHost.trailingAnchor),
            contentView.trailingAnchor.constraint(equalTo: editorMinimapView.leadingAnchor),
            bottomConstraint
        ])
        
        // Preview fills content view (kept for printing fallback)
        let previewFillConstraints = [
            preview.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            preview.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            preview.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            preview.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ]
        NSLayoutConstraint.activate(previewFillConstraints)
        self.previewFillConstraints = previewFillConstraints
        
        // Source fills content view
        let sourceFillConstraints = [
            source.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            source.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            source.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            source.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor)
        ]
        NSLayoutConstraint.activate(sourceFillConstraints)
        self.sourceFillConstraints = sourceFillConstraints
    }

    // MARK: - Source Loading Overlay

    /// Show the centered "Loading…" overlay. Idempotent. The
    /// `NSProgressIndicator.spinning` style is driven by Core
    /// Animation and continues to animate even while the main
    /// thread is blocked by an in-flight `setContent` —
    /// communicating to the user that the app is working rather
    /// than frozen during multi-MB tab activations.
    func showSourceLoadingOverlay() {
        if sourceLoadingOverlay == nil {
            installSourceLoadingOverlay()
        }
        sourceLoadingOverlay?.isHidden = false
        sourceLoadingSpinner?.startAnimation(nil)
        // Always keep the overlay above the editor panes.
        if let overlay = sourceLoadingOverlay {
            view.addSubview(overlay, positioned: .above, relativeTo: nil)
        }
    }

    /// Hide the loading overlay. Idempotent.
    func hideSourceLoadingOverlay() {
        sourceLoadingSpinner?.stopAnimation(nil)
        sourceLoadingOverlay?.isHidden = true
    }

    /// Build the overlay on first show. Geometry lives in
    /// `SourceLoadingOverlay` (extracted 2026-08-25 — self-contained view
    /// region, CONTRIBUTING.md, "File size limits").
    private func installSourceLoadingOverlay() {
        guard let views = SourceLoadingOverlay.install(in: view,
                                                      centeredOn: mainContentView) else { return }
        sourceLoadingOverlay = views.container
        sourceLoadingSpinner = views.spinner
    }

    // MARK: - Chrome visibility (distraction-free mode)

    /// Whether the bottom status bar is currently visible.
    private(set) var isShowingStatusBar = true
    /// Whether the top tab bar is currently visible.
    private(set) var isShowingTabBar = true

    /// Shows / hides the bottom status bar by collapsing its height
    /// constraint to zero (rather than only setting `isHidden`), so the
    /// editor actually reclaims the 22pt it occupied. `isHidden` alone
    /// would leave a dead gap because every neighbouring view is pinned
    /// to `statusBar.topAnchor`.
    ///
    /// Idempotent — a redundant call is a no-op, so callers don't need to
    /// track state themselves.
    func setStatusBarHidden(_ hidden: Bool) {
        guard isShowingStatusBar == hidden else { return }
        isShowingStatusBar = !hidden
        statusBarHeightConstraint?.constant = hidden ? 0 : statusBarHeight
        statusBar?.isHidden = hidden
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animationDuration
            ctx.allowsImplicitAnimation = true
            view.layoutSubtreeIfNeeded()
        }
    }

    /// Shows / hides the top tab bar. Same height-collapse approach as
    /// `setStatusBarHidden(_:)` — the sidebar, minimap and editor panes
    /// are all pinned to `tabBar.bottomAnchor`, so collapsing the
    /// constraint is what lets them grow into the reclaimed space.
    ///
    /// Idempotent. Note this hides the in-window tab bar only; documents
    /// stay open and switchable via ⌘⇧[ / ⌘⇧] and the Window menu.
    func setTabBarHidden(_ hidden: Bool) {
        guard isShowingTabBar == hidden else { return }
        isShowingTabBar = !hidden
        tabBarHeightConstraint?.constant = hidden ? 0 : TabBarView.preferredHeight
        tabBarView?.isHidden = hidden
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = animationDuration
            ctx.allowsImplicitAnimation = true
            view.layoutSubtreeIfNeeded()
        }
    }

    // MARK: - Sidebar Toggle
    
    /// Toggles sidebar visibility. Wired to ⌘B / ⌘\ via DocumentWindowController.
    func toggleSidebar() {
        isShowingSidebar.toggle()
        sidebarWidthConstraint?.constant = isShowingSidebar ? sidebarPreferredWidth : 0
        // Animate the change for a smoother UI.
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.18
            ctx.allowsImplicitAnimation = true
            view.layoutSubtreeIfNeeded()
        }
        // Persist only the user's preferred WIDTH. Visibility is
        // intentionally *not* persisted (2026-05-21): the sidebar must
        // start hidden every launch and only appear when the user opts
        // in via ⌘B for that session. Setting `sidebarVisible` to nil
        // removes any stale value previous builds wrote out.
        try? SettingsStore.shared.update { s in
            s.sidebarVisible = nil
            s.sidebarWidth = Double(self.sidebarPreferredWidth)
        }
    }
    
    /// Sets the sidebar root directory (typically the parent directory of the
    /// currently opened document). Ensures security-scoped access before
    /// enumerating the directory contents.
    ///
    /// - Parameters:
    ///   - url: Parent folder of the active document, or `nil` for
    ///     untitled documents.
    ///   - revealing: When non-nil, scrolls the sidebar to and
    ///     selects the row matching this URL after the reload. Used
    ///     when opening a file from a densely populated folder so
    ///     the active file is visible without manual scrolling
    ///     (2026-05-22 fix — see `SidebarViewController.setRoot`).
    func setSidebarRoot(_ url: URL?, revealing fileURL: URL? = nil) {
        if let url = url {
            SecurityScopedBookmarkManager.shared.accessDirectory(url)
        }
        sidebarViewController?.setRoot(url, revealing: fileURL)
    }
    
    // MARK: - Document Kind Configuration
    
    /// Configures the container for the given document kind.
    /// For markdown: shows preview + source toggle + minimap (existing behavior)
    /// For code/plainText/untitled: shows source editor only, hides toggle + minimap
    func configure(for kind: DocumentKind) {
        guard documentKind != kind else { return }
        documentKind = kind
        
        // Update the status bar document type label
        statusBar?.updateDocumentType(kind.displayName)
        
        if !kind.supportsPreview {
            // Code/plain text/untitled files: source-only mode
            previewViewController?.view.isHidden = true
            sourceViewController?.view.isHidden = false
            isShowingSource = true
            
            // Tab bar's segmented control reflects active-tab state — no
            // separate ViewModeToggle exists in the editor area anymore.
            
            // Wire minimap to source view for non-markdown files
            wireMinimapToActiveView()
            
            // Show minimap if user preference says so
            minimapView?.isHidden = !isShowingMinimap
            minimapWidthConstraint?.constant = isShowingMinimap ? minimapWidth : 0
            syncScrollersWithMinimap()
            
            view.layoutSubtreeIfNeeded()
        }
    }
    
    /// Forces reconfiguration for a new document kind, even if it matches the current kind.
    /// Used when document type changes dynamically (e.g., untitled → markdown after Save As).
    ///
    /// **Bug 3 fix (2026-05-21):** When `sizeForcesSourceOnly == true`,
    /// the layout matches the non-Markdown path (preview hidden,
    /// source-only) regardless of `kind.supportsPreview`. The Markdown
    /// language flag is still applied so syntax highlighting works.
    func reconfigure(for kind: DocumentKind, sizeForcesSourceOnly: Bool = false) {
        documentKind = kind

        // Update the status bar document type label
        statusBar?.updateDocumentType(kind.displayName)

        let supportsPreview = kind.supportsPreview && !sizeForcesSourceOnly

        if supportsPreview {
            // Markdown mode: show preview, wire minimap to it
            previewViewController?.view.isHidden = false
            sourceViewController?.view.isHidden = true
            isShowingSource = false

            // Wire minimap to preview
            wireMinimapToActiveView()

            if isShowingMinimap {
                minimapView?.isHidden = false
                minimapWidthConstraint?.constant = minimapWidth
            }
        } else {
            // Code/plain text/untitled OR oversized markdown: source-only mode
            previewViewController?.view.isHidden = true
            sourceViewController?.view.isHidden = false
            isShowingSource = true

            wireMinimapToActiveView()

            minimapView?.isHidden = !isShowingMinimap
            minimapWidthConstraint?.constant = isShowingMinimap ? minimapWidth : 0
        }
        syncScrollersWithMinimap()

        // Reset content hash to force content refresh
        contentHash = 0

        view.layoutSubtreeIfNeeded()
    }
    
    // MARK: - Content Display
    
    /// Displays the given content in the appropriate view.
    func displayContent(_ attributedString: NSAttributedString, rawMarkdown: String) {
        // Check if content has actually changed
        let newHash = rawMarkdown.hashValue
        guard newHash != contentHash else { return }
        contentHash = newHash
        
        currentContent = attributedString
        currentRawMarkdown = rawMarkdown
        
        // Update views based on current state
        previewViewController?.displayContent(attributedString)
        sourceViewController?.displayContent(rawMarkdown)
    }
    
    /// Displays raw text content in the source view only (for code/plain text files).
    /// Skips the preview entirely.
    func displayCodeContent(_ text: String) {
        currentRawMarkdown = text
        contentHash = text.hashValue
        // Defer display to next run-loop iteration so the source view
        // has been un-hidden and laid out before we set content.
        DispatchQueue.main.async { [weak self] in
            self?.sourceViewController?.displayContent(text)
            
            // Update minimap from source view after layout settles
            DispatchQueue.main.async { [weak self] in
                self?.sourceViewController?.updateMinimapContent()
            }
        }
    }
    
    // MARK: - View Switching
    
    /// Push the workspace's active document into the editor pane.
    /// Phase 3 of the in-window-tabs refactor — does NOT recreate
    /// `sourceViewController`, `previewViewController`, or any of
    /// their child views. Instead, the editor's `NSTextStorage` is **swapped** to the active
    /// document's per-instance storage via `adoptDocument(_:)` →
    /// `NSLayoutManager.replaceTextStorage(_:)`. The text view itself
    /// is reused.
    func applyDocument(_ document: MarkdownDocument?) {
        // **D-043 follow-up (2026-08-24).** Every tab switch and every tier
        // change funnels through here, and until now none of them invalidated
        // an in-flight find scan — `findTargetGeneration`'s contract claimed
        // they did, but `performViewSwitch` was its only call site. Reachable
        // consequence: with the find bar open on a >100 K-char tab, typing and
        // then switching tabs inside the debounce+scan window (up to ~800 ms at
        // 58 MB) let `isResultCurrent` pass every gate, so `commitFindMatches`
        // applied tab A's offsets to tab B — caret jump, scroll jump, wrong
        // highlights and count, with no user action.
        //
        // `isSuppressingEdits` is why the revision counter cannot cover this:
        // `adoptDocument` / `displayContent` run under it, so
        // `findDocumentRevision` never moves during a swap.
        //
        // `findMatches` / `findCurrentIndex` must be cleared for the same
        // reason, and clearing them is not optional: they are ALREADY-COMMITTED
        // offsets into the outgoing document. Verified live — without this,
        // switching tabs and pressing Enter ran `advanceFindMatch` over tab A's
        // ranges against tab B's text and selected garbage ("2 of 3935" on a
        // document with zero matches, selection landing mid-word). Emptying
        // `findMatches` routes Enter/⌘G through `findBarDidRequestNext`'s
        // `findMatches.isEmpty` branch, which re-runs the query against the NEW
        // document — the correct behaviour.
        //
        // Deliberately placed BEFORE the nil guard, not after: clearing to an
        // empty workspace (last tab closed) does not hide the find bar, so a
        // scan in flight over the closed document is just as stale. Re-entrant
        // or no-op applies are harmless — a spurious bump only discards results.
        // The bar itself stays open with its query, which is correct: it
        // re-applies against the NEW document. What dies here is only the state
        // belonging to the OLD one.
        noteFindTargetDidChange()
        findPaintedHighlights = []
        forgetFindMatches()
        findScanCoordinator.cancelPending()

        guard let document = document else {
            // Empty workspace — clear the editor pane.
            sourceViewController?.adoptDocument(nil)
            currentContent = nil
            currentRawMarkdown = ""
            contentHash = 0
            return
        }

        let applyID = "apply_doc_\(ObjectIdentifier(document).hashValue)_\(CFAbsoluteTimeGetCurrent())"
        PerfLogger.markStart(applyID, "apply_document", [
            "doc": document.displayName,
            "size_bytes": String(document.fileByteSize),
            "kind": document.documentKind.displayName,
        ])
        defer { PerfLogger.markEnd(applyID, "apply_document") }

        // **Issue 2 fix (2026-05-23):** Side-by-side split view is
        // only meaningful for documents that support a rendered
        // preview (Markdown). When the user switches to / opens a
        // non-Markdown tab (plain text, source code) — or an
        // oversized Markdown file whose preview is disabled — the
        // active split layout becomes nonsensical (the right pane
        // would be permanently empty / show stale content from the
        // previous tab). Force-exit split here so the new tab opens
        // in its expected single-pane layout. The user can re-enter
        // split when they switch back to a previewable document.
        if isSplitView,
           !document.documentKind.supportsPreview
            || document.markdownPreviewDisabledForSize {
            isForcingSplitExitForDocument = true
            setSplitView(false)
            isForcingSplitExitForDocument = false
        }

        // Reconfigure for the document's kind. `reconfigure(for:)`
        // already preserves the source/preview child VCs and only
        // toggles their visibility — exactly the contract Phase 3
        // requires.
        //
        // **Bug 3 fix (2026-05-21):** Pass the size-disabled flag so
        // oversized Markdown follows the same source-only layout as
        // non-Markdown.
        reconfigure(for: document.documentKind,
                    sizeForcesSourceOnly: document.markdownPreviewDisabledForSize)
        // **UX-05 / UX-07B fix (2026-08-24):** name the size restriction in the
        // status bar. Both states were previously invisible: ⌘U just did nothing
        // past the 10 MB preview ceiling, and the >50 MB mmap editor silently
        // swallowed every keystroke — indistinguishable from a broken app.
        statusBar?.updateSizeRestriction(.init(
            isMemoryMapped: document.isMemoryMappedMode,
            previewDisabledForSize: document.markdownPreviewDisabledForSize))
        sourceViewController?.highlightLanguage = document.documentKind.highlightLanguage
        setSidebarRoot(document.fileURL?.deletingLastPathComponent(), revealing: document.fileURL)

        // Reset the content hash so the swap proceeds even when the
        // new document's content matches the previous tab's by
        // coincidence (otherwise `displayContent`'s hash guard
        // would suppress the update and the user would see the old
        // text).
        contentHash = 0
        currentRawMarkdown = document.isMemoryMappedMode ? "" : document.markdownContent

        // **Render fix (2026-05-22):** Decide visibility BEFORE
        // adopting the document. Previously `reconfigure(for:)` left
        // the source pane hidden (the markdown default is preview)
        // and then `adoptDocument(_:)` populated `textStorage` while
        // the text view was hidden — AppKit lays out hidden text
        // views at zero size, so the layout manager produced no
        // glyphs. The visibility flip later in this method does not
        // re-trigger glyph generation, leaving the source pane
        // visually empty even though `textStorage` has the full
        // content.
        //
        // Single authoritative initial-mode decision (kept from the
        // earlier ordering). The persisted display mode is the only
        // input. Size-agnostic by contract.
        let persistedMode: TabDisplayMode
        let shouldShowSource: Bool
        if document.documentKind.supportsPreview && !document.markdownPreviewDisabledForSize {
            persistedMode = TabModel.persistedDisplayMode(for: document)
            shouldShowSource = (persistedMode == .source)
        } else {
            // Non-markdown OR oversized markdown: forced source-only
            // (already arranged by `reconfigure(for:)`).
            persistedMode = .source
            shouldShowSource = true
        }
        isShowingSource = shouldShowSource
        // Visibility must honour split view: in split BOTH panes stay on
        // screen whatever the logical mode says. See `SplitPaneVisibility`
        // for the SV-1 defect this replaced (source pane hidden, and never
        // un-hidden, when a preview-default document was activated into an
        // already-split window).
        SplitPaneVisibility.apply(logicalShowsSource: shouldShowSource,
                                  isSplitView: isSplitView,
                                  source: sourceViewController?.view,
                                  preview: previewViewController?.view)
        // Force a layout pass so the source view acquires its real
        // frame before `adoptDocument(_:)` runs. Without this the
        // source view still has the placeholder
        // NSViewController-initial size (e.g. 300×220) when the text
        // is shoved into `textStorage`, and the layout manager bakes
        // wrong glyph positions into its cache.
        view.layoutSubtreeIfNeeded()

        // **The activation contract.** `adoptDocument(_:)` swaps the
        // text view's storage via `replaceTextStorage(_:)` — the
        // single correct API for changing what content the editor
        // displays without reallocating the view. For large files
        // (>100K chars), `adoptDocument` early-returns without
        // touching the layout manager — the EditorTextView fast path is
        // activated lazily, only when source mode actually becomes
        // visible (see below).
        sourceViewController?.adoptDocument(document)

        // Whether the source pane is actually ON SCREEN, as opposed to being
        // the logically-selected mode. These differ in exactly one case —
        // split view, where the source pane is visible even when the logical
        // mode is preview — and every branch below that exists to populate or
        // lay out a *visible* editor must key on this, not on
        // `shouldShowSource`. Gating them on the logical mode is the second
        // half of SV-1: with split restored on a preview-default document the
        // source pane was on screen but neither re-displayed nor (for a
        // >100 K-char file) activated at all, so it painted empty.
        let sourceIsVisible = shouldShowSource || isSplitView

        // Belt-and-suspenders: if the visibility flip + layout pass
        // above still produced a stale glyph cache, force a clean
        // re-layout now. Cheap when not needed (the layout manager
        // short-circuits identical layout), critical when needed.
        if sourceIsVisible {
            sourceViewController?.relayoutAfterUnhide(restoreScrollOrigin: true)  // D-080
        }

        // Lazy activation of the source pane for large files. The
        // EditorTextView-backed `LargeFileEditorView` is heavy to spin up
        // (the `editorView.text = …` assignment for 2 MB content is
        // the dominant component of the large-file open cost). We
        // therefore activate it only when source mode is actually the
        // user-visible mode at open time, and we defer the activation
        // by one runloop tick so the window shell paints before the
        // editor populates.
        let isLargeMarkdown: Bool
        if document.isMemoryMappedMode {
            isLargeMarkdown = true
        } else {
            isLargeMarkdown = document.documentKind.isMarkdown
                && (document.markdownContent as NSString).length > SourceViewController.largeFileHighlightThreshold
        }
        // **Render fix (2026-05-22):** For small markdown files
        // opening directly into source mode, the
        // `adoptDocument(_:)` storage swap above can leave the layout
        // manager with stale glyph positions (text view was hidden
        // during reconfigure). Calling `displayContent(_:)` here
        // re-runs the highlighter against the now-visible text view.
        // Skip when the large-file fast path will handle it instead.
        // D-080: `preserveSelection: true` — without it the rewrite pushed
        // the caret `adoptDocument` had just restored to end-of-document
        // and scrolled to the top, on EVERY tab switch (13/13 in the VM).
        // The viewport is owned by `relayoutAfterUnhide`'s scroll restore.
        if !isLargeMarkdown && sourceIsVisible && document.documentKind.isMarkdown {
            sourceViewController?.displayContent(document.markdownContent, preserveSelection: true)
        }
        if isLargeMarkdown && sourceIsVisible {
            // **Performance UX (2026-05-21):** Show the spinner overlay
            // BEFORE the heavy `setContent` call (15+ MB
            // `editorView.text = ...` blocks the main thread for
            // 50-100 ms). The spinner is Core-Animation-driven so it
            // continues spinning during the block. Decision is keyed on
            // whether the editor's currently-loaded document differs
            // from the new one — switching back to a doc whose content
            // is already in the editor short-circuits via
            // `LargeFileEditor.setContent`'s identity check, so the
            // spinner is unnecessary.
            let editorHasNewContent: Bool = {
                guard let editor = sourceViewController?.largeFileEditor else { return true }
                return editor.currentDocumentID != ObjectIdentifier(document)
            }()
            if editorHasNewContent {
                showSourceLoadingOverlay()
            }
            DispatchQueue.main.async { [weak self] in
                if document.isMemoryMappedMode {
                    self?.sourceViewController?.displayMemoryMappedContent(document)
                } else {
                    self?.sourceViewController?.displayContent(document.markdownContent)
                }
                self?.hideSourceLoadingOverlay()
            }
        } else {
            hideSourceLoadingOverlay()
        }

        // Push content to the unified minimap. For mmap files, use
        // a placeholder — the full content is too large.
        // **Order matters:** apply the theme BEFORE setting content
        // so the first bitmap pass already uses the per-line-class
        // palette (`heading`, `code`, etc.). Setting content first
        // produced a flat-grey first frame followed by a coloured
        // re-render once `applyTheme` invalidated the cache; the
        // re-render usually beat the screen out within a frame, but
        // on a slow tab swap the user could see the grey frame.
        // Hoisted: this used to read `ThemeManager.shared.currentTheme` four
        // times to build the same two-argument payload twice. One read, one
        // payload — both minimaps are now provably themed identically.
        let theme = ThemeManager.shared.currentTheme
        editorMinimap?.applyTheme(background: theme.backgroundColor, textColor: theme.textColor)
        splitSourceMinimap?.applyTheme(background: theme.backgroundColor, textColor: theme.textColor)
        if document.isMemoryMappedMode {
            setMinimapContent("(Memory-mapped file — minimap unavailable for files > 50 MB)")
        } else {
            setMinimapContent(document.markdownContent)
        }
        // Wire scroll from minimap drag → active editor scroll.
        wireEditorMinimapScroll()

        // For oversized Markdown, silently force source-only mode —
        // no banner, no notification. Just skip every parse/render
        // entry-point.
        if document.markdownPreviewDisabledForSize {
            previewViewController?.hideLoadingIndicator()
        }

        // Preview pane (Markdown only). The single-mechanism contract:
        //
        //   1. If `renderedContent` is already populated (small files
        //      go through `parseContentSync` during `read(from:)`),
        //      push it. The preview's own hash guard prevents
        //      redundant text-storage writes.
        //   2. If `renderedContent` is nil (large files take the async
        //      parse path during `read(from:)` — at this moment the
        //      parse is in flight off the main thread), kick the parse
        //      explicitly (idempotent — no-op if already running) and
        //      show a loading indicator so the preview pane is never
        //      visibly empty. The async-parse completion posts
        //      `.documentContentDidChange`; the window controller
        //      forwards to `updatePreviewContent` which replaces the
        //      indicator with the rendered attributed string.
        //
        // Memory-mapped (very large) markdown documents take the same
        // async-parse + indicator path — the previous "Preview unavailable
        // for very large files" message has been retired (2026-05-21).
        //
        // We never call `parseContentSync` here — that would freeze
        // the main thread on large files.
        if let rendered = SplitPreviewPriming.showFreshestState(previewViewController,
                                                               for: document) {
            currentContent = rendered
        }

        // Restore the persisted side-by-side preference on the first
        // previewable document. Deferred to the next runloop tick so the
        // window shell paints before we install the second pane — the
        // spec's "< 100 ms to visible" open budget must not absorb split
        // layout cost, and `enterSplitLayout()` needs the panes to have
        // their real frames anyway.
        if document.documentKind.supportsPreview
            && !document.markdownPreviewDisabledForSize
            && !hasRestoredSplitPreference {
            DispatchQueue.main.async { [weak self] in
                self?.restoreSplitViewIfNeeded()
            }
        }

        // Activating another document into an **already split** window
        // rebinds both panes' contents, so scroll sync must be rebuilt
        // against the new backing views. Deferred because the large-file
        // source path above populates the editor on the next tick, so the
        // live scroll view only exists after this runloop turn.
        //
        // Note both `displayContent` branches above are gated on
        // `shouldShowSource`, which is "logical only" while split is
        // active — so in split mode neither may have run, and the source
        // pane's backend can differ from what `enterSplitLayout()` saw.
        if isSplitView {
            DispatchQueue.main.async { [weak self] in
                self?.splitPaneBackendDidChange()
            }
        }

        // Push the active editor's *current* viewport fractions into
        // the unified minimap so the indicator is correct on frame 1
        // of the new tab — without this it would stay where the
        // previous tab left it until the next scroll event. The push is deferred
        // to the next runloop tick so the editor visibility / layout
        // applied above has settled before we read `visibleRect`.
        DispatchQueue.main.async { [weak self] in
            self?.pushCurrentViewportToEditorMinimap()
        }

        // **Typing-focus fix (2026-05-21):** Make the editor's text
        // view first responder so the user can type immediately into
        // a freshly-opened tab without first clicking inside the
        // window. The previous behaviour required a click because
        // `applyDocument` only swapped the storage; AppKit kept the
        // first responder pointing at whatever it was before the
        // menu / keystroke that triggered the open (typically the
        // window itself), so the text view had no insertion-point
        // blink.
        //
        // Guard rails:
        //   • Only when source mode is visible — preview mode is
        //     read-only, focus there would be wrong.
        //   • Skip when the find bar is open so its search field
        //     keeps focus.
        //   • Skip when a sheet is presented (Save panel, etc.).
        //   • For large files the source pane is populated lazily on
        //     the next runloop tick (`displayContent` schedule above);
        //     defer the focus call to the same tick so the
        //     `LargeFileEditor` exists when we ask for `editorView`.
        if isShowingSource {
            DispatchQueue.main.async { [weak self] in
                self?.focusActiveSourceEditorIfAppropriate()
            }
        }
    }

    /// Push first-responder status onto the active source editor's
    /// text view — `EditorTextView` for the large-file path,
    /// `NSTextView` otherwise. No-ops when:
    ///   • Source mode is not the visible mode.
    ///   • The window is not key (focus-stealing across windows is
    ///     never desired).
    ///   • The find bar is up (its search field owns focus).
    ///   • A sheet is presented (Save panel, alert, etc.).
    ///   • The target already **is** first responder — see below.
    private func focusActiveSourceEditorIfAppropriate() {
        guard isShowingSource,
              let window = view.window,
              window.isKeyWindow,
              window.attachedSheet == nil,
              findBar == nil else { return }

        // Prefer the large-file editor's EditorTextView when active —
        // that is the editor the user actually sees and types into
        // for >100K-char Markdown / mmap files. Falls back to the
        // legacy NSTextView for the small-file path.
        if let editor = sourceViewController?.largeFileEditor,
           let stv = editor.editorView {
            makeFirstResponderIfNeeded(stv, in: window)
        } else if let tv = sourceViewController?.textView {
            makeFirstResponderIfNeeded(tv, in: window)
        }
    }

    /// `makeFirstResponder` only when `target` is not already focused.
    ///
    /// **Why the check matters (UX-04 hardening, 2026-08-24).** This method
    /// runs from a `DispatchQueue.main.async` block scheduled during
    /// `applyDocument`, so it lands a runloop turn *after* whatever the user
    /// did next. Re-asserting first responder on a view that already has it is
    /// not free: AppKit tears the responder down and rebuilds it, which
    /// **discards any in-flight marked text** (`NSTextInputClient`
    /// composition) and resets the view's input context. For a text view mid
    /// composition — or mid anything the input system is tracking — that is a
    /// silent loss of the user's keystrokes.
    ///
    /// The equality test must look through AppKit's *field editor* indirection:
    /// for an `NSTextView` inside a scroll view the window's first responder is
    /// normally the text view itself, but when a cell-based control is involved
    /// it is the shared field editor whose `delegate` is the logical target. We
    /// treat both as "already focused" so neither shape triggers a needless
    /// reset.
    ///
    /// Honesty note: this is *hardening*, not a confirmed defect fix. The
    /// reported ⌘←/⌘→ input lockout (UX-04) could **not** be reproduced — not
    /// on this build and not on the audit baseline `d4189d2` — across five
    /// synthetic-input patterns on both the NSTextView and EditorTextView paths
    /// (markers inserted every time, caret moved correctly). The unconditional
    /// re-focus is nonetheless a real hazard on the exact path the report
    /// describes, and skipping the no-op is strictly cheaper, so the guard
    /// stays. See the wave-B report for the full reproduction transcript.
    private func makeFirstResponderIfNeeded(_ target: NSView, in window: NSWindow) {
        let current = window.firstResponder
        if current === target { return }
        // Field-editor case: the responder is a text view acting on behalf of
        // `target` (its delegate), so `target` is already effectively focused.
        if let editor = current as? NSTextView,
           editor.isFieldEditor,
           (editor.delegate as AnyObject?) === target {
            return
        }
        window.makeFirstResponder(target)
    }

    /// Reads the active editor's current scroll position and pushes
    /// it to the unified `EditorMinimapView`. Routed by the same
    /// source/preview branching as `wireEditorMinimapScroll()`.
    private func pushCurrentViewportToEditorMinimap() {
        if isShowingSource {
            sourceViewController?.pushCurrentViewportToContainerMinimap()
        } else {
            previewViewController?.pushCurrentViewportToContainerMinimap()
        }
    }

    // MARK: - Exclusive-toggle scroll carry (UX-06b)

    // Read and write halves live in `ExclusiveToggleScroll` (§6 ratchet).

    /// Place the newly-visible pane at the carried character (D-TOGGLEPOS).
    private func applyCarriedScrollAnchor(_ anchor: ExclusiveToggleScroll.Anchor) {
        ExclusiveToggleScroll.apply(anchor, source: sourceViewController,
                                    preview: previewViewController, anchors: toggleScrollAnchors)
        pushCurrentViewportToEditorMinimap()
    }

    /// Give the preview pane's text view first responder so keyboard scrolling
    /// (space, ↓, PageDown, ⌘↑/⌘↓) works without a mouse click — UX-06(a).
    ///
    /// The preview has two possible backings (EditorTextView for large renders,
    /// `PlainTextCopyTextView` otherwise); `SplitPane.preview` already resolves
    /// whichever is live, and its `documentView` is exactly the object AppKit
    /// routes scroll key-bindings to. Read-only is not a reason to skip focus:
    /// `isEditable == false` still accepts first responder and still handles
    /// `scrollPageDown:` and friends.
    private func focusPreviewScrollTarget() {
        guard let window = view.window,
              window.isKeyWindow,
              window.attachedSheet == nil,
              let pane = SplitPane.preview(of: previewViewController) else { return }
        makeFirstResponderIfNeeded(pane.documentView, in: window)
    }

    /// Programmatic switch to a specific display mode. Used when the
    /// tab bar's segmented control posts a change.
    ///
    /// **Bug 2 fix (2026-05-21):** Drops requests that arrive while a
    /// previous source/preview animation is still in flight, so rapid
    /// segmented-control clicks cannot stack animations and saturate
    /// the main thread with `setAttributedString` writes from each
    /// completion handler.
    func setDisplayMode(_ mode: TabDisplayMode) {
        let shouldShowSource = (mode == .source)
        if shouldShowSource != isShowingSource {
            // Reentrancy guard: drop while in flight (matches
            // `toggleSourceView`'s contract).
            if isAnimatingViewSwitch { return }
            performViewSwitch(toSource: shouldShowSource)
        }
    }
    
    // MARK: - Side-by-Side Split View (Bug 3 — 2026-05-23)

    /// Toggles split view on/off.
    func toggleSplitView() {
        setSplitView(!isSplitView)
    }

    /// Programmatically enable / disable split view. Idempotent. No-op
    /// for documents that don't support preview rendering (preview is
    /// meaningless for plain-text / source-code documents, so a split
    /// pane would just show two copies of the source).
    func setSplitView(_ enabled: Bool) {
        guard documentKind.supportsPreview else {
            // Already not in split — record state but do nothing visible.
            isSplitView = false
            return
        }
        // **Size ceiling (2026-08-23).** Split availability equals preview
        // availability (see `docs/design/split-view.md`): a
        // markdown document past the 10 MB ceiling cannot enter split for
        // exactly the reason it cannot enter preview mode — the parse
        // storm. `toggleSourceView()` has enforced this since 2026-05-21;
        // `setSplitView(true)` was missing the same guard, so ⌘\ was a
        // back door into a preview pane the tier logic had ruled out.
        // Deliberately gated on `enabled` only: disabling split on an
        // oversized document (the `applyDocument` auto-exit path) must
        // always be allowed to proceed.
        if enabled,
           let active = sourceViewController?.activeDocument,
           active.markdownPreviewDisabledForSize {
            PerfLogger.action("split_view_blocked", ["reason": "size_ceiling"])
            return
        }
        guard enabled != isSplitView else { return }
        isSplitView = enabled
        if enabled {
            enterSplitLayout()
        } else {
            exitSplitLayout()
        }
        // Persist the user's split preference (app-level, not per URL).
        persistSplitViewPreference(enabled: enabled)
        // Notify observers (View menu state, etc.).
        NotificationCenter.default.post(
            name: .splitViewVisibilityDidChange,
            object: self,
            userInfo: ["enabled": enabled]
        )
    }

    /// Set the split fraction (0.1…0.9). Used by the divider drag
    /// handler and by tests. Updates the live source-pane width
    /// constraint so the user sees the change in the next layout pass.
    func setSplitFraction(_ fraction: CGFloat) {
        let clamped = SplitViewPreferences.clamp(fraction)
        splitFraction = clamped
        if let constraint = splitSourceWidthConstraint, let contentView = mainContentView {
            constraint.constant = contentView.bounds.width * clamped
            view.layoutSubtreeIfNeeded()
        }
    }

    /// Persist the split-view on/off preference. App-level only — never
    /// keyed by document URL (see `SplitViewPreferences`). Skipped while
    /// split is being force-exited for a document that cannot support it
    /// (non-markdown / oversized tab switch), because that exit reflects
    /// the *document*, not a user preference change: persisting it would
    /// silently forget the user's choice the moment they opened a large
    /// log file in another tab.
    private func persistSplitViewPreference(enabled: Bool) {
        guard !isForcingSplitExitForDocument else { return }
        SplitViewPreferences.saveEnabled(enabled)
    }

    /// Restore split view from persisted settings. Called once the first
    /// previewable document has been applied, so the size / kind guards
    /// in `setSplitView(_:)` have a real document to inspect.
    private func restoreSplitViewIfNeeded() {
        guard !hasRestoredSplitPreference else { return }
        hasRestoredSplitPreference = true
        splitFraction = SplitViewPreferences.storedFraction()
        guard SplitViewPreferences.storedEnabled() else { return }
        // `setSplitView(true)` enforces `supportsPreview` + the 10 MB
        // ceiling itself, so a stale `true` on an oversized document is
        // a no-op rather than a broken layout.
        setSplitView(true)
    }

    /// Wire up the side-by-side layout. Both panes are made visible,
    /// fill constraints are deactivated, and split constraints +
    /// divider view are installed.
    private func enterSplitLayout() {
        guard let contentView = mainContentView,
              let preview = previewViewController,
              let source = sourceViewController else { return }
        SplitZoom.match(source, preview, to: isShowingSource ? source.zoomLevel : preview.zoomLevel)

        // **Bug 2 hand-off (2026-05-23):** the preview pane is about
        // to become user-visible — flush any pending debounced parse
        // so the user does not see the previous render until the
        // 150 ms debounce timer fires. `flushPendingParseSync()`
        // is a no-op on size-disabled / non-Markdown docs.
        //
        // Prime the preview pane without a main-thread parse storm — see
        // `SplitPreviewPriming.primePreview(_:from:)`.
        if let doc = source.activeDocument {
            SplitPreviewPriming.primePreview(preview, from: doc)
        }

        // Make both panes visible regardless of prior single-pane
        // state. The single-pane logic stored last-shown state in
        // `isShowingSource` but we deliberately keep that flag
        // intact so exiting split returns to the previous mode.
        preview.view.isHidden = false
        source.view.isHidden = false

        // Drop the fill constraints — both views now share the
        // content area width with the divider in the middle.
        NSLayoutConstraint.deactivate(sourceFillConstraints)
        NSLayoutConstraint.deactivate(previewFillConstraints)

        // Install (or reuse) the divider.
        let divider = splitDividerView ?? {
            let d = SplitDividerView()
            d.translatesAutoresizingMaskIntoConstraints = false
            d.onDrag = { [weak self] deltaX in
                self?.adjustSplitFractionByDelta(deltaX)
            }
            // Persist on mouse-up only — one settings write per gesture
            // instead of one per delta.
            d.onDragEnd = { [weak self] in
                guard let self = self else { return }
                SplitViewPreferences.saveFraction(self.splitFraction)
            }
            contentView.addSubview(d)
            splitDividerView = d
            return d
        }()
        divider.isHidden = false

        // **Issue 1 fix (2026-05-23):** Install the source pane's
        // dedicated minimap. Lives between the source view and the
        // divider, mirrors the existing `editorMinimap`'s look, but
        // its scroll-on-drag and viewport indicator track the source
        // pane only. The pre-existing right-edge `editorMinimap`
        // becomes the preview pane's minimap while split is active.
        let sourceMinimap = splitSourceMinimap ?? {
            let m = EditorMinimapView(frame: .zero)
            m.translatesAutoresizingMaskIntoConstraints = false
            contentView.addSubview(m)
            splitSourceMinimap = m
            return m
        }()
        SplitMinimapWiring.configureSourceMinimap(sourceMinimap, source: source,
                                                  fallbackContent: currentRawMarkdown,
                                                  visible: isShowingMinimap)

        // Build constraints: source on left, source-minimap, divider,
        // preview on right. Source's width is multiplied by the
        // current split fraction; the constant is recomputed live
        // when the user drags the divider.
        let initialWidth = contentView.bounds.width * splitFraction
        let widthConstraint = source.view.widthAnchor
            .constraint(equalToConstant: max(120, initialWidth))
        widthConstraint.priority = .defaultHigh
        splitSourceWidthConstraint = widthConstraint

        splitConstraints = [
            // Source on left.
            source.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            source.view.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            source.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            widthConstraint,
            // Source-pane minimap immediately right of source. Width is
            // gated on `isShowingMinimap`: a hidden preference must not be
            // resurrected by *entering* split (defect, ui-tester 2026-09-16,
            // 3/3 — this constraint was unconditionally `minimapWidth`, so
            // ⌘\ drew a 100 pt strip while the pref stayed `false`).
            // `SplitMinimapWiring.width(visible:)` is the single source of
            // truth shared with `applyMinimapVisibility`.
            sourceMinimap.topAnchor.constraint(equalTo: contentView.topAnchor),
            sourceMinimap.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            sourceMinimap.leadingAnchor.constraint(equalTo: source.view.trailingAnchor),
            sourceMinimap.widthAnchor.constraint(equalToConstant: SplitMinimapWiring.width(visible: isShowingMinimap)),
            // Divider between source-minimap and preview.
            divider.topAnchor.constraint(equalTo: contentView.topAnchor),
            divider.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: sourceMinimap.trailingAnchor),
            divider.widthAnchor.constraint(equalToConstant: SplitDividerView.preferredWidth),
            // Preview on right.
            preview.view.topAnchor.constraint(equalTo: contentView.topAnchor),
            preview.view.leadingAnchor.constraint(equalTo: divider.trailingAnchor),
            preview.view.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            preview.view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
        ]
        NSLayoutConstraint.activate(splitConstraints)

        // **Issue 1 fix (2026-05-23):** While split is on, the
        // right-edge `editorMinimap` becomes the **preview pane's**
        // minimap exclusively — its drag scrolls the preview view,
        // its viewport tracks preview scroll. The source pane's
        // minimap (`splitSourceMinimap`) handles the source side.
        // `wireEditorMinimapScroll` is called from `applyDocument`
        // each time a document is activated and inspects
        // `isShowingSource`; force the preview-only routing now so
        // the binding is correct on the first frame of split mode.
        rewireEditorMinimapForSplit()

        // The minimap stays wired to whichever pane is "logically
        // active" so its scroll-tracking still works. In split this
        // matches the user's expectation: minimap reflects the side
        // they were last interacting with.
        wireMinimapToActiveView()

        view.layoutSubtreeIfNeeded()

        // **Source-empty fix (Bug 3 — 2026-05-23):** When split is
        // entered from preview-default mode, the source pane was
        // hidden at adoption time so AppKit deferred glyph
        // generation against a zero-sized text container. The result
        // is that even though `textView.textStorage.string` holds
        // the full document, no glyphs are laid out and the source
        // pane paints empty. Force a fresh content push *and* a
        // synchronous layout pass now that the pane has its real
        // frame so the user sees text on the first paint of split
        // mode. `displayContent`'s hash guard is bypassed because
        // we're activating from a hidden state.
        if let doc = source.activeDocument {
            source.resetDisplayedContentHash()
            source.displayContent(doc.markdownContent)
        }
        source.relayoutAfterUnhide()

        // Scroll sync (spec §4): source pane drives the preview pane.
        // Installed last so both panes already have their real frames —
        // the controller reads clip/document heights on its first sync.
        installSplitScrollSync()
    }

    /// Create the source→preview scroll sync controller for the currently
    /// live preview scroll view. Picks the EditorTextView-backed preview when
    /// it is the visible one, else the NSTextView path — the same
    /// st/non-st fallback as `rewireEditorMinimapForSplit()`.
    private func installSplitScrollSync() {
        splitScrollSync?.invalidate()
        splitScrollSync = nil
        guard let sourcePane = SplitPane.source(of: sourceViewController),
              let previewPane = SplitPane.preview(of: previewViewController) else { return }
        splitScrollSync = SplitScrollSyncController(
            sourceScrollView: sourcePane.scrollView,
            previewScrollView: previewPane.scrollView,
            previewDocumentView: previewPane.documentView,
            sourceHeight: sourcePane.heightProvider,
            // Explicit: in the >100 K tier the source pane's EditorTextView is
            // nested inside the scroll view's document view, so the anchored
            // path cannot find it by itself. See the initialiser's doc.
            sourceDocumentView: sourcePane.documentView
        )
        // Seed the anchor table from whatever render is already on screen.
        // Without this, a window that enters split at launch (session
        // restore turns `sideBySideEnabled` back on before any new render
        // arrives) would sync proportionally until the reader's first edit.
        refreshSplitScrollAnchors(rendered: currentContent,
                                  rawMarkdown: sourceViewController?.activeDocument?.markdownContent)
    }

    /// Re-install scroll sync after a pane's text backend was swapped.
    ///
    /// Both panes can change their backing scroll view *while split is
    /// active*: the preview swaps to/from `largePreviewScrollView` when
    /// rendered content crosses 100K chars, and the source swaps to/from
    /// `LargeFileEditorView.editorScrollView` on the same class of threshold
    /// (e.g. a huge paste). The sync controller holds its views weakly, so
    /// after a swap its refs go nil and `performSync` returns forever —
    /// sync dies silently with no visible symptom. Rebinding to the new
    /// views is the only way it survives a mid-split transition.
    func splitPaneBackendDidChange() {
        syncScrollersWithMinimap()  // a new backend brings its own scroll view
        guard isSplitView else { return }
        installSplitScrollSync()
    }

    /// Tear down the split layout and restore single-pane fill mode.
    private func exitSplitLayout() {
        guard let preview = previewViewController,
              let source = sourceViewController else { return }
        NSLayoutConstraint.deactivate(splitConstraints)
        splitConstraints.removeAll()
        splitSourceWidthConstraint = nil
        splitDividerView?.isHidden = true

        // Detach the scroll sync observers before the panes change
        // geometry, so no stale sync write lands on the single-pane
        // layout. `invalidate()` also drops its weak view refs.
        splitScrollSync?.invalidate()
        splitScrollSync = nil

        // **Issue 1 fix (2026-05-23):** Remove the source-pane
        // minimap that was active during split. Detach
        // `onScroll` so the closure doesn't keep `self` alive
        // longer than necessary.
        if let m = splitSourceMinimap {
            m.onScroll = nil
            m.removeFromSuperview()
            splitSourceMinimap = nil
        }

        // Restore the original fill constraints.
        NSLayoutConstraint.activate(sourceFillConstraints)
        NSLayoutConstraint.activate(previewFillConstraints)

        // Re-apply the previously logical single-pane visibility so
        // the user lands on whichever side they were on before
        // entering split.
        preview.view.isHidden = isShowingSource
        source.view.isHidden = !isShowingSource

        // Re-attach the right-edge `editorMinimap` to the active
        // pane (whichever just became visible). Without this it
        // would still be wired to "preview only" from
        // `rewireEditorMinimapForSplit()`.
        wireEditorMinimapScroll()

        view.layoutSubtreeIfNeeded()
        source.relayoutAfterUnhide()
    }

    /// Rewire `editorMinimap.onScroll` so a drag scrolls the **preview**
    /// pane regardless of `isShowingSource`. Called from
    /// `enterSplitLayout()` so the right-edge minimap acts as the
    /// preview-pane minimap for the duration of split mode.
    private func rewireEditorMinimapForSplit() {
        guard let em = editorMinimap else { return }
        // In split mode the right-edge minimap is dedicated to the preview pane only.
        MinimapEditorAnchor.attach(em, source: { nil }, preview: { [weak self] in self?.previewViewController })
    }

    /// Adjust the split fraction by a pixel delta from the divider's
    /// drag handler. Translates pixels into a fraction relative to
    /// the content view's current width and routes through the
    /// public `setSplitFraction(_:)` API so the same clamping +
    /// layout pass run.
    private func adjustSplitFractionByDelta(_ deltaX: CGFloat) {
        guard let contentView = mainContentView,
              let widthConstraint = splitSourceWidthConstraint,
              let resolved = SplitDividerDrag.resolve(deltaX: deltaX,
                                                     currentConstant: widthConstraint.constant,
                                                     totalWidth: contentView.bounds.width)
        else { return }
        widthConstraint.constant = resolved.constant
        splitFraction = resolved.fraction
        view.layoutSubtreeIfNeeded()
    }

    /// Toggles between preview and source view.
    ///
    /// **Bug 2 fix (2026-05-21):** Guarded against re-entrancy. When
    /// the user clicks the segmented control rapidly, prior animations
    /// must finish before the next toggle is honored. Without this
    /// guard, N stacked animations each schedule heavy completion work
    /// (`displayContent`, `applyFindQuery`, `setAttributedString`),
    /// freezing the main thread and leaving `view.isHidden` in an
    /// inconsistent state on the last completion.
    func toggleSourceView() {
        // **Side-by-side mode (Bug 3 — 2026-05-23):** when split is on,
        // a source/preview toggle has no meaningful effect (both panes
        // are visible). Treat the toggle as "exit split mode and show
        // the *opposite* of what was previously logically active". The
        // user can re-enter split via View → Side by Side.
        if isSplitView {
            setSplitView(false)
            // After exiting split, fall through to the normal toggle so
            // the panes flip away from whatever single-pane state we
            // restored to.
        }
        // Don't allow toggling for non-markdown files
        guard documentKind.supportsPreview else { return }

        // **Bug 3 fix (2026-05-21):** If the active document is past
        // the 10 MB markdown ceiling, the toggle is a no-op — preview
        // is unavailable for the lifetime of this document.
        if let active = sourceViewController?.activeDocument,
           active.markdownPreviewDisabledForSize {
            PerfLogger.action("view_toggle_blocked", ["reason": "size_ceiling"])
            // **UX-05 fix (2026-08-24):** acknowledge the keystroke. Returning
            // in silence made ⌘U look broken; the beep is the standard macOS
            // "that action isn't available" signal, and the flash points the
            // user at the persistent status-bar label that explains why.
            NSSound.beep()
            statusBar?.showFlashMessage(
                StatusBarView.SizeRestriction.previewDisabled.label
            )
            return
        }

        // Drop the request if a previous switch animation is still in
        // flight. The user's intent (toggle) is already represented by
        // the in-progress animation; another one would only stack work.
        if isAnimatingViewSwitch {
            PerfLogger.action("view_toggle_blocked", ["reason": "in_flight"])
            return
        }

        isShowingSource.toggle()

        // D-077 (2026-09-28): the pills and the tab's remembered mode must follow
        // EVERY mode change, not just pill clicks / ⌘⇧V. Persist the pin the tab
        // bar resolves from, then let the bar re-read it. Without this the
        // highlighted pill froze on the last *clicked* mode while ⌘U flipped the
        // view underneath it, and re-activating the tab
        // re-resolved the stale pin. No parse, no disk — but the bar refresh
        // rebuilds the tab pills (see D-079). The document is the one this toggle
        // flips (same as the size guard above); it equals `workspace.activeDocument`
        // because workspace changes are applied synchronously. Re-entry from a pill
        // click is a no-op: the pin already matches, so `refreshNow()` sees equal
        // tabs and never calls back into the bar's delegate.
        let newMode: TabDisplayMode = isShowingSource ? .source : .preview
        TabModel.persistDisplayMode(newMode, for: sourceViewController?.activeDocument)
        tabBarView?.syncDisplayModeFromModel()

        performViewSwitch(toSource: isShowingSource)
    }
    
    /// Updates the preview with the current source content.
    /// Called when switching from source view to preview view.
    func refreshPreviewFromSource() {
        guard let source = sourceViewController else { return }
        let currentText = source.currentText
        
        // Update the stored raw markdown
        currentRawMarkdown = currentText
    }
    
    /// Performs the actual view switch animation.
    private func performViewSwitch(toSource: Bool) {
        let viewSwitchID = "view_switch_\(CFAbsoluteTimeGetCurrent())"
        PerfLogger.markStart(viewSwitchID, "view_switch", [
            "to": toSource ? "source" : "preview",
            "doc": sourceViewController?.activeDocument?.displayName ?? "<none>",
        ])
        isShowingSource = toSource
        isAnimatingViewSwitch = true
        // D-043: source and preview are different strings (markdown vs rendered
        // text), so an in-flight find scan's offsets stop meaning anything the
        // moment the visible editor changes. Bumping the generation makes its
        // result get dropped rather than painted onto the wrong pane. Highlights
        // painted on the outgoing pane are also no longer ours to clear by
        // range, so the painted set is reset.
        noteFindTargetDidChange()
        findPaintedHighlights = []

        // **UX-06(b) fix (2026-08-24):** capture the *outgoing* pane's scroll
        // position BEFORE any content push or animation moves it, so the
        // incoming pane can be placed at the same relative spot. Read here
        // and not in the completion handler because `displayContent` below
        // rewrites the pane we are leaving.
        //
        // Only exclusive (single-pane) toggling needs this: in split view both
        // panes are visible and `SplitScrollSyncController` already keeps them
        // aligned continuously. Previously the exclusive path had no sync at
        // all, so ⌘U always dropped the reader at whatever fraction the
        // incoming pane happened to hold from its last visit — measured by the
        // audit as a preview frozen at 68.1% regardless of source position.
        let carriedScrollAnchor = isSplitView ? nil : ExclusiveToggleScroll.outgoingAnchor(
            enteringSource: toSource, source: sourceViewController, preview: previewViewController)
        
        syncScrollersWithMinimap()
        
        // When switching to preview, sync source content to preview
        if !toSource {
            if let source = sourceViewController {
                currentRawMarkdown = source.currentText
            }
            // **Bug 2 fix (2026-05-23):** Force a synchronous re-parse
            // so the preview reflects every keystroke entered while
            // source mode was visible — not whatever stale string the
            // last debounced background parse produced. Without this
            // flush the user types a paragraph in source, hits the
            // segmented-control toggle, and sees the *previous* render
            // until the next save. Skipped automatically for
            // non-markdown / size-disabled documents inside
            // `flushPendingParseSync()`.
            if let doc = sourceViewController?.activeDocument {
                doc.flushPendingParseSync()
            }
            // Preview population contract — invariant I2: the preview
            // pane must never be visibly empty when shown.
            //
            //   • If `renderedContent` is available (small files: sync
            //     parse on open; large files: async parse already
            //     completed), push it.
            //   • Otherwise, kick the async parse and synchronously push
            //     a raw-markdown placeholder so the user sees the
            //     document immediately. The async-parse completion fires
            //     `.documentContentDidChange`; the window controller
            //     forwards through `updatePreviewContent` which replaces
            //     the placeholder with the rendered output.
            //
            // Never performs synchronous heavy parsing on the main
            // thread.
            //
            // **Bug 3 fix (2026-05-21):** Defensive — never invoke
            // parse for oversized markdown even if a stale toggle
            // path tried to. The toggle is already gated upstream
            // but this guard prevents any race where toSource flips
            // false for a `markdownPreviewDisabledForSize` doc.
            if let doc = sourceViewController?.activeDocument {
                // Same three-way "show the freshest thing we have" decision as
                // the open path — see `SplitPreviewPriming.showFreshestState`.
                // Its markdown + size guard also keeps the old defensive check
                // here: an oversized document can never reach a parse, however
                // a stale toggle arrived.
                if let rendered = SplitPreviewPriming.showFreshestState(previewViewController,
                                                                       for: doc) {
                    currentContent = rendered
                }
            }
        }

        // When switching to source on a large file whose
        // `LargeFileEditorView` was never activated (because the user
        // opened with Preview default), activate it now. The activation
        // is the single significant cost on this path; performing it
        // here — only when source becomes visible — is the lazy-
        // activation contract from the architectural redesign.
        if toSource,
           let doc = sourceViewController?.activeDocument,
           doc.documentKind.isMarkdown,
           sourceViewController?.largeFileEditor?.currentDocumentID != ObjectIdentifier(doc) {  // RC-1: another tab's editor ≠ ours
            if doc.isMemoryMappedMode {
                sourceViewController?.displayMemoryMappedContent(doc)
            } else if (doc.markdownContent as NSString).length > SourceViewController.largeFileHighlightThreshold {
                sourceViewController?.displayContent(doc.markdownContent)
            }
        }

        // Rewire minimap to the active view before animation
        wireMinimapToActiveView()
        
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animationDuration
            context.allowsImplicitAnimation = true
            
            previewViewController?.view.isHidden = isShowingSource
            sourceViewController?.view.isHidden = !isShowingSource
            
            // Minimap: when LargeFileEditorView is active, it has its own
            // embedded minimap — keep the old external one hidden.
            let largeFileActive = sourceViewController?.isUsingLargeFileEditor == true
            if isShowingMinimap && !largeFileActive {
                minimapWidthConstraint?.constant = minimapWidth
                minimapView?.isHidden = false
            } else if largeFileActive {
                minimapWidthConstraint?.constant = 0
                minimapView?.isHidden = true
            }
            
            view.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            self?.isAnimatingViewSwitch = false
            PerfLogger.markEnd(viewSwitchID, "view_switch")

            // Make the active editor first responder so text selection works immediately.
            // Exception: if the find bar is open, the user just invoked
            // ⌥⌘F (Find & Replace) which toggled to source AND opened
            // the bar — give focus to the search field, not the editor.
            //
            // **UX-06(a) fix (2026-08-24):** the `else` branch is new. Toggling
            // *into* preview used to leave first responder wherever it was
            // (typically the window), so space / ↓ / PageDown did nothing until
            // the user clicked inside the pane — keyboard-only reading was
            // impossible. Preview is read-only, but its text view is the object
            // AppKit routes scroll key-bindings to, so it must own focus.
            if toSource {
                if let bar = self?.findBar {
                    // Re-focus the search field so keystrokes go to the
                    // bar instead of the editor.
                    bar.focusSearchField()
                } else if let editor = self?.sourceViewController?.largeFileEditor {
                    self?.view.window?.makeFirstResponder(editor.editorView)
                } else if let tv = self?.sourceViewController?.textView {
                    self?.view.window?.makeFirstResponder(tv)
                }
                // D-078: un-hiding the editor posts no selection change, so `Ln`
                // still showed the last-written value (another tab's line, or `Ln 1`).
                self?.sourceViewController?.republishSelectionMetrics()
            } else if self?.findBar == nil {
                self?.focusPreviewScrollTarget()
            }

            // **UX-06(b) fix (2026-08-24):** place the now-visible pane at the
            // fraction the outgoing pane was showing. Deferred to the next
            // runloop turn because the pane we are scrolling was populated by
            // `displayContent` during this same switch: its document view has
            // not been laid out yet, so `frame.height` is still stale and the
            // fraction→offset math would clamp to 0. One extra tick is the same
            // pattern the minimap push below already relies on.
            if let anchor = carriedScrollAnchor {
                DispatchQueue.main.async { self?.applyCarriedScrollAnchor(anchor) }
            }

            // If the find bar is open, the active editor just changed
            // out from under it — re-apply the current query against
            // the NEW target so the user does not have to re-type. Old
            // highlights belong to the now-hidden editor and would
            // never be seen; the fresh `applyFindQuery` call paints
            // highlights on the visible editor and refreshes the
            // match-count UI. Without this hook, switching source ↔
            // preview while the bar was open silently froze the
            // counter at its previous value.
            if let bar = self?.findBar {
                self?.applyFindQuery(bar.query, options: bar.options)
            }

            // Update minimap content after animation completes
            if let self = self {
                DispatchQueue.main.async {
                    if toSource {
                        if self.sourceViewController?.isUsingLargeFileEditor == true {
                            self.sourceViewController?.pushMinimapForLargeFile()
                        } else {
                            self.sourceViewController?.updateMinimapContent()
                        }
                    } else {
                        self.previewViewController?.pushContentToMinimapIfNeeded()
                    }
                }
            }
        }
    }
    
    // MARK: - Minimap
    
    /// Toggles minimap visibility WITHOUT touching the persisted global
    /// preference. Works for all file types.
    ///
    /// Behaviour-only on purpose: `DistractionFreeController` brackets the
    /// minimap through this method, and a ⇧⌘D that rewrote the user's global
    /// preference (and pushed it into every other window) would be a defect.
    /// The user-facing ⇧⌘M path is `userToggleMinimap()` in
    /// `ContentContainerViewController+Minimap.swift`, which persists and
    /// broadcasts. The visibility mechanics themselves live there too.
    func toggleMinimap() {
        let shouldShow = !isShowingMinimap
        if shouldShow { wireMinimapToActiveView() }
        setMinimapVisible(shouldShow, persist: false, broadcast: false)
    }

    /// Write access to `isShowingMinimap` for the `+Minimap` extension
    /// (a `private(set)` property is not settable across files).
    func setIsShowingMinimapFlag(_ visible: Bool) {
        isShowingMinimap = visible
    }

    /// Read access to the split-mode source minimap for the `+Minimap`
    /// extension, which must collapse both minimaps: users perceive one.
    var splitSourceMinimapForVisibility: EditorMinimapView? { splitSourceMinimap }
    
    // MARK: - Minimap Wiring

    /// Wires the unified EditorMinimapView to scroll the active editor.
    private func wireEditorMinimapScroll() {
        guard let em = editorMinimap else { return }
        // Source mode scrolls through `SplitPane.scrollSource`, which routes a
        // large file through `LargeFileEditorView.scrollToFraction(_:)` (2026-05-21
        // minimap-drag fix), and tracks the editor's real lines.
        MinimapEditorAnchor.attach(em,
                                   source: { [weak self] in self?.isShowingSource == true ? self?.sourceViewController : nil },
                                   preview: { [weak self] in self?.previewViewController })
    }

    /// Updates the unified EditorMinimapView with the current scroll position.
    /// Called by source/preview view controllers when they scroll.
    ///
    /// **Issue 1 fix (2026-05-23):** While split view is active, source
    /// and preview each own a separate minimap. The optional
    /// `fromSource` flag tells the container which side originated
    /// the call so the correct minimap's viewport indicator updates.
    /// Default `false` keeps the legacy single-pane callers (preview)
    /// working without modification.
    func updateEditorMinimapViewport(scrollFraction: CGFloat,
                                     viewportFraction: CGFloat,
                                     fromSource: Bool = false) {
        if isSplitView {
            // Split: route to per-pane minimap. Source side updates
            // `splitSourceMinimap`; preview side updates the right-
            // edge `editorMinimap` (which is the preview minimap
            // while split is active).
            if fromSource {
                splitSourceMinimap?.updateViewport(scrollFraction: scrollFraction,
                                                   viewportFraction: viewportFraction)
            } else {
                editorMinimap?.updateViewport(scrollFraction: scrollFraction,
                                               viewportFraction: viewportFraction)
            }
            return
        }
        editorMinimap?.updateViewport(scrollFraction: scrollFraction,
                                       viewportFraction: viewportFraction)
    }

    /// Helper: push raw markdown content into both minimaps. In single
    /// mode only `editorMinimap` exists; in split mode both
    /// `editorMinimap` and `splitSourceMinimap` mirror the same
    /// content (their viewport indicators differ; their backing text
    /// is identical because both panes render the same document).
    func setMinimapContent(_ text: String) {
        editorMinimap?.setContent(text)
        splitSourceMinimap?.setContent(text)
    }
    
    /// Wires the OLD minimap delegate and view reference to the currently active view.
    /// For preview mode (markdown): minimap ↔ previewViewController
    /// For source mode (all file types): minimap ↔ sourceViewController
    func wireMinimapToActiveView() {
        guard let minimap = minimapView else { return }
        
        if documentKind.supportsPreview && !isShowingSource {
            // Wire to preview (markdown preview mode)
            minimap.delegate = previewViewController
            previewViewController?.minimapView = minimap
            sourceViewController?.minimapView = nil
        } else {
            // Wire to source view (for code/plain text files, or markdown in source mode)
            minimap.delegate = sourceViewController
            sourceViewController?.minimapView = minimap
            previewViewController?.minimapView = nil
        }
        syncScrollersWithMinimap()
    }
    
    // MARK: - Zoom

    /// The three zoom commands were three copies of the same
    /// "route to the visible pane, then report its new level to the status bar"
    /// shape, differing only in which method they called. Collapsed 2026-08-24
    /// (§7 in-file cleanup, no behavior change): one router means the
    /// status-bar update can no longer be forgotten on a new zoom command, and
    /// each public entry point is now a single line.
    private func applyZoom(_ command: (SourceViewController) -> Void,
                           _ previewCommand: (PreviewViewController) -> Void) {
        if isShowingSource { sourceViewController.map(command) } else { previewViewController.map(previewCommand) }
        let level = (isShowingSource ? sourceViewController?.zoomLevel : previewViewController?.zoomLevel) ?? 1.0
        if isSplitView { SplitZoom.match(sourceViewController, previewViewController, to: level) }
        statusBar?.updateZoomLevel(level)
    }

    func zoomIn() { applyZoom({ $0.zoomIn() }, { $0.zoomIn() }) }

    func zoomOut() { applyZoom({ $0.zoomOut() }, { $0.zoomOut() }) }

    func resetZoom() { applyZoom({ $0.resetZoom() }, { $0.resetZoom() }) }

    // MARK: - Mouse Line Tracking

    /// Tracking-area ownership and the point→line lookup live in
    /// `MouseLineTracker` (extracted 2026-08-24, CONTRIBUTING.md, "File size limits"). The
    /// `mouseMoved` override has to stay here — only a responder in the chain
    /// receives it — so this section is now just the forward.
    private func installMouseTrackingArea() {
        guard let contentView = mainContentView else { return }
        mouseLineTracker.install(on: contentView, owner: self)
    }

    /// **UX-16 behaviour change (2026-08-24):** this used to write the line
    /// *under the mouse pointer* into the status bar's `Ln` segment. That
    /// fought the caret line (which the selection delegate now owns) and was
    /// wrong on its own terms: no mainstream editor reports a hover line as
    /// the cursor position, so merely moving the mouse across the text made
    /// `Ln` disagree with where typing would actually land. `Ln` is now
    /// caret-only. The tracking area itself is retained — it costs nothing
    /// and a deliberate hover readout can be reintroduced in its own status
    /// segment later.
    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        // The Source/Preview segmented control now lives in the tab
        // bar with its own cursor tracking — no special mouse-moved
        // handling is required from the container.
    }

    // MARK: - Theme
    
    @objc private func themeDidChange() {
        updateTheme()
        // Reset content hash so re-rendered content (same raw markdown,
        // different attributed string colors) passes the change guard.
        contentHash = 0
        
        // Re-apply theme to the minimap atomically so it picks up the new
        // background/text colors without waiting for a tab switch.
        let theme = ThemeManager.shared.currentTheme
        editorMinimap?.applyTheme(
            background: theme.backgroundColor,
            textColor: theme.textColor
        )
        splitSourceMinimap?.applyTheme(
            background: theme.backgroundColor,
            textColor: theme.textColor
        )
    }
    
    // MARK: - Autosave Flash
    
    @objc private func documentDidAutosave(_ notification: Notification) {
        // Only flash for the document active in THIS container.
        guard let doc = notification.object as? MarkdownDocument else { return }
        // Check if this is our active document (via the parent window controller's workspace).
        guard let wc = view.window?.windowController as? DocumentWindowController,
              wc.workspace.activeDocument === doc else { return }
        statusBar?.showFlashMessage("Autosaved")
    }
    
    /// Called when a child scroll view's clip view frame changes.
    /// The Source/Preview toggle no longer floats above the editor —
    /// it lives in the persistent tab bar — so this callback is a
    /// no-op kept only for the existing observer registration.
    @objc private func contentClipViewFrameDidChange() {
        // Intentionally empty.
    }
    
    private func updateTheme() {
        let theme = ThemeManager.shared.currentTheme
        // Use sidebar background color for the container (which hosts the divider area)
        view.layer?.backgroundColor = theme.sidebarBackgroundColor.cgColor
    }
    
    // MARK: - Content Update
    
    /// Updates the displayed content after document changes.
    /// Called when the document content is updated (e.g., after editing
    /// or when an async parse for a large file completes).
    ///
    /// **Unconditional in the renderedContent → preview direction.**
    /// The container does not hash-guard here. Hash deduplication for
    /// the purpose of avoiding redundant text-storage writes lives
    /// inside `previewViewController.displayContent`. Allowing the
    /// container to short-circuit would create the empty-preview path
    /// that produced regression #4 — the async-parse completion would
    /// no-op against a placeholder push that ran a moment earlier.
    func updatePreviewContent(_ attributedString: NSAttributedString, rawMarkdown: String) {
        contentHash = rawMarkdown.hashValue
        currentContent = attributedString
        currentRawMarkdown = rawMarkdown

        // **UX-07A fix (2026-08-24):** do NOT reset the preview's content hash
        // here. The reset was documented as "defensive and cheap"; on a 5 MB
        // document it is neither — it defeats `displayContent`'s dedupe guard
        // and forces a full `EditorTextView.setString`, ~250 ms of main thread each
        // time. One Source→Preview toggle reaches this method up to three times
        // (window-controller pre-sync, the view switch itself, then the async
        // parse completion), so the reset alone accounted for ~0.75 s of the
        // measured 3.3 s toggle. The guard it was bypassing already does the
        // right thing: a placeholder push hashes the RAW markdown while this
        // pushes the RENDERED string, so the hashes differ and the replacement
        // happens anyway — while an identical re-push is now correctly skipped.
        previewViewController?.displayContent(attributedString)
        // Content-anchored split sync (2026-08-25): the rendered string just
        // changed shape, so the heading anchor table describing it is stale.
        // This is the single funnel every render arrival passes through —
        // `performAsyncParse` and `rerender()` both deliver here via the
        // window controller — so rebuilding here covers both invalidation
        // triggers without touching either over-cap file. No-op outside
        // split, and the scan itself is size-gated off-main.
        refreshSplitScrollAnchors(rendered: attributedString, rawMarkdown: rawMarkdown)
    }

    /// Rebuild the split-sync heading anchor table.
    ///
    /// Deliberately does NOT run on geometry changes (resize, font, theme,
    /// zoom, preview backend swap): anchors are keyed on character offsets,
    /// so all of those leave the table valid. Only a text or render change
    /// invalidates it.
    private func refreshSplitScrollAnchors(rendered: NSAttributedString?,
                                           rawMarkdown: String?) {
        guard let rendered = rendered,
              let raw = rawMarkdown,
              let snapshot = (raw as NSString).copy() as? NSString else {
            toggleScrollAnchors = nil
            splitScrollSync?.updateAnchors(nil)
            return
        }
        // Built in and out of split: the ⌘U toggle carry maps through it too.
        SplitAnchorBuilder.install(rawMarkdown: snapshot, rendered: rendered) { [weak self] map in
            self?.toggleScrollAnchors = map
            if self?.isSplitView == true { self?.splitScrollSync?.updateAnchors(map) }
        }
    }

    /// Pushes a raw-markdown attributed string into the preview pane
    /// as a placeholder while the async parse is in flight. Guarantees
    /// the preview is never visibly empty for any document size on any
    /// path (invariant I2). Called from `applyDocument` (when the document
    /// opens with Preview default and `renderedContent` is nil) and
    /// from `performViewSwitch(toSource: false)` (when the user clicks
    /// Preview before the parse has completed).
    ///
    /// The placeholder is replaced by the rendered attributed string
    /// on the next `.documentContentDidChange` notification.
    /// DEPRECATED (2026-08-24 → no replacement needed; ledger D-026).
    /// Zero callers — it is `private`, and its only occurrence in the repo is
    /// this declaration, so nothing outside can reach it either. Invariant I2
    /// ("the preview pane must never be visibly empty") is now upheld by the
    /// loading-indicator branch in `performViewSwitch` and by
    /// `PreviewPlaceholders`. Not deleted here because removal belongs in its
    /// own change with the runtime evidence, per CONTRIBUTING.md §7.
    private func pushRawMarkdownPlaceholder(_ rawMarkdown: String) {
        let theme = ThemeManager.shared.currentTheme
        let font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let placeholder = NSAttributedString(
            string: rawMarkdown,
            attributes: [
                .font: font,
                .foregroundColor: theme.textColor
            ]
        )
        previewViewController?.resetContentHash()
        previewViewController?.displayContent(placeholder)
    }
    
    // MARK: - Find Bar
    
    /// Shows the custom find bar. Idempotent — returns the existing bar
    /// if one is already open. The bar is anchored to the inside edges of
    /// the editor pane and rendered above all editor children.
    @discardableResult
    func showFindBar() -> EditorioFindBar {
        if let existing = findBar { return existing }
        
        let bar = EditorioFindBar()
        bar.delegate = self
        view.addSubview(bar, positioned: .above, relativeTo: nil)
        findBar = bar
        
        guard let sidebarHost = sidebarHostView else {
            // Defensive: can't constrain without anchors yet — bail.
            return bar
        }
        
        // §1.1 — find bar spans the editor pane content area: from
        // sidebar.trailing to the visible minimap's leading edge. The
        // unified `EditorMinimapView` occupies a dedicated 100 pt strip
        // at the right; the find bar must NOT overlay it (regression
        // FindReplaceTests §1.1: `bar.maxX == minimap.leadingAnchor`).
        let leading = bar.leadingAnchor.constraint(equalTo: sidebarHost.trailingAnchor)
        let trailing: NSLayoutConstraint
        if let em = editorMinimap {
            trailing = bar.trailingAnchor.constraint(equalTo: em.leadingAnchor)
        } else {
            trailing = bar.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        }
        findBarLeadingConstraint = leading
        findBarTrailingConstraint = trailing
        
        // Find bar sits BELOW the tab bar (spec §6 z-order, test 15).
        let findBarTop: NSLayoutYAxisAnchor = tabBarView?.bottomAnchor ?? view.topAnchor
        let heightConstraint = bar.heightAnchor.constraint(equalToConstant: bar.currentPreferredHeight)
        findBarHeightConstraint = heightConstraint
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: findBarTop),
            leading,
            trailing,
            heightConstraint
        ])
        
        // Push editor pane down by the find-bar height; layout immediately.
        contentTopConstraint?.constant = bar.currentPreferredHeight
        view.layoutSubtreeIfNeeded()

        // Re-sync editor inset whenever the user toggles replace mode
        // (the bar's height grows / shrinks by 30 pt). Removed in
        // `hideFindBar` so we never observe a freed bar.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(findBarHeightDidChange(_:)),
            name: .editorioFindBarHeightDidChange,
            object: bar
        )
        
        // Pre-fill with current selection (parity with NSTextFinder
        // behaviour). Routed through the FindTarget so the EditorTextView
        // path (large source / large preview) pre-fills correctly too —
        // before this fix the read happened against an empty NSTextView
        // and the bar always opened blank on >100 K-char files.
        if let target = activeFindTarget() {
            let sel = target.selectedRange
            let nsContent = target.content as NSString
            if sel.length > 0,
               sel.length < 200,
               NSMaxRange(sel) <= nsContent.length {
                let snippet = nsContent.substring(with: sel)
                bar.setQuerySilently(snippet)
            }
        }
        bar.focusSearchField()
        // Trigger an initial search so any pre-filled text immediately
        // highlights in the editor.
        applyFindQuery(bar.query, options: bar.options)
        
        return bar
    }
    
    /// Hides the find bar (if shown), restores editor inset, returns focus to editor.
    func hideFindBar() {
        guard let bar = findBar else { return }
        NotificationCenter.default.removeObserver(self,
                                                  name: .editorioFindBarHeightDidChange,
                                                  object: bar)
        bar.removeFromSuperview()
        findBar = nil
        findBarLeadingConstraint = nil
        findBarTrailingConstraint = nil
        findBarHeightConstraint = nil
        contentTopConstraint?.constant = 0
        view.layoutSubtreeIfNeeded()
        
        // Clear any active find highlights.
        clearFindHighlights()

        // Return focus to the active editor (NSTextView or EditorTextView,
        // whichever is hosting the visible content).
        if let target = activeFindTarget() {
            view.window?.makeFirstResponder(target.responder)
        }
    }
    
    /// Toggle convenience used by ⌘F.
    @objc func toggleFindBar(_ sender: Any?) {
        if findBar != nil {
            hideFindBar()
        } else {
            showFindBar()
        }
    }

    /// Wired to ⌥⌘F via the menu — opens the find bar (if needed) and
    /// expands the replace row. Always shows the bar with replace
    /// visible regardless of prior state, so the user gets a
    /// predictable replacement UI.
    ///
    /// If the user is currently in preview (read-only) mode, switch
    /// to source first so the replace operation has a writable
    /// target. Replace simply isn't meaningful against a non-editable
    /// preview — auto-switching keeps the menu item working.
    @objc func toggleFindReplaceBar(_ sender: Any?) {
        let needsSourceSwitch = !isShowingSource
        if needsSourceSwitch {
            toggleSourceView()
        }
        let bar = findBar ?? showFindBar()
        bar.setReplaceVisible(true)
        // Editor inset re-sync: the bar grew taller; mirror that into
        // the editor's top constraint so content doesn't overlap.
        findBarHeightConstraint?.constant = bar.currentPreferredHeight
        contentTopConstraint?.constant = bar.currentPreferredHeight
        view.layoutSubtreeIfNeeded()
        // Focus the search field. When we just switched modes the
        // source view's `becomeFirstResponder` flow lands on the
        // next runloop turn and would steal focus from the bar; we
        // therefore re-focus on the next runloop tick to win the
        // race. (Safe in the no-switch path too: the second focus
        // request is idempotent.)
        bar.focusSearchField()
        if needsSourceSwitch {
            DispatchQueue.main.async { [weak bar] in
                bar?.focusSearchField()
            }
        }
    }

    /// Notification handler — bar's replace-row visibility toggled.
    @objc private func findBarHeightDidChange(_ note: Notification) {
        guard let bar = note.object as? EditorioFindBar, bar === findBar else { return }
        findBarHeightConstraint?.constant = bar.currentPreferredHeight
        contentTopConstraint?.constant = bar.currentPreferredHeight
        view.layoutSubtreeIfNeeded()
    }
    
    // MARK: - Find

    /// Find state. The pipeline that reads and writes these lives in
    /// `ContentContainer+Find.swift` (extracted 2026-08-24, CONTRIBUTING.md, "File size limits");
    /// they stay here because Swift forbids stored properties in an extension.
    ///
    /// The setters were `private(set)` while the pipeline was in this file.
    /// They are now plain internal, because `private(set)` is file-scoped and
    /// would block the extracted pipeline itself. The read-only intent is
    /// preserved by convention and by there being exactly one writer: the find
    /// pipeline. Tests already read these to assert match counts.
    var findMatches: [NSRange] = []
    /// Index into `findMatches` of the currently-selected match, or -1.
    var findCurrentIndex: Int = -1

    // MARK: - D-043 find-pipeline state

    /// Exactly the ranges the last `applyMatchHighlights` painted, in the
    /// adapter's own clearing coordinate space (VIEW space for the
    /// memory-mapped target, DOC space elsewhere).
    ///
    /// Exists so the next pass can clear those ranges instead of clearing the
    /// whole document, which was 78 % of main-thread time at 15 MB.
    /// Treat it as
    /// opaque: it is whatever the adapter returned, never a subset of
    /// `findMatches` that this file computed.
    var findPaintedHighlights: [NSRange] = []

    /// Coalesces keystrokes and runs the match scan off the main thread.
    /// Owned here because the find session's lifetime is the container's.
    let findScanCoordinator = FindScanCoordinator()

    /// Monotonic counter bumped whenever the document text changes.
    ///
    /// A background find result computed against revision N is meaningless once
    /// the document is at N+1 — its offsets describe text the user has already
    /// edited — so results carry the revision they were captured at and stale
    /// ones are discarded rather than applied.
    var findDocumentRevision: Int = 0

    /// Monotonic counter bumped whenever the active editor changes identity.
    ///
    /// Bumped from exactly two funnels, which between them cover every way the
    /// active editor can change: `performViewSwitch` (source↔preview toggle) and
    /// `applyDocument` (tab switch, tier change, document close). Naming them
    /// here rather than describing the situations abstractly is deliberate — the
    /// previous comment listed "source↔preview toggle, tab switch, tier change"
    /// while only the toggle actually called it, and the gap shipped as a real
    /// defect (stale scan results applied across a tab switch). If you add a
    /// third way to swap the editor, add the call and add it to this list.
    ///
    /// Separate from `findDocumentRevision` because the failure is different:
    /// the text may be untouched while the ranges now refer to a completely
    /// different string (e.g. preview's rendered text vs source's markdown).
    var findTargetGeneration: Int = 0

    /// Invalidates in-flight find results after a document edit. Called from
    /// the edit funnels below; cheap enough (one integer increment) to sit on
    /// the typing hot path.
    func noteFindDocumentDidChange() {
        findDocumentRevision &+= 1
    }

    /// Invalidates in-flight find results after the active editor changes.
    func noteFindTargetDidChange() {
        findTargetGeneration &+= 1
    }
}

// MARK: - Save Actions (Responder Chain)

extension ContentContainerViewController {
    
    @objc func editorioSaveAs(_ sender: Any?) {
        #if DEBUG
        NSLog("[SAVE] editorioSaveAs on ContentContainer CALLED!")
        #endif
        // Forward to window controller
        if let wc = view.window?.windowController as? DocumentWindowController {
            wc.editorioSaveAs(sender)
        }
    }
    
    @objc func editorioSave(_ sender: Any?) {
        #if DEBUG
        NSLog("[SAVE] editorioSave on ContentContainer CALLED!")
        #endif
        if let wc = view.window?.windowController as? DocumentWindowController {
            wc.editorioSave(sender)
        }
    }
}

// MARK: - SourceViewControllerDelegate

extension ContentContainerViewController: SourceViewControllerDelegate {
    
    func sourceViewController(_ controller: SourceViewController, didChangeContent content: String) {
        // D-043: an in-flight background find scan holds offsets into the
        // pre-edit text; bumping the revision makes its result get discarded
        // instead of selecting/painting the wrong range.
        noteFindDocumentDidChange()
        // Forward the change to our delegate (which will be the DocumentWindowController)
        delegate?.contentContainer(self, didChangeContent: content)
    }

    func sourceViewController(_ controller: SourceViewController,
                              didApplyEdit edit: TextEdit,
                              fullText: () -> String) {
        // D-043 — same reasoning as `didChangeContent`. This is the incremental
        // typing funnel, so it is the one that actually fires while a user edits;
        // a single integer increment is acceptable on this hot path.
        noteFindDocumentDidChange()
        // Re-engage split scroll sync: per spec §4 a manual preview
        // scroll pauses sync "until the next edit or editor scroll".
        // This is a single Bool write — the typing path stays clean
        // (nil while not in split, so single-pane typing is untouched).
        splitScrollSync?.noteUserEdit()
        // Forward the incremental edit. The closure is passed through to
        // the delegate so `fullText` is only materialised if the downstream
        // adopter actually needs it (the document path doesn't).
        guard let delegate = delegate else { return }
        delegate.contentContainer(self, didApplyEdit: edit, fullText: fullText)
    }
    
    func sourceViewController(_ controller: SourceViewController,
                                didChangeSelection chars: Int,
                                lines: Int) {
        // Surface selection metrics in the status bar.
        statusBar?.updateSelection(chars: chars, lines: lines)
        // **UX-16:** keep `Ln` on the *caret* line. This delegate fires on
        // every caret move, so arrow keys / ⌘↑ / Go-to-line / click all
        // refresh it; previously only `mouseMoved` wrote `Ln`, which meant
        // keyboard navigation left a stale number on screen indefinitely.
        let position = controller.caretLineColumn
        statusBar?.updateLineNumber(position.line)
    }
}

// MARK: - SidebarViewControllerDelegate

extension ContentContainerViewController: SidebarViewControllerDelegate {

    func sidebar(_ controller: SidebarViewController, didOpenFileAt url: URL) {
        NSDocumentController.shared.openDocument(withContentsOf: url, display: true) { _, _, _ in }
    }
}

// MARK: - TabBarViewDelegate

extension ContentContainerViewController: TabBarViewDelegate {

    func tabBarView(_ view: TabBarView, didChangeDisplayMode mode: TabDisplayMode) {
        // Mirror the change in the editor surface. Markdown documents
        // toggle between preview and source; non-previewable documents
        // never reach this delegate (the segmented control is disabled).
        guard documentKind.supportsPreview else { return }
        switch mode {
        case .source:
            if !isShowingSource { toggleSourceView() }
        case .preview:
            if isShowingSource { toggleSourceView() }
        }
    }

    func tabBarView(_ view: TabBarView, displayModePreviewUnavailableForActiveTab tabTitle: String) {
        // Spec §5: brief status-bar message, no alert. Status bar
        // doesn't yet have a generic message slot — log to console as
        // a placeholder until a flash-message API is added.
        #if DEBUG
        NSLog("[TabBar] Preview not available for: %@", tabTitle)
        #endif
    }
}

