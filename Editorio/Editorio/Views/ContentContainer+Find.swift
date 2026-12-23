//
//  ContentContainer+Find.swift
//  Editorio
//
//  Extracted from ContentContainerViewController.swift on 2026-08-24
//  (CONTRIBUTING.md, "File size limits" ratchet — that file is grandfathered at 1,375 code lines and
//  may not grow, and the UX-01 find fix needed to add to it).
//
//  The find pipeline is a clean seam: it owns `findMatches` /
//  `findCurrentIndex`, resolves the right `FindTarget` adapter for whatever
//  editor is visible, and does all the match/select/reveal/highlight work.
//  Nothing else in the container reads its state.
//
//  Pure code motion apart from the UX-01 memory-mapped branch in
//  `activeFindTarget()`, which is called out by its own dated comment.
//
//  2026-08-24 (D-043): the `EditorioFindBarDelegate` conformance moved here
//  from `ContentContainerViewController.swift` as well. It always belonged
//  next to the pipeline it drives — the previous split meant reading two files
//  to answer "what happens when the user types?" — and moving it funds the
//  §6 ratchet for the find-state properties this change had to add to the
//  (grandfathered, may-not-grow) container.
//

import Cocoa

extension ContentContainerViewController {

    /// Currently focused editor's find target, or nil. Resolves the
    /// correct adapter for whatever is actually visible:
    ///
    ///   • Source mode + large file (>100 K chars OR memory-mapped) →
    ///     `EditorTextViewFindTarget` wrapping `LargeFileEditorView.editorView`.
    ///   • Source mode + small file → `NSTextViewFindTarget` wrapping
    ///     `SourceViewController.textView`.
    ///   • Preview mode + large preview → `EditorTextViewFindTarget`
    ///     wrapping `PreviewViewController.largePreviewTextView`.
    ///   • Preview mode + standard preview → `NSTextViewFindTarget`
    ///     wrapping `PreviewViewController.textView`.
    ///
    /// Before the FindTarget refactor this method always returned the
    /// legacy `NSTextView`, so the find bar searched empty content on
    /// every >100 K-char file. See `FindTarget.swift` doc-header.
    ///
    /// Internal (not `private`) so regression tests in
    /// `FindBarLargeEditorTests` can drive the find pipeline against the
    /// same target the live find bar uses, without spinning up a full
    /// document window.
    func activeFindTarget() -> FindTarget? {
        if isShowingSource {
            if let editor = sourceViewController?.largeFileEditor,
               let stv = editor.editorView {
                // **UX-01 fix (2026-08-24).** In the memory-mapped tier the
                // editor holds only a ~50 K-line window, so reading the
                // haystack from it made find report confidently wrong counts
                // ("1 of 6" on a file with 64 matches) and made anything past
                // the window unfindable. `MemoryMappedFindTarget` searches the
                // document's full content — which is already resident for the
                // preview parser and the save path — and maps results back
                // onto the window, sliding it when a match lies outside.
                if let source = sourceViewController,
                   let document = source.windowedDocument,
                   source.windowedMMapFile != nil {
                    return MemoryMappedFindTarget(textView: stv,
                                                  document: document,
                                                  source: source)
                }
                return EditorTextViewFindTarget(stv)
            }
            if let tv = sourceViewController?.textView {
                return NSTextViewFindTarget(tv)
            }
            return nil
        }
        // Preview mode.
        if let stv = previewViewController?.largePreviewTextView {
            return EditorTextViewFindTarget(stv)
        }
        if let tv = previewViewController?.textView {
            return NSTextViewFindTarget(tv)
        }
        return nil
    }

