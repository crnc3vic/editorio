//
//  MarkdownDocument.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import UniformTypeIdentifiers

// MARK: - Document Type Names (constants)

/// String constants for the document type names used in Info.plist and NSDocument type resolution.
extension MarkdownDocument {
    static let markdownTypeName = "Markdown Document"
    static let sourceCodeTypeName = "Source Code Document"
    static let plainTextTypeName = "Plain Text Document"

    /// UTType for `.md`, resolved once. Falls back to `.plainText` if
    /// the system has no handler for the extension so the save path
    /// never force-unwraps a nil UTType.
    static let markdownContentType: UTType =
        UTType(filenameExtension: "md") ?? .plainText
}

/// Notification posted when document content changes.
extension Notification.Name {
    static let documentContentDidChange = Notification.Name("EditorioTextDocumentContentDidChange")

    /// Posted after a document silently reloads from disk due to an
    /// external change. `userInfo["content"]` carries the new text.
    /// Consumers (e.g. source view controller, status bar) should
    /// refresh their display.
    static let documentDidReloadFromDisk = Notification.Name("EditorioDocumentDidReloadFromDisk")

    /// Posted by `MarkdownDocument.apply(_:)` immediately after the
    /// document's `markdownContent` and `lineIndex` have been updated.
    /// `userInfo["changedLines"]` carries a `Range<Int>` of 0-indexed line
    /// indices whose numbers may have changed (used by the gutter to
    /// decide what to redraw).
    static let documentLineIndexDidChange = Notification.Name("EditorioDocumentLineIndexDidChange")

    /// Posted by `MarkdownDocument.updateChangeCount(_:)` /
    /// `updateChangeCount(withToken:for:)` AFTER `super` has applied
    /// the change. Lets the tab bar refresh the dirty-dot indicator
    /// in response to save / clear-changes events that NSDocument
    /// drives via its private token-based machinery rather than via
    /// `.documentContentDidChange`. Fixes the
    /// "dirty dot doesn't clear on Cmd+S until focus changes"
    /// regression. Distinct from `.documentContentDidChange` so the preview
    /// pipeline does not re-render on save.
    static let documentEditedStateDidChange = Notification.Name("EditorioTextDocumentEditedStateDidChange")

    /// Posted by `MarkdownDocument.fileURL`'s setter when a document acquires
    /// a new file identity — an untitled ⌘S, a ⇧⌘S, a move or a rename.
    /// `object` is the document. Consumers re-derive anything keyed off the
    /// URL: the window title, the tab pill, the tab tooltip.
    ///
    /// **UX-15 follow-up (2026-08-24): why a notification and not a direct
    /// call.** The obvious approach — walk `windowControllers` and refresh
    /// each — silently does nothing for the case that was broken. A document
    /// shown as a TAB inside another window's workspace has NO window
    /// controller of its own; traced live, an untitled document being saved
    /// logged `fileURL didSet nil -> fx-saveas.md (wcs=0)`. Broadcasting lets
    /// whichever `DocumentWindowController` currently hosts the document in
    /// its workspace respond, independently of AppKit's
    /// document↔windowController graph.
    static let documentFileURLDidChange = Notification.Name("EditorioDocumentFileURLDidChange")
}

/// Errors raised by the document loading pipeline.
/// Threshold above which the document switches into read-only "graceful large file" mode.
/// Files up to 2 GB must be handled efficiently.
private let largeFileThreshold: Int = 50 * 1024 * 1024  // 50 MB

/// Hard ceiling for asynchronous *preview* rendering. Markdown
/// parsing + NSAttributedString rendering allocate proportional to
/// the document's byte length; above this size we degrade preview to
/// a gentle placeholder rather than triggering an OOM. The editor
/// still works (windowed mmap) on files multiple times this size.
private let previewParseCeiling: Int = 250 * 1024 * 1024  // 250 MB

/// **Bug 3 fix (2026-05-21):** Hard ceiling above which Markdown
/// documents are treated as **source-only**. Preview is hidden,
/// the toggle is disabled, the parser/renderer are NEVER invoked,
/// and a banner at the bottom of the editor announces the
/// restriction. This prevents the multi-second main-thread freeze
/// + multi-hundred-MB allocation that previewing very large
/// Markdown produces.
let markdownPreviewSizeCeiling: Int = 10 * 1024 * 1024  // 10 MB

/// Represents a markdown document in Editorio.
/// Handles loading, parsing, saving, and managing the document's content.
/// Performance optimizations:
/// - Debounced parsing to avoid excessive re-parsing during typing
/// - Content hash checking to skip redundant operations
/// - Background parsing with cancellation support
/// - Lazy re-rendering only when needed
class MarkdownDocument: NSDocument {
    
    // MARK: - Properties
    
    /// What kind of file this document contains. Defaults to `.untitled` for new documents;
    /// set to a concrete kind when a file is opened or after Save As with a specific extension.
    private(set) var documentKind: DocumentKind = .untitled

    /// Per-document display mode (Source / Preview) consumed by the
    /// persistent tab bar. `nil` means "ask `EffectiveModeResolver`
    /// to choose using the user's persisted `defaultDisplayMode` and
    /// the document kind"; once the user explicitly toggles the
    /// segmented control on this document, this property is set
    /// (in-memory only) and survives switching tabs within the
    /// session. The per-URL `tabBarDisplayModeByURL` mechanism is
    /// retired.
    var preferredDisplayMode: TabDisplayMode?

    /// **Per-document text storage.** Each `MarkdownDocument` owns
    /// its own `NSTextStorage` for the editor's `NSLayoutManager` to
    /// adopt on tab activation via `replaceTextStorage(_:)`. This is the contract
    /// that prevents tabs from sharing content. The storage is created
    /// in `init()` and re-used for the lifetime of the document; it is
    /// never replaced and never shared with another document.
    ///
    /// The storage's `string` is kept in sync with `markdownContent`
    /// via the mutation funnel: external mutations (file load, paste,
    /// programmatic content updates) flow through
    /// `applyReplaceAll(_:)` which writes both the string and the
    /// storage; AppKit-driven mutations (typing) flow through
    /// `SourceViewController.textDidChange(_:)` →
    /// `DocumentWindowController.contentContainer(_:didChangeContent:)`
    /// → `updateContent(_:)` which writes only the string (the storage
    /// is already up to date because the user just typed into it).
    /// **Per-document text storage.** Each `MarkdownDocument` owns
    /// its own `NSTextStorage` for the editor's `NSLayoutManager` to
    /// adopt on tab activation via `replaceTextStorage(_:)`. This is the contract
    /// that prevents tabs from sharing content. The storage is created
    /// in `init()` and re-used for the lifetime of the document; it is
    /// never replaced and never shared with another document.
    ///
    /// The storage's `string` is kept in sync with `markdownContent`
    /// via the mutation funnel: external mutations (file load, paste,
    /// programmatic content updates) flow through
    /// `applyReplaceAll(_:)` which writes both the string and the
    /// storage; AppKit-driven mutations (typing) flow through
    /// `SourceViewController.textDidChange(_:)` →
    /// `DocumentWindowController.contentContainer(_:didChangeContent:)`
    /// → `updateContent(_:)` which writes only the string (the storage
    /// is already up to date because the user just typed into it).
    /// Storage layer: the per-document
    /// `NSTextStorage` is a `PieceTreeTextStorage` whose backing is a
    /// piece tree (text) and an `AttributeStore` (attributes), not the
    /// default `NSMutableAttributedString`. A 10 MB paste therefore
    /// performs a memcpy of 10 MB into the change buffer plus an
    /// O(P) piece splice — never a full-string reallocation.
    let textStorage: NSTextStorage = PieceTreeTextStorage()

    /// The raw markdown content of the document.
    /// For non-markdown files, this holds the raw source text.
    /// For very large files (> `largeFileThreshold`), this is empty —
    /// content is served from `memoryMappedFile` on demand.
    ///
    /// **Performance fix (2026-05-21):** Backed by a persistent
    /// `NSMutableString` (`_backingStorage`) so per-keystroke
    /// `applyIncrementalEdit` can mutate in place via
    /// `replaceCharacters(in:with:)` instead of allocating a fresh
    /// `NSMutableString(string: markdownContent)` (a 15+ MB UTF-16
    /// buffer per keystroke for a 15 MB document, the dominant
    /// cause of typing lag on long Markdown). The Swift `String`
    /// view is materialised lazily on read and cached until the
    /// next mutation.
    var markdownContent: String {
        get {
            if let cached = _markdownContentCache { return cached }
            let s = _backingStorage as String
            _markdownContentCache = s
            return s
        }
    }

    /// Persistent mutable backing for `markdownContent`. Mutated in
    /// place by every funnel (`apply(_:)`, `applyIncrementalEdit(_:)`)
    /// — never reallocated on the keystroke hot path.
    private let _backingStorage: NSMutableString = NSMutableString()

    /// Cached Swift `String` view of `_backingStorage`. Invalidated
    /// on every mutation so reads see the post-edit state.
    private var _markdownContentCache: String?

    /// Replaces the entire backing with `newValue`. The persistent
    /// `_backingStorage` is mutated in place so subsequent
    /// keystrokes can splice without reallocating. Cache is reset
    /// to the input value so the first read after a full assign is
    /// O(1).
    ///
    /// **UX-12 fix (2026-08-24):** stores `newValue` verbatim. This used to run
    /// `EmojiShortcodeMap.convertEmojisToShortcodes` on the whole document,
    /// which (a) rewrote the user's emoji to `:shortcode:` and persisted that on
    /// the next save — verified: md5 8e22854e… became 8c3fa7c8… — and (b) cost a
    /// 60 M-character grapheme walk on the mmap path (UX-02, 13.5 s). The
    /// justification for the conversion (PieceTreeTextStorage cannot render raw
    /// emoji) was tested and found not to hold; see the NSTextStorageDelegate
    /// extension in `SourceViewController`. The UX-02 size guard is therefore
    /// no longer needed here: there is no conversion left to skip.
    private func setMarkdownContent(_ newValue: String) {
        let len = _backingStorage.length
        _backingStorage.replaceCharacters(in: NSRange(location: 0, length: len),
                                          with: newValue)
        _markdownContentCache = newValue
    }

    /// `NSMutableString` backing (read-only access for callers that
    /// want the canonical mutable storage without round-tripping
    /// through Swift `String`). Used by line-index updates so a
    /// 15 MB document does not pay an `NSMutableString → String →
    /// NSString` triple-conversion every keystroke.
    var markdownContentBacking: NSMutableString { _backingStorage }

