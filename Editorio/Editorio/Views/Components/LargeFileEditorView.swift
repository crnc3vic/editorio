//
//  LargeFileEditorView.swift
//  Editorio
//
//  Editor for large files (>100K chars), on Editorio's own TextKit 2
//  `EditorTextView`. Uses TextKit 2's viewport layout for O(visible) rendering.
//

import Cocoa

/// `EditorTextView`-based editor used for files exceeding the large-file threshold.
/// TextKit 2's NSTextViewportLayoutController ensures only visible text
/// fragments are laid out — giving Sublime Text-like performance on
/// multi-MB files.
final class LargeFileEditorView: NSView, NSTextViewDelegate, EditorTextViewEditDelegate {

    // MARK: - Properties

    private(set) var editorView: EditorTextView!
    private(set) var editorScrollView: NSScrollView!

    /// Syntax highlighter reference (shared with SourceViewController).
    var syntaxHighlighter: SyntaxHighlighter?
    var highlightLanguage: String = "markdown"

    /// Viewport highlighting state (`LargeFileEditorView+Highlight.swift`):
    /// debounce timer, background task, stale-result generation, last band.
    var highlightTimer: Timer?
    let highlightDebounceInterval: TimeInterval = 0.06
    var highlightTask: Task<Void, Never>?
    var highlightGeneration: UInt64 = 0
    var lastHighlightedRange: NSRange = NSRange(location: NSNotFound, length: 0)
    /// Code-block lines of the content; nil while it is built off the main thread.
    var fenceIndex: MarkdownFenceIndex?
    var fenceIndexGeneration: UInt64 = 0
    var fenceLeadingOpener: String?
    var fenceLeadingPending = false, fenceLeadingGeneration: UInt64 = 0

    /// Plain-text mirror of the document. Reading the text view's storage
    /// string hands out the LIVE storage (a data race off-main, and an O(N)
    /// copy whenever it is bridged). Reading it on every keystroke is the source-mode
    /// editing performance regression described in
    /// `docs/design/source-editing-performance.md`. We instead maintain
    /// this mirror incrementally: `setContent(_:)` resets it, and
    /// `editorTextView(_:didReplaceCharactersIn:with:)` splices each edit
    /// into it via `NSMutableString.replaceCharacters` — O(memmove +
    /// replacement) regardless of document length.
    ///
    /// `var text` reads from this mirror; the typing hot path never
    /// touches the text view's storage again.
    private(set) var mirrorText: NSMutableString = NSMutableString()

    /// D-087: line index over the CURRENT content, for caret → line on the
    /// memory-mapped window (read-only, so it only changes via `setContent`).
    /// Built OFF the main thread by `prepareLineIndex(then:)` (one O(n) pass —
    /// ~75 ms for a 10 MB window, measured), then O(log n) per caret move.
    /// `setContent` drops it; a generation counter discards a build that
    /// finishes after the content changed again.
    private(set) var contentLineIndex: LineIndex?
    private(set) var contentLineIndexGeneration: UInt64 = 0

    /// Line/column (1-based) of `offset` within the current content, or nil
    /// while the index is still being built (never scans on the main thread).
    func lineColumn(forOffset offset: Int) -> (line: Int, column: Int)? {
        contentLineIndex?.lineColumn(forOffset: max(0, min(offset, mirrorText.length)))
    }

