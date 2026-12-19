//
//  LargeFileEditorView+Highlight.swift
//  Editorio
//
//  Viewport syntax highlighting for the large-file editor: only the band
//  around the viewport is highlighted, off the main thread, and applied as
//  display-only colours. The band is highlighted on its own, so it starts at
//  a line start and, inside a fenced code block, behind that block's opening
//  line (`MarkdownFenceIndex`) — else code reads as prose and prose as code.
//

import AppKit

extension LargeFileEditorView {
    func scheduleViewportHighlight() {
        highlightTimer?.invalidate()
        highlightTimer = Timer.scheduledTimer(withTimeInterval: highlightDebounceInterval, repeats: false) { [weak self] _ in
            self?.performViewportHighlight()
        }
    }

    /// Highlight the shown band again (new colours, new code-block lines).
    func rehighlightViewport() {
        lastHighlightedRange = NSRange(location: NSNotFound, length: 0)
        scheduleViewportHighlight()
    }

    /// Rebuild the code-block lines of the content off the main thread (from
    /// `text`, else a copy of the content); the band is highlighted again
    /// once they are known. A new content starts outside every code block
    /// until `findLeadingFence` says otherwise.
    func rebuildFenceIndex(from text: String? = nil, newContent: Bool = false) {
        fenceIndex = nil
        fenceIndexGeneration &+= 1
        if newContent {
            fenceLeadingOpener = nil
            fenceLeadingPending = false
            fenceLeadingGeneration &+= 1
        }
        let generation = fenceIndexGeneration
        let snapshot = text ?? String(mirrorText)
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var index = MarkdownFenceIndex(snapshot)
            DispatchQueue.main.async {
                guard let self = self, self.fenceIndexGeneration == generation else { return }
                index.leadingOpener = self.fenceLeadingOpener
                self.fenceIndex = index
                self.rehighlightViewport()
            }
        }
    }

    /// The content is a window of a larger file: `opener()` (run off the
    /// main thread) gives the opening line of the code block open where the
    /// window starts. The band is not highlighted until it is known.
    func findLeadingFence(_ opener: @escaping () -> String?) {
        fenceLeadingPending = true
        fenceLeadingGeneration &+= 1
        let generation = fenceLeadingGeneration
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let line = opener()
            DispatchQueue.main.async {
                guard let self = self, self.fenceLeadingGeneration == generation else { return }
                self.fenceLeadingOpener = line
                self.fenceLeadingPending = false
                self.fenceIndex?.leadingOpener = line
                self.rehighlightViewport()
            }
        }
    }

    /// Keep the code-block lines current after an edit (pre-edit `range`).
    func fenceIndexDidEdit(_ range: NSRange, replacementLength: Int) {
        if fenceIndex == nil {
            rebuildFenceIndex()  // a build in flight saw the old text (rare: an edit within its ~0.1 s)
        } else {
            fenceIndex?.replace(range, replacementLength: replacementLength, in: mirrorText)
        }
    }

    private func performViewportHighlight() {
        // The mirror holds the same text as the editor without touching its storage.
        guard let highlighter = syntaxHighlighter, mirrorText.length > 0, !fenceLeadingPending else { return }
        let nsString: NSString = mirrorText
        guard let nsRange = editorView.viewportCharacterRange,
              nsRange.length > 0, NSMaxRange(nsRange) <= nsString.length else { return }

        // Over-scan: expand by 50% in each direction; start at a line start
        // unless that line is very long.
        let overscan = max(nsRange.length / 2, 2000)
        var expandedStart = max(0, nsRange.location - overscan)
        let lineStart = nsString.lineRange(for: NSRange(location: expandedStart, length: 0)).location
        if expandedStart - lineStart <= 4096 { expandedStart = lineStart }
        let expandedEnd = min(nsString.length, NSMaxRange(nsRange) + overscan)
        let expandedRange = NSRange(location: expandedStart, length: expandedEnd - expandedStart)

        // Code-block lines still building: only a band at the very start can
        // be coloured now (nothing is open there); the build re-highlights.
        guard fenceIndex != nil || (expandedStart == 0 && fenceLeadingOpener == nil) else { return }

        // Skip if already highlighted this region.
        if lastHighlightedRange.location != NSNotFound {
            let overlap = NSIntersectionRange(lastHighlightedRange, expandedRange)
            if expandedRange.length > 0, Double(overlap.length) / Double(expandedRange.length) > 0.8 { return }
        }

        lastHighlightedRange = expandedRange
        highlightGeneration &+= 1
        let gen = highlightGeneration
        // Inside a code block: highlight behind its opening line, then drop it.
        let opener = expandedStart == lineStart ? fenceIndex?.opener(at: expandedStart, in: nsString) : nil
        let prefix = opener.map { $0 + "\n" } ?? ""
        let snippet = prefix + nsString.substring(with: expandedRange)
        let prefixLength = (prefix as NSString).length
        let language = highlightLanguage
        let defaultFg = editorView.textColor ?? NSColor.textColor
        let theme = ThemeManager.shared.currentTheme  // main only: it resolves the system appearance

        highlightTask?.cancel()
        highlightTask = Task.detached(priority: .userInitiated) { [weak self] in
            guard let self = self else { return }
            let highlighted = highlighter.highlight(snippet, language: language, defaultForeground: defaultFg, theme: theme)
            await MainActor.run {
                guard self.highlightGeneration == gen else { return }
                self.applyHighlightColors(highlighted, range: expandedRange, skipping: prefixLength)
            }
        }
    }

    /// Apply syntax colours from a highlighted band (its first `skipping`
    /// units are the code-block prefix) as display-only colours.
    private func applyHighlightColors(_ highlighted: NSAttributedString, range: NSRange, skipping: Int) {
        guard NSMaxRange(range) <= editorView.textLength, highlighted.length >= skipping else { return }
        let local = NSRange(location: skipping, length: min(range.length, highlighted.length - skipping))
        // Display-only colours (rendering attributes): a storage attribute
        // change invalidates the paragraphs' layout, and TextKit 2 re-lays them
        // at its own estimates, which moved the text away from the reader and
        // grew the coordinates by up to 70 % over a document.
        editorView.removeRenderingAttribute(.foregroundColor, range: range)
        highlighted.enumerateAttribute(.foregroundColor, in: local, options: []) { value, runRange, _ in
            guard let color = value as? NSColor else { return }
            let absolute = NSRange(location: range.location + runRange.location - skipping, length: runRange.length)
            editorView.addRenderingAttributes([.foregroundColor: color], range: absolute)
        }
        editorView.redisplayLaidOutText()
        scrollGeometry?.revalidate()
        // Notify that highlighting completed — minimap can update.
        onHighlightComplete?()
    }
}