    /// Memory-mapped file handle for very large files. When non-nil,
    /// content is served from this object in viewport-sized chunks
    /// rather than loading the entire file into a String. This enables
    /// O(1) open and O(visible) memory usage for multi-GB files.
    private(set) var memoryMappedFile: MemoryMappedTextFile?

    /// Whether this document uses the memory-mapped windowed path.
    /// True when `memoryMappedFile` is non-nil.
    var isMemoryMappedMode: Bool { memoryMappedFile != nil }

    /// Rust core adapter — provides mmap storage, rope edits, block index,
    /// viewport-scoped parsing, and syntax highlighting via the EditorioCore
    /// engine. When non-nil, all parsing/highlighting flows through this
    /// instead of the legacy Highlightr/cmark-gfm paths.
    let rustCore = RustCoreAdapter()

    /// Whether the Rust core is active for this document.
    var isRustCoreActive: Bool { rustCore.document != nil }

    /// **Canonical line index for `markdownContent`.**
    /// The single source of truth for "how many logical lines does this
    /// document have?"
    /// Always in sync with `markdownContent`; updated atomically by every
    /// path that mutates the content (`apply(_:)`, `read(from:)`,
    /// `updateContent(_:)`, `setDocumentKind(_:)`).
    let lineIndex: LineIndex = LineIndex()
    
    /// Hash of the last parsed content to detect changes.
    private var lastParsedContentHash: Int = 0
    
    /// Hash of the last rendered content to detect changes.
    private var lastRenderedASTHash: Int = 0
    
    /// The parsed AST representation of the document.
    private(set) var ast: MarkdownAST?
    
    /// The rendered attributed string for display.
    private(set) var renderedContent: NSAttributedString?

    /// Swaps in a render that differs only by its images, if `old` is still the shown one.
    func replaceRenderedContent(_ new: NSAttributedString, ifStill old: NSAttributedString) -> Bool {
        guard renderedContent === old else { return false }
        renderedContent = new
        return true
    }

    /// Per-document cache of "the editor's `NSTextStorage` already
    /// holds this document's syntax-highlighted attributed string for
    /// the current theme". Set by `SourceViewController.adoptDocument`
    /// after a full-document highlight + storage replace; consulted on
    /// every subsequent activation so a tab-swap that returns to the
    /// same document does no scan, no parse, no highlight, no
    /// `setAttributedString`.
    ///
    /// Invalidated automatically when `markdownContent` changes (every
    /// mutation funnel — `apply(_:)`, `applyIncrementalEdit(_:)`, the
    /// large-file `read(from:)` fast path) and when the syntax theme
    /// version changes (consumed by the source view controller).
    struct AppliedHighlightState: Equatable {
        let contentHash: Int
        let themeVersion: Int
    }
    var appliedHighlightState: AppliedHighlightState?
    
    /// The encoding used when reading the file.
    private var fileEncoding: String.Encoding = .utf8
    
    /// Detected line ending of the loaded file (default LF for new docs).
    private(set) var lineEnding: LineEnding = .lf
    
    /// `true` when the document was opened in read-only "large file" mode.
    private(set) var isLargeFileMode: Bool = false

    /// **Bug 3 fix (2026-05-21):** `true` when this Markdown document
    /// exceeds `markdownPreviewSizeCeiling` (10 MB) at open time.
    /// Causes:
    ///   - The preview pane is hidden and the source/preview toggle
    ///     is disabled.
    ///   - Every parse / render entry point becomes a no-op.
    ///   - A bottom-of-editor banner announces the size restriction.
    /// Set by `read(from:ofType:)` and `read(from data:ofType:)`
    /// based on the file/data byte size — never recomputed from
    /// `markdownContent.utf8.count` so streaming edits cannot
    /// silently flip the flag mid-session.
    private(set) var markdownPreviewDisabledForSize: Bool = false

    /// **Bug 3 fix (2026-05-21):** Byte size of the file (or in-memory
    /// data blob) at open time. Used by the bottom banner to display
    /// the exact restriction reason. Defaults to 0 for untitled
    /// documents.
    private(set) var fileByteSize: Int = 0
    
    /// Debounce timer for parsing.
    private var parseDebounceTimer: Timer?
    
    /// Debounce interval in seconds.
    private let parseDebounceInterval: TimeInterval = 0.15
    
    /// Work item for cancellable parsing.
    private var parseWorkItem: DispatchWorkItem?
    
    /// Queue for background parsing.
    private let parseQueue = DispatchQueue(label: "com.editorio.parse", qos: .userInitiated)
    
    // MARK: - Document Type
    
    override class var autosavesInPlace: Bool {
        return false
    }
    
    // MARK: - Document Type Overrides
    // Include both CFBundleTypeName ("Markdown Document") AND UTIs so that
    // type resolution works regardless of whether macOS returns a UTI or a
    // type name from typeForContents(of:).
    
    override class var readableTypes: [String] {
        return [
            markdownTypeName,
            sourceCodeTypeName,
            plainTextTypeName,
            "net.daringfireball.markdown",
            "public.plain-text",
            "public.source-code",
        ]
    }
    
    override class var writableTypes: [String] {
        return [
            markdownTypeName,
            sourceCodeTypeName,
            plainTextTypeName,
            "net.daringfireball.markdown",
            "public.plain-text",
            "public.source-code",
        ]
    }
    
    override class func isNativeType(_ type: String) -> Bool {
        return [
            markdownTypeName,
            sourceCodeTypeName,
            plainTextTypeName,
            "net.daringfireball.markdown",
        ].contains(type)
    }
    
    override func writableTypes(for saveOperation: NSDocument.SaveOperationType) -> [String] {
        switch documentKind {
        case .untitled:
            // Markdown-first (2026-08-23, fix A2): a new document
            // offers Markdown ahead of plain text, and the save panel
            // defaults to `.md`. Plain text stays in the list so the
            // user can still choose `.txt` from the panel's type
            // popup — NSDocument rejects a save to a type absent from
            // this array, so listing both is what makes the choice
            // real rather than cosmetic.
            return [
                Self.markdownTypeName, "net.daringfireball.markdown",
                Self.plainTextTypeName, "public.plain-text",
            ]
        case .plainText:
            return [Self.plainTextTypeName, "public.plain-text"]
        case .markdown:
            return [Self.markdownTypeName, "net.daringfireball.markdown"]
        case .code:
            return [Self.sourceCodeTypeName]
        }
    }
    
    /// When set to `true`, `makeWindowControllers()` becomes a no-op.
    /// Used by `EditorioDocumentController` (and the workspace's
    /// last-tab placeholder rule) to prevent AppKit from spinning up
    /// a fresh `NSWindow` per document. The workspace owns a single
    /// shared `DocumentWindowController` and swaps document content
    /// into it via `WorkspaceController.activate(at:)`. Default false
    /// preserves the legacy NSDocument behaviour for any code path
    /// that hasn't been migrated yet (e.g. the very first document
    /// at app launch when no key window exists).
    var suppressWindowCreation: Bool = false

    // MARK: - Window Controller

    override func makeWindowControllers() {
        if suppressWindowCreation { return }
        let windowController = DocumentWindowController()
        addWindowController(windowController)
        // Register the window in the global open-document registry
        // AFTER `addWindowController` so the controller's `document`
        // is already wired up. The registry remains as a bookkeeping
        // side-channel; the tab bar reads from the per-window
        // `WorkspaceController` instead.
        if let window = windowController.window {
            OpenDocumentRegistry.shared.register(window)
        }
        windowController.window?.tab.toolTip = fileURL?.path ?? "Untitled"
    }
    
    // MARK: - File URL Change Tracking
    
    override var fileURL: URL? {
        didSet {
            // Re-register as file presenter with the new URL so we
            // watch the correct path after Save As / move.
            //
            // The tooltip refresh that used to run unconditionally here is
            // gone: it walked `windowControllers`, which is EMPTY for a
            // document shown as a tab in another window's workspace (traced
            // live: `wcs=0` for the untitled document being saved), so it did
            // nothing in exactly the case that mattered. `refreshDocumentIdentity()`
            // now updates the tooltip along with the title, reached via the
            // broadcast below (§7 in-file cleanup, 2026-08-24 — strictly more
            // coverage, and it offsets this change's growth, CONTRIBUTING.md, "File size limits").
            if fileURL != oldValue {
                unregisterAsFilePresenter()
                if fileURL != nil {
                    registerAsFilePresenter()
                }
                // **UX-15 follow-up (2026-08-24): refresh the window title and
                // tab pill HERE, the one place every rename passes through.**
                //
                // Wave C put the refresh in
                // `DocumentWindowController.editorioSaveAs`, which fixed ⇧⌘S.
                // But ⌘S on an untitled document never reaches that method —
                // `NSDocument.save(_:)` sees a nil `fileURL`, runs AppKit's own
                // save panel, and assigns the URL from inside AppKit. Traced
                // live: `write(to:ofType:)` logged a successful 19-byte write
                // while the title stayed "Untitled" in AX, CGWindowList and the
                // Window menu, and neither the `save(to:ofType:for:)` override
                // nor `editorioSaveAs` ran at all.
                //
                // This setter, by contrast, is unavoidable: AppKit must assign
                // `fileURL` for the document to have an identity, so hooking it
                // covers ⌘S, ⇧⌘S, revert, move and rename with one refresh.
                // Deferred to the next main-loop turn because AppKit is still
                // mid-save here and `displayName`/`isDocumentEdited` have not
                // settled yet.
                DispatchQueue.main.async { [weak self] in
                    guard let self = self else { return }
                    NotificationCenter.default.post(name: .documentFileURLDidChange, object: self)
                }
            }
        }
    }
    
    /// The document's user-facing file name: the file's own name once it has
    /// one, else `displayName` (which is "Untitled", or a "Recovered: …"
    /// prefix set by `CrashRecoveryManager`).
    ///
    /// Introduced with the UX-15 title fix (2026-08-24) and used to collapse
    /// the two identical `fileURL?.lastPathComponent ?? displayName` copies in
    /// the external-change alerts onto one definition (§7 in-file cleanup, no
    /// behaviour change).
    var fileDisplayName: String { fileURL?.lastPathComponent ?? displayName }

    // MARK: - Reading
    