    /// Build the content index in the background; `completion` runs on main
    /// once it is live (callers re-publish the caret line from there).
    func prepareLineIndex(then completion: @escaping () -> Void) {
        let generation = contentLineIndexGeneration
        let snapshot = String(mirrorText)  // immutable copy; the build must not see edits
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let index = LineIndex(lineFeedsIn: snapshot)
            DispatchQueue.main.async {
                guard let self = self, self.contentLineIndexGeneration == generation else { return }
                self.contentLineIndex = index
                completion()
            }
        }
    }

    /// Delegate for content/selection changes.
    weak var delegate: LargeFileEditorDelegate?

    /// Callback for scroll position changes — used by SourceViewController
    /// to update the external minimap viewport indicator (if any).
    var onScrollChange: ((_ startFraction: CGFloat, _ heightFraction: CGFloat) -> Void)?

    /// Callback after highlighting completes.
    var onHighlightComplete: (() -> Void)?

    // MARK: - Init

    override init(frame: NSRect) {
        super.init(frame: frame)
        setupEditorView()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupEditorView()
    }

    private func setupEditorView() {
        editorScrollView = EditorTextView.scrollableTextView()
        guard let editor = editorScrollView.documentView as? EditorTextView else { return }
        editorView = editor
        let geometry = StableScrollGeometry(textView: editor, scrollView: editorScrollView)
        geometry.textSnapshot = { [weak self] in self?.mirrorText ?? NSString() }
        // The minimap's viewport share is visible ÷ document height: re-send it
        // when the height changes (at open it was sent before the model existed,
        // ≈ 1, and the minimap then ignored clicks until the first scroll).
        geometry.onHeightChange = { [weak self] in self?.notifyScrollChange() }
        scrollGeometry = geometry

        // Per-edit splice into the mirror (pre-edit coordinates) and
        // selection changes.
        editor.editDelegate = self
        editor.delegate = self

        // Configure for source code editing.
        editorView.font = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        editorView.textColor = .textColor
        editorView.backgroundColor = .textBackgroundColor
        editorView.setAccessibilityLabel("Source Editor")
        editorView.isEditable = true
        editorView.isSelectable = true
        editorView.allowsUndo = true
        editorView.isHorizontallyResizable = false // wrap at view width
        editorView.highlightSelectedLine = true

        // Tier 1 fast-path machinery — disengages every AppKit /
        // NSSpellChecker scanner that would otherwise run against the
        // FULL document on every keystroke. Mirrors
        // `SourceViewController.swift:1250–1264` for the small-file
        // NSTextView path. Without these, AppKit's defaults (often
        // inherited from `NSSpellChecker` user state) silently scan
        // the entire content store on Path B (`LargeFileEditorView`),
        // producing the user-perceived edit-latency regression on Path B.
        // Enforced by `FastPathEngagementTests`.
        editorView.isContinuousSpellCheckingEnabled = false        // Tier 1
        editorView.isAutomaticSpellingCorrectionEnabled = false    // Tier 1
        editorView.isGrammarCheckingEnabled = false                // Tier 1
        editorView.isAutomaticTextReplacementEnabled = false       // Tier 1
        editorView.isAutomaticQuoteSubstitutionEnabled = false     // Tier 1
        editorView.isAutomaticTextCompletionEnabled = false        // Tier 1
        editorView.usesFontPanel = false                           // Tier 1 — kills background font-panel scanning
        editorView.isAutomaticDashSubstitutionEnabled = false      // Tier 1
        editorView.isAutomaticLinkDetectionEnabled = false         // Tier 1
        editorView.isAutomaticDataDetectionEnabled = false         // Tier 1
        editorView.smartInsertDeleteEnabled = false

        // Line numbers
        // Shown once the scroll view is in place (the ruler belongs to it);
        // defaults: 11 pt digits, secondary label colour, 6 pt insets, 36 pt
        // minimum, current line highlighted, no separator.

        // Performance: typing attributes
        editorView.typingAttributes = [
            .font: NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.textColor,
            .paragraphStyle: EditorTextView.plainParagraphStyle
        ]

        // Layout
        editorScrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(editorScrollView)
        NSLayoutConstraint.activate([
            editorScrollView.topAnchor.constraint(equalTo: topAnchor),
            editorScrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            editorScrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            editorScrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        editorView.showsLineNumbers = true

        // Listen for scroll to trigger viewport highlighting.
        editorScrollView.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(viewportDidChange),
            name: NSView.boundsDidChangeNotification,
            object: editorScrollView.contentView
        )
    }

    // MARK: - Content

    /// Identity of the document whose content currently lives in the
    /// editor's `NSTextContentStorage`. Set by `setContent(_:document:)`
    /// so a redundant call from a re-activation (same document, same
    /// content) can short-circuit the expensive content rebuild on the
    /// tab-switch hot path.
    var currentDocumentID: ObjectIdentifier?

    /// RC-6: document whose content is loaded — unlike `currentDocumentID`,
    /// callers never nil it, so a window slide (same document) is told apart
    /// from a tab switch. Carets live in `EditorViewStateStore` (see +Caret).
    var loadedDocumentID: ObjectIdentifier?
    weak var loadedDocument: AnyObject?

    /// RC-6 review F3: a small tab shown in Source tears this editor down;
    /// save the outgoing large tab's caret first or it comes back at 0.
    override func viewWillMove(toSuperview newSuperview: NSView?) {
        if newSuperview == nil { rememberCaret() }
        super.viewWillMove(toSuperview: newSuperview)
    }

    /// True for the duration of the programmatic content load performed by
    /// `setContent(_:_:)`. The load reaches the text storage as edits, and
    /// the edit hook fires synchronously from it with the ranges of whatever
    /// the previous content was. Without this guard, the edit hook would:
    ///   1. Re-mutate the mirror (which `setContent` had already
    ///      replaced wholesale) — splicing the new content into the
    ///      mirror at the OLD content's range, producing a doubled /
    ///      garbled buffer.
    ///   2. Forward the synthetic edit to the document funnel, which
    ///      could mark the wrong document dirty and (combined with
    ///      the cross-tab race in `DocumentWindowController`) corrupt
    ///      a sibling tab's `markdownContent`.
    /// `SourceViewController.displayContent` already guards step 2 via
    /// `isSuppressingEdits`; this flag closes the step 1 hole.
    /// (2026-05-21 — root cause behind ISSUE-001 mirror corruption.)
    private var isProgrammaticContentSet: Bool = false

    /// Undo stack used when no document is loaded (see `undoManager(for:)`).
    private let fallbackUndoManager = UndoManager()

    /// Set content. Instant — TextKit 2 only lays out visible fragments.
    func setContent(_ text: String) {
        setContent(text, document: nil)
    }

    /// Identity-aware variant. When `document` is non-nil and matches
    /// the document whose content currently lives in the editor, the
    /// call is a no-op — the editor already holds this content from a
    /// previous activation. Switching back to that document during a
    /// tab swap therefore costs zero rebuild.
    ///
    /// Identity is keyed on `ObjectIdentifier(document)` rather than
    /// content hash because two documents can coincidentally hold the
    /// same string but each has its own selection / scroll / undo
    /// state — comparing by identity preserves those properly.
    func setContent(_ text: String, document: AnyObject?) {
        setContent(text, sharedBacking: nil, document: document)
    }

    /// Identity + shared-backing variant. **Performance fix
    /// (2026-05-21):** When the caller already holds an
    /// `NSMutableString` view of the document's content
    /// (typically `MarkdownDocument._backingStorage`), pass it as
    /// `sharedBacking`. The editor adopts that buffer as its
    /// in-place edit mirror — saving a per-activation
    /// `NSMutableString(string: text)` allocation (15 MB UTF-16
    /// per call for a 15 MB document, ~10 ms on the tab-switch
    /// hot path). The editor is still the only writer (via
    /// the edit hook); the document funnel reads
    /// `_backingStorage` post-mutation.
    func setContent(_ text: String,
                    sharedBacking: NSMutableString?,
                    document: AnyObject?) {
        if let document = document {
            let id = ObjectIdentifier(document)
            if currentDocumentID == id {
                PerfLogger.action("setContent_skip", [
                    "reason": "same_doc",
                    "size_chars": String((text as NSString).length),
                ])
                return
            }
            currentDocumentID = id
        } else {
            currentDocumentID = nil
        }
        let setID = "setContent_\(CFAbsoluteTimeGetCurrent())"
        PerfLogger.markStart(setID, "setContent", [
            "size_chars": String((text as NSString).length),
        ])
        defer { PerfLogger.markEnd(setID, "setContent") }
        // Cache line count for stable height estimation.
        documentLineCount = max(1, text.utf8.lazy.filter({ $0 == 0x0A }).count + 1)
        // Adopt the shared backing if provided — saves the 15 MB
        // allocation on the tab-switch hot path. Falls back to a
        // fresh allocation when the caller didn't pass one (legacy
        // callers, tests).
        let oldMirrorLen = mirrorText.length
        let incoming = document.map(ObjectIdentifier.init)
        let switchingDocument = incoming != loadedDocumentID
        if switchingDocument { rememberCaret() }  // RC-6: BEFORE the mirror is replaced (signature)
        contentLineIndex = nil  // D-087: stale for the new content
        contentLineIndexGeneration &+= 1
        if let shared = sharedBacking {
            mirrorText = shared
        } else {
            mirrorText = NSMutableString(string: text)
        }
        // Suppress edit-hook-driven mirror mutation while the editor loads
        // the new text. The load fires the hook synchronously with the OLD
        // content's range — without this guard the handler would splice
        // the new content into the just-replaced mirror and produce a
        // garbled buffer. See `isProgrammaticContentSet` doc-comment.
        isProgrammaticContentSet = true
        PerfLogger.action("setContent_assign_start", [
            "old_mirror_len": String(oldMirrorLen),
            "new_text_len": String((text as NSString).length),
        ])
        editorView.setPlainContent(text)
        PerfLogger.action("setContent_assign_end", [
            "post_mirror_len": String(mirrorText.length),
        ])
        isProgrammaticContentSet = false
        scrollGeometry?.contentDidReset(text)
        if switchingDocument { loadedDocumentID = incoming; loadedDocument = document; restoreCaret() }  // RC-6
        rebuildFenceIndex(from: text, newContent: true)  // its completion highlights the band
    }

    /// Get current text. O(1) string conversion of the maintained mirror —
    /// **does not** touch the editor's text storage. See the
    /// `mirrorText` doc-comment for rationale.
    var text: String {
        return mirrorText as String
    }

    // MARK: - Appearance

    func updateTheme(textColor: NSColor, backgroundColor: NSColor) {
        editorView.textColor = textColor
        editorView.backgroundColor = backgroundColor
        editorView.insertionPointColor = textColor
        editorView.lineNumberRuler?.textColor = textColor.withAlphaComponent(0.5)
        rehighlightViewport()  // new colours
    }

    func setFont(_ font: NSFont) {
        guard editorView.font != font else { return }  // a theme switch re-sends the same font
        scrollGeometry?.keepTopLine()
        editorView.font = font
        scrollGeometry?.fontDidChange()
        editorView.typingAttributes = [
            .font: font,
            .foregroundColor: editorView.textColor ?? NSColor.textColor,
            .paragraphStyle: EditorTextView.plainParagraphStyle
        ]
        if let gutter = editorView.lineNumberRuler {
            let gutterSize = max(9, font.pointSize - 2)
            gutter.font = NSFont.monospacedDigitSystemFont(ofSize: gutterSize, weight: .regular)
        }
    }

    // MARK: - Viewport Highlighting

    @objc private func viewportDidChange() {
        scrollGeometry?.noteScroll()
        scheduleViewportHighlight()
        notifyScrollChange()
    }

    /// Re-send the current scroll fractions (the owner re-evaluates window slides).
    func republishScrollPosition() { notifyScrollChange() }

    /// Stable scroll geometry: wrap-aware height and viewport anchoring
    /// (`StableScrollGeometry`; scroll API in `+ScrollGeometry`).
    private(set) var scrollGeometry: StableScrollGeometry?

    /// Cached line count — the height fallback until the model is built.
    private(set) var documentLineCount: Int = 1

    /// Hides or shows the vertical scrollbar on the editor's scroll view.
    func setScrollBarHidden(_ hidden: Bool) {
        editorScrollView.hasVerticalScroller = !hidden
    }

    /// Returns an attributed string representing the full content with
    /// syntax colors (for minimap rendering). Returns plain text with
    /// base colors to avoid forcing full TextKit 2 document materialization.
    func attributedContentForMinimap() -> NSAttributedString {
        guard mirrorText.length > 0 else { return NSAttributedString(string: "") }
        let text = mirrorText as String
        // Return plain text with the editor's current colors.
        // Accessing NSTextContentStorage.attributedString forces full
        // document layout which freezes the app for large files.
        return NSAttributedString(
            string: text,
            attributes: [
                .font: editorView.font ?? NSFont.monospacedSystemFont(ofSize: 13, weight: .regular),
                .foregroundColor: editorView.textColor ?? NSColor.textColor
            ]
        )
    }

    /// Returns document dimensions for minimap scaling.
    /// Uses the stable line-count-based height for consistency.
    var documentDimensions: (width: CGFloat, height: CGFloat) {
        let width = editorScrollView.contentView.bounds.width
        return (width, stableDocumentHeight)
    }

    // MARK: - Edit hook

    // **UX-12 (2026-08-24):** emoji reach the storage as emoji (the old
    // `:shortcode:` rewrite and its re-entrant re-insert are gone). See the
    // NSTextStorageDelegate extension in `SourceViewController`.

    /// Per-edit hook, in PRE-edit coordinates: `range` is the span that was
    /// replaced and `replacement` the text now in its place — a `TextEdit`
    /// as-is. `EditorTextView` reports it from the text storage itself, so
    /// typing, paste, IME, undo/redo and find-replace all arrive here.
    func editorTextView(_ textView: EditorTextView, didReplaceCharactersIn range: NSRange, with replacement: String) {
        // Programmatic-set guard: `setContent` has already aligned the mirror
        // with the new content; splicing the load's own edits would re-mutate
        // it against the OLD content's range and corrupt the buffer. See
        // `isProgrammaticContentSet` doc-comment.
        if isProgrammaticContentSet {
            PerfLogger.action("text_edit_mirror_skip", [
                "reason": "programmatic_set",
                "loc": String(range.location),
                "del_len": String(range.length),
                "ins_len": String((replacement as NSString).length),
            ])
            return
        }

        // Defensive bounds clamp against the mirror.
        let safeLoc = max(0, min(range.location, mirrorText.length))
        let safeLen = max(0, min(range.length, mirrorText.length - safeLoc))
        let preRange = NSRange(location: safeLoc, length: safeLen)

        // Splice the edit into the mirror in O(memmove + replacement).
        mirrorText.replaceCharacters(in: preRange, with: replacement)
        scrollGeometry?.contentDidEdit()
        fenceIndexDidEdit(preRange, replacementLength: (replacement as NSString).length)

        PerfLogger.action("text_edit_mirror", [
            "loc": String(safeLoc),
            "del_len": String(safeLen),
            "ins_len": String((replacement as NSString).length),
        ])

        // Forward as a TextEdit. The downstream funnel
        // (`SourceViewController.largeFileEditor(_:didApplyEdit:)` →
        // `MarkdownDocument.applyIncrementalEdit(_:)`) updates the
        // document's `markdownContent` / `lineIndex` incrementally —
        // O(replacement + affected lines), independent of document size.
        let edit = TextEdit(range: preRange, replacement: replacement)
        delegate?.largeFileEditor(self, didApplyEdit: edit)
        if let undo = textView.undoManager, undo.isUndoing || undo.isRedoing,  // D-UK: undo reaches disk promptly
           let document = loadedDocument as? MarkdownDocument {
            AutosaveManager.shared.scheduleUndoFlush(document, evenIfEdited: true)
        }
    }

    func textDidChange(_ notification: Notification) {
        // Per-edit work was already done in the edit hook above. This only
        // reschedules the viewport highlighter after every change.
        scheduleViewportHighlight()
    }

    /// Undo goes to the loaded document's undo manager (as on the small-file
    /// path, `SourceViewController.undoManager(for:)`), so ⌘Z works with the
    /// document's dirty state. Without a document (tests, a memory-mapped
    /// window) the editor keeps its own.
    func undoManager(for view: NSTextView) -> UndoManager? {
        (loadedDocument as? NSDocument)?.undoManager ?? fallbackUndoManager
    }

    func textViewDidChangeSelection(_ notification: Notification) {
        // D-087: this was an empty body, so the status bar never heard a caret
        // move on the >100 K-char path and sat at `Ln 1, Col 1` while the gutter
        // showed the real line (2/2 in the VM).
        delegate?.largeFileEditorDidChangeSelection(self)
    }

    // MARK: - Cleanup

    deinit {
        highlightTimer?.invalidate()
        highlightTask?.cancel()
        NotificationCenter.default.removeObserver(self)
    }
}