    /// Performs a find against the active editor (NSTextView or
    /// EditorTextView) and updates the bar's match counter. Idempotent and
    /// safe with empty queries. The matching logic operates on `String`
    /// so it stays path-agnostic — only the read-of-content,
    /// move-the-caret, scroll-into-view, and highlight calls go through
    /// the `FindTarget` adapter.
    ///
    /// **Synchronous by contract.** Every replace path re-runs this and reads
    /// `findMatches` on the next line, and five test suites drive it directly.
    /// D-043 therefore did NOT make this async — the async, debounced path is
    /// `applyFindQueryDebounced(_:options:)`, which typing uses. This method
    /// remains the immediate, blocking pass for Enter, ⌘G, replace, and tests.
    ///
    /// Internal (not `private`) so tests can exercise the find pipeline
    /// without driving the find bar's `NSSearchField` (which requires a
    /// window and a real first-responder chain).
    func applyFindQuery(_ query: String, options: EditorioFindBarOptions) {
        guard let target = activeFindTarget() else { return }
        // An immediate pass supersedes anything scheduled or in flight;
        // otherwise a scan issued two keystrokes ago could land afterwards and
        // overwrite the state this pass just established.
        findScanCoordinator.cancelPending()

        guard !query.isEmpty else {
            resetFindState()
            return
        }

        // `contentSnapshot` rather than `content`: both are cheap, but the
        // NSString form skips a Swift-String bridge that `FindMatcher` would
        // immediately undo, and it keeps the sync and async paths feeding the
        // matcher identical input — so they cannot disagree on a count.
        let content = target.contentSnapshot
        // Search algebra lives in `Core/Editing/FindMatcher.swift`.
        // A `nil` return means "regex failed to compile" (as opposed to
        // an empty array = "valid search, no hits"), which we surface the
        // same way the previous inline implementation did: clear state.
        guard let matches = FindMatcher.matches(
            for: query,
            in: content,
            caseSensitive: options.caseSensitive,
            wholeWord: options.wholeWord,
            regex: options.regex
        ) else {
            resetFindState()
            return
        }

        commitFindMatches(matches, target: target)
    }

    /// Typing entry point: coalesces keystrokes and moves the scan off the main
    /// thread for large documents.
    ///
    /// **Why this exists**:
    /// running `applyFindQuery` per keystroke cost up to 29,492 ms of main
    /// thread at 15 MB and never less than ~530 ms at 58 MB. Two mechanisms fix
    /// that here, and both are needed:
    ///
    ///   • **Debounce** removes the "keystroke 2 pays to tear down keystroke 1's
    ///     300,637 highlight runs" pathology, because keystroke 1 never paints.
    ///   • **Async scan** is what actually reaches the ≲ 50 ms bar on the mmap
    ///     tier, where the report proved a ~530 ms scan floor that survives
    ///     `-O` and therefore cannot be optimised away on the main thread.
    ///
    /// Documents below `FindScanCoordinator.asyncScanThreshold` (100 K chars,
    /// the app's existing large-file line) take the immediate synchronous path:
    /// measured at 0.3–0.5 ms total, so debouncing them would only add latency
    /// to a case that is already instant.
    func applyFindQueryDebounced(_ query: String, options: EditorioFindBarOptions) {
        guard let target = activeFindTarget() else { return }

        guard !query.isEmpty else {
            // Clearing the field must feel instant and must also kill any
            // in-flight scan, or a late result would repaint matches for a
            // query the user has already erased.
            findScanCoordinator.cancelPending()
            resetFindState()
            return
        }

        // Snapshot on the main thread, as an `NSString` via `copy()`. This is
        // NOT interchangeable with `target.content as NSString`: that bridge
        // hands back the editor's live mutable storage, which the main thread
        // keeps editing while this scan runs. See `FindTarget.contentSnapshot`.
        let snapshot = target.contentSnapshot
        guard FindScanCoordinator.shouldScanAsynchronously(
            contentLength: snapshot.length
        ) else {
            applyFindQuery(query, options: options)
            return
        }

        findScanCoordinator.schedule { [weak self] in
            self?.runBackgroundFindScan(query, options: options)
        }
    }

    /// Captures an immutable snapshot on the main thread, scans off it, and
    /// applies the result only if it is still current.
    private func runBackgroundFindScan(_ query: String, options: EditorioFindBarOptions) {
        guard let target = activeFindTarget() else { return }

        let request = FindScanRequest(
            query: query,
            caseSensitive: options.caseSensitive,
            wholeWord: options.wholeWord,
            regex: options.regex,
            content: target.contentSnapshot,
            documentRevision: findDocumentRevision,
            targetGeneration: findTargetGeneration
        )

        findScanCoordinator.scan(request) { [weak self] result in
            guard let self = self else { return }
            // Second gate. The coordinator already dropped results superseded
            // by a newer *scan*; this rejects results invalidated by things no
            // scan can see — the document being edited, the editor being
            // swapped, the bar being closed.
            guard let bar = self.findBar else { return }
            let opts = bar.options
            guard FindScanCoordinator.isResultCurrent(
                result,
                currentQuery: bar.query,
                currentOptions: (opts.caseSensitive, opts.wholeWord, opts.regex),
                currentDocumentRevision: self.findDocumentRevision,
                currentTargetGeneration: self.findTargetGeneration,
                isFindBarOpen: true
            ) else { return }

            // Re-resolve the target: between snapshot and result the editor may
            // have been replaced even when the generation matches (a window
            // slide rebuilds EditorTextView content in place).
            guard let liveTarget = self.activeFindTarget() else { return }
            guard let matches = result.matches else {
                self.resetFindState()
                return
            }
            self.commitFindMatches(matches, target: liveTarget)
        }
    }