    override func read(from url: URL, ofType typeName: String) throws {
        let openID = "file_open_\(url.lastPathComponent)_\(CFAbsoluteTimeGetCurrent())"
        PerfLogger.markStart(openID, "file_open", [
            "path": url.lastPathComponent,
        ])
        defer { PerfLogger.markEnd(openID, "file_open", [
            "size_bytes": String(fileByteSize),
            "kind": documentKind.displayName,
            "preview_disabled": markdownPreviewDisabledForSize ? "1" : "0",
        ]) }
        // Detect file type FIRST, before reading content
        documentKind = FileTypeDescriptor.detect(from: url)
        
        // ─── Rust Core Open (parallel, non-blocking) ─────────────────
        // Open the file via the Rust core engine for viewport-scoped
        // parsing, highlighting, and block indexing. This is O(1) for
        // mmap + fast rope construction. The Rust core provides:
        // - mmap-backed storage (no full-document String in Swift)
        // - rope for O(log n) edits
        // - block-offset index for preview/scroll sync
        // - viewport-scoped syntax highlighting (replaces Highlightr)
        let rustCoreOpened = rustCore.open(url: url)
        if rustCoreOpened {
            NSLog("[RustCore] Opened: %@ (%.1f MB, %d lines)",
                  url.lastPathComponent,
                  Double(rustCore.byteLength) / 1_048_576.0,
                  rustCore.lineCount)
        }
        
        // Refuse binary files (read first 8 KB for the heuristic).
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        let fileSize = (attrs[.size] as? Int) ?? 0
        if fileSize > 0 {
            if let probe = try? readPrefix(of: url, bytes: 8192), BinaryDetector.isBinary(probe) {
                throw DocumentLoadError.refusal(for: probe)
            }
        }
        
        // Large-file graceful mode: above the threshold we read the full
        // contents but skip markdown parsing + highlight pipelines that scale
        // poorly. The text view still renders via NSTextView.
        isLargeFileMode = fileSize > largeFileThreshold

        // **Bug 3 fix (2026-05-21):** Markdown documents above the
        // 10 MB ceiling are source-only — preview is hidden, no
        // parser/renderer ever runs. Decision is made here once,
        // before any heavy I/O, so subsequent pipelines route around
        // the parse path entirely.
        fileByteSize = fileSize
        markdownPreviewDisabledForSize = documentKind.isMarkdown && fileSize > markdownPreviewSizeCeiling
        
        // ─── Very-large-file path (memory-mapped windowed) ───────────
        // For files above the large-file threshold, use memory-mapped I/O.
        // The file is NOT loaded into a String for *editor* display — the
        // editor uses the windowed `MemoryMappedTextFile`/EditorTextView path.
        // For *preview* rendering, however, we still extract the full
        // text from the mmap so the async markdown parser can run off
        // the main thread (2026-05-21 — preview must always be available).
        // The mmap stays alive as the kernel-managed read-only baseline;
        // dropping the String reference once parsing completes returns
        // memory to the OS.
        if isLargeFileMode, let mmapFile = MemoryMappedTextFile(url: url) {
            NSLog("[LargeFile] Memory-mapped path: %.1f MB file at %@",
                  Double(fileSize) / 1_048_576.0, url.lastPathComponent)
            memoryMappedFile = mmapFile
            fileEncoding = mmapFile.encoding
            lineEnding = .lf  // Detected later if needed
            // Read the full bytes for the async preview parser. The
            // editor still uses the windowed mmap path; this String is
            // held just long enough for `MarkdownParser.parse` and
            // `MarkdownRenderer.render` to consume it on the background
            // queue, after which only the rendered NSAttributedString
            // (and the AST) are retained.
            if let utf8Bytes = try? Data(contentsOf: url, options: .alwaysMapped),
               let asString = String(data: utf8Bytes, encoding: .utf8) {
                setMarkdownContent(asString)
            } else {
                setMarkdownContent("")
            }
            appliedHighlightState = nil
            
            // Start the background line-offset scan. Until it completes,
            // the view uses estimated line count from file size.
            mmapFile.startLineScan()
            
            // Extract a small head for lineIndex (first 1000 lines) so
            // gutter/status bar have something immediately. The view will
            // use the mmap file directly for content display.
            let head = mmapFile.extractHead(lines: 1000)
            lineIndex.rebuild(from: head.text as NSString)
            
            // Skip PieceTree, skip markdown parsing entirely — preview
            // parsing kicks off lazily via `performAsyncParseIfNeeded`
            // when the user opens the preview tab. Editor display goes
            // through the windowed mmap path.
            //
            // The former "defensive double-check" that re-set
            // `markdownPreviewDisabledForSize` here was removed
            // (2026-08-24, §7): provably dead. This branch requires
            // `isLargeFileMode`, i.e. fileSize > largeFileThreshold
            // (50 MB) > markdownPreviewSizeCeiling (10 MB), so the
            // assignment above has already set the flag for every
            // Markdown document that can reach this point.
            registerAsFilePresenter()
            return
        }
        
        // ─── Standard path (full string load) ────────────────────────
        // For files up to 50 MB, load entirely with encoding detection.
        // Use memory-mapped Data to avoid a redundant copy.
        let (content, encoding) = try FileEncodingDetector.decodeFile(at: url)
        fileEncoding = encoding
        lineEnding = EOLDetector.detect(in: content)
        
        // Fast path for large files (>100K chars): skip PieceTree insert.
        // EditorTextView reads from markdownContent directly.
        let charCount = (content as NSString).length
        if charCount > 100_000 {
            setMarkdownContent(content)
            appliedHighlightState = nil
            lineIndex.rebuild(from: content)
            // Skip PieceTree storage population entirely for large files.
            // EditorTextView reads from markdownContent directly; the PieceTree
            // is not needed. If the user switches to a non-EditorTextView path
            // later, storage will be populated on demand.
        } else {
            // **UX-12 (2026-08-24):** loaded verbatim — no emoji rewrite.
            applyReplaceAll(content)
        }
        
        // Only parse markdown if it's a markdown document, not in large-file mode,
        // and below the EditorTextView threshold.
        //
        // **`isLargeFileMode` is the upper safety bound.** Above the
        // 50 MB graceful-mode threshold we DO NOT spawn the async
        // markdown parser at all — `MarkdownParser.parse` allocates an
        // AST proportional to document length and will OOM on
        // pathological inputs (database/log dumps masquerading as
        // `.md`, e.g. the 633 MB test file reported by the user).
        // The preview pane still populates correctly via the raw-
        // markdown placeholder pushed by
        // `ContentContainerViewController.applyDocument` — invariant
        // I2.
        if documentKind.isMarkdown && !isLargeFileMode && !markdownPreviewDisabledForSize && charCount <= 100_000 {
            parseContentSync()
        } else if documentKind.isMarkdown && !isLargeFileMode && !markdownPreviewDisabledForSize && charCount > 100_000 {
            // Large markdown files (between 100 KB and 50 MB): parse
            // asynchronously so preview is available when the user
            // switches to preview mode. The async path runs entirely
            // off the main thread.
            performAsyncParse()
        }
        
        // Register as file presenter to detect external changes.
        registerAsFilePresenter()
        // Baseline for the autosave hash comparison: what we just read IS the
        // on-disk content. Without this the sweep has no reference to detect an
        // undo that returned the change counter to zero (UX-03).
        AutosaveManager.shared.recordSavedState(self)
    }
    
