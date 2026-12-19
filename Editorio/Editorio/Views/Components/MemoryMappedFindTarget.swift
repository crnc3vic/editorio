//
//  MemoryMappedFindTarget.swift
//  Editorio
//
//  Created on 2026-08-24 for UX-01 / D-B.
//
//  --------------------------------------------------------------------
//  Why this exists
//  --------------------------------------------------------------------
//  Files above `MarkdownDocument.largeFileThreshold` (50 MB) open in the
//  memory-mapped windowed tier: only ~50 000 lines are resident in the
//  EditorTextView at a time and the window slides as the user scrolls. The
//  find bar, however, read its haystack from the editor via
//  `EditorTextViewFindTarget.content` — i.e. from that resident window.
//
//  The consequence, measured on a 60,657,568-char fixture whose resident
//  buffer was 5,982,345 chars (9.9 %): searching `screwdriver`, which
//  occurs 64 times in the file, reported **"1 of 6"**, and a sentinel on
//  the last line was simply unfindable (2/2). The count was not merely
//  incomplete, it was *confidently wrong* — the worst failure mode for a
//  search box. Control: the same sentinel in the 15 MB tier (complete
//  buffer) was found immediately, so find itself was correct everywhere
//  else and the defect was purely "which string do we search".
//
//  --------------------------------------------------------------------
//  What this adapter changes
//  --------------------------------------------------------------------
//  `MarkdownDocument.markdownContent` already holds the WHOLE file for
//  memory-mapped documents — `readFromURL` loads it for the async preview
//  parser, and the save path relies on it. So the haystack is available at
//  zero extra I/O; nothing needs to be re-read or re-decoded.
//
//  This adapter therefore:
//    • serves `content` from the document (TRUE match counts), and
//    • translates whole-file offsets to the resident window for every
//      operation the editor performs — selection, reveal, highlights —
//      sliding the window when the target lies outside it.
//
//  --------------------------------------------------------------------
//  Coordinate spaces (the whole difficulty of this file)
//  --------------------------------------------------------------------
//  Three spaces are in play and conflating them is how off-by-megabyte
//  bugs happen:
//
//    DOC   UTF-16 offsets into `document.markdownContent` — what find
//          returns and what the bar's counter is about.
//    VIEW  UTF-16 offsets into the resident EditorTextView window — what
//          EditorTextView's selection/reveal APIs accept.
//    BYTE  byte offsets into the mapped file — the only space
//          `MemoryMappedTextFile.lineOffsets` speaks.
//
//  DOC → VIEW is `docOffset - windowStartInDoc`, valid only while the
//  offset is inside the window. DOC → BYTE needs the UTF-8 byte length of
//  the document prefix, which is why `windowStartInDoc` is computed from
//  the window's byte offset rather than assumed.
//
//  --------------------------------------------------------------------
//  Achieved level (per the brief's tiering)
//  --------------------------------------------------------------------
//  TRUE counts + in-window navigation + window-jump-to-region. A match
//  outside the resident window slides the window onto it and then selects
//  it; landing is approximate only in that the window is centred on the
//  match's line rather than scrolled to a pixel-exact position.
//

import Cocoa

/// Find adapter for the memory-mapped tier: searches the whole file while
/// driving an editor that only holds a window of it.
final class MemoryMappedFindTarget: FindTarget {

    private let inner: EditorTextViewFindTarget
    private let textView: EditorTextView
    private let document: MarkdownDocument
    private weak var source: SourceViewController?

    init(textView: EditorTextView,
         document: MarkdownDocument,
         source: SourceViewController) {
        self.textView = textView
        self.inner = EditorTextViewFindTarget(textView)
        self.document = document
        self.source = source
    }

    // MARK: - Haystack

    /// The FULL file. This single line is the fix for the wrong counts;
    /// everything else in this file exists to keep the editor consistent
    /// with the answers this produces.
    var content: String { document.markdownContent }

    /// Snapshot for the background scan (D-043).
    ///
    /// `markdownContent` is served from `MarkdownDocument`'s
    /// `_backingStorage` — an `NSMutableString` that the save/edit paths
    /// mutate — so the same `copy()` discipline as the other adapters applies
    /// even though this tier is read-only in the editor. Read-only means the
    /// *user* cannot type here; it does not mean nothing else can write.
    var contentSnapshot: NSString {
        let ns = document.markdownContent as NSString
        return (ns.copy() as? NSString) ?? ns
    }

    var responder: NSResponder { inner.responder }

    /// The windowed tier is read-only (`editorView.isEditable = false` in
    /// `activateLargeFileEditorWindowed`), so replace is never offered.
    var isEditable: Bool { false }

    @discardableResult
    func replaceText(in range: NSRange, with replacement: String) -> Bool {
        return false
    }

    // MARK: - Window mapping