    /// Shared tail of every find pass: store matches, pick the current one,
    /// reveal it, paint a bounded highlight set, update the counter.
    private func commitFindMatches(_ matches: [NSRange], target: FindTarget) {
        findMatches = matches
        if matches.isEmpty {
            findCurrentIndex = -1
            findBar?.setMatchCount(currentIndex: 0, total: 0)
            clearFindHighlights()
            return
        }
        // Pick the next match at or after the caret.
        let caret = target.selectedRange.location
        let firstAfter = matches.firstIndex(where: { $0.location >= caret })
        findCurrentIndex = firstAfter ?? 0
        scrollToMatch(at: findCurrentIndex)
        applyFindHighlights()
    }

    /// Clears match state and the bar's counter. Factored out because four
    /// paths need exactly this and duplicating it is how one of them drifts.
    private func resetFindState() {
        forgetFindMatches()
        clearFindHighlights()
    }

    /// Drops match state and the bar's counter WITHOUT touching highlights.
    ///
    /// Internal so `applyDocument` can call it: during a document swap the
    /// painted ranges belong to the outgoing text storage, so
    /// `clearFindHighlights()` — which resolves the *new* target and clears by
    /// those old ranges — would address unrelated characters. The swap drops
    /// `findPaintedHighlights` outright instead, which is why it needs the
    /// state reset separated from the highlight clear.
    func forgetFindMatches() {
        findMatches = []
        findCurrentIndex = -1
        findBar?.setMatchCount(currentIndex: 0, total: 0)
    }

    // `findMatches` / `findCurrentIndex` remain stored properties on the main
    // type (Swift forbids stored properties in an extension). Everything that
    // reads or writes them lives in this file.

    private func applyFindHighlights() {
        guard let target = activeFindTarget() else { return }
        let theme = ThemeManager.shared.currentTheme
        let matchColor = theme.selectionBackgroundColor.withAlphaComponent(0.4)

        // **D-043.** Paint a bounded subset, not every match. At 15 MB a
        // one-character query matched 300,637 times and every one of those
        // became a rendering-attribute run, for a viewport showing ~50 lines;
        // the next keystroke then spent 29.5 s collapsing that run array.
        // `findMatches` is untouched, so the counter stays exact — only the
        // painting is capped. See `FindHighlightBudget` for the reasoning.
        let current = (findCurrentIndex >= 0 && findCurrentIndex < findMatches.count)
            ? findMatches[findCurrentIndex]
            : nil
        let paintable = FindHighlightBudget.paintableRanges(from: findMatches,
                                                           anchor: target.visibleRange,
                                                           currentMatch: current)
        // The adapter returns what it actually painted, in its own clearing
        // coordinate space (VIEW space for the memory-mapped target), and that
        // is what the next pass must clear — never the DOC-space input.
        findPaintedHighlights = target.applyMatchHighlights(
            paintable,
            color: matchColor,
            previouslyPainted: findPaintedHighlights
        )
    }

    /// Internal, not private: the container's find-bar teardown in
    /// `ContentContainerViewController` calls it, and `private` is file-scoped.
    func clearFindHighlights() {
        guard let target = activeFindTarget() else { return }
        target.clearMatchHighlights(painted: findPaintedHighlights)
        findPaintedHighlights = []
    }

    private func scrollToMatch(at index: Int) {
        guard let target = activeFindTarget(),
              index >= 0,
              index < findMatches.count else { return }
        let range = findMatches[index]
        target.selectedRange = range
        // For NSTextView hosted in `FastEditorScrollView` we still want
        // the kernel-driven reveal so wheel/minimap/find-next share one
        // scroll path (test 35). For EditorTextView the editor's own `scrollRangeToVisible`
        // performs the right TextKit 2 layout-and-reveal — there is no
        // FastEditorScrollView in that path. The router below picks the
        // correct strategy based on the underlying view kind.
        revealRangeViaTarget(range, target: target)
        findBar?.setMatchCount(currentIndex: index + 1, total: findMatches.count)
    }

