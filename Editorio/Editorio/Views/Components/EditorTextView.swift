//
//  EditorTextView.swift
//  Editorio
//
//  Editorio's own TextKit 2 text view for documents above 100 K characters:
//  the large-file source editor and the large-file preview.
//
//  Built on `NSTextView` in TextKit 2 mode (an `NSTextLayoutManager` +
//  `NSTextContentStorage` stack passed in at init), so input methods, key
//  bindings, undo, the pasteboard and accessibility are AppKit's own. What
//  Editorio adds on top lives here and in the `+Geometry`, `+Content`
//  extensions and `EditorLineNumberRuler`:
//
//  * a per-edit hook in pre-edit coordinates (`editDelegate`), fed from the
//    text storage so typing, paste, undo/redo and find-replace all reach it;
//  * a post-viewport-layout hook (`addViewportLayoutObserver`) for
//    `StableScrollGeometry`;
//  * the stable document height override and the ⌘↓ / End placement;
//  * line numbers and current-line highlighting;
//  * rendering-attribute (find highlight) helpers in `NSRange` coordinates.
//
//  TextKit 1 must never be engaged on this view: touching `layoutManager`
//  makes AppKit swap the whole document to TextKit 1, which lays out the
//  full text (seconds on a 15 MB file). Use `textKit2LayoutManager`. A DEBUG
//  build reports any such switch (`NSTextView.willSwitchToNSLayoutManagerNotification`).
//

import AppKit

/// Pre-edit notification for every character change.
@MainActor
protocol EditorTextViewEditDelegate: AnyObject {
    /// `range` is in PRE-edit coordinates; `replacement` is the new text that
    /// took its place. Fires for typing, paste, IME commit, undo/redo and
    /// programmatic `insertText` — not for content loads (`replaceAllContent`).
    func editorTextView(_ textView: EditorTextView, didReplaceCharactersIn range: NSRange, with replacement: String)
}

final class EditorTextView: NSTextView, NSTextStorageDelegate {

    // MARK: - Factory

    /// A TextKit 2 editor inside a vertically scrolling, wrapping scroll view.
    override class func scrollableTextView() -> NSScrollView {
        let layoutManager = NSTextLayoutManager()
        let content = NSTextContentStorage()
        content.addTextLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        container.lineFragmentPadding = 0
        layoutManager.textContainer = container

        let textView = EditorTextView(frame: NSRect(x: 0, y: 0, width: 400, height: 400), textContainer: container)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.isRichText = false
        textView.importsGraphics = false
        textView.usesFindBar = false
        textView.usesRuler = false  // line numbers are the scroll view's ruler, not the paragraph ruler
        textView.isIncrementalSearchingEnabled = false
        textView.allowsUndo = true
        textView.drawsBackground = true
        textView.defaultParagraphStyle = plainParagraphStyle
        textView.textStorage?.delegate = textView
        textView.observeTextKit1Fallback()

        let scrollView = NSScrollView(frame: textView.frame)
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.documentView = textView
        return scrollView
    }

    // MARK: - Hooks

    weak var editDelegate: EditorTextViewEditDelegate?

    /// Stable document height (`StableScrollGeometry`) that replaces TextKit
    /// 2's swinging estimate; nil keeps TextKit's own sizing.
    var stableHeight: (() -> CGFloat?)?
    /// Fired when the width changes — the wrap model must be rebuilt.
    var onWidthChange: (() -> Void)?
    /// The geometry that owns this view's scrolling, if any. Owned here: the
    /// geometry holds the view weakly.
    var stableGeometry: StableScrollGeometry?

    var viewportObservers: [() -> Void] = []
    /// AppKit lays the text out now: a move of the clip is its own, not the reader's.
    private(set) var isLayingOut = false
    private var isNotifyingViewport = false
    private var viewportNotifyQueued = false
    /// True while `replaceAllContent` swaps the text: the line index is
    /// rebuilt once afterwards instead of being spliced twice.
    var isReloadingContent = false

    // MARK: - TextKit 2 accessors

    /// The TextKit 2 layout manager. Present for the view's whole life
    /// (the view is only ever built through `scrollableTextView()`).
    var textKit2LayoutManager: NSTextLayoutManager { textLayoutManager! }

