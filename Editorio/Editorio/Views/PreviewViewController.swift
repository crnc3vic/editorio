//
//  PreviewViewController.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa

// MARK: - PlainTextCopyTextView

/// NSTextView subclass that copies only plain text to the pasteboard.
/// Used in PreviewViewController to avoid expensive RTF serialization
/// of the heavily-attributed rendered markdown content.
/// Clicks, keys and the menu go to `PreviewInteraction`. Links use the custom
/// `.editorioLinkURL` attribute, avoiding NSTextView's heavy `.link` processing.
class PlainTextCopyTextView: TopKeepingTextView {

    /// Flag to indicate mouse tracking (selection) is in progress.
    /// Scroll handlers check this to skip expensive work during selection.
    static var isTrackingSelection = false

    override func mouseDown(with event: NSEvent) {
        let deliveryDelay = (ProcessInfo.processInfo.systemUptime - event.timestamp) * 1000
        let start = CFAbsoluteTimeGetCurrent()

        // Capture the click location IN VIEW COORDS BEFORE entering
        // NSTextView's tracking loop. We do the link lookup AFTER the
        // tracking loop returns (i.e. once mouseUp has happened) so we
        // can also see whether the user dragged. NSTextView's super
        // implementation runs an inner event loop that consumes the
        // terminating mouseUp event entirely — meaning `mouseUp(with:)`
        // is NEVER called on this view by AppKit. Any link-handling
        // code in `mouseUp(with:)` is therefore dead code; the
        // resilient place to detect a click-on-link is right here,
        // bracketed around `super.mouseDown`.
        let clickPoint = convert(event.locationInWindow, from: nil)

        PlainTextCopyTextView.isTrackingSelection = true
        // NSTextView's tracking loop: blocks until mouseUp.
        let isClick = wasPlainClick(event) { super.mouseDown(with: event) }
        PlainTextCopyTextView.isTrackingSelection = false

        if isClick { previewInteraction?.previewClicked(at: clickPoint, in: self) }

        let elapsed = (CFAbsoluteTimeGetCurrent() - start) * 1000
        #if DEBUG
        NSLog("[SELECTION-PRV] delay: %.1fms, mouseDown→mouseUp: %.1fms", deliveryDelay, elapsed)
        #endif
    }