    /// Reveal `range` so it is visible. For the small-file NSTextView
    /// path inside `FastEditorScrollView` we route through the
    /// ScrollKernel (preserves the unified scroll function used by
    /// wheel/minimap drag). For every other case — large-file
    /// EditorTextView (source or preview), preview's NSTextView, harness
    /// tests — we call the editor's stock `scrollRangeToVisible(_:)`
    /// via the adapter.
    private func revealRangeViaTarget(_ range: NSRange, target: FindTarget) {
        if let nsTarget = target as? NSTextViewFindTarget,
           let textView = (nsTarget.responder as? NSTextView),
           let scrollView = textView.enclosingScrollView as? FastEditorScrollView,
           let layoutManager = textView.layoutManager,
           let textContainer = textView.textContainer {
            let glyphRange = layoutManager.glyphRange(forCharacterRange: range,
                                                      actualCharacterRange: nil)
            let glyphRect = layoutManager.boundingRect(forGlyphRange: glyphRange,
                                                       in: textContainer)
            let inset = textView.textContainerInset
            let targetY = glyphRect.origin.y + inset.height

            let visibleY = scrollView.contentView.bounds.origin.y
            let visibleHeight = scrollView.contentView.bounds.height
            let pad: CGFloat = 24
            if targetY < visibleY + pad {
                scrollView.scrollByAbsolute(toY: max(0, targetY - pad), source: .programmatic)
            } else if targetY > visibleY + visibleHeight - glyphRect.height - pad {
                let dest = targetY - visibleHeight + glyphRect.height + pad
                scrollView.scrollByAbsolute(toY: max(0, dest), source: .programmatic)
            }
            return
        }
        target.reveal(range)
    }

    /// ⌘G and ⇧⌘G. With the bar closed they look for the selection, or else for
    /// the words of the last "Use Selection for Find".
    func findAgain(by delta: Int) {
        if let bar = findBar {
            delta > 0 ? findBarDidRequestNext(bar) : findBarDidRequestPrevious(bar)
            return
        }
        let selection = activeFindTarget()?.selectedRange
        let bar = showFindBar()
        if bar.query.isEmpty, let words = NSPasteboard(name: .find).string(forType: .string) {
            bar.setQuerySilently(words)
            applyFindQuery(words, options: bar.options)
        }
        // The pass above stands on the first match at or after the caret.
        if delta < 0 || (findMatches.indices.contains(findCurrentIndex) && findMatches[findCurrentIndex] == selection) {
            advanceFindMatch(by: delta)
        }
    }

    /// ⌘E. The words go to the find pasteboard, as in every Mac app, and into an open bar.
    func useSelectionForFind() {
        guard let target = activeFindTarget(), target.selectedRange.length > 0,
              NSMaxRange(target.selectedRange) <= target.contentSnapshot.length else { return NSSound.beep() }
        let words = target.contentSnapshot.substring(with: target.selectedRange)
        let pasteboard = NSPasteboard(name: .find)
        pasteboard.clearContents()
        pasteboard.setString(words, forType: .string)
        guard let bar = findBar else { return }
        bar.setQuerySilently(words)
        applyFindQuery(words, options: bar.options)
    }

    /// Internal for the same reason as `clearFindHighlights()` — the
    /// `EditorioFindBarDelegate` conformance lives in the main file.
    func advanceFindMatch(by delta: Int) {
        guard !findMatches.isEmpty,
              let bar = findBar else { return }
        let opts = bar.options
        var next = findCurrentIndex + delta
        if opts.wrap {
            if next < 0 { next = findMatches.count - 1 }
            if next >= findMatches.count { next = 0 }
        } else {
            next = max(0, min(findMatches.count - 1, next))
        }
        findCurrentIndex = next
        scrollToMatch(at: next)
        // **D-043.** Now that painting is bounded to a band around the
        // viewport, navigation has to re-anchor it: ⌘G can jump far outside the
        // painted band (or, on the mmap tier, slide the window entirely), and
        // without a repaint the destination match would be the only unpainted
        // match on screen. This stays cheap because it repaints a bounded set —
        // find-next was measured at ≈ 25 ms and must not regress.
        applyFindHighlights()
    }
}