// MARK: - Delegate Protocol

protocol LargeFileEditorDelegate: AnyObject {
    func largeFileEditor(_ editor: LargeFileEditorView, didChangeContent text: String)

    /// Incremental edit notification — forwarded per keystroke / IME /
    /// paste / undo from `editorTextView(_:didReplaceCharactersIn:with:)`.
    /// Default implementation falls back to `didChangeContent` with the
    /// editor's mirror text so existing conformers stay source-compatible.
    /// Live conformers (`SourceViewController`) override this to forward
    /// the `TextEdit` through the document funnel without re-materialising
    /// the full text.
    func largeFileEditor(_ editor: LargeFileEditorView, didApplyEdit edit: TextEdit)

    /// The editor's caret or selection moved (D-087).
    func largeFileEditorDidChangeSelection(_ editor: LargeFileEditorView)
}

extension LargeFileEditorDelegate {
    func largeFileEditor(_ editor: LargeFileEditorView, didApplyEdit edit: TextEdit) {
        // Default: fall back to the legacy hook with the mirror's full
        // content. Conformers that adopt the incremental path override
        // this and never trigger this fallback.
        largeFileEditor(editor, didChangeContent: editor.text)
    }

    func largeFileEditorDidChangeSelection(_ editor: LargeFileEditorView) {}
}
