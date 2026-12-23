//
//  SourceViewController+MappedScroll.swift
//  Editorio
//
//  Lines of a memory-mapped file and the scroll position. The editor holds only
//  a part of such a file (`windowedLoadedRange`), so the minimap reads and sets
//  the position as a line of the file, and a line outside that part loads first.
//

import AppKit

extension SourceViewController {
    /// The 0-based file line at the top of the view, where `offset` is the first
    /// visible character. While a jump is on its way, the line it goes to. Nil
    /// for a document in memory, and until the loaded part has its line index.
    func topMappedLine(atOffset offset: Int?) -> Int? {
        guard let window = windowedLoadedRange else { return nil }
        if let mappedScrollTarget { return mappedScrollTarget }
        guard let offset, let local = largeFileEditor?.lineColumn(forOffset: offset) else { return nil }
        return min(window.lowerBound + local.line, window.upperBound) - 1  // the text can end with an empty line
    }

    /// The same for the line on screen now.
    var topMappedLine: Int? {
        guard let pane = SplitPane.source(of: self) else { return nil }
        // A jump that is not laid out yet: the text still on show is the one from before it.
        if let coming = largeFileEditor?.scrollGeometry?.pendingTarget { return topMappedLine(atOffset: coming.offset) }
        return topMappedLine(atOffset: SplitAnchorScroll.topVisibleOffset(in: pane.documentView, scrollView: pane.scrollView, exact: true))
    }

    /// Puts a 0-based file line at the top of the view, or a character in it, with
    /// `hidden` points of its row above the view. During a drag the calls
    /// come faster than the file loads: the newest line wins.
    func scrollMappedFile(toLine line: Int, column: Int? = nil, hidden: CGFloat = 0) {
        guard let mmap = windowedMMapFile else { return }
        mappedScrollTarget = max(0, min(line, mmap.lineCount - 1))
        mappedScrollColumn = column.map { ($0, hidden) }
        mappedDrags &+= 1
        continueMappedScroll()
    }

    /// Goes on to the wanted line; every load of a part of the file ends here.
    func continueMappedScroll() {
        guard let target = mappedScrollTarget, !isWindowSliding, let mmap = windowedMMapFile,
              let window = windowedLoadedRange, let editor = largeFileEditor else { return }
        guard isMappedLineLoaded(target) else { return loadWindow(around: target) }
        guard let index = editor.contentLineIndex else { return }  // comes back here once it is built
        guard let offset = index.startOffset(forLine: target - window.lowerBound) else {
            // The text has no such line (it could not be decoded): a target that stays set stops every later scroll.
            mappedScrollTarget = nil
            return editor.republishScrollPosition()
        }
        placeMappedLine(target, offset: offset + (mappedScrollColumn?.offset ?? 0),
                        isLast: mappedScrollColumn == nil && target == mmap.lineCount - 1, triesLeft: 40)
    }

    /// The loaded part has `line`, and not at an edge, where a scroll would load the next part at once.
    func isMappedLineLoaded(_ line: Int) -> Bool {
        guard let window = windowedLoadedRange, let mmap = windowedMMapFile, window.contains(line) else { return false }
        let margin = MemoryMappedTextFile.overscanLines
        return (window.lowerBound == 0 || line - window.lowerBound >= margin)
            && (window.upperBound >= mmap.lineCount || window.upperBound - line > margin)
    }

    /// Waits for the new part's height, then scrolls, and reports the position
    /// again once the layout has it.
    private func placeMappedLine(_ line: Int, offset: Int, isLast: Bool, triesLeft: Int) {
        guard mappedScrollTarget == line, let editor = largeFileEditor, let geometry = editor.scrollGeometry else { return }
        if geometry.documentHeight == nil, triesLeft > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.025) { [weak self] in
                self?.placeMappedLine(line, offset: offset, isLast: isLast, triesLeft: triesLeft - 1)
            }
            return
        }
        if isLast {
            geometry.scrollToDocumentEnd()
        } else if !geometry.scroll(toOffset: offset, hidden: mappedScrollColumn?.hidden ?? 0) {
            SplitAnchorScroll.scroll(editor.editorScrollView, documentView: editor.editorView, toOffset: offset)
        }
        let drags = mappedDrags
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
            guard let self, self.mappedScrollTarget == line, self.mappedDrags == drags else { return }
            self.mappedScrollTarget = nil
            self.largeFileEditor?.republishScrollPosition()
        }
    }
}