// MARK: - EditorioFindBarDelegate

extension ContentContainerViewController: EditorioFindBarDelegate {
    func findBar(_ findBar: EditorioFindBar,
                 didChangeQuery query: String,
                 options: EditorioFindBarOptions) {
        // **D-043.** Typing goes through the debounced/async path; every other
        // find entry point (Enter, ⌘G, replace, tests) still calls
        // `applyFindQuery` directly and synchronously. Routing typing here is
        // what keeps the main thread under the ≲ 50 ms bar on large documents.
        applyFindQueryDebounced(query, options: options)
    }
    
    func findBarDidRequestNext(_ findBar: EditorioFindBar) {
        // Enter / ⌘G must act on the text in the field right now, not on
        // whatever a pending debounce would have produced 180 ms from now. If a
        // scan is still scheduled the matches are stale (or absent), so resolve
        // them synchronously first, then advance.
        if findScanCoordinator.hasPendingScan || findMatches.isEmpty {
            applyFindQuery(findBar.query, options: findBar.options)
            // `applyFindQuery` already selects and reveals the first match at or
            // after the caret, which is the correct destination for the first
            // Enter press. Advancing again here would skip a match.
            return
        }
        advanceFindMatch(by: 1)
    }
    
    func findBarDidRequestPrevious(_ findBar: EditorioFindBar) {
        if findScanCoordinator.hasPendingScan || findMatches.isEmpty {
            applyFindQuery(findBar.query, options: findBar.options)
            return
        }
        advanceFindMatch(by: -1)
    }
    
    func findBarDidRequestClose(_ findBar: EditorioFindBar) {
        hideFindBar()
    }

    func findBar(_ findBar: EditorioFindBar, didRequestReplaceWith replacement: String) {
        guard let target = activeFindTarget(), target.isEditable else {
            NSSound.beep()
            return
        }
        // Always re-run the find query against the live document so the
        // match list reflects the current content. This handles the case
        // where the user undoes a prior replace — the old `findMatches`
        // would be stale (empty), but the document text has been restored.
        applyFindQuery(findBar.query, options: findBar.options)
        guard !findMatches.isEmpty else {
            NSSound.beep()
            return
        }
        let index = findCurrentIndex >= 0 ? findCurrentIndex : 0
        guard index < findMatches.count else {
            NSSound.beep()
            return
        }
        let range = findMatches[index]
        // Validate the range still maps inside the live document text —
        // a previous replace from this bar could have shortened the
        // document.
        let total = (target.content as NSString).length
        guard NSMaxRange(range) <= total else {
            // Re-run the find pipeline so match indices are fresh.
            applyFindQuery(findBar.query, options: findBar.options)
            return
        }
        guard target.replaceText(in: range, with: replacement) else { return }
        // After a replace, the document length / match offsets shift.
        // Re-run the find pipeline against the bar's current query so
        // indices are correct for the next "Replace" / "Find Next" tap.
        applyFindQuery(findBar.query, options: findBar.options)
        // Advance to next match for typical ⌘⌥E (replace-then-find) UX.
        advanceFindMatch(by: 1)
    }

    func findBar(_ findBar: EditorioFindBar, didRequestReplaceAllWith replacement: String) {
        guard let target = activeFindTarget(), target.isEditable else {
            NSSound.beep()
            return
        }
        // Always re-run the find query against the live document so the
        // match list reflects the current content. Handles undo scenarios
        // where the original text reappears but `findMatches` was stale.
        applyFindQuery(findBar.query, options: findBar.options)
        guard !findMatches.isEmpty else {
            NSSound.beep()
            return
        }
        // One edit for all matches: an edit for each of 8,799 matches froze the
        // app for minutes, and undo would take them back one by one.
        let content = target.contentSnapshot
        let span = findMatches.reduce(findMatches[0], NSUnionRange)
        let result = NSMutableString()
        var copied = span.location
        for match in findMatches {
            result.append(content.substring(with: NSRange(location: copied, length: match.location - copied)))
            result.append(replacement)
            copied = NSMaxRange(match)
        }
        target.replaceText(in: span, with: result as String)
        // Refresh match list against new text so the counter is honest.
        applyFindQuery(findBar.query, options: findBar.options)
    }
}
