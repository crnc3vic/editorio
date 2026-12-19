//
//  SplitPane.swift
//  Editorio
//
//  Created on 2026-08-23.
//
//  Pane plumbing for side-by-side split view: resolving which scroll view
//  is actually live for each pane, moving a pane to a scroll fraction, and
//  the two small setup helpers that hang off that (source-pane minimap
//  wiring, preview priming).
//
//  Split out of `SplitScrollSyncController.swift` to keep both files inside
//  the ≤200 code-line component budget (CONTRIBUTING.md, "File size limits").
//

import Cocoa

// MARK: - Shared pane scrolling

/// The live (scrollView, documentView) pair for a pane.
///
/// The preview and source panes each have two possible backing text
/// views — the EditorTextView large-document path and the plain NSTextView
/// path — and callers must always act on whichever one is currently
/// visible. That st/non-st fallback used to be copy-pasted at three call
/// sites in `ContentContainerViewController` (the split source minimap
/// drag, the preview minimap drag, and scroll sync), which is how a
/// resolution fix could land in one place and silently miss the others.
struct SplitPane {
    let scrollView: NSScrollView
    let documentView: NSView
    /// Trustworthy content height for this pane. `nil` means "use
    /// `documentView.frame.height`"; the large-file source pane supplies
    /// `LargeFileEditorView.stableDocumentHeight` because EditorTextView's
    /// frame is unreliable until layout completes.
    let heightProvider: (() -> CGFloat)?

    init(scrollView: NSScrollView,
         documentView: NSView,
         heightProvider: (() -> CGFloat)? = nil) {
        self.scrollView = scrollView
        self.documentView = documentView
        self.heightProvider = heightProvider
    }

    /// The pane's content height, preferring an explicit provider.
    var contentHeight: CGFloat {
        return heightProvider?() ?? documentView.frame.height
    }

    /// Resolve the preview pane's live scroll view. Prefers the
    /// EditorTextView-backed pane when it is present and visible.
    static func preview(of controller: PreviewViewController?) -> SplitPane? {
        guard let controller = controller else { return nil }
        if let sv = controller.largePreviewScrollView,
           let tv = controller.largePreviewTextView,
           !sv.isHidden {
            return SplitPane(scrollView: sv, documentView: tv)
        }
        if let sv = controller.scrollView, let tv = controller.textView {
            return SplitPane(scrollView: sv, documentView: tv)
        }
        return nil
    }

    /// Resolve the source pane's live scroll view.
    ///
    /// Above `SourceViewController.largeFileHighlightThreshold`
    /// (100K chars) `displayContent` activates `LargeFileEditorView` and
    /// hides the NSTextView-path `scrollView`; all scrolling then happens
    /// in the large editor's own `editorScrollView`. Resolving to the hidden
    /// view in that state is why scroll sync silently did nothing across
    /// the whole 100 KB–10 MB band — the band split view fully supports.
    static func source(of controller: SourceViewController?) -> SplitPane? {
        guard let controller = controller else { return nil }
        if let editor = controller.largeFileEditor,
           let sv = editor.editorScrollView,
           let tv = editor.editorView {
            // EditorTextView's frame grows lazily; use the editor's own
            // stabilised height or every fraction reads ~0 until layout
            // catches up (observed: frame.height == 16 pt for 7.6 MB).
            return SplitPane(scrollView: sv,
                             documentView: tv,
                             heightProvider: { [weak editor] in
                                 editor?.stableDocumentHeight ?? 0
                             })
        }
        if let sv = controller.scrollView, let tv = controller.textView {
            return SplitPane(scrollView: sv, documentView: tv)
        }
        return nil
    }

    /// Scroll the source pane to a 0…1 fraction. Prefers the large-file
    /// editor's own `scrollToFraction(_:)` when active: it owns windowed
    /// viewport math that a raw clip-view write would bypass.
    static func scrollSource(of controller: SourceViewController?,
                             toFraction fraction: CGFloat) {
        guard let controller = controller else { return }
        if let editor = controller.largeFileEditor {
            editor.scrollToFraction(fraction)
            return
        }
        guard let sv = controller.scrollView, let tv = controller.textView else { return }
        SplitPane(scrollView: sv, documentView: tv).scroll(toFraction: fraction)
    }