    /// Reads only the first `bytes` of `url` for prefix sniffing.
    private func readPrefix(of url: URL, bytes: Int) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try handle.read(upToCount: bytes) ?? Data()
    }
    
    override func read(from data: Data, ofType typeName: String) throws {
        // Refuse binary blobs.
        if BinaryDetector.isBinary(data) {
            throw DocumentLoadError.refusal(for: data.prefix(8192))
        }
        // Encoding detection is shared with the URL read path via
        // `FileEncodingDetector`. This branch previously probed
        // UTF-8 → isoLatin1 → macOSRoman inline AND threw the
        // detected encoding away, so a legacy-encoded file opened
        // through this path was both mojibake'd on read and silently
        // re-encoded to UTF-8 on save. `fileEncoding` is now recorded
        // so the round-trip preserves the original bytes.
        guard let (content, encoding) = FileEncodingDetector.decode(data) else {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileReadUnknownStringEncodingError,
                userInfo: [NSLocalizedDescriptionKey: "Unable to determine file encoding"]
            )
        }
        applyReplaceAll(content)
        fileEncoding = encoding
        lineEnding = EOLDetector.detect(in: markdownContent)
        isLargeFileMode = data.count > largeFileThreshold

        // **Bug 3 fix (2026-05-21):** Mirror the URL-read path's size
        // ceiling so a `data:`-based read of an oversized markdown
        // document also disables preview.
        fileByteSize = data.count
        markdownPreviewDisabledForSize = documentKind.isMarkdown && data.count > markdownPreviewSizeCeiling

        // Only parse markdown if it's a markdown document and not in large-file mode.
        if documentKind.isMarkdown && !isLargeFileMode && !markdownPreviewDisabledForSize {
            parseContentSync()
        }
    }
    
    // MARK: - Edited-state notifications

    /// Override to broadcast NSDocument's edited-state transitions
    /// (typing → dirty, save → clean) to observers that care about
    /// the *dot in the tab pill*, not the underlying content. Posts
    /// `.documentEditedStateDidChange` AFTER `super` has applied the
    /// change so observers always see the new `isDocumentEdited`
    /// value. Fixes the "dirty dot doesn't clear on Cmd+S until
    /// focus changes" regression.
    override func updateChangeCount(_ change: NSDocument.ChangeType) {
        super.updateChangeCount(change)
        CrashRecoveryManager.shared.documentEditedStateDidChange(self)  // N6
        NotificationCenter.default.post(name: .documentEditedStateDidChange, object: self)
    }

    /// Token-based variant. NSDocument's modern save / autosave
    /// pipeline clears the edited flag through this method (the
    /// completion of a save operation calls back with the token it
    /// stashed in `data(ofType:)`). Without overriding here as well,
    /// the simple `updateChangeCount(_:)` override above is bypassed
    /// on the standard Cmd+S path.
    override func updateChangeCount(withToken changeCountToken: Any,
                                    for saveOperation: NSDocument.SaveOperationType) {
        super.updateChangeCount(withToken: changeCountToken, for: saveOperation)
        NotificationCenter.default.post(name: .documentEditedStateDidChange, object: self)
    }

    // MARK: - Writing

    /// Hermetic-test guard for the AppleScript perf harness. Under
    /// `EDITORIO_PERF_HARNESS=1` we discard dirty edits before
    /// `canClose` so the standard NSDocument save sheet never
    /// appears — same justification as
    /// `applicationShouldTerminate`'s discard sweep
    /// (`AppDelegate.swift`). Without this short-circuit, the
    /// last-tab close scenario (`testing/scripts/scenarios/S10-`)
    /// would deadlock on the modal sheet AppKit raises for the
    /// first dirty doc, and every subsequent ⌘W keystroke would be
    /// silently absorbed by that sheet — exactly the failure mode
    /// observed during the 2026-05-21 harness run.
    override func canClose(withDelegate delegate: Any,
                            shouldClose shouldCloseSelector: Selector?,
                            contextInfo: UnsafeMutableRawPointer?) {
        if AppEnvironment.isRunningPerfHarness && isDocumentEdited {
            updateChangeCount(.changeCleared)
        }
        super.canClose(withDelegate: delegate,
                       shouldClose: shouldCloseSelector,
                       contextInfo: contextInfo)
    }

    override func save(_ sender: Any?) {
        // Sync content from source view before any save operation
        syncContentFromSourceView()
        #if DEBUG
        NSLog("[SAVE] save(_:) called - fileURL: %@, fileType: %@, isEdited: %d",
              fileURL?.absoluteString ?? "nil", fileType ?? "nil", isDocumentEdited ? 1 : 0)
        #endif
        super.save(sender)
        // Record the just-written content as the on-disk state so the autosave
        // sweep's hash comparison stays accurate after a manual ⌘S (UX-03).
        AutosaveManager.shared.recordSavedState(self)
        // Reset the autosave timer — the next tick should be a full
        // interval from this manual save.
        AutosaveManager.shared.resetTimer()
    }
    
    override func saveAs(_ sender: Any?) {
        syncContentFromSourceView()
        #if DEBUG
        NSLog("[SAVE] saveAs(_:) called — routing to window controller")
        #endif
        
        // Route to the window controller's Save As which includes a file-type dropdown
        if let docWC = windowControllers.first as? DocumentWindowController {
            docWC.editorioSaveAs(sender)
        }
    }
    
    /// Maps document type to file extension for save operations.
    /// Required because NSDocument can't automatically resolve CFBundleTypeName to extensions
    /// in programmatic (no-nib) apps.
    override func fileNameExtension(forType typeName: String, saveOperation: NSDocument.SaveOperationType) -> String? {
        #if DEBUG
        NSLog("[SAVE] fileNameExtension(forType:) called with type: %@", typeName)
        #endif
        switch typeName {
        case Self.markdownTypeName, "net.daringfireball.markdown":
            return "md"
        case Self.sourceCodeTypeName:
            // For code files, preserve the original extension from the file URL
            if let ext = fileURL?.pathExtension, !ext.isEmpty {
                return ext
            }
            return FileTypeDescriptor.primaryExtension(for: documentKind.highlightLanguage)
        case Self.plainTextTypeName, "public.plain-text":
            // For plain text files, preserve original extension if available
            if let ext = fileURL?.pathExtension, !ext.isEmpty {
                return ext
            }
            return "txt"
        default:
            return super.fileNameExtension(forType: typeName, saveOperation: saveOperation)
        }
    }
    
    /// Configures the save panel before display.
    override func prepareSavePanel(_ savePanel: NSSavePanel) -> Bool {
        #if DEBUG
        NSLog("[SAVE] prepareSavePanel called for documentKind: %@", documentKind.displayName)
        #endif
        
        switch documentKind {
        case .untitled:
            // Markdown-first (2026-08-23, fix A2). ⌘S on a new
            // document previously offered ONLY `.plainText`, so the
            // only thing a user could produce from Editorio's own New
            // Document was a `.txt` file. Markdown is listed first,
            // which is what the panel defaults the extension to; the
            // plain-text type stays available behind it.
            //
            // `markdownContentType` is resolved (not force-unwrapped)
            // because a UTType lookup can fail on a system with no
            // handler registered for the extension — falling back to
            // `.plainText` degrades gracefully instead of trapping in
            // the save path.
            savePanel.allowedContentTypes = [Self.markdownContentType, .plainText]
        case .markdown:
            savePanel.allowedContentTypes = [Self.markdownContentType]
        case .code(let language):
            let ext = FileTypeDescriptor.primaryExtension(for: language)
            if let utType = UTType(filenameExtension: ext) {
                savePanel.allowedContentTypes = [utType]
            }
        case .plainText:
            savePanel.allowedContentTypes = [.plainText]
        }
        
        savePanel.allowsOtherFileTypes = true
        savePanel.isExtensionHidden = false
        savePanel.canSelectHiddenExtension = true
        return true
    }
    
    /// Direct file writing override. This is called by NSDocument's save machinery.
    /// We override this instead of just data(ofType:) to ensure the write actually happens.
    override func write(to url: URL, ofType typeName: String) throws {
        let saveID = "file_save_\(url.lastPathComponent)_\(CFAbsoluteTimeGetCurrent())"
        PerfLogger.markStart(saveID, "file_save", [
            "path": url.lastPathComponent,
            "size_bytes": String(_backingStorage.length),
        ])
        defer { PerfLogger.markEnd(saveID, "file_save") }
        syncContentFromSourceView()
        
        let content = markdownContent
        guard let data = FileEncodingDetector.encode(content, as: fileEncoding) ?? content.data(using: .utf8) else {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileWriteUnknownError,
                userInfo: [NSLocalizedDescriptionKey: "Unable to encode document content"]
            )
        }
        
        #if DEBUG
        NSLog("[SAVE] write(to:ofType:) - writing %d bytes to %@", data.count, url.path)
        #endif
        
        // Suppress file-presenter re-entrancy: our own write triggers
        // presentedItemDidChange back at us — ignore it.
        isPerformingInternalSave = true
        defer { isPerformingInternalSave = false }
        
        try data.write(to: url, options: .atomic)
        
        // Update the stored modification date after successful write.
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        lastKnownModificationDate = attrs?[.modificationDate] as? Date
        
        #if DEBUG
        NSLog("[SAVE] write(to:ofType:) - write SUCCEEDED")
        #endif
    }
    
    /// Also override data(ofType:) as a fallback in case NSDocument calls it directly.
    override func data(ofType typeName: String) throws -> Data {
        syncContentFromSourceView()
        
        let content = markdownContent
        // (Removed 2026-08-24, §7) A `#if DEBUG` NSLog here computed
        // `content.count` — an O(n) grapheme count on the save path, now hit by
        // every hash-triggered autosave (UX-03). `write(to:ofType:)` already
        // logs the encoded byte count, which is the number that matters.

        guard let data = FileEncodingDetector.encode(content, as: fileEncoding) ?? content.data(using: .utf8) else {
            throw NSError(
                domain: NSCocoaErrorDomain,
                code: NSFileWriteUnknownError,
                userInfo: [NSLocalizedDescriptionKey: "Unable to encode document content"]
            )
        }
        return data
    }
    
    /// Syncs the latest content from the source view editor if it's currently visible.
    /// With the WorkspaceController architecture, a document opened
    /// via the workspace has no `windowControllers` (suppressed). In
    /// that case we look up the workspace whose active document is
    /// `self`, and pull the source text from that workspace's host
    /// window controller.
    ///
    /// **CRITICAL — Bug 1 fix (2026-05-21):** Both paths now verify
    /// that the WC's active workspace document is `self`. Without this
    /// guard, an autosave or save-on-close that fires on the
    /// AppKit-bound first document while a different tab is the active
    /// tab would read the WRONG document's text from the shared source
    /// view and overwrite `self.markdownContent` with it. This was the
    /// "document doubles in size after open/close" bug — when the user
    /// closed the active tab whose content was inadvertently the
    /// concatenation of two siblings via this path.
    ///
    /// **CRITICAL — Bug 1b fix (2026-05-21):** Memory-mapped (>50 MB)
    /// documents are read-only by contract — the
    /// `LargeFileEditorView` only ever holds a windowed slice of the
    /// file (typically the first 50 000 lines), so reading
    /// `currentSourceText` returns just the window, not the full
    /// document. Without this guard, sync would overwrite the
    /// canonical 65 MB `markdownContent` with the 6.5 MB window —
    /// causing the next save to **truncate** the file on disk.
    /// The mmap path keeps `markdownContent` as the canonical source;
    /// no sync is needed because the editor cannot have produced edits.
    private func syncContentFromSourceView() {
        // Mmap (read-only windowed) mode never produces edits — skip sync.
        if isMemoryMappedMode { return }

        // Path A: legacy NSDocument flow — document owns one or more
        // window controllers directly. The shared source view shows
        // whatever the workspace's active document is — which may not
        // be `self`. Verify identity before reading text from it.
        for windowController in windowControllers {
            guard let docWC = windowController as? DocumentWindowController,
                  docWC.workspace.activeDocument === self,
                  let latestText = docWC.currentSourceText,
                  latestText != markdownContent else { continue }
            // (Log removed 2026-08-24, §7) computed two O(n) grapheme counts on
            // the save path — see the note in `data(ofType:)`.
            applyReplaceAll(latestText)
            if documentKind.isMarkdown {
                parseContentSync()
            }
            return
        }

        // Path B: workspace flow — find the WC whose workspace
        // currently has `self` as the active document. The shared
        // editor view is hosting our text storage, so we read it
        // back here.
        for window in NSApp.windows {
            guard let docWC = window.windowController as? DocumentWindowController,
                  docWC.workspace.activeDocument === self,
                  let latestText = docWC.currentSourceText,
                  latestText != markdownContent else { continue }
            // (Log removed 2026-08-24, §7) same O(n) grapheme counts as Path A.
            applyReplaceAll(latestText)
            if documentKind.isMarkdown {
                parseContentSync()
            }
            return
        }
    }
    
    // MARK: - Private Methods
    
    
    /// Triggers an asynchronous parse if `renderedContent` is nil and no
    /// parse is currently in progress. Called by the view-switch path when
    /// preview needs content but the async parse hasn't completed yet.
    /// The result is delivered via the `.documentContentDidChange`
    /// notification, which the window controller observes and routes to
    /// `updatePreviewFromDocument()`. NEVER blocks the main thread.
    ///
    /// **2026-05-21:** Memory-mapped (>50 MB) markdown files now also
    /// take this path so the user can always switch to Preview. Worst-
    /// case a few seconds of background parsing while the preview pane
    /// shows a loading indicator. Only documents above the
    /// `previewParseCeiling` (250 MB) skip parsing — at that size the
    /// AST + attributed-string allocations would risk an OOM.
    func performAsyncParseIfNeeded() {
        guard documentKind.isMarkdown else { return }
        // **Bug 3 fix (2026-05-21):** Files past the 10 MB markdown
        // ceiling are source-only — never invoke the parser.
        if markdownPreviewDisabledForSize { return }
        guard renderedContent == nil else { return }
        guard !markdownContent.isEmpty else { return }
        // Sanity cap: refuse to parse documents large enough to risk
        // an OOM. The preview pane keeps showing the loading indicator
        // until the user navigates away, then displays its
        // `previewExceedsCeilingPlaceholder` substitute.
        guard markdownContent.utf8.count < previewParseCeiling else {
            isPreviewBeyondParseCeiling = true
            // Notify the container so it can swap the indicator for the
            // ceiling placeholder. Reuse the existing notification path.
            NotificationCenter.default.post(
                name: .documentContentDidChange,
                object: self,
                userInfo: ["content": markdownContent]
            )
            return
        }
        // Only trigger if not already parsing.
        guard parseWorkItem == nil || parseWorkItem?.isCancelled == true else { return }
        performAsyncParse()
    }

    /// True when the document's byte length is past the
    /// `previewParseCeiling` (250 MB). The preview pane substitutes a
    /// dedicated placeholder for the loading indicator in this case.
    private(set) var isPreviewBeyondParseCeiling: Bool = false
    
    /// Parses the markdown content synchronously (for initial load).
    private func parseContentSync() {
        // **Bug 3 fix (2026-05-21):** Source-only mode for oversized
        // Markdown skips synchronous parsing too.
        if markdownPreviewDisabledForSize { return }

        let contentHash = markdownContent.hashValue
        
        // Skip if content hasn't changed
        guard contentHash != lastParsedContentHash else { return }
        lastParsedContentHash = contentHash
        
        // Parse to AST
        ast = MarkdownParser.parse(markdownContent)
        
        // Render to attributed string
        renderContent()
    }

    /// **Bug 2 fix (2026-05-23):** Cancel any in-flight debounced /
    /// background parse and run a synchronous parse + render so that
    /// `renderedContent` reflects the live `markdownContent`.
    /// Use before switching to preview mode (⌘U or tab-pill toggle)
    /// so the user sees their latest source-mode edits immediately
    /// instead of having to wait for the 0.15-s debounce timer to
    /// fire (which previously left the preview showing stale text
    /// until the next save).
    /// No-ops on non-Markdown documents and on size-disabled previews.
    ///
    /// **UX-07A fix (2026-08-24):** also no-ops — kicking the async parse
    /// instead — above `syncParseCharLimit`. A synchronous parse + render of a
    /// 5 MB document is ~3 s of blocked main thread (CONTRIBUTING.md, "Engineering standards",
    /// an app freeze), which is what the Source→Preview toggle
    /// was paying. Callers already handle "no render yet" by showing the
    /// "Rendering preview…" indicator and waiting for
    /// `.documentContentDidChange`, so the only visible difference on large
    /// files is an indicator instead of a beachball. Below the limit the sync
    /// path is retained so the normal toggle stays instant (< 16 ms) and the
    /// preview pane is never visibly empty.
    ///
    /// The limit matches `SplitPreviewPriming.syncParseCharLimit` and the open
    /// path's own `charCount <= 100_000` gate — one threshold for "cheap
    /// enough to parse on the main thread", not a third competing number.
    func flushPendingParseSync() {
        guard documentKind.isMarkdown,
              !markdownPreviewDisabledForSize else { return }
        // Cancel any pending debounced or background parse so the result
        // produced here is the authoritative one.
        parseDebounceTimer?.invalidate()
        parseWorkItem?.cancel()
        // Force a re-parse even when the content hash matches the last parsed
        // hash: the caller is asserting "I need fresh output right now", and a
        // hash match with stale `renderedContent` must still re-render. This
        // busts the guard in BOTH `parseContentSync` and `performAsyncParse`,
        // so neither branch below can silently no-op.
        lastParsedContentHash = 0
        // Too large for the main thread — hand off to the async pipeline. The
        // caller's loading indicator covers the gap until
        // `.documentContentDidChange` lands.
        if _backingStorage.length > SplitPreviewPriming.syncParseCharLimit {
            performAsyncParse()
            return
        }
        parseContentSync()
    }
    
    /// Parses the markdown content with debouncing (for live editing).
    private func parseContentDebounced() {
        // Cancel any pending parse
        parseDebounceTimer?.invalidate()
        parseWorkItem?.cancel()
        
        // Schedule new parse after debounce interval
        parseDebounceTimer = Timer.scheduledTimer(withTimeInterval: parseDebounceInterval, repeats: false) { [weak self] _ in
            self?.performAsyncParse()
        }
    }
    
    /// Performs async parsing on background queue.
    ///
    /// **Bug 2 fix (2026-05-21):** Previous in-flight parse work items
    /// are now cancelled BEFORE the new one is enqueued. The
    /// cancellation check inside the closure now consults the
    /// closure-captured work item (via the `var workItem!` two-step
    /// trick) rather than `self.parseWorkItem`, which had already been
    /// overwritten by the next caller and so was always seen as
    /// "not cancelled" — leaking parse storms during rapid
    /// source/preview toggles. Each completion still posts
    /// `.documentContentDidChange` on main, but only the final
    /// uncancelled run does so.
    private func performAsyncParse() {
        // **Bug 3 fix (2026-05-21):** Source-only mode skips the
        // entire async parse pipeline — no AST, no render, no
        // notifications. Preview UI is hidden, so there is no
        // observer to notify.
        if markdownPreviewDisabledForSize { return }

        let content = markdownContent, imageBase = imageBaseURL
        let contentHash = content.hashValue

        // Skip if content hasn't changed
        guard contentHash != lastParsedContentHash else { return }

        // CANCEL the previous in-flight work item so its completion
        // closure short-circuits before doing any heavy work. Without
        // this, rapid toggles stack N parse jobs, each posting
        // `.documentContentDidChange` and triggering a full
        // setAttributedString on the preview's text storage.
        parseWorkItem?.cancel()

        // Two-step `var workItem!` so the closure can capture itself
        // and check `workItem.isCancelled` reliably.
        var workItem: DispatchWorkItem!
        workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard !workItem.isCancelled else { return }

            // Parse on background thread
            let parsedAST = MarkdownParser.parse(content)

            // Check if work was cancelled
            if workItem.isCancelled { return }

            // Render on background thread too (for large files this is expensive)
            let rendered: NSAttributedString?
            if let ast = parsedAST {
                rendered = InlineImages.apply(to: MarkdownRenderer.render(ast), baseURL: imageBase, decode: false).content
            } else {
                rendered = nil
            }

            if workItem.isCancelled { return }

            // Update on main thread
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard !workItem.isCancelled else { return }

                // Double-check content hasn't changed while we were parsing
                guard self.markdownContent.hashValue == contentHash else {
                    // **SV-2 (2026-08-24):** the content moved under us, so
                    // this render is stale and must not be published — but
                    // dropping it was the whole story, and that leaves the
                    // document with `renderedContent` still nil and NOTHING
                    // scheduled to fill it. If no further keystroke arrives
                    // (the user typed the last character *during* this parse
                    // and stopped), the preview stays permanently frozen on
                    // its previous render.
                    //
                    // Re-arm the debounced parse instead. Debounced rather
                    // than immediate so a burst of fast typing still collapses
                    // into one parse, and `lastParsedContentHash` is untouched
                    // above, so the retry is not short-circuited by the hash
                    // guard in `performAsyncParse`.
                    self.parseContentDebounced()
                    return
                }

                self.lastParsedContentHash = contentHash
                self.ast = parsedAST
                self.renderedContent = rendered
                if let ast = parsedAST {
                    self.lastRenderedASTHash = ast.hashValue
                }

                // Notify observers
                NotificationCenter.default.post(
                    name: .documentContentDidChange,
                    object: self,
                    userInfo: ["content": content]
                )
            }
        }

        parseWorkItem = workItem
        parseQueue.async(execute: workItem)
    }
    
    /// Renders the AST to attributed string if needed.
    private func renderContent() {
        guard let ast = ast else {
            renderedContent = nil
            return
        }
        
        // Check if AST has changed since last render
        let astHash = ast.hashValue
        guard astHash != lastRenderedASTHash else { return }
        lastRenderedASTHash = astHash
        
        renderedContent = renderWithCachedImages(ast)  // main thread: no image decode here
    }
    
    // MARK: - Public API
    
    /// Encoding used when the file was loaded; used by the status bar.
    var loadedEncoding: String.Encoding {
        return fileEncoding
    }
    
    /// Human-readable name of the file's encoding (e.g. "UTF-8").
    var encodingDisplayName: String { FileEncodingDetector.displayName(fileEncoding) }
    
    /// Changes the document kind and notifies window controllers to reconfigure.
    /// Used when saving an untitled document with a specific extension.
    func setDocumentKind(_ kind: DocumentKind) {
        guard documentKind != kind else { return }
        documentKind = kind

        // If switching to markdown, parse the current content
        // **Bug 3 fix (2026-05-21):** but only if not past the
        // 10 MB ceiling. Source-only mode skips parse on Save As.
        if kind.isMarkdown && !markdownContent.isEmpty && !markdownPreviewDisabledForSize {
            parseContentSync()
        }
        
        // Notify window controllers to reconfigure their UI
        for windowController in windowControllers {
            if let docWC = windowController as? DocumentWindowController {
                docWC.documentKindDidChange()
            }
        }
    }
    
    /// Updates the markdown content from an external source (e.g., editor).
    /// This will mark the document as dirty and re-parse the content with debouncing.
    /// - Parameters:
    ///   - newContent: The new markdown content
    ///   - immediately: If true, parses synchronously without debouncing (e.g., when switching views)
    func updateContent(_ newContent: String, immediately: Bool = false) {
        // Early return if content is identical
        guard newContent != markdownContent else { return }

        // (Removed 2026-08-24, §7) A `#if DEBUG` NSLog here computed
        // `newContent.count` — an O(n) grapheme-cluster count on every content
        // update, i.e. exactly the class of cost UX-02 was about, paid in Debug
        // on multi-MB documents for a log line that PerfLogger's
        // `apply_document` / `setContent` events already cover.
        // Hard-reset line-numbering: the document mutation funnel.
        // `markdownContent` and `lineIndex` are updated together so the
        // canonical line count is always in sync with the canonical text.
        applyReplaceAll(newContent)
        
        // Mark document as modified (shows dot in close button)
        updateChangeCount(.changeDone)
        
        // Only do markdown parsing for markdown documents
        guard documentKind.isMarkdown else {
            // For code/plain text files, just notify observers — no AST parsing needed
            NotificationCenter.default.post(
                name: .documentContentDidChange,
                object: self,
                userInfo: ["content": newContent]
            )
            return
        }
        
        if immediately {
            // Parse now if cheap, async above the sync limit — the size gate
            // and the debounce-cancel both live in `flushPendingParseSync`
            // (UX-07A, 2026-08-24), so this path can no longer freeze the
            // main thread on a multi-MB document either.
            flushPendingParseSync()
            // Notify observers immediately
            NotificationCenter.default.post(
                name: .documentContentDidChange,
                object: self,
                userInfo: ["content": newContent]
            )
        } else {
            // Parse with debouncing to avoid excessive parsing during rapid typing
            parseContentDebounced()
        }
    }
    
    /// Re-renders the content with current theme settings.
    /// Called when theme changes.
    ///
    /// **Performance fix (2026-05-21):** Render runs on the document's
    /// background `parseQueue` instead of the calling (main) thread,
    /// then hops back to main to publish `renderedContent` and notify
    /// observers (`.documentContentDidChange` + per-WC
    /// `documentDidRerender`). For multi-MB documents this turns a
    /// multi-second main-thread stall into a non-blocking handoff.
    ///
    /// **Tab-switch fix (2026-05-21):** Both notification paths fire:
    ///   • `documentDidRerender()` — direct call on every attached
    ///     `DocumentWindowController`. Skipped for tabs that AppKit
    ///     never bound to a window controller (any tab opened via
    ///     `WorkspaceController.open(_:)` after the first).
    ///   • `.documentContentDidChange` — observer-based, fires for the
    ///     active workspace tab regardless of windowController binding.
    ///     This is the path that dismisses the preview's loading
    ///     indicator and pushes the rendered output for tabs 2..N. Without
    ///     it the preview stayed on "Rendering preview…" forever after
    ///     the first tab switch.
    func rerender() {
        // **Bug 3 fix (2026-05-21):** Oversized Markdown files have no
        // preview pane — re-rendering would be wasted work.
        if markdownPreviewDisabledForSize { return }

        // Invalidate caches synchronously so any read happening
        // *after* this call sees a clean slate.
        lastRenderedASTHash = 0
        MarkdownRenderer.invalidateCache()
        appliedHighlightState = nil

        guard let ast = ast else {
            // Nothing to render yet; the next async parse will do it.
            return
        }

        let astSnapshot = ast, imageBase = imageBaseURL
        let astHash = astSnapshot.hashValue
        // Cancel any in-flight parse so it doesn't clobber our render.
        // **Bug 2 fix (2026-05-21):** the previous code claimed to
        // cancel but did not. Same two-step `var workItem!` pattern as
        // `performAsyncParse` — captured cancellation flag is reliable
        // because the closure consults the same work item it lives
        // inside, not `self.parseWorkItem` (which gets overwritten).
        parseWorkItem?.cancel()
        var workItem: DispatchWorkItem!
        workItem = DispatchWorkItem { [weak self] in
            guard let self = self else { return }
            guard !workItem.isCancelled else { return }
            let rendered = InlineImages.apply(to: MarkdownRenderer.render(astSnapshot), baseURL: imageBase, decode: false).content
            DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                guard !workItem.isCancelled else { return }
                // Bail out if a typing edit already produced a newer AST.
                guard self.ast?.hashValue == astHash else { return }
                self.renderedContent = rendered
                self.lastRenderedASTHash = astHash
                // Same text in new colours: the preview shows it although the text is unchanged.
                PreviewRecolour.mark(rendered)
                // Window-controller path (theme-change, AppKit-bound
                // first tab).
                for windowController in self.windowControllers {
                    if let docWindowController = windowController as? DocumentWindowController {
                        docWindowController.documentDidRerender()
                    }
                }
                // Observer path — required for tabs 2..N opened via
                // `WorkspaceController.open(_:)` which never received
                // an `addWindowController`. The window controller's
                // `documentContentDidChange(_:)` handler routes this
                // through `updatePreviewFromDocument()` and dismisses
                // the loading indicator on the preview pane.
                NotificationCenter.default.post(
                    name: .documentContentDidChange,
                    object: self,
                    userInfo: ["content": self.markdownContent]
                )
            }
        }
        parseWorkItem = workItem
        parseQueue.async(execute: workItem)
    }

    /// Marks the document's rendered output as out-of-date with respect
    /// to the current theme without doing any work right now. Used by
    /// the theme-change handler to avoid re-rendering every open tab on
    /// every theme switch — only the active tab pays for the render
    /// synchronously; inactive tabs lazily refresh on next activation
    /// via `performAsyncParseIfNeeded()`.
    func markRenderStale() {
        lastRenderedASTHash = 0
        // Force the next `performAsyncParse` to actually re-parse
        // (and re-render). Setting `lastParsedContentHash` to a
        // sentinel value that no real `String.hashValue` ever takes
        // ensures the parse hash guard does not short-circuit.
        lastParsedContentHash = 0
        appliedHighlightState = nil
        // Drop `renderedContent` so the next `applyDocument` for this
        // tab takes the placeholder + async-parse branch and produces
        // a freshly themed render. Cheap: dropping the reference is
        // O(1) and the regenerated value is identical to what an eager
        // re-render would produce.
        renderedContent = nil
    }
    
    /// Notifies window controllers to refresh their content.
    func notifyContentChanged() {
        for windowController in windowControllers {
            if let docWindowController = windowController as? DocumentWindowController {
                docWindowController.documentDidRerender()
            }
        }
    }

    // MARK: - Tab Activation Lifecycle (memory management)
    //
    // The workspace owns N tabs of which exactly one is active. Inactive
    // tabs hold the *largest* per-document allocations the app makes:
    //   • `renderedContent: NSAttributedString` — preview's themed copy
    //     of the entire document, with paragraph + character attributes
    //     for every block. For a 30 MB markdown this can be > 100 MB
    //     of attributed-string runs.
    //   • `ast: MarkdownAST` — parsed tree, kept so re-renders are fast.
    // Each is regenerated on demand by `performAsyncParseIfNeeded()` /
    // `rerender()` when the user activates the tab again, costing one
    // background parse pass.
    //
    // `willDeactivate()` is invoked by `WorkspaceController.activate
    // (at:)` on the tab the user is leaving, BEFORE the new tab becomes
    // active. `didActivate()` is invoked on the tab the user is going
    // to, after `applyDocument` has run. Both are no-ops for the
    // currently-bound active document so a redundant call is safe.

    /// Whether this document is the workspace's currently-active tab.
    /// Toggled by the workspace controller around tab switches; used to
    /// short-circuit re-render bookkeeping when the active doc happens
    /// to be `self` already.
    private(set) var isActiveTab: Bool = false

    /// Called by `WorkspaceController` just before this document is
    /// removed from the active slot. Drops the heavyweight render
    /// caches so the inactive tab's RSS shrinks while preserving the
    /// canonical text + line index (needed for tab-bar tooltips and
    /// search). The next activation regenerates the rendered content
    /// asynchronously via `performAsyncParseIfNeeded()` /
    /// `rerender()`.
    func willDeactivate() {
        guard isActiveTab else { return }
        isActiveTab = false
        // Drop the largest single allocation. `markdownContent` and
        // `ast` are kept — `ast` is small relative to the rendered
        // attributed string and re-rendering from a cached AST is
        // cheap. If memory pressure becomes an issue later, drop
        // `ast` too (`ast = nil` triggers a re-parse on next activation).
        renderedContent = nil
        lastRenderedASTHash = 0
        // Reset the parse-hash sentinel so a future
        // `performAsyncParseIfNeeded` (called from the loading-indicator
        // branch in `ContentContainerViewController.applyDocument`) is
        // *not* short-circuited by an unchanged content hash. Without
        // this, once a tab is reactivated the loading indicator could
        // hang waiting for a parse that never runs (because the parse
        // hash matched the previous run). The follow-up `rerender()`
        // from `didActivate()` is still the primary path; resetting the
        // hash here makes the behaviour robust to either path winning.
        lastParsedContentHash = 0
    }

    /// Called by `WorkspaceController` just after this document
    /// becomes the active tab. Idempotent. The call DOES NOT block —
    /// any heavy work (re-render, re-parse) is dispatched onto the
    /// document's background `parseQueue`.
    func didActivate() {
        guard !isActiveTab else { return }
        isActiveTab = true
        // If we still have an AST cached from a prior activation, just
        // re-render off the parse queue — cheap relative to a full
        // markdown re-parse. Otherwise, kick the async parse pipeline
        // (which builds the AST and renders in the same background
        // pass). Both flows are no-ops when `renderedContent` is
        // already populated.
        if renderedContent == nil {
            if ast != nil {
                rerender()
            } else {
                performAsyncParseIfNeeded()
            }
        }
    }
    
    // MARK: - Save Completion (Type Detection)
    
    /// Override save(to:ofType:for:completionHandler:) to detect the document kind
    /// from the saved extension after a successful save. This handles both ⌘S (first save
    /// of an untitled document, which triggers Save As) and programmatic saves.
    override func save(to url: URL, ofType typeName: String, for saveOperation: NSDocument.SaveOperationType, completionHandler: @escaping (Error?) -> Void) {
        super.save(to: url, ofType: typeName, for: saveOperation) { [weak self] error in
            if error == nil, let self = self {
                // After successful save, detect the new type from the extension
                let newKind = FileTypeDescriptor.detect(from: url)
                if newKind != self.documentKind {
                    DispatchQueue.main.async {
                        self.setDocumentKind(newKind)
                    }
                }
                // Remove the crash-recovery snapshot — the file on disk
                // is now up to date with the in-memory content.
                CrashRecoveryManager.shared.removeSnapshot(for: self)
                // NOTE: the window-title / tab-pill refresh after a rename is
                // NOT done here. AppKit does not route an untitled ⌘S through
                // this override at all (verified live — see the comment on
                // `fileURL.didSet`, which is the hook that always runs).
            }
            completionHandler(error)
        }
    }
    
    // MARK: - Printing / PDF Export
    
    /// Provides a print operation for this document's rendered markdown content.
    ///
    /// This single override enables both:
    /// - **Export as PDF** (`saveToPDF(_:)`) — NSDocument handles this automatically
    /// - **Print** (`printDocument(_:)`) — NSDocument handles this automatically
    ///
    /// The method syncs content from the source editor, ensures the AST and rendered
    /// content are up to date, then creates a `PrintableMarkdownView` that handles
    /// paginated text layout for the print system.
    override func printOperation(withSettings printSettings: [NSPrintInfo.AttributeKey: Any]) throws -> NSPrintOperation {
        // 1. Sync the latest text from the source editor
        syncContentFromSourceView()
        
        // 2. Ensure we have a rendered attributed string
        if ast == nil && !markdownContent.isEmpty && documentKind.isMarkdown {
            parseContentSync()
        }
        
        // Images were decoded off-main by `withInlineImagesReady` (AppDelegate+Print); fallback: plain text.
        let content = renderedContent.map { InlineImages.apply(to: $0, baseURL: imageBaseURL, decode: false).content }
            ?? NSAttributedString(string: markdownContent, attributes: [.font: NSFont.systemFont(ofSize: 12), .foregroundColor: NSColor.black])
        
        // 3. Configure print info with the requested settings
        let info = printInfo.copy() as! NSPrintInfo
        info.dictionary().addEntries(from: printSettings)
        
        // Set reasonable defaults if not already configured
        if info.topMargin == 0 && info.bottomMargin == 0 {
            info.topMargin = 72     // 1 inch
            info.bottomMargin = 72
            info.leftMargin = 72
            info.rightMargin = 72
        }
        
        // 4. Create the printable view and print operation
        let printView = PrintableMarkdownView(attributedString: content, printInfo: info)
        let operation = NSPrintOperation(view: printView, printInfo: info)
        // The print view has no window, so without this the PDF panel and the
        // print queue name the job "Untitled" whatever tab is exported (#62).
        operation.jobTitle = (displayName as NSString).deletingPathExtension  // "beta", not "beta.md.pdf"
        return operation
    }
    
    // MARK: - File Presenter Properties
    
    /// Dedicated operation queue for NSFilePresenter callbacks.
    ///
    /// **Crash fix (2026-05-21):** The presenter queue is now `.main`
    /// to match `NSDocument`'s default. The previous custom serial
    /// queue caused a `dispatch_sync called on queue already owned by
    /// current thread` trap when `MarkdownDocument.deinit` happened to
    /// run on the file-coordination dispatch queue (typical sequence:
    /// an external file change delivers `presentedItemDidChange` on
    /// the presenter queue → the closure dispatches to main → the
    /// document's last strong reference is released back on the
    /// presenter queue → `deinit` calls `NSFileCoordinator.remove
    /// FilePresenter(self)`, which sync-waits on the same queue we are
    /// already on → SIGTRAP). Running callbacks on `.main` removes the
    /// foreign queue entirely; AppKit-driven flows (open, save, type)
    /// already live on main, so `addFilePresenter` / `removeFilePresenter`
    /// never `dispatch_sync` onto a queue they don't own.
    private(set) var filePresenterOperationQueue: OperationQueue = .main

    /// Modification date of the file at last read or save. Used to
    /// detect external changes in `presentedItemDidChange()`.
    var lastKnownModificationDate: Date?

    /// Guard against re-entrant reload when we ourselves trigger a
    /// save (which fires `presentedItemDidChange` back at us).
    var isPerformingInternalSave: Bool = false

    /// Tracks whether `unregisterAsFilePresenter()` has already run.
    /// Prevents the double `removeFilePresenter` sequence (close path
    /// then deinit path) that, on the legacy custom presenter queue,
    /// produced the crash described above.
    private(set) var hasUnregisteredFilePresenter: Bool = false

    // MARK: - Close / Cleanup

    /// Eagerly tears down per-document state that is unsafe to do in
    /// `deinit` (specifically `NSFileCoordinator.removeFilePresenter`,
    /// which is `dispatch_sync`-based). Called by AppKit when the user
    /// closes the document and idempotent w.r.t. `deinit`.
    override func close() {
        // **UX-03 close-path fix (2026-08-24):** flush a pending save before
        // anything is torn down. Same defect class as the quit path, different
        // hook: after type → autosave → ⌘Z the change counter is back at zero,
        // so `canClose` sees a clean document, raises no prompt, and every ⌘W /
        // ⌘⇧W route lands straight here with disk still holding the typed text.
        //
        // This is the right seam because it is the ONLY one all of them share:
        // `closeWindow`'s `!anyDirty` fast path calls `close()` without going
        // through `canClose` at all, so a `canClose` override would have missed
        // exactly the case being fixed. The manager writes only when the change
        // counter reads clean, so an explicit "Don't Save" answered at AppKit's
        // own review is never overridden, and a dirty untitled tab still gets
        // that standard save sheet rather than a silent write.
        AutosaveManager.shared.flushStateAppKitCouldNotPromptFor(self)
        // Unregister BEFORE the document tears down so the
        // file-coordination machinery can complete on the main queue
        // without ever needing to wait on `deinit`'s thread.
        unregisterAsFilePresenter()
        // Release the Rust core (mmap + rope + block index). Cheap and
        // safe — the per-document FFI handle is closed exactly once.
        rustCore.close()
        // D-085: at close, NOT deinit — a Don't-Save'd document lives on (still
        // dirty) until ARC frees it, and the 10 s snapshot timer re-snapshotted
        // it under a fresh uuid that came back as a "Recovered Document" (10/15).
        CrashRecoveryManager.shared.documentDidClose(self)
        super.close()
    }

    deinit {
        parseDebounceTimer?.invalidate()
        parseWorkItem?.cancel()
        // **Crash fix (2026-05-21 — version 7.6 build 73):** the
        // earlier guard relied on `close()` having run before deinit
        // and on the presenter operation queue being `.main`. Both
        // assumptions break in the wild: the macOS file-coordination
        // XPC layer holds an `NSFilePresenterXPCMessenger` that
        // strongly references this document, and when the XPC
        // connection drops the proxy the messenger is dealloc'd
        // **on `com.apple.FileCoordination.N`**. The dealloc chain
        // releases its last strong reference to us, which fires this
        // `deinit` synchronously *on the same FileCoordination
        // queue*. `NSFileCoordinator.removeFilePresenter(_:)` then
        // `dispatch_sync`s onto that queue → libdispatch detects the
        // self-wait → SIGTRAP (`BUG IN CLIENT OF LIBDISPATCH:
        // dispatch_sync called on queue already owned by current
        // thread`).
        //
        // We therefore:
        //   1. Skip the call entirely when `deinit` is **not** on the
        //      main thread. By the time the XPC messenger is
        //      dealloc'ing, the file-coordination machinery has
        //      already removed our entry from its bookkeeping
        //      tables — the explicit `removeFilePresenter` call from
        //      here is redundant.
        //   2. Still call it on the main path (e.g. when an untitled
        //      doc is released without ever going through `close()`
        //      — `removeFilePresenter` is then safe because the main
        //      queue cannot be the FileCoordination queue).
        //
        // The `hasUnregisteredFilePresenter` short-circuit covers
        // the common path where `close()` ran first.
        if !hasUnregisteredFilePresenter && Thread.isMainThread {
            NSFileCoordinator.removeFilePresenter(self)
        }
        rustCore.close()
        // Remove any crash-recovery snapshot and free the identity for reuse (D-085).
        CrashRecoveryManager.shared.documentDidDeallocate(ObjectIdentifier(self))
    }
}