    /// The content manager behind `textKit2LayoutManager`.
    var textContentManager: NSTextContentManager { textLayoutManager!.textContentManager! }

    /// The current selection (first range) — settable.
    var textSelection: NSRange {
        get { selectedRange() }
        set { setSelectedRange(newValue) }
    }

    /// The whole text. Setting it loads new content (no undo).
    var text: String? {
        get { textStorage?.string }
        set { setPlainContent(newValue ?? "") }
    }

    /// The stored attributed text (the live storage — copy before keeping it).
    var attributedText: NSAttributedString? { textStorage }

    /// UTF-16 length of the text, without materialising it.
    var textLength: Int { textStorage?.length ?? 0 }

    // MARK: - Appearance

    /// Highlight the caret's line (source editor only).
    var highlightSelectedLine = false {
        didSet { needsDisplay = true }
    }
    var selectedLineHighlightColor = NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35)

    /// Line-number gutter, shown as the scroll view's vertical ruler.
    var showsLineNumbers: Bool = false {
        didSet { updateLineNumberRuler() }
    }
    private(set) var lineNumberRuler: EditorLineNumberRuler?
    /// ⌘↑ / ⌘↓ when the text is a window of a larger file: true = the owner
    /// moves to that end of the file (`end`: true for the last line).
    var fileEdgeHandler: ((_ end: Bool) -> Bool)?
    /// Line starts of the current text — kept only while line numbers show.
    /// Built off the main thread (one O(n) pass); nil until it is ready.
    private(set) var lineStarts: EditorLineStarts?
    private var lineStartsGeneration: UInt64 = 0

    private func updateLineNumberRuler() {
        guard let scrollView = enclosingScrollView else { return }
        if showsLineNumbers {
            if lineStarts == nil { rebuildLineStarts() }
            let ruler = lineNumberRuler ?? EditorLineNumberRuler(textView: self)
            lineNumberRuler = ruler
            scrollView.verticalRulerView = ruler
            scrollView.hasVerticalRuler = true
            scrollView.rulersVisible = true
            ruler.updateThickness()
        } else {
            scrollView.rulersVisible = false
            lineNumberRuler = nil
            lineStarts = nil
            lineStartsGeneration &+= 1
        }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if showsLineNumbers, lineNumberRuler == nil { updateLineNumberRuler() }
    }

    #if compiler(>=6.4)
    // The macOS 27 SDK declares NSTextView's own viewport-delegate methods
    // (NS_REQUIRES_SUPER): the sanctioned hook after each viewport pass.
    // The method itself is older than its public declaration, so earlier
    // systems reach this override too and get NSTextView's implementation
    // through the runtime.
    override func textViewportLayoutControllerDidLayout(_ controller: NSTextViewportLayoutController) {
        let outer = isLayingOut
        isLayingOut = true
        defer { isLayingOut = outer }
        if #available(macOS 27.0, *) {
            super.textViewportLayoutControllerDidLayout(controller)
        } else {
            Self.callInheritedDidLayout(on: self, controller)
        }
        notifyViewportObservers()
    }

    private static func callInheritedDidLayout(on view: NSTextView,
                                               _ controller: NSTextViewportLayoutController) {
        let selector = #selector(NSTextViewportLayoutControllerDelegate.textViewportLayoutControllerDidLayout(_:))
        guard NSTextView.instancesRespond(to: selector),
              let imp = class_getMethodImplementation(NSTextView.self, selector) else { return }
        typealias DidLayout = @convention(c) (AnyObject, Selector, NSTextViewportLayoutController) -> Void
        unsafeBitCast(imp, to: DidLayout.self)(view, selector, controller)
    }
    #endif

    // Older SDKs: NSTextView runs its viewport layout from `layout()`, so the
    // observers run right after it.
    override func layout() {
        isLayingOut = true
        super.layout()
        isLayingOut = false
        // A text that is not the reader's is put right here, before it is drawn.
        if let clip = enclosingScrollView?.contentView.bounds, stableGeometry?.hasLeftTheReader(clip: clip) == true { runViewportObservers() }
        #if !compiler(>=6.4)
        notifyViewportObservers()
        #endif
    }

    /// Ask for another viewport pass after an observer relocated or shifted
    /// the viewport.
    func requestViewportLayout() {
        needsLayout = true
        guard isNotifyingViewport else { return }
        textKit2LayoutManager.textViewportLayoutController.layoutViewport()
        needsDisplay = true
    }

    /// Observers run after the pass has fully returned, on the next
    /// main-queue turn (still before the frame is drawn), and coalesced:
    /// NSTextView finishes its pass from its own state after the delegate
    /// call, so a viewport relocated from inside the pass was put back.
    private func notifyViewportObservers() {
        lineNumberRuler?.needsDisplay = true
        guard !viewportNotifyQueued else { return }
        viewportNotifyQueued = true
        DispatchQueue.main.async { [weak self] in
            self?.viewportNotifyQueued = false
            self?.runViewportObservers()
        }
    }

    private func runViewportObservers() {
        guard !isNotifyingViewport else { return }
        isNotifyingViewport = true
        defer { isNotifyingViewport = false }
        viewportDidLayout()
    }

    // MARK: - Editing hook (pre-edit coordinates)

    nonisolated func textStorage(_ textStorage: NSTextStorage,
                                 didProcessEditing editedMask: NSTextStorageEditActions,
                                 range editedRange: NSRange,
                                 changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated {
            // A content load is not an edit: derived indexes are rebuilt
            // once afterwards (`contentDidReload`) and no hook fires.
            guard !isReloadingContent else { return }
            let preEdit = NSRange(location: editedRange.location, length: max(0, editedRange.length - delta))
            let replacement = (textStorage.string as NSString).substring(with: editedRange)
            if lineStarts != nil {
                lineStarts?.replace(preEdit, replacementLength: editedRange.length, in: textStorage.string as NSString)
                lineNumberRuler?.textDidChange()
            } else if showsLineNumbers {
                rebuildLineStarts()  // a build was running against older text
            }
            editDelegate?.editorTextView(self, didReplaceCharactersIn: preEdit, with: replacement)
        }
    }

    /// Text was replaced wholesale (content load): rebuild derived indexes.
    func contentDidReload() {
        if showsLineNumbers { rebuildLineStarts() }
        lineNumberRuler?.textDidChange()
    }

    /// Rebuild the line index from an immutable snapshot on a background
    /// queue; a build overtaken by an edit or another load is discarded.
    private func rebuildLineStarts() {
        lineStarts = nil
        lineStartsGeneration &+= 1
        let generation = lineStartsGeneration
        let snapshot = (textStorage?.string as NSString?)?.copy() as? NSString ?? ""
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let built = EditorLineStarts(snapshot)
            DispatchQueue.main.async {
                guard let self, self.lineStartsGeneration == generation else { return }
                self.lineStarts = built
                self.lineNumberRuler?.textDidChange()
            }
        }
    }

    // MARK: - Selection

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        let before = highlightSelectedLine ? currentLineRect() : nil
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
        guard highlightSelectedLine else { return }
        if let before { setNeedsDisplay(before) }
        if let after = currentLineRect() { setNeedsDisplay(after) }
        lineNumberRuler?.needsDisplay = true
    }

    /// The caret's visual line across the full width, or nil for a range
    /// selection / no layout yet.
    func currentLineRect() -> NSRect? {
        let selection = selectedRange()
        guard selection.length == 0, selection.location != NSNotFound,
              let frame = segmentFrame(at: selection.location) else { return nil }
        return NSRect(x: 0, y: frame.minY, width: bounds.width, height: max(frame.height, 1))
    }

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        guard highlightSelectedLine, let line = currentLineRect(), line.intersects(rect) else { return }
        selectedLineHighlightColor.setFill()
        line.intersection(rect).fill()
    }

    // MARK: - TextKit 1 guard

    private func observeTextKit1Fallback() {
        #if DEBUG
        NotificationCenter.default.addObserver(forName: NSTextView.willSwitchToNSLayoutManagerNotification,
                                               object: self, queue: nil) { _ in
            NSLog("EditorTextView: switched to TextKit 1 — something touched layoutManager on the large-file view")
        }
        #endif
    }
}