    /// Scroll this pane to a 0…1 fraction of its scrollable range.
    ///
    /// Scrolls the pane to a given fraction (0.0 = top, 1.0 = bottom).
    /// Uses `contentView.scroll(to:)` rather than `scrollToVisible` to
    /// avoid forcing glyph generation. Unlike a direct `bounds.origin.y`
    /// mutation, `scroll(to:)` posts `boundsDidChangeNotification` so
    /// split-view sync observers pick up minimap-driven scrolls.
    func scroll(toFraction fraction: CGFloat) {
        let maxScroll = max(0, documentView.frame.height - scrollView.contentView.bounds.height)
        // SCROLL-KERNEL-EXEMPT: split pane fraction scroll must post boundsDidChange for sync
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: fraction * maxScroll))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The pane's current visible rect and total content height — the two
    /// numbers every minimap-viewport calculation needs. Exposed so the
    /// st/non-st resolution is not re-derived at each call site.
    var viewportGeometry: (visibleRect: NSRect, contentHeight: CGFloat) {
        return (scrollView.contentView.bounds, contentHeight)
    }
}

// MARK: - Exclusive-toggle scroll carry (UX-06b)

/// Carrying the reader's place across a single-pane ⌘U toggle.
///
/// Split view keeps both panes aligned with `SplitScrollSyncController`, but
/// exclusive mode had no equivalent: toggling source↔preview left the incoming
/// pane at whatever offset it held from its previous visit (the audit measured
/// a preview pinned at 68.1% regardless of source position).
///
/// The place is carried as a CHARACTER position, not a scroll fraction. Pixel
/// fractions are only as good as each pane's height, and on large documents
/// both heights are TextKit estimates: measured on `8mb-mixed.md`, one ⌘U round
/// trip moved the reader 29.1 % → 8.3 % of the text (D-TOGGLEPOS). Characters
/// map exactly through the split view's heading anchor table, and
/// proportionally by length when that table does not describe both texts.
///
/// Lives here rather than in `ContentContainerViewController` because it is
/// pure pane geometry on top of `SplitPane`'s st/non-st resolution, and the
/// container is over its structural cap (CONTRIBUTING.md, "File size limits").
enum ExclusiveToggleScroll {
    /// The outgoing pane's top visible character and that pane's text length.
    /// The incoming offset is resolved only at `apply`, because the incoming
    /// pane may receive new content (`displayContent`) during the switch.
    struct Anchor: Equatable {
        let offset: Int
        let length: Int
        let enteringSource: Bool
    }

    /// Read the pane a ⌘U toggle is about to hide: the preview when
    /// `enteringSource`, else the source. Nil before its first layout.
    static func outgoingAnchor(enteringSource: Bool,
                               source: SourceViewController?,
                               preview: PreviewViewController?) -> Anchor? {
        guard let pane = enteringSource ? SplitPane.preview(of: preview) : SplitPane.source(of: source),
              let length = textLength(of: pane.documentView), length > 0,
              let offset = SplitAnchorScroll.topVisibleOffset(in: pane.documentView,
                                                              scrollView: pane.scrollView)
        else { return nil }
        return Anchor(offset: offset, length: length, enteringSource: enteringSource)
    }

    /// The incoming-pane character for `anchor`, given the incoming text length.
    static func target(for anchor: Anchor, incomingLength: Int, anchors: SplitAnchorMap?) -> Int {
        let (sourceLength, previewLength) = anchor.enteringSource
            ? (incomingLength, anchor.length) : (anchor.length, incomingLength)
        if let map = anchors, map.isUsable,
           map.sourceLength == sourceLength, map.previewLength == previewLength {
            return anchor.enteringSource ? map.sourceOffset(forPreviewOffset: anchor.offset)
                                         : map.previewOffset(forSourceOffset: anchor.offset)
        }
        return Int((Double(anchor.offset) / Double(max(1, anchor.length)) * Double(incomingLength)).rounded())
    }

    /// Put the incoming pane's `target` character at the top of its viewport.
    static func apply(_ anchor: Anchor,
                      source: SourceViewController?,
                      preview: PreviewViewController?,
                      anchors: SplitAnchorMap?) {
        guard let pane = anchor.enteringSource ? SplitPane.source(of: source) : SplitPane.preview(of: preview),
              let length = textLength(of: pane.documentView), length > 0 else { return }
        SplitAnchorScroll.scroll(pane.scrollView, documentView: pane.documentView,
                                 toOffset: target(for: anchor, incomingLength: length, anchors: anchors))
    }