// MARK: - Mutation Funnel (Hard-Reset Line Numbering)

extension MarkdownDocument {

    /// **The** document mutation funnel. Every text mutation in the
    /// model layer flows through this method so `markdownContent`,
    /// `textStorage`, and `lineIndex` cannot drift apart by
    /// construction.
    ///
    /// Used directly by:
    ///  * Headless test code (acceptance tests A–K).
    ///  * `updateContent(_:)` — see `applyReplaceAll(_:)` adapter below.
    ///
    /// AppKit's NSTextView mutates `textStorage` directly when the
    /// user types; `SourceViewController.textDidChange` synchronises
    /// `markdownContent` by calling `updateContent(_:)` on every
    /// change. That path **does not** rewrite `textStorage` — it is
    /// already up to date — so the funnel takes a different branch
    /// for text-view-originated mutations (`syncStringFromStorage`).
    ///
    /// - Returns: the range of 0-indexed logical lines whose numbers may
    ///   have changed.
    @discardableResult
    func apply(_ edit: TextEdit) -> Range<Int> {
        let pre = markdownContent as NSString
        let preLength = pre.length

        // Compute post-edit text.
        let newText: String
        let normalisedEdit: TextEdit
        if edit.range.location == NSNotFound {
            newText = edit.replacement
            normalisedEdit = .replaceAll(with: edit.replacement)
        } else {
            // Defensive bounds clamp — out-of-range edits become no-ops on
            // the truncated portion.
            let safeLocation = max(0, min(edit.range.location, preLength))
            let safeLength = max(0, min(edit.range.length, preLength - safeLocation))
            let safeRange = NSRange(location: safeLocation, length: safeLength)
            newText = pre.replacingCharacters(in: safeRange, with: edit.replacement)
            normalisedEdit = TextEdit(range: safeRange, replacement: edit.replacement)
        }

        // Update text + line index atomically (no observer fires between).
        setMarkdownContent(newText)
        // **UX-12 (2026-08-24):** `setMarkdownContent` no longer transforms the
        // text, so `markdownContent` and the incoming edit are already the same
        // content — the read-back and the per-edit emoji conversion that used to
        // reconcile them are gone. `textStorage` and `markdownContent` stay in
        // lockstep because neither side rewrites what it is given.
        let safeText = markdownContent
        let safeReplacement: String
        if normalisedEdit.range.location == NSNotFound {
            safeReplacement = safeText
        } else {
            safeReplacement = normalisedEdit.replacement
        }
        // The applied-highlight cache is keyed on `markdownContent.hashValue`
        // — invalidate it whenever the content changes so the next
        // tab-activation re-runs `SyntaxHighlighter.highlight(...)`.
        appliedHighlightState = nil
        // Keep the per-document NSTextStorage in lockstep with
        // `markdownContent`. Skipping this branch when the storage's
        // string already matches avoids re-mutating storage on
        // text-view-originated edits (the user just typed it; the
        // storage is the source).
        //
        // **Render fix (2026-05-22):** Use `setAttributedString` for
        // full replaces. `replaceCharacters(in: (0, 0), with: ...)`
        // on a fresh `PieceTreeTextStorage` was reaching the layout
        // manager via `edited(.editedCharacters, range: (0, 0),
        // changeInLength: N)`. AppKit's NSLayoutManager interprets
        // a zero-location, zero-length edit range as "nothing
        // visible changed", so glyph generation never fires and the
        // text view paints empty even though the storage has 11 K
        // characters. `setAttributedString` issues a clean full-
        // replace edit notification that AppKit re-lays-out from
        // scratch.
        if textStorage.string != safeText {
            if normalisedEdit.range.location != NSNotFound,
               normalisedEdit.range.location <= textStorage.length,
               normalisedEdit.range.location + normalisedEdit.range.length <= textStorage.length {
                textStorage.beginEditing()
                textStorage.replaceCharacters(
                    in: normalisedEdit.range,
                    with: safeReplacement
                )
                textStorage.endEditing()
            } else {
                // Full-replace — use setAttributedString so the layout
                // manager sees the entire prior length as "changed".
                textStorage.setAttributedString(NSAttributedString(string: safeText))
            }
        }
        let changedRange = lineIndex.apply(edit: normalisedEdit, inText: safeText as NSString)

        NotificationCenter.default.post(
            name: .documentLineIndexDidChange,
            object: self,
            userInfo: [
                "changedLines": changedRange,
                "newLineCount": lineIndex.lineCount,
            ]
        )
        return changedRange
    }

