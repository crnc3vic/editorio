//
//  FindTarget.swift
//  Editorio
//
//  Find-bar abstraction: lets the find logic in
//  `ContentContainerViewController` operate on either a classic
//  `NSTextView` (TextKit 1) or an `EditorTextView` (TextKit 2) without
//  caring which is currently the visible editor.
//
//  --------------------------------------------------------------------
//  Why this exists
//  --------------------------------------------------------------------
//  Before this file, `ContentContainerViewController.activeTextView()`
//  always returned the legacy `NSTextView`. But on files larger than
//  `SourceViewController.largeFileHighlightThreshold` (>100 K chars)
//  the visible editor is `LargeFileEditorView.editorView` — an
//  `EditorTextView` — and the legacy `NSTextView` is empty / hidden. The
//  same is true in preview when `PreviewViewController` switches to
//  its `EditorTextView`-based preview above 100 K chars.
//
//  Result: opening ⌘F on the canonical >100 K-char fixture appeared
//  to do nothing — the bar opened, the user typed, and zero matches
//  were ever reported, because `applyFindQuery(_:options:)` was
//  searching the empty NSTextView. Reported by the user as
//  *"Search element pops up but search is not working"*.
//
//  --------------------------------------------------------------------
//  Why a protocol, not direct branching
//  --------------------------------------------------------------------
//  Direct branching at every find-bar callsite would have grown five
//  if/else ladders (selection read, content read, reveal, highlight
//  set, highlight clear) — each easy to forget when a new code path
//  appears (e.g. a future memory-mapped reader). A protocol with two
//  adapters keeps the find logic single-flow and turns the question
//  "is this NSTextView or EditorTextView?" into a single decision in
//  `activeFindTarget()`.
//
//  --------------------------------------------------------------------
//  EditorTextView highlighting strategy
//  --------------------------------------------------------------------
//  TextKit 2 has no `NSLayoutManager.addTemporaryAttribute(...)`. The
//  proper analog on `EditorTextView` is `addRenderingAttributes(_:range:)`
//  / `removeRenderingAttribute(_:range:)`. Rendering attributes are
//  display-only (colors / underlines), are not persisted into the
//  content storage, and therefore do NOT collide with the syntax
//  highlighting that `LargeFileEditorView.performViewportHighlight`
//  writes via `addAttributes(_:range:)`. We use `.backgroundColor`
//  exactly like the NSTextView side, so clearing is a single
//  `removeRenderingAttribute(.backgroundColor, range: full)`.
//
//  --------------------------------------------------------------------
//  References
//  --------------------------------------------------------------------
//  • `LargeFileEditorView` uses the same NSTextRange → NSRange offset
//    conversion.
//

import Cocoa

/// Anything the find bar can drive. Adapters hide whether the
/// underlying editor is `NSTextView` or `EditorTextView`.
protocol FindTarget: AnyObject {
    /// Searchable plain text. For `NSTextView` this is `string`; for
    /// `EditorTextView` we read the editor's plain-text mirror — never the
    /// content-storage's attributed string (which is O(N) materialise on
    /// large files; see `LargeFileEditorView.text` doc-comment).
    var content: String { get }

    /// An immutable snapshot of `content`, safe to scan on a background queue.
    ///
    /// **D-043.** Do NOT substitute `content as NSString` here. Bridging
    /// `NSTextStorage.string` to Swift `String` and back yields the *same live*
    /// `NSBigMutableString` the editor mutates on every keystroke, so scanning
    /// it off-main is a data race; forcing real native storage
    /// (`makeContiguousUTF8()`) costs ~180 ms at 7.5 M chars on the main
    /// thread, which defeats the purpose. `NSString.copy()` measured 0.0 ms at
    /// the same size and stayed byte-identical after the source storage was
    /// completely replaced — it is both free and genuinely independent.
    var contentSnapshot: NSString { get }

    /// Caret/selection in document character coordinates.
    var selectedRange: NSRange { get set }

    /// The view to give first-responder focus when find closes.
    var responder: NSResponder { get }