    /// UTF-16 length of a pane's text, without materialising it.
    static func textLength(of documentView: NSView) -> Int? {
        if let textView = documentView as? NSTextView { return textView.textStorage?.length }
        guard let editorView = documentView as? EditorTextView,
              let content = editorView.textKit2LayoutManager.textContentManager else { return nil }
        return content.offset(from: content.documentRange.location, to: content.documentRange.endLocation)
    }
}

// MARK: - Divider drag geometry

/// Translating a divider drag into a new split fraction.
///
/// Extracted from `ContentContainerViewController.adjustSplitFractionByDelta`
/// on 2026-08-25: it is pure geometry over the source-pane width constraint
/// with no other container state involved, and the container is over its
/// structural cap (CONTRIBUTING.md, "File size limits").
enum SplitDividerDrag {

    /// Smallest allowed pane width, in points. A pane narrower than this
    /// cannot show a usable line of text, and letting the divider reach the
    /// edge would leave the reader with a pane they cannot drag back open
    /// (the divider's own hit area is only a few points wide).
    static let minimumPaneWidth: CGFloat = 120

    /// New source-pane width and split fraction after moving the divider by
    /// `deltaX`, or `nil` when the container has no usable width yet
    /// (pre-layout — writing a fraction from a zero width would collapse
    /// the pane).
    static func resolve(deltaX: CGFloat,
                        currentConstant: CGFloat,
                        totalWidth: CGFloat) -> (constant: CGFloat, fraction: CGFloat)? {
        guard totalWidth > 1 else { return nil }
        let constant = max(minimumPaneWidth,
                           min(totalWidth - minimumPaneWidth, currentConstant + deltaX))
        return (constant, constant / totalWidth)
    }
}

// MARK: - Pane visibility

/// Which panes are on screen, for a given logical display mode.
///
/// **SV-1 (2026-08-24) — the empty left pane.** `applyDocument` decided pane
/// visibility straight from the logical source/preview mode:
///
///     sourceViewController?.view.isHidden = !shouldShowSource
///     previewViewController?.view.isHidden = shouldShowSource
///
/// with no knowledge of split view. `enterSplitLayout()` un-hides both panes,
/// but it only runs on the split *transition* — so activating any
/// preview-default document into an already-split window (opening a second
/// file, switching tabs, session restore) hid the source pane again and
/// nothing ever un-hid it. The user saw a populated preview on the right and
/// nothing at all on the left, which is exactly the reported defect.
/// Reproduced before the fix: with `isSplitView == true`, activating a second
/// preview-default markdown document left `source.view.isHidden == true`.
///
/// `isShowingSource` stays meaningful while split is on — it is the mode to
/// return to when split is switched off, and `ContentContainerViewController`
/// documents it as "logical only" in that state. So this helper deliberately
/// does not touch it; it only decides what is *visible*, which is the one
/// thing split changes.
enum SplitPaneVisibility {

    /// Apply pane visibility for `logicalShowsSource`, honouring split.
    ///
    /// In split both panes are visible regardless of the logical mode; in
    /// single-pane mode exactly one is. Centralised so a future visibility
    /// site cannot re-introduce the split-unaware form above.
    static func apply(logicalShowsSource: Bool,
                      isSplitView: Bool,
                      source: NSView?,
                      preview: NSView?) {
        source?.isHidden = isSplitView ? false : !logicalShowsSource
        preview?.isHidden = isSplitView ? false : logicalShowsSource
    }
}

// MARK: - Split source-pane minimap wiring

/// Configuration of the source pane's dedicated minimap for split view.
///
/// In split mode each pane needs its own minimap: the right-edge
/// `editorMinimap` is re-pointed at the preview pane, and a second
/// minimap (between the source pane and the divider) tracks the source.
/// Extracted from `ContentContainerViewController.enterSplitLayout()` on
/// 2026-08-23 — theme + content + drag wiring is one cohesive unit and
/// the container is at its structural cap (CONTRIBUTING.md, "File size limits").
enum SplitMinimapWiring {