    /// Accept the first mouse click into a non-key window so the click is
    /// delivered to the view (and therefore handled as a link click) instead
    /// of being consumed solely to activate the window.
    ///
    /// User report (2026-05-22): "Links are not easily clickable in preview
    /// mode. Takes multiple clicks to open link." Root cause: with
    /// `isEditable=false` + `isSelectable=true`, AppKit's default
    /// `acceptsFirstMouse(for:)` returns `false`, so the first click on an
    /// inactive window is swallowed by AppKit purely to make the window
    /// key — it is never delivered to `mouseDown`/`mouseUp`, so our custom
    /// `.editorioLinkURL` lookup never runs. The user has to click again.
    /// Returning `true` makes the same click do both: activate the window
    /// AND fire the link.
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        return true
    }

    // Prevent NSTextView's internal mouseMoved handler from triggering
    // NSSharingServicePicker._queryServices — a synchronous XPC call to the
    // sharing services daemon that blocks the main thread for 1-6 seconds.
    // The preview is read-only; cursor management is handled by
    // resetCursorRects/cursorUpdate overrides.
    override func mouseMoved(with event: NSEvent) {
        // Do NOT call super.
    }

    override func keyDown(with event: NSEvent) {
        if previewInteraction?.previewTyped(event) != true { super.keyDown(with: event) }
    }

    override func copy(_ sender: Any?) {
        guard let selectedRange = selectedRanges.first as? NSRange,
              selectedRange.length > 0,
              let textStorage = textStorage else {
            super.copy(sender)
            return
        }

        let plainText = (textStorage.string as NSString).substring(with: selectedRange)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(plainText, forType: .string)
    }
    
    // Prevent the macOS Services infrastructure from triggering expensive
    // pasteboard data preparation on every selection change.
    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType != nil {
            return nil
        }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    // Prevent RTF serialization that freezes the app during text selection.
    // NSTextView calls writeSelection for drag-and-drop prep and Services menu.
    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] {
        return [.string]
    }

    override func writeSelection(to pboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        guard let selectedRange = selectedRanges.first as? NSRange,
              selectedRange.length > 0,
              let textStorage = textStorage else {
            return super.writeSelection(to: pboard, types: types)
        }
        let plainText = (textStorage.string as NSString).substring(with: selectedRange)
        pboard.clearContents()
        pboard.setString(plainText, forType: .string)
        return true
    }

    override func resetCursorRects() {
        // The text can be selected. Over a link the pointer changes in `PreviewHover`.
        addCursorRect(bounds, cursor: .iBeam)
    }
    
    override func cursorUpdate(with event: NSEvent) {
        // Do NOT call super: `PreviewHover` sets the pointer.
    }
    
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        // Remove cursor-update tracking areas that NSTextView adds internally.
        // These fire cursorUpdate(with:) which sets I-beam, overriding
        // floating controls like the ViewModeToggle.
        for area in trackingAreas where area.options.contains(.cursorUpdate) {
            removeTrackingArea(area)
        }
    }

    // MARK: - Menu Validation

    /// Disable Find-and-Replace (⌥⌘F / `showReplaceInterface`) in the read-only preview.
    /// Replace cannot be performed on a non-editable text view; showing the replace
    /// controls would be misleading. Plain Find (⌘F / `showFindInterface`) and
    /// navigation actions (Find Next, Find Previous, Use Selection for Find) remain
    /// fully available — they only depend on selection/visibility, not on editability.
    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(NSTextView.performTextFinderAction(_:)) {
            if item.tag == NSTextFinder.Action.showReplaceInterface.rawValue {
                return false
            }
        }
        return super.validateUserInterfaceItem(item)
    }

    // MARK: - Context Menu (Right-Click)

    override func menu(for event: NSEvent) -> NSMenu? {
        previewInteraction?.previewMenu(for: event, in: self) ?? super.menu(for: event)
    }
}

/// View controller for the rendered markdown preview.
/// Uses NSTextView for high-performance text rendering.
/// Performance optimizations:
/// - Content hash checking to avoid redundant updates
/// - Efficient zoom implementation without full re-render
/// - Throttled scroll sync to minimap
/// - Optimized text storage updates
/// - Custom link handling via `.editorioLinkURL` instead of `.link`
///   to eliminate NSTextView's heavy internal link processing overhead
class PreviewViewController: NSViewController, MinimapViewDelegate {
    
    // MARK: - Properties
    
    private(set) var scrollView: NSScrollView!
    private(set) var textView: NSTextView!

    /// EditorTextView used for large file preview (TextKit 2 viewport rendering).
    private(set) var largePreviewScrollView: NSScrollView?
    private(set) var largePreviewTextView: EditorTextView?
    /// Whether the EditorTextView large-file preview is active.
    private var isUsingLargePreview: Bool { largePreviewTextView != nil }
    
    weak var minimapView: MinimapView?
    
    private(set) var zoomLevel: CGFloat = 1.0
    private let minZoom: CGFloat = 0.5
    private let maxZoom: CGFloat = 3.0
    private let zoomStep: CGFloat = 0.1
    
    /// Loading indicator shown while async preview rendering is in
    /// flight for large files. Created lazily on first use; sits in
    /// front of `textView` and the minimap. The user sees a spinner
    /// with a short label instead of either an empty pane or the OS
    /// beachball.
    private var loadingIndicatorContainer: NSView?
    private var loadingProgressIndicator: NSProgressIndicator?
    private var loadingLabel: NSTextField?
    
    /// Hash of the currently displayed content for change detection.
    private var displayedContentHash: Int = 0
    
    /// Cached unzoomed content for efficient zoom changes.
    private var unzoomedContent: NSAttributedString?
    
    /// Throttle timer for scroll notifications.
    private var scrollThrottleTimer: Timer?
    private let scrollThrottleInterval: TimeInterval = 0.016  // ~60fps
    