    /// Internal adapter used by `read(from:)` / `updateContent(_:)` and any
    /// other "I have a whole new string" caller. Centralises the funnel
    /// invariant so existing entry points keep working without coupling
    /// the document to AppKit text storage.
    func applyReplaceAll(_ newText: String) {
        apply(.replaceAll(with: newText))
    }

    /// Live-editor incremental edit funnel. Called from
    /// `SourceViewController` and `LargeFileEditorView` on every typing /
    /// IME / undo-redo event. Updates `markdownContent` and `lineIndex`
    /// incrementally without touching `textStorage` (the live editor
    /// already holds the canonical post-edit text in its own backing
    /// store). Schedules the same debounced parse as `updateContent(_:)`.
    ///
    /// Per-edit cost: O(|replacement| memmove + |affected lines|),
    /// independent of document length. See
    /// `docs/design/source-editing-performance.md`.
    @discardableResult
    func applyIncrementalEdit(_ edit: TextEdit) -> Range<Int> {
        applyIncrementalEdit(edit, backingAlreadyMutated: false)
    }

    /// Editor-originated incremental edit funnel. **Performance fix
    /// (2026-05-21):** When the `LargeFileEditor` adopts the
    /// document's `_backingStorage` as its in-place edit mirror
    /// (via `setContent(_:sharedBacking:document:)`), every
    /// keystroke mutates the backing through EditorTextView's
    /// `willChangeTextIn` hook BEFORE this method runs. Calling
    /// `applyIncrementalEdit(edit)` would then double-apply the
    /// edit (insert the typed character twice) — the second
    /// mutation visibly corrupts the document and trips the
    /// `apply(_:)` integrity invariants.
    ///
    /// Pass `backingAlreadyMutated: true` from the editor's
    /// delegate to skip the backing mutation and run only the
    /// metadata steps (line index, dirty flag, notifications).
    @discardableResult
    func applyIncrementalEdit(_ edit: TextEdit, backingAlreadyMutated: Bool) -> Range<Int> {
        // Time the funnel itself — per-keystroke cost on huge files.
        let editStart = CFAbsoluteTimeGetCurrent()
        defer {
            let dur = (CFAbsoluteTimeGetCurrent() - editStart) * 1000
            PerfLogger.action("apply_incremental_edit", [
                "loc": String(edit.range.location),
                "del_len": String(edit.range.length),
                "ins_len": String((edit.replacement as NSString).length),
                "doc_size": String(_backingStorage.length),
                "duration_ms": String(format: "%.2f", dur),
            ])
        }
        // ReplaceAll fast-path — caller signalled "I have a whole new string".
        if edit.range.location == NSNotFound {
            applyReplaceAll(edit.replacement)
            scheduleRenderRefreshAfterEdit()
            // applyReplaceAll already posts documentLineIndexDidChange via apply(_:).
            return 0..<lineIndex.lineCount
        }

        // The pre-edit length depends on whether the backing was
        // already mutated. If yes, the current backing length is
        // post-edit; recover pre-edit length from the edit delta.
        let backingLen = _backingStorage.length
        let delta = (edit.replacement as NSString).length - edit.range.length
        let preLength = backingAlreadyMutated ? backingLen - delta : backingLen

        // Defensive bounds clamp against the pre-edit length.
        let safeLocation = max(0, min(edit.range.location, preLength))
        let safeLength = max(0, min(edit.range.length, preLength - safeLocation))
        let safeRange = NSRange(location: safeLocation, length: safeLength)

        if !backingAlreadyMutated {
            // **Performance fix (2026-05-21):** Mutate the persistent
            // `_backingStorage` in place instead of allocating a fresh
            // `NSMutableString(string: markdownContent)` (a full
            // document-size UTF-16 copy + 30 MB memcpy per keystroke
            // for a 15 MB document).
            _backingStorage.replaceCharacters(in: safeRange, with: edit.replacement)
        }
        _markdownContentCache = nil
        appliedHighlightState = nil

        let normalised = TextEdit(range: safeRange, replacement: edit.replacement)
        // Pass the backing directly (it IS an NSString) so lineIndex
        // does not bridge through Swift `String`.
        let changedLines = lineIndex.apply(edit: normalised, inText: _backingStorage)

        // Do NOT mutate textStorage — the live editor already mutated its own
        // storage; this method runs *because* it did. Mutating textStorage here
        // would either be a no-op (NSTextView path: shared storage) or a
        // duplicate full-document write (EditorTextView path: separate storages).

        updateChangeCount(.changeDone)

        NotificationCenter.default.post(
            name: .documentLineIndexDidChange,
            object: self,
            userInfo: [
                "changedLines": changedLines,
                "newLineCount": lineIndex.lineCount,
            ]
        )

        scheduleRenderRefreshAfterEdit()

        return changedLines
    }