    /// Shown instead of a rendered minimap for memory-mapped documents:
    /// above 50 MB the full text is never materialised, so there is
    /// nothing to draw a miniature of.
    static let memoryMappedPlaceholder =
        "(Memory-mapped file — minimap unavailable for files > 50 MB)"

    /// Width the split source-pane minimap strip should occupy for a given
    /// visibility state — `minimapWidth` when shown, zero when hidden.
    ///
    /// Exists so split *entry* and the ⇧⌘M visibility path cannot disagree.
    /// They did: `enterSplitLayout()` hard-coded `EditorMinimapView.minimapWidth`
    /// with no reference to `isShowingMinimap`, so entering split with the
    /// preference hidden drew a 100 pt strip that the preference said should
    /// not exist (defect, ui-tester 2026-09-16, reproduced 3/3). Toggling
    /// inside split already collapsed both strips correctly, which is why the
    /// bug was confined to entry — the constant, not the state machine.
    static func width(visible: Bool) -> CGFloat {
        return visible ? EditorMinimapView.minimapWidth : 0
    }

    /// Apply theme, content, and the scroll-on-drag binding to the
    /// source pane's minimap.
    ///
    /// - Parameters:
    ///   - minimap: the source-pane minimap.
    ///   - source: the source view controller whose scroll the minimap
    ///     drives; captured weakly by the installed closure.
    ///   - fallbackContent: raw markdown to render when no document is
    ///     active (untitled / empty workspace).
    ///   - visible: the container's current `isShowingMinimap`. Passed in
    ///     rather than defaulted so a new call site cannot silently
    ///     reintroduce the always-visible behaviour; `isHidden` must agree
    ///     with the width constraint or the strip reserves space while
    ///     drawing nothing (or vice versa).
    static func configureSourceMinimap(_ minimap: EditorMinimapView,
                                       source: SourceViewController?,
                                       fallbackContent: String,
                                       visible: Bool) {
        minimap.isHidden = !visible
        minimap.applyTheme(
            background: ThemeManager.shared.currentTheme.backgroundColor,
            textColor: ThemeManager.shared.currentTheme.textColor
        )
        if let doc = source?.activeDocument {
            minimap.setContent(doc.isMemoryMappedMode ? memoryMappedPlaceholder : doc.markdownContent)
        } else {
            minimap.setContent(fallbackContent)
        }
        // Drag the source-pane minimap → scroll source (NSTextView path;
        // EditorTextView large-file path uses `editor.scrollToFraction`).
        MinimapEditorAnchor.attach(minimap, source: { [weak source] in source })
    }
}

// MARK: - Split preview priming

/// Getting the preview pane up to date at the moment split view opens.
///
/// Extracted from `ContentContainerViewController.enterSplitLayout()` on
/// 2026-08-23 together with a main-thread fix.
enum SplitPreviewPriming {

    /// Above this many characters the document parses asynchronously.
    /// Mirrors `MarkdownDocument`'s own open-path rule
    /// (MarkdownDocument.swift:570/:572) so split never introduces a
    /// synchronous parse that the open path itself refused.
    static let syncParseCharLimit = 100_000

    /// Push the freshest available render into the preview pane.
    ///
    /// **Why not just `flushPendingParseSync()`** (which is what this code
    /// did until 2026-08-23): that runs a full synchronous parse + render,
    /// which on a multi-MB document is seconds of blocked main thread —
    /// sampled at 2951/2951 samples inside
    /// `EmojiShortcodeMap.convertShortcodesToEmojis` on an 8 MB fixture.
    /// Once `restoreSplitViewIfNeeded()` began entering split automatically
    /// at launch, that cost landed on the open path: an open-path freeze
    /// and a direct violation of CONTRIBUTING.md, "Engineering standards".
    ///
    /// The flush only ever existed to avoid showing a ≤150 ms-stale render,
    /// so when a render already exists we display it and let the in-flight
    /// debounced parse deliver the fresh one via `.documentContentDidChange`
    /// — exactly the path live typing already uses.
    static func primePreview(_ preview: PreviewViewController,
                             from doc: MarkdownDocument) {
        if let rendered = doc.renderedContent {
            preview.resetContentHash()
            preview.displayContent(rendered)
            return
        }
        // No render yet. `flushPendingParseSync` itself now applies the size
        // gate (UX-07A, 2026-08-24) — sync below `syncParseCharLimit`, async
        // above it — so this call can no longer block the main thread on a
        // large document and the branch that used to duplicate the check here
        // is gone.
        //
        // Empty content needs no special case *here*, and deliberately does
        // not get one (verified 2026-08-24 while fixing D-SV-B: the guard
        // added to `showFreshestState` was also tried here and its test passed
        // with the branch disabled, i.e. it was dead). Below the char limit
        // this runs `parseContentSync`, which renders empty content to an
        // empty attributed string, so the arm below clears the pane. That is
        // also why an empty *file* never showed D-SV-B.
        doc.flushPendingParseSync()
        if let rendered = doc.renderedContent {
            preview.resetContentHash()
            preview.displayContent(rendered)
        }
    }