    /// Flag to track if we have pending scroll updates.
    private var hasPendingScrollUpdate = false
    var settledImageSignature = 0  // PreviewViewController+InlineImages
    /// The reader clicked a place in the text that is shown now: typing goes there.
    var hasChosenPlace = false
    private(set) lazy var hover = PreviewHover(self)
    
    /// Guard against re-entrant minimap pushes during layout operations.
    private var isPushingToMinimap = false
    
    /// Coalescing timer for deferring minimap push during live resize.
    private var resizeDebounceTimer: Timer?
    
    /// Tracks the textView container width at last minimap push.
    /// Used to detect when Auto Layout changes the textView width,
    /// so we can re-push minimap content with correct dimensions.
    private var lastMinimapPushContainerWidth: CGFloat = 0
    
    // MARK: - Lifecycle
    
    override func loadView() {
        view = NSView()
        view.wantsLayer = true
        
        setupScrollView()
        setupTextView()
        ImageFolderAccessBar.install(in: view); PreviewImageWidthTracker.install(in: view)  // board #68 images
        hover.install()
    }
    
    override func viewDidLoad() {
        super.viewDidLoad()
        
        // Apply initial theme
        updateTheme()
        
        // Listen for theme changes
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(themeDidChange),
            name: .themeDidChange,
            object: nil
        )
        
        // Listen for scroll changes to update minimap
        // Scrolls, and document-height changes (#68: images arriving after a render) without one.
        observeMinimapViewport(clip: scrollView.contentView, document: textView)
        
        // Live resize observers were previously used to toggle
        // `allowsNonContiguousLayout` true during resize. Now that the
        // preview runs with non-contiguous layout permanently, the toggle
        // is unnecessary.
        