    /// Tell downstream observers that an edit landed.
    ///
    /// Markdown re-parses (debounced), and the parse completion is what posts
    /// `.documentContentDidChange`; every other kind has nothing to parse and
    /// posts immediately. Both `applyIncrementalEdit` exits carried a verbatim
    /// copy of this branch — collapsed 2026-08-24 (§7 in-file cleanup, no
    /// behaviour change) so the two edit paths cannot drift apart in how they
    /// notify, which is the kind of asymmetry that makes a preview stop
    /// updating on one path only.
    private func scheduleRenderRefreshAfterEdit() {
        if documentKind.isMarkdown {
            parseContentDebounced()
        } else {
            NotificationCenter.default.post(
                name: .documentContentDidChange,
                object: self,
                userInfo: ["content": markdownContent]
            )
        }
    }
}

// MARK: - NSFilePresenter (External Change Detection)

/// NSDocument already conforms to NSFilePresenter. This extension
/// provides the actual implementation of the presenter callbacks
/// to detect external file changes on disk.
extension MarkdownDocument {
    
    /// Override to return our file URL as the presented item.
    override var presentedItemURL: URL? {
        return fileURL
    }
    
    /// Override to return a dedicated serial queue for presenter callbacks.
    override var presentedItemOperationQueue: OperationQueue {
        return filePresenterOperationQueue
    }
    