    /// Whether this target is editable. `false` for the read-only
    /// preview text view; replace operations must be skipped there.
    var isEditable: Bool { get }

    /// Make the given character range visible. Implementations route
    /// through the editor's idiomatic scroll-to call (NSTextView's
    /// `scrollRangeToVisible(_:)` or EditorTextView's overload of the same
    /// name).
    func reveal(_ range: NSRange)

    /// The character range currently on screen, in the same coordinate space
    /// as `selectedRange` and the ranges handed to `applyMatchHighlights`.
    ///
    /// Added for D-043: `FindHighlightBudget` needs an anchor so painting can
    /// be bounded to what the user can actually see. A zero-length range is a
    /// legitimate answer — TextKit 2 has no viewport before its first layout
    /// pass, and headless tests never lay out at all — so callers must treat
    /// it as "centre the band on location", never as "paint nothing".
    var visibleRange: NSRange { get }

    /// Paint background highlights at every match range. Display-only —
    /// must not modify content storage attributes that syntax
    /// highlighting depends on.
    ///
    /// **D-043:** `previouslyPainted` is the exact set this method applied on
    /// the last pass, and it must be cleared *instead of* clearing the whole
    /// document. The document-wide clear was 78 % of the main thread at 15 MB
    /// (`NSMutableRLEArray` → `memmove`, report §5) because its cost scaled
    /// with the PREVIOUS keystroke's match count — 300,637 runs to collapse.
    /// Adapters are constructed fresh on every `activeFindTarget()` call, so
    /// they cannot remember the set themselves; the caller owns it.
    ///
    /// - Returns: the ranges actually painted, **in whatever coordinate space
    ///   this adapter clears in**. The caller must store the return value
    ///   verbatim and hand it back as `previouslyPainted` — it must not
    ///   assume the result equals `ranges`. `MemoryMappedFindTarget` paints a
    ///   window-translated subset, so returning the input would make the next
    ///   clear address the wrong text.
    @discardableResult
    func applyMatchHighlights(_ ranges: [NSRange],
                              color: NSColor,
                              previouslyPainted: [NSRange]) -> [NSRange]

    /// Remove highlights previously applied via `applyMatchHighlights`.
    /// Idempotent.
    ///
    /// `painted` is the set returned by the last `applyMatchHighlights`; when
    /// it is empty the adapter falls back to a document-wide clear, which is
    /// correct-but-slow and exists for the teardown paths (find bar closing,
    /// target swap) where the caller may have lost track of what was painted.
    /// Per-keystroke callers always pass the real set.
    func clearMatchHighlights(painted: [NSRange])

    /// Replace the text inside `range` with `replacement`. Returns `true`
    /// when the replacement was committed (only happens for editable
    /// targets). Implementations route through the standard editor
    /// "should change text → mutate → did change text" pipeline so
    /// undo / dirty-state / typing attributes all update normally.
    @discardableResult
    func replaceText(in range: NSRange, with replacement: String) -> Bool
}

// MARK: - NSTextView adapter

/// Adapter for the legacy TextKit 1 path used by small/medium documents
/// (source and preview). Delegates to `NSTextView.string`,
/// `selectedRange()`, `scrollRangeToVisible(_:)`, and
/// `NSLayoutManager.addTemporaryAttribute(...)`.
final class NSTextViewFindTarget: FindTarget {
    private let textView: NSTextView
    init(_ textView: NSTextView) { self.textView = textView }

    var content: String { textView.string }

    /// `copy()` on the text storage's string. Cheap (copy-on-write) and
    /// genuinely detached — see the protocol doc for the measurements.
    var contentSnapshot: NSString {
        ((textView.string as NSString).copy() as? NSString) ?? (textView.string as NSString)
    }

    var selectedRange: NSRange {
        get { textView.selectedRange() }
        set { textView.setSelectedRange(newValue) }
    }

    var responder: NSResponder { textView }

    var isEditable: Bool { textView.isEditable }