    /// Show the freshest preview state for `doc`: the render if there is one,
    /// the "too large to render" placeholder past the parse ceiling, otherwise
    /// a spinner plus a request for the async parse.
    ///
    /// Returns the render that was displayed, so the caller can keep its own
    /// `currentContent` in step, or `nil` when a placeholder / spinner was
    /// shown instead.
    ///
    /// Extracted 2026-08-24: `ContentContainerViewController` carried two
    /// verbatim copies of this three-way branch — one in `applyDocument`, one
    /// in `performViewSwitch(toSource: false)`. Invariant I2 ("the preview pane
    /// is never visibly empty") depends on all three arms being present, so a
    /// copy that grows an arm the other lacks is precisely how an empty preview
    /// ships. One implementation, both call sites.
    ///
    /// Never parses synchronously — the ceiling branches request the async
    /// pipeline, upholding the same contract as `primePreview`.
    @discardableResult
    static func showFreshestState(_ preview: PreviewViewController?,
                                  for doc: MarkdownDocument) -> NSAttributedString? {
        guard doc.documentKind.isMarkdown, !doc.markdownPreviewDisabledForSize else { return nil }
        if let rendered = doc.renderedContent {
            // No `resetContentHash()` here (UX-07A): re-displaying the render
            // already on screen must be free — the reset forced a full
            // `EditorTextView.setString`, ~250 ms per MB, on every toggle.
            preview?.displayContent(rendered)
            return rendered
        }
        // **D-SV-B (2026-08-24) — the previous document's preview under a
        // spinner.** An empty *untitled* document (⌘N) has `renderedContent
        // == nil` and empty content, so every arm below was wrong for it: the
        // ceiling arm does not apply, and the spinner arm shows an overlay
        // over a text view that still holds the *previous* document's text
        // while asking `performAsyncParseIfNeeded()` for a parse it refuses to
        // run (`guard !markdownContent.isEmpty`, MarkdownDocument.swift:997).
        // Nothing ever replaced the text, so the reader was shown 4.9 MB of an
        // unrelated document as "their" preview — measured persisting ≥ 15 s
        // and self-healing only on the first keystroke (10/10 reproductions).
        //
        // An empty *file* never hit this because `read(from:)` runs
        // `parseContentSync`, which produces a non-nil empty render; only the
        // untitled path skips `read` entirely. So the discriminator is not
        // "empty document" but "no render has ever been produced", and the
        // honest answer for that state is an empty pane, not a stale one.
        if doc.markdownContent.isEmpty {
            preview?.hideLoadingIndicator()
            preview?.resetContentHash()
            preview?.displayContent(NSAttributedString(string: ""))
            return nil
        }
        if doc.isPreviewBeyondParseCeiling {
            // Past the 250 MB rendering ceiling — would OOM. Say so instead.
            preview?.hideLoadingIndicator()
            preview?.resetContentHash()
            preview?.displayContent(PreviewPlaceholders.beyondParseCeiling())
            return nil
        }
        // A spinner, never a raw-markdown dump and never an empty pane.
        preview?.resetContentHash()
        preview?.showLoadingIndicator(doc.isMemoryMappedMode
            ? "Rendering preview for very large file…"
            : "Rendering preview…")
        doc.performAsyncParseIfNeeded()
        return nil
    }
}

/// D-SS2 (2026-10-19): in split both panes share one zoom level, so a zoom
/// step or entering split never leaves one pane at a different size.
enum SplitZoom {
    static func match(_ source: SourceViewController?, _ preview: PreviewViewController?, to level: CGFloat) {
        source?.setZoom(level)
        preview?.setZoom(level)
    }
}