    /// UTF-16 offset, in DOC space, where the resident window begins.
    ///
    /// Derived from the window's first line's BYTE offset by measuring the
    /// UTF-8 prefix — not by summing window lengths, which would drift as
    /// soon as one slide were missed. Returns nil while the line index has
    /// not reached the window (early in a cold open), in which case callers
    /// fall back to treating offsets as already view-local.
    private var windowStartInDoc: Int? {
        guard let mmap = source?.windowedMMapFile,
              let loaded = source?.windowedLoadedRange,
              let byteStart = mmap.byteOffset(forLine: loaded.lowerBound) else { return nil }
        if byteStart == 0 { return 0 }
        // BYTE → DOC via the mapped bytes, memoised in the mmap file. Doing
        // this through `String` (`substring(to:).utf8.count`) would allocate a
        // multi-megabyte copy on the main thread per call.
        return mmap.utf16Offset(forByteOffset: byteStart)
    }

    private var windowLength: Int {
        textView.textLength
    }

    /// Convert a DOC range to VIEW space, or nil when it is not resident.
    private func viewRange(forDocRange docRange: NSRange) -> NSRange? {
        guard let start = windowStartInDoc else {
            // No usable index yet: the editor is showing the head of the
            // file, so DOC and VIEW coincide for anything in range.
            return NSMaxRange(docRange) <= windowLength ? docRange : nil
        }
        let local = docRange.location - start
        guard local >= 0, local + docRange.length <= windowLength else { return nil }
        return NSRange(location: local, length: docRange.length)
    }

    /// The line to centre the window on so `docOffset` becomes resident.
    private func line(forDocOffset docOffset: Int) -> Int? {
        guard let mmap = source?.windowedMMapFile else { return nil }
        guard docOffset >= 0 else { return nil }
        // DOC (UTF-16) → BYTE (UTF-8) → line. Both steps read the mapped
        // bytes; no substring of the document is materialised.
        let byteOffset = mmap.byteOffset(forUTF16Offset: docOffset)
        return mmap.line(containingByteOffset: byteOffset)
    }

    // MARK: - Selection

    /// Reads back in DOC space so `applyFindQuery`'s "first match at or
    /// after the caret" logic compares like with like. Without the offset
    /// the caret would read as a small number and find-next would always
    /// restart near the top of the file.
    var selectedRange: NSRange {
        get {
            let local = inner.selectedRange
            guard let start = windowStartInDoc else { return local }
            return NSRange(location: start + local.location, length: local.length)
        }
        set {
            if let local = viewRange(forDocRange: newValue) {
                inner.selectedRange = local
            }
            // Out-of-window: `reveal(_:)` slides first and re-applies the
            // selection against the new window, so nothing to do here.
        }
    }

    // MARK: - Reveal

    /// The visible range in **DOC** space, so `FindHighlightBudget` compares it
    /// against DOC-space matches. The inner adapter answers in VIEW space, so
    /// the window offset is added back — without it the band would be centred
    /// near offset 0 of a 61 M-char document and would paint nothing while the
    /// user is reading at 40 MB in.
    var visibleRange: NSRange {
        let local = inner.visibleRange
        guard let start = windowStartInDoc else { return local }
        return NSRange(location: start + local.location, length: local.length)
    }

    func reveal(_ docRange: NSRange) {
        if let local = viewRange(forDocRange: docRange) {
            inner.reveal(local)
            return
        }
        // The match lives outside the resident window: land on its line the
        // way Go To Line does (window slide, the window's own line index, and
        // the landing re-check when a scroll-driven slide replaces the window
        // right after), with the match selected.
        guard let source = source, let mmap = source.windowedMMapFile,
              let targetLine = line(forDocOffset: docRange.location),
              let lineByte = mmap.byteOffset(forLine: targetLine) else { return }
        let column = docRange.location - mmap.utf16Offset(forByteOffset: lineByte)
        source.jumpTo(line: targetLine + 1, column: column + 1, selecting: docRange.length)
    }

    // MARK: - Highlights

    /// Only the resident subset can be painted — the rest of the file has no
    /// glyphs to paint on. Out-of-window matches are dropped rather than
    /// clamped, since a clamped range would highlight unrelated text.
    ///
    /// **D-043, two changes.** (1) `windowStartInDoc` / `windowLength` are read
    /// ONCE rather than per match: `viewRange(forDocRange:)` re-read
    /// `windowLength`, which materialises the resident window's entire plain
    /// text via `EditorTextView.text`, and it was being called inside a
    /// `compactMap` over up to 1.2 M matches — 6.9 % of main thread (report
    /// §5). (2) The return value is the **VIEW-space** subset actually painted,
    /// which is what the next pass must clear. Returning the DOC-space input
    /// would make the following clear address the wrong text, and after a
    /// window slide would clear nothing at all while stale highlights stayed
    /// on screen.
    @discardableResult
    func applyMatchHighlights(_ ranges: [NSRange],
                              color: NSColor,
                              previouslyPainted: [NSRange]) -> [NSRange] {
        let start = windowStartInDoc ?? 0
        let length = windowLength
        let local = ranges.compactMap { docRange -> NSRange? in
            let localStart = docRange.location - start
            guard localStart >= 0, localStart + docRange.length <= length else { return nil }
            return NSRange(location: localStart, length: docRange.length)
        }
        // `previouslyPainted` arrives already in VIEW space — it is this
        // method's own previous return value — so it passes straight through
        // without a second translation.
        return inner.applyMatchHighlights(local, color: color,
                                          previouslyPainted: previouslyPainted)
    }

    func clearMatchHighlights(painted: [NSRange]) {
        inner.clearMatchHighlights(painted: painted)
    }
}