    func reveal(_ range: NSRange) {
        textView.scrollRangeToVisible(range)
    }

    /// TextKit 1 viewport: glyphs in the visible rect → character range.
    /// Falls back to the caret when there is no layout manager / container or
    /// the view has no frame yet (both happen in headless tests), which still
    /// gives the highlight budget a sensible place to centre its band.
    var visibleRange: NSRange {
        guard let lm = textView.layoutManager,
              let container = textView.textContainer else {
            return textView.selectedRange()
        }
        let visible = textView.visibleRect
        guard !visible.isEmpty else { return textView.selectedRange() }
        let glyphRange = lm.glyphRange(forBoundingRect: visible, in: container)
        return lm.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
    }

    @discardableResult
    func applyMatchHighlights(_ ranges: [NSRange],
                              color: NSColor,
                              previouslyPainted: [NSRange]) -> [NSRange] {
        guard let lm = textView.layoutManager else { return [] }
        let length = (textView.string as NSString).length
        // Clear only what we painted last time (D-043). The small-file path is
        // not where the pathology was measured, but the same reasoning holds
        // and keeping both adapters on one contract prevents the fast path
        // from silently diverging from the slow one.
        clearPainted(previouslyPainted, layoutManager: lm, documentLength: length)
        var painted: [NSRange] = []
        painted.reserveCapacity(ranges.count)
        for r in ranges where NSMaxRange(r) <= length {
            lm.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: r)
            painted.append(r)
        }
        return painted
    }

    func clearMatchHighlights(painted: [NSRange]) {
        guard let lm = textView.layoutManager else { return }
        let length = (textView.string as NSString).length
        clearPainted(painted, layoutManager: lm, documentLength: length)
    }

    /// Removes the background attribute from `painted`, or from the whole
    /// document when `painted` is empty (teardown fallback — see the protocol
    /// doc for why both cases exist).
    private func clearPainted(_ painted: [NSRange],
                              layoutManager lm: NSLayoutManager,
                              documentLength length: Int) {
        guard length > 0 else { return }
        guard !painted.isEmpty else {
            lm.removeTemporaryAttribute(.backgroundColor,
                                        forCharacterRange: NSRange(location: 0, length: length))
            return
        }
        for r in painted where NSMaxRange(r) <= length {
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: r)
        }
    }

    @discardableResult
    func replaceText(in range: NSRange, with replacement: String) -> Bool {
        guard textView.isEditable else { return false }
        guard textView.shouldChangeText(in: range, replacementString: replacement) else { return false }
        textView.textStorage?.replaceCharacters(in: range, with: replacement)
        textView.didChangeText()
        return true
    }
}

// MARK: - EditorTextView adapter

/// Adapter for the TextKit 2 path used by large documents (>100 K chars
/// in source via `LargeFileEditorView`, and >100 K chars in preview via
/// `PreviewViewController.largePreviewTextView`).
///
/// The hooks map onto `EditorTextView` (an `NSTextView` in TextKit 2 mode):
///
///   • `content` — the stored string. `contentSnapshot` copies it, which
///     detaches it from further edits without materialising a new buffer.
///
///   • `selectedRange` — `selectedRange()` / `setSelectedRange(_:)`, in
///     NSRange space.
///
///   • `reveal(_:)` — `scrollRangeToVisible(_:)`, which lays out the
///     range's paragraph if needed and scrolls the enclosing scroll view to it.
///
///   • `applyMatchHighlights` — `addRenderingAttributes(_:range:)`, not
///     `addAttributes`. Rendering attributes are TextKit 2's display-only
///     equivalent of TextKit 1 temporary attributes; they do not enter the
///     content storage, so syntax colouring cannot overwrite them and they
///     vanish cleanly on `removeRenderingAttribute`.
///
///   • `clearMatchHighlights` — `removeRenderingAttribute` over exactly the
///     ranges painted last time (D-043).
final class EditorTextViewFindTarget: FindTarget {
    private let textView: EditorTextView