        // NOTE: postsFrameChangedNotifications was removed to eliminate notification
        // dispatch during the NSTextView mouse tracking loop. Minimap dimensions are
        // corrected via deferred retries in displayContent() instead.
    }
    
    override func viewDidLayout() {
        super.viewDidLayout()
        
        // When the view hierarchy completes layout, re-push minimap content
        // if the container width changed. This replaces the removed
        // postsFrameChangedNotifications / textViewFrameDidChange observer
        // without firing during the mouse tracking loop.
        guard unzoomedContent != nil, minimapView != nil else { return }
        
        let currentContainerWidth = textView.textContainer?.containerSize.width ?? textView.bounds.width
        guard currentContainerWidth > 0,
              abs(currentContainerWidth - lastMinimapPushContainerWidth) > 1 else { return }
        
        if view.inLiveResize {
            // During live resize: defer minimap push with coalescing timer
            resizeDebounceTimer?.invalidate()
            resizeDebounceTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: false) { [weak self] _ in
                guard let self = self, let content = self.unzoomedContent else { return }
                self.pushContentToMinimap(content)
            }
        } else {
            // Normal: defer to avoid re-entrant layout
            DispatchQueue.main.async { [weak self] in
                guard let self = self, let content = self.unzoomedContent else { return }
                self.pushContentToMinimap(content)
            }
        }
    }
    
    deinit {
        NotificationCenter.default.removeObserver(self)
        scrollThrottleTimer?.invalidate()
        resizeDebounceTimer?.invalidate()
    }
    
    // MARK: - Setup
    
    private func setupScrollView() {
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = false  // Hidden — minimap serves as scrollbar
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.drawsBackground = true
        
        // Enable scroll position notifications
        scrollView.contentView.postsBoundsChangedNotifications = true
        
        view.addSubview(scrollView)
        
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
    }
    
    private func setupTextView() {
        // Create text container with proper width tracking
        let textContainer = NSTextContainer()
        textContainer.widthTracksTextView = true
        textContainer.heightTracksTextView = false
        
        // Create layout manager with optimizations
        let layoutManager = NSLayoutManager()
        layoutManager.addTextContainer(textContainer)
        // Viewport-only layout — fast open for large files. NSLayoutManager
        // lays out only the visible glyph range and provides estimates for
        // the rest. Bounded layout still happens for selection / find /
        // scrollRangeToVisible.
        layoutManager.allowsNonContiguousLayout = true
        // NOTE: `limitsLayoutForSuspiciousContents` was previously set to
        // `true`. Per Apple's docs that flag asks the layout manager to
        // skip layout for "control glyphs and nonbase characters such as
        // combining marks" on lines whose character count exceeds an
        // internal limit. That side effect breaks emoji shaping for long
        // single-line paragraphs — skin-tone modifiers, ZWJ joiners and
        // variation selectors render as separate orphan glyphs (e.g.
        // 👋 + 🏻 instead of 👋🏻) when the paragraph is the whole
        // file (see `emoji-test.md`). Leaving it `false` is safe: the
        // viewport-only layout above (`allowsNonContiguousLayout = true`)
        // already keeps cold-open performance high for huge docs.
        layoutManager.limitsLayoutForSuspiciousContents = false
        
        // Create text storage
        let textStorage = NSTextStorage()
        textStorage.addLayoutManager(layoutManager)
        
        // Create text view
        let copyTextView = PlainTextCopyTextView(frame: .zero, textContainer: textContainer)
        textView = copyTextView
        textView.isEditable = false
        textView.isSelectable = true   // Allow text selection for natural copy/paste
        textView.isRichText = true
        textView.drawsBackground = true
        textView.allowsUndo = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.usesRuler = false
        // Built-in NSTextView find bar disabled — replaced by
        // the custom EditorioFindBar that lives at the container level.
        textView.usesFindBar = false
        textView.isIncrementalSearchingEnabled = true
        textView.isGrammarCheckingEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        
        // Disable all link-related processing in NSTextView.
        // Links are handled via custom `.editorioLinkURL` attribute.
        textView.isAutomaticLinkDetectionEnabled = false
        textView.linkTextAttributes = [:]  // Prevent any link styling computation
        
        // Text container insets (minimal padding for readability)
        textView.textContainerInset = NSSize(width: 16, height: 20)
        
        // Make text view resize with scroll view
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        
        textView.delegate = self  // PreviewViewController+Interaction
        
        scrollView.documentView = textView
    }
    
    // MARK: - Content Display
    
    /// Resets the content hash so the next `displayContent(_:)` call
    /// is accepted unconditionally. Used when switching to the preview
    /// pane and the rendered content may not have changed by hash but
    /// the view needs a fresh push (e.g. large-file async parse path).
    func resetContentHash() {
        displayedContentHash = 0
    }

    // MARK: - Loading Indicator (large-file async render)

    /// Displays a centered spinner with a short label over the preview
    /// pane. Used while a multi-MB markdown is being parsed + rendered
    /// off the main thread, instead of leaving the user staring at an
    /// empty pane (or worse, the OS spinning beachball when work used
    /// to land on the main thread). The indicator auto-dismisses on
    /// the next `displayContent(_:)` call. (2026-05-21 — large-file
    /// preview UX fix.)
    func showLoadingIndicator(_ message: String = "Rendering preview…") {
        ensureLoadingIndicator()
        loadingLabel?.stringValue = message
        loadingIndicatorContainer?.isHidden = false
        loadingProgressIndicator?.startAnimation(nil)
        // Make sure the indicator is on top of any text views (NSTextView
        // and the optional EditorTextView preview both live as siblings).
        if let container = loadingIndicatorContainer {
            view.addSubview(container, positioned: .above, relativeTo: nil)
        }
    }

    /// Hides the loading indicator (if visible). Idempotent.
    func hideLoadingIndicator() {
        loadingProgressIndicator?.stopAnimation(nil)
        loadingIndicatorContainer?.isHidden = true
    }

    private func ensureLoadingIndicator() {
        if loadingIndicatorContainer != nil { return }

        let container = NSView()
        container.translatesAutoresizingMaskIntoConstraints = false
        container.wantsLayer = true
        // Subtle translucent background so the indicator reads against
        // any theme. Uses a system material via CALayer for crisp Retina
        // rendering.
        container.layer?.backgroundColor = NSColor.windowBackgroundColor
            .withAlphaComponent(0.85).cgColor
        container.layer?.cornerRadius = 12

        let spinner = NSProgressIndicator()
        spinner.style = .spinning
        spinner.controlSize = .regular
        spinner.translatesAutoresizingMaskIntoConstraints = false
        spinner.isDisplayedWhenStopped = false
        container.addSubview(spinner)

        let label = NSTextField(labelWithString: "Rendering preview…")
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        label.textColor = .secondaryLabelColor
        label.alignment = .center
        container.addSubview(label)

        view.addSubview(container, positioned: .above, relativeTo: nil)

        NSLayoutConstraint.activate([
            container.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            container.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            container.widthAnchor.constraint(greaterThanOrEqualToConstant: 200),
            container.heightAnchor.constraint(greaterThanOrEqualToConstant: 80),

            spinner.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            spinner.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            spinner.widthAnchor.constraint(equalToConstant: 24),
            spinner.heightAnchor.constraint(equalToConstant: 24),

            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 16),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -16),
            label.topAnchor.constraint(equalTo: spinner.bottomAnchor, constant: 8),
            label.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -16),
        ])

        loadingIndicatorContainer = container
        loadingProgressIndicator = spinner
        loadingLabel = label
    }

    /// Displays the rendered markdown content.
    func displayContent(_ attributedString: NSAttributedString) {
        // Render came in — dismiss any loading indicator so the user
        // doesn't see overlapping text + spinner. Idempotent. A render with
        // undecoded images asks the shown document to decode them (#68).
        hideLoadingIndicator(); decodeImagesIfPending(in: attributedString)

        // Check if content has actually changed
        let contentHash = attributedString.string.hashValue
        let recolour = PreviewRecolour.take(attributedString)  // same text in a new theme
        guard recolour || redisplaysImages(attributedString) || contentHash != displayedContentHash else {
            // Even if content hasn't changed, ensure padding is correct
            // (can be lost during view switching)
            textView.textContainerInset = NSSize(width: 16, height: 20)
            return
        }
        displayedContentHash = contentHash
        hasChosenPlace = false
        hover.contentDidChange()

        // Trim trailing newlines/whitespace from the rendered output.
        // The renderer inserts \n\n between block elements; the last
        // element can leave a trailing \n that renders as an empty row
        // at the bottom of the preview pane. Strip it before display.
        let endIndex = PreviewTextBackend.trimmedLength(of: attributedString)
        let trimmed = endIndex < attributedString.length
            ? attributedString.attributedSubstring(from: NSRange(location: 0, length: endIndex)) : attributedString
        
        // Large content: use EditorTextView (TextKit 2 viewport rendering)
        if PreviewTextBackend.usesTextKit2(trimmedLength: trimmed.length) {
            unzoomedContent = LongParagraphs.split(trimmed)  // a paragraph is laid out and drawn whole
            activateLargePreview(with: applyZoom(to: unzoomedContent!), keepingTopLine: recolour)  // zoom holds
            return
        }
        // Store unzoomed content for efficient zoom changes
        unzoomedContent = trimmed

        // Small content: use standard NSTextView
        deactivateLargePreview()

        // Apply zoom to content
        let zoomedContent = applyZoom(to: trimmed)
        
        // Batch text storage update for better performance
        textView.textStorage?.beginEditing()
        textView.textStorage?.setAttributedString(zoomedContent)
        textView.textStorage?.endEditing()
        settleImageLayout(in: zoomedContent)
        
        // Re-apply text container inset after content replacement.
        textView.textContainerInset = NSSize(width: 16, height: 20)
        
        // Push content to minimap with current dimensions.
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.pushContentToMinimap(trimmed)
        }
        
        // Secondary deferred push to catch late Auto Layout width changes.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            guard let self = self, let content = self.unzoomedContent else { return }
            let currentWidth = self.textView.textContainer?.containerSize.width ?? 0
            if currentWidth > 0 && abs(currentWidth - self.lastMinimapPushContainerWidth) > 1 {
                self.pushContentToMinimap(content)
            }
        }
    }

    // MARK: - EditorTextView Preview (Large Files)

    private func activateLargePreview(with content: NSAttributedString, keepingTopLine: Bool = false) {
        defer {  // the background turns with the render's text colours (a theme switch re-renders)
            largePreviewScrollView?.backgroundColor = ThemeManager.shared.currentTheme.backgroundColor
            largePreviewTextView?.backgroundColor = ThemeManager.shared.currentTheme.backgroundColor
        }
        if largePreviewTextView == nil {
            let sv = EditorTextView.previewScrollView()  // RC-7: AX range guard
            let tv = sv.documentView as! EditorTextView
            tv.isEditable = false
            tv.isSelectable = true
            tv.delegate = self
            tv.isHorizontallyResizable = false
            tv.showsLineNumbers = false
            tv.highlightSelectedLine = false
            // Same margins as the small-file preview: its inset plus its line-fragment padding.
            tv.textContainerInset = textView.textContainerInset
            tv.textContainer?.lineFragmentPadding = textView.textContainer?.lineFragmentPadding ?? 0

            // Hide vertical scrollbar — minimap serves as scrollbar.
            sv.hasVerticalScroller = false

            tv.textColor = ThemeManager.shared.currentTheme.textColor

            sv.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(sv)
            NSLayoutConstraint.activate([
                sv.topAnchor.constraint(equalTo: view.topAnchor),
                sv.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                sv.trailingAnchor.constraint(equalTo: view.trailingAnchor),
                sv.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            ])

            // Register scroll notifications for minimap viewport sync.
            sv.contentView.postsBoundsChangedNotifications = true
            observeMinimapViewport(clip: sv.contentView, document: tv)

            largePreviewScrollView = sv
            largePreviewTextView = tv
        }

        // Hide NSTextView, show EditorTextView.
        scrollView.isHidden = true
        largePreviewScrollView?.isHidden = false

        // RC-2: linear swap — a populated→populated replace is quadratic in runs (hung on 10 MB).
        if let tv = largePreviewTextView {
            if keepingTopLine { tv.stableGeometry?.keepTopLine() }
            tv.loadAttributedContent(content)
        }

        // The observed scroll view for split scroll sync just changed —
        // rebind it or sync dies silently (its weak refs go nil).
        (parent as? ContentContainerViewController)?.splitPaneBackendDidChange()
    }

    private func deactivateLargePreview() {
        guard largePreviewTextView != nil else { return }
        largePreviewScrollView?.isHidden = true
        largePreviewScrollView?.removeFromSuperview()
        largePreviewScrollView = nil
        largePreviewTextView = nil
        scrollView.isHidden = false

        // Same rebind on the way back down to the NSTextView path.
        (parent as? ContentContainerViewController)?.splitPaneBackendDidChange()
    }

    /// Hides or shows the vertical scrollbar on the EditorTextView preview.
    func setLargePreviewScrollBarHidden(_ hidden: Bool) {
        if let sv = largePreviewScrollView {
            sv.hasVerticalScroller = !hidden
        }
    }

    /// Public entry point for container to push minimap content
    /// after a view switch settles.
    func pushContentToMinimapIfNeeded() {
        guard let content = unzoomedContent else { return }
        pushContentToMinimap(content)
    }
    
    /// Pushes the current content to the minimap with document dimensions.
    /// Called from displayContent() and viewDidLayout() to ensure the minimap
    /// receives correct dimensions even if the initial push happens before
    /// Auto Layout has finalized the textView's width.
    ///
    /// - Parameter attributedString: The unzoomed content to push to the minimap.
    private func pushContentToMinimap(_ attributedString: NSAttributedString) {
        guard !isPushingToMinimap else { return }
        isPushingToMinimap = true
        defer { isPushingToMinimap = false }
        
        // ensureLayout removed — it blocks the main thread and causes selection freezes.
        // The minimap tolerates approximate dimensions; viewport updates correct proportions.
        
        let docWidth = textView.textContainer?.containerSize.width ?? textView.bounds.width
        let docHeight = max(textView.frame.height, scrollView.contentView.bounds.height)
        
        guard docWidth > 0 else { return }
        
        lastMinimapPushContainerWidth = docWidth
        minimapView?.updateContent(with: attributedString, documentWidth: docWidth, documentHeight: docHeight)
    }
    
    // MARK: - Zoom
    
    func zoomIn() {
        setZoom(zoomLevel + zoomStep)
    }
    
    func zoomOut() {
        setZoom(zoomLevel - zoomStep)
    }
    
    func resetZoom() {
        setZoom(1.0)
    }
    
    func setZoom(_ newZoom: CGFloat) {
        let clampedZoom = max(minZoom, min(maxZoom, newZoom))
        guard clampedZoom != zoomLevel else { return }
        
        zoomLevel = clampedZoom
        
        // Re-apply zoom to cached unzoomed content
        if let unzoomed = unzoomedContent, let large = largePreviewTextView {
            // The shown (large-file) preview, not the hidden small-file text view
            // (zooming that one laid out the whole document: 3–14 s per key).
            PreviewZoom.reload(large, with: unzoomed, at: clampedZoom) { [weak self] in
                self?.unzoomedContent === unzoomed && self?.zoomLevel == clampedZoom
            }
        } else if let unzoomed = unzoomedContent {
            let zoomedContent = applyZoom(to: unzoomed)
            
            // Preserve scroll position relative to content
            let scrollRatio = scrollView.contentView.bounds.origin.y / max(1, textView.frame.height - scrollView.contentView.bounds.height)
            
            textView.textStorage?.beginEditing()
            textView.textStorage?.setAttributedString(zoomedContent)
            textView.textStorage?.endEditing()
            
            // Restore scroll position
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                let newMaxScroll = max(0, self.textView.frame.height - self.scrollView.contentView.bounds.height)
                let newScrollY = scrollRatio * newMaxScroll
                // SCROLL-KERNEL-EXEMPT: preview text view, not the source editor's kernel scroll view
                self.scrollView.contentView.bounds.origin.y = newScrollY
            }
        }
        
        NotificationCenter.default.post(name: .zoomLevelDidChange, object: self, userInfo: ["zoomLevel": zoomLevel])
    }
    
    private func applyZoom(to attributedString: NSAttributedString) -> NSAttributedString {
        PreviewZoom.scaled(attributedString, by: zoomLevel)
    }

    // MARK: - View Visibility
    
    /// Called when view visibility changes to ensure proper layout on redisplay.
    func prepareForDisplay() {
        // Reset content hash to force refresh when view becomes visible again
        displayedContentHash = 0
        // Re-apply text container inset in case it was lost
        textView.textContainerInset = NSSize(width: 16, height: 20)
    }
    
    // MARK: - Theme
    
    @objc private func themeDidChange() {
        updateTheme()
        // Reset content hash so the next displayContent() call is accepted.
        // The baked-in colors in unzoomedContent belong to the old theme;
        // DocumentWindowController will trigger document.rerender() to push
        // fresh content with the new theme's colors.
        displayedContentHash = 0
    }
    
    private func updateTheme() {
        let theme = ThemeManager.shared.currentTheme
        
        view.layer?.backgroundColor = theme.backgroundColor.cgColor
        // The large-file preview keeps its background until the re-render in
        // the new colours arrives (`activateLargePreview`): its text stays readable.
        scrollView?.backgroundColor = theme.backgroundColor
        textView?.backgroundColor = theme.backgroundColor
    }
    
    // MARK: - Live Resize
    //
    // Removed: handlers that toggled `allowsNonContiguousLayout` during
    // live resize. The preview now runs with non-contiguous layout
    // permanently enabled (viewport-only).
    
    // MARK: - Scroll Handling
    
    @objc func scrollViewDidScroll(_ notification: Notification) {
        hover.hide()
        // Skip minimap updates during text selection drag
        guard !PlainTextCopyTextView.isTrackingSelection else { return }
        
        // Throttle scroll updates to minimap
        hasPendingScrollUpdate = true
        
        if scrollThrottleTimer == nil {
            updateMinimapViewport()
            
            scrollThrottleTimer = Timer.scheduledTimer(withTimeInterval: scrollThrottleInterval, repeats: false) { [weak self] _ in
                self?.scrollThrottleTimer = nil
                if self?.hasPendingScrollUpdate == true {
                    self?.updateMinimapViewport()
                }
            }
        }
    }
    
    private func updateMinimapViewport() {
        hasPendingScrollUpdate = false

        // Resolve whichever backend is live (EditorTextView or NSTextView).
        guard let geo = SplitPane.preview(of: self)?.viewportGeometry else { return }
        let visibleRect = geo.visibleRect
        let contentHeight = geo.contentHeight

        guard contentHeight > 0 else { return }

        // startFraction = scrollY / contentHeight (0 to 1-viewportHeight range).
        let viewportStart = visibleRect.origin.y / contentHeight
        let viewportHeight = visibleRect.height / contentHeight

        // Legacy `MinimapView` is dead (`ContentContainerViewController:252-254`)
        // — `minimapView` is permanently nil. Kept for source compatibility.
        minimapView?.updateViewport(start: viewportStart, height: viewportHeight)

        // The unified `EditorMinimapView` is the live indicator. Push the
        // viewport fractions to the container so they reach the right
        // minimap. Without this, the
        // preview pane previously did not update the visible minimap on
        // scroll.
        let maxScroll = max(1, contentHeight - visibleRect.height)
        let scrollFraction = min(1.0, visibleRect.origin.y / maxScroll)
        let viewportFraction = visibleRect.height / contentHeight
        if let container = parent as? ContentContainerViewController {
            container.updateEditorMinimapViewport(
                scrollFraction: scrollFraction,
                viewportFraction: viewportFraction
            )
        }
    }

    /// Pushes the active editor's *current* scroll position into the
    /// unified `EditorMinimapView`. Called on tab activation by
    /// `ContentContainerViewController.applyDocument(_:)` so the
    /// indicator is correct on frame 1 of the new tab — without this
    /// the indicator would stay where the previous tab left it until
    /// the user scrolls (defect 2).
    func pushCurrentViewportToContainerMinimap() {
        guard let container = parent as? ContentContainerViewController else { return }
        guard let geo = SplitPane.preview(of: self)?.viewportGeometry else { return }
        let visibleRect = geo.visibleRect
        let contentHeight = geo.contentHeight
        guard contentHeight > 0 else {
            container.updateEditorMinimapViewport(scrollFraction: 0, viewportFraction: 1)
            return
        }
        let maxScroll = max(1, contentHeight - visibleRect.height)
        let scrollFraction = min(1.0, visibleRect.origin.y / maxScroll)
        let viewportFraction = visibleRect.height / contentHeight
        container.updateEditorMinimapViewport(
            scrollFraction: scrollFraction,
            viewportFraction: viewportFraction
        )
    }
    
    // MARK: - MinimapViewDelegate
    
    func minimapDidRequestScroll(to position: CGFloat, isDragging: Bool) {
        // Use EditorTextView scroll view if active.
        let activeScrollView: NSScrollView
        let activeContentHeight: CGFloat
        if let stSV = largePreviewScrollView, let stTV = largePreviewTextView, !stSV.isHidden {
            activeScrollView = stSV
            activeContentHeight = stTV.frame.height
        } else {
            activeScrollView = scrollView
            activeContentHeight = textView.frame.height
        }

        let visibleHeight = activeScrollView.contentView.bounds.height
        let maxScroll = max(0, activeContentHeight - visibleHeight)
        // Normalize position from [0, 1-viewportHeight] to [0, 1].
        let viewportHeight = visibleHeight / max(1, activeContentHeight)
        let normalizedPosition: CGFloat
        if viewportHeight < 1.0 {
            normalizedPosition = min(1.0, position / (1.0 - viewportHeight))
        } else {
            normalizedPosition = 0
        }
        let clampedY = normalizedPosition * maxScroll
        
        if isDragging {
            // SCROLL-KERNEL-EXEMPT: preview text view, not the source editor's kernel scroll view
            activeScrollView.contentView.bounds.origin.y = clampedY
            activeScrollView.reflectScrolledClipView(activeScrollView.contentView)
        } else {
            // SCROLL-KERNEL-EXEMPT: preview text view, not the source editor's kernel scroll view
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                context.allowsImplicitAnimation = true
                // SCROLL-KERNEL-EXEMPT: preview text view, not the source editor's kernel scroll view
                activeScrollView.contentView.bounds.origin.y = clampedY
            }
        }
    }
}