    // MARK: - File Presenter Callbacks
    
    /// Called by the file coordination system when another process
    /// modifies the presented file on disk.
    override func presentedItemDidChange() {
        // Ignore changes triggered by our own save operations.
        guard !isPerformingInternalSave else { return }
        
        guard let url = fileURL else { return }
        
        // Read the current modification date from disk.
        let currentModDate: Date?
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            currentModDate = attrs[.modificationDate] as? Date
        } catch {
            // File may have been deleted — handled by
            // accommodatePresentedItemDeletion.
            return
        }
        
        // Compare against our last known modification date.
        // If they match, this is a spurious notification (common on APFS).
        if let known = lastKnownModificationDate,
           let current = currentModDate,
           known == current {
            return
        }
        
        // Dispatch resolution to the main thread.
        DispatchQueue.main.async { [weak self] in
            self?.handleExternalFileChange()
        }
    }
    
    /// Called when the file is moved or renamed on disk.
    override func presentedItemDidMove(to newURL: URL) {
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            // Update our file URL to track the new location. The
            // `fileURL` didSet observer (lines 302-318) calls
            // `unregisterAsFilePresenter()` then `registerAsFilePresenter()`
            // for us, so no manual re-registration is needed here.
            // (The previous direct `removeFilePresenter`/`addFilePresenter`
            // pair raced the didSet observer and produced a double
            // unregister — see crash fix 2026-05-21.)
            self.fileURL = newURL
        }
    }
    
    /// Called when the file is about to be deleted. We must call the
    /// completion handler to allow the deletion to proceed.
    override func accommodatePresentedItemDeletion(completionHandler: @escaping @Sendable ((any Error)?) -> Void) {
        // Allow the deletion to proceed immediately.
        completionHandler(nil)
        
        // Then notify the user on the main thread.
        DispatchQueue.main.async { [weak self] in
            self?.handleExternalFileDeletion()
        }
    }
    
    // MARK: - Registration Lifecycle
    
    /// Registers this document as a file presenter. Called after
    /// successful file read and after Save As changes the URL.
    func registerAsFilePresenter() {
        guard fileURL != nil else { return }
        // Store the modification date at registration time.
        if let url = fileURL {
            let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
            lastKnownModificationDate = attrs?[.modificationDate] as? Date
        }
        NSFileCoordinator.addFilePresenter(self)
        hasUnregisteredFilePresenter = false
    }
    
    /// Unregisters this document as a file presenter. Idempotent —
    /// safe to call from `close()`, `deinit`, the `fileURL` didSet
    /// observer, and `presentedItemDidMove`. Always invoked on the
    /// main queue (the only queue our presenter callbacks now run on),
    /// so `removeFilePresenter` never `dispatch_sync`s onto a foreign
    /// queue.
    func unregisterAsFilePresenter() {
        guard !hasUnregisteredFilePresenter else { return }
        hasUnregisteredFilePresenter = true
        NSFileCoordinator.removeFilePresenter(self)
    }
}