    init(_ textView: EditorTextView) { self.textView = textView }

    var content: String {
        textView.text ?? ""
    }

    /// Snapshot for the background scan: `copy()` detaches the live
    /// storage string from further edits (D-043: measured 0.0 ms at 7.5 M
    /// chars, byte-identical after the storage was replaced).
    var contentSnapshot: NSString {
        let ns: NSString = textView.textStorage?.string as NSString? ?? ""
        return (ns.copy() as? NSString) ?? ns
    }

    var selectedRange: NSRange {
        get { textView.selectedRange() }
        set { textView.setSelectedRange(newValue) }
    }

    var responder: NSResponder { textView }

    var isEditable: Bool { textView.isEditable }

    func reveal(_ range: NSRange) {
        textView.revealCharacterRange(range)
    }

    /// TextKit 2 viewport, using the same `textViewportLayoutController` →
    /// `NSTextRange` → `NSRange` conversion `LargeFileEditorView`
    /// `performViewportHighlight` already relies on (that method is the
    /// offset-conversion precedent in this codebase).
    ///
    /// `viewportRange` is nil until the first layout pass completes — the
    /// normal state immediately after `setContent`, and permanent in headless
    /// tests. Falling back to the caret keeps the highlight budget anchored on
    /// something real rather than collapsing to the top of the file.
    var visibleRange: NSRange {
        let layoutManager = textView.textKit2LayoutManager
        guard let viewportRange = layoutManager.textViewportLayoutController.viewportRange,
              let contentManager = layoutManager.textContentManager else {
            return textView.selectedRange()
        }
        let location = contentManager.offset(from: contentManager.documentRange.location,
                                            to: viewportRange.location)
        let length = contentManager.offset(from: viewportRange.location,
                                           to: viewportRange.endLocation)
        guard location >= 0, length >= 0 else { return textView.selectedRange() }
        return NSRange(location: location, length: length)
    }

    @discardableResult
    func applyMatchHighlights(_ ranges: [NSRange],
                              color: NSColor,
                              previouslyPainted: [NSRange]) -> [NSRange] {
        let length = textView.textLength
        // **D-043, the dominant cost.** This used to be one
        // `removeRenderingAttribute` over the whole document, which forced
        // `NSTextLayoutManager` to collapse a run array the previous keystroke
        // had fragmented into up to 300,637 runs — 78 % of main-thread time at
        // 15 MB, 29.5 s on a single keystroke (report §5). Clearing only the
        // ranges we actually painted makes the cost proportional to what is on
        // screen instead of to the previous query's match count.
        clearPainted(previouslyPainted, documentLength: length)
        var painted: [NSRange] = []
        painted.reserveCapacity(ranges.count)
        for r in ranges where NSMaxRange(r) <= length {
            textView.addRenderingAttributes([.backgroundColor: color], range: r)
            painted.append(r)
        }
        return painted
    }

    func clearMatchHighlights(painted: [NSRange]) {
        let length = textView.textLength
        clearPainted(painted, documentLength: length)
    }

    private func clearPainted(_ painted: [NSRange], documentLength length: Int) {
        guard length > 0 else { return }
        guard !painted.isEmpty else {
            // Teardown fallback only. Never reached from the typing path,
            // which always knows its painted set.
            textView.removeRenderingAttribute(.backgroundColor,
                                              range: NSRange(location: 0, length: length))
            return
        }
        for r in painted where NSMaxRange(r) <= length {
            textView.removeRenderingAttribute(.backgroundColor, range: r)
        }
    }

    @discardableResult
    func replaceText(in range: NSRange, with replacement: String) -> Bool {
        guard textView.isEditable else { return false }
        // `insertText(_:replacementRange:)` routes through the editor's
        // full text-edit pipeline (undo,
        // dirty-state, mirror updates, syntax highlighter notifications).
        // Selecting the range first guarantees the replacement is
        // anchored exactly where the find match was.
        textView.setSelectedRange(range)
        textView.insertText(replacement, replacementRange: range)
        return true
    }
}
