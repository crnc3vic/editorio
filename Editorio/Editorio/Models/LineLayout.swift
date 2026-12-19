//
//  LineLayout.swift
//  Editorio
//
//  single layout authority for gutter / editor
//  vertical alignment. The gutter and the editor share **this** type's
//  fragment frames; neither computes y-positions independently.
//
//  Implementation is backed by the editor's real `NSLayoutManager`
//  (TextKit 1) — there is no parallel calculation, no row-height
//  formula, no font-metric arithmetic. Every y this type returns is
//  the y the editor itself painted.
//
//  Coordinate system: document coordinates (the text view's bounds /
//  text container coordinates). The gutter's drawing path translates
//  these into its own bounds via the shared scroll view.
//

import Cocoa

/// One visual row of one logical line. The first fragment of a logical
/// line is the only one the gutter draws a number on.
struct LineFragmentInfo: Equatable {
    /// 0-indexed logical line in the document.
    let logicalLine: Int

    /// 0 = first visual row of this logical line. Increases on wrapped
    /// rows of the same logical line.
    let visualRowIndex: Int

    /// `true` for the first visual row of the logical line — the only
    /// row on which the gutter draws a number.
    let isFirstFragmentOfLogicalLine: Bool

    /// Frame in document (text-view bounds) coordinates. `frame.minY`
    /// is the same y the editor's layout manager painted this fragment
    /// at — using it for the number's y is alignment by construction.
    let frame: CGRect
}

/// **The** layout authority. Both the editor's row-paint and the
/// gutter's number-paint consume `fragments(in:)`. There is exactly one
/// implementation file (`LayoutManagerLineLayout` below); the static
/// enforcement test fails on a second declaration.
protocol LineLayout: AnyObject {

    /// Total number of logical lines. Mirrors `LineIndex.lineCount` —
    /// kept as a separate accessor on the protocol for callers that
    /// hold only a `LineLayout` reference.
    var logicalLineCount: Int { get }

    /// Y of the first visual row of `logicalLine`, in document coords.
    /// Returns `nil` for out-of-range indices.
    /// **The gutter consumes this** for placing line numbers.
    func yTop(forLogicalLine logicalLine: Int) -> CGFloat?

    /// Combined height of all visual rows belonging to `logicalLine`.
    /// Returns `nil` for out-of-range indices.
    func height(forLogicalLine logicalLine: Int) -> CGFloat?

    /// All line fragments intersecting `yRange`, in document coords.
    /// **The gutter iterates this** during `draw(_:)`.
    func fragments(in yRange: ClosedRange<CGFloat>) -> [LineFragmentInfo]

    /// Document content height — distance from y=0 to the bottom of
    /// the last fragment.
    var totalHeight: CGFloat { get }

    /// Monotonically incremented every time the layout could have
    /// changed. The gutter reads this in its draw cycle as a cheap
    /// way to invalidate any per-frame caches.
    var revision: UInt64 { get }
}

/// `NSLayoutManager`-backed `LineLayout`. Built once by the
/// `SourceViewController` and reused by the gutter. Holds a weak
/// reference to the editor's `NSTextView` so it can ask the actual
/// layout manager for fragment frames at draw time — no caching, no
/// snapshot.
final class LayoutManagerLineLayout: LineLayout {

    // MARK: - Sources

    weak var textView: NSTextView?
    weak var lineIndex: LineIndex?

    /// The editor's text container's top inset. Fragment y-coordinates
    /// returned by `NSLayoutManager` are relative to the *text
    /// container*; the editor renders them offset by this amount.
    /// Both the editor and the gutter must use the same offset.
    var topInset: CGFloat {
        return textView?.textContainerInset.height ?? 0
    }

    // MARK: - Revision

    private(set) var revision: UInt64 = 0

    /// Bumps the revision counter. Call this on any event that could
    /// have changed layout: text edits, font / zoom, wrap toggle,
    /// container width changes, line-spacing edits.
    func invalidate() {
        revision &+= 1
    }

    // MARK: - LineLayout (counts / heights)

    var logicalLineCount: Int {
        return lineIndex?.lineCount ?? 1
    }

    var totalHeight: CGFloat {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer else {
            return 2 * topInset
        }
        // Performance — never force full-document layout from a getter.
        //
        // The editor runs with `allowsNonContiguousLayout = true`, so
        // `usedRect(for:)` reports only the height of whatever has
        // already been laid out (the visible viewport plus any region
        // that was driven by a prior bounded `ensureLayout` call).
        // Calling `ensureLayout(for: textContainer)` here would force
        // layout for the full document on every access — including from
        // the gutter / minimap / scroll-position math which fire many
        // times per frame. On a 2 MB / 37 k-line file this single call
        // is the dominant cause of the multi-second freeze on open.
        //
        // Instead we mirror VS Code's `scrollHeight = lineCount ×
        // lineHeight` strategy: take the maximum of (a) the laid-out
        // height (true once a region has been visited) and (b) an
        // estimate derived from the document's logical line count and
        // the default line height for the editor's font. The estimate
        // gives the scroll view, gutter, and minimap a stable total
        // height *without* forcing layout, and the laid-out value takes
        // over once the document has actually been measured.
        let used = layoutManager.usedRect(for: textContainer)
        var estimated: CGFloat = 0
        if let font = textView.font, let lineIndex = lineIndex, lineIndex.lineCount > 0 {
            let rowHeight = layoutManager.defaultLineHeight(for: font)
            estimated = CGFloat(lineIndex.lineCount) * rowHeight
        }
        return max(used.height, estimated) + 2 * topInset
    }

    /// Returns the y of the first visual row of `logicalLine` in
    /// document coordinates.
    func yTop(forLogicalLine logicalLine: Int) -> CGFloat? {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let lineIndex = lineIndex,
              logicalLine >= 0,
              logicalLine < lineIndex.lineCount,
              let charStart = lineIndex.startOffset(forLine: logicalLine) else {
            return nil
        }
        // Glyph at the first character of this logical line.
        // `actualCharacterRange` ignored — we only need the glyph index.
        let glyphIndex = layoutManager.glyphIndexForCharacter(at: charStart)
        // Force layout for the affected glyphs so the fragment frame is
        // current. `ensureLayout(forGlyphRange:)` is bounded.
        let bounded = NSRange(location: glyphIndex, length: 1)
        layoutManager.ensureLayout(forGlyphRange: bounded)

        var effective = NSRange(location: 0, length: 0)
        let fragRect = layoutManager.lineFragmentRect(
            forGlyphAt: glyphIndex,
            effectiveRange: &effective
        )
        // Document coordinates = text-container coordinates + topInset.
        return fragRect.minY + topInset
    }

    /// Combined height of all visual rows belonging to `logicalLine`.
    func height(forLogicalLine logicalLine: Int) -> CGFloat? {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let lineIndex = lineIndex,
              logicalLine >= 0,
              logicalLine < lineIndex.lineCount,
              let charStart = lineIndex.startOffset(forLine: logicalLine) else {
            return nil
        }
        // Compute the character range for this logical line: from
        // `charStart` up to the next line's start (or storage length).
        let storageLength = textView.textStorage?.length ?? 0
        let charEnd: Int
        if logicalLine + 1 < lineIndex.lineCount,
           let next = lineIndex.startOffset(forLine: logicalLine + 1) {
            charEnd = next
        } else {
            charEnd = storageLength
        }
        let charRange = NSRange(location: charStart, length: max(0, charEnd - charStart))
        let glyphRange = layoutManager.glyphRange(forCharacterRange: charRange,
                                                  actualCharacterRange: nil)
        guard glyphRange.length > 0 else {
            // Empty trailing logical line — height = one default row.
            // Use the layout manager's *current* font default — single
            // source of truth, no re-derivation.
            if let font = textView.font {
                return layoutManager.defaultLineHeight(for: font)
            }
            return 0
        }
        layoutManager.ensureLayout(forGlyphRange: glyphRange)

        var height: CGFloat = 0
        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { fragRect, _, _, _, _ in
            height += fragRect.height
        }
        return height
    }

    /// Iterate every line fragment intersecting `yRange` in document
    /// coordinates. Used by the gutter's `draw(_:)`.
    ///
    /// Performance: `glyphIndexForPoint` + `enumerateLineFragments` is
    /// O(visible rows) under TextKit 1's incremental layout. The gutter
    /// only ever queries the dirty rect's y-range, never the full
    /// document.
    func fragments(in yRange: ClosedRange<CGFloat>) -> [LineFragmentInfo] {
        guard let textView = textView,
              let layoutManager = textView.layoutManager,
              let textContainer = textView.textContainer,
              let lineIndex = lineIndex else {
            return []
        }

        // Translate document-coord y range into text-container y range.
        let containerLow = max(0, yRange.lowerBound - topInset)
        let containerHigh = max(containerLow, yRange.upperBound - topInset)

        // Find the first glyph that lies inside (or just before) the
        // y range. `glyphIndex(for:in:)` returns a partial-fraction
        // match; we use the integer index of the fragment containing
        // the point.
        let probePoint = NSPoint(x: 0, y: containerLow)
        let firstGlyph = layoutManager.glyphIndex(for: probePoint, in: textContainer)
        let lastProbe = NSPoint(x: 0, y: containerHigh)
        let lastGlyph = layoutManager.glyphIndex(for: lastProbe, in: textContainer)
        let storageLength = textView.textStorage?.length ?? 0
        guard storageLength > 0 else {
            // Empty document — synthesise one fragment for line 0.
            let height = textView.font.map { layoutManager.defaultLineHeight(for: $0) } ?? 0
            return [LineFragmentInfo(
                logicalLine: 0,
                visualRowIndex: 0,
                isFirstFragmentOfLogicalLine: true,
                frame: NSRect(x: 0, y: topInset, width: textContainer.size.width, height: height)
            )]
        }

        let totalGlyphs = layoutManager.numberOfGlyphs
        let safeFirst = min(firstGlyph, max(0, totalGlyphs - 1))
        let safeLast = min(max(safeFirst, lastGlyph), max(0, totalGlyphs - 1))
        let glyphRange = NSRange(location: safeFirst, length: max(1, safeLast - safeFirst + 1))
        layoutManager.ensureLayout(forGlyphRange: glyphRange)

        var result: [LineFragmentInfo] = []
        var lastSeenLogicalLine: Int = -1

        layoutManager.enumerateLineFragments(forGlyphRange: glyphRange) { [weak self] fragRect, _, _, glyphSubRange, _ in
            guard let self = self else { return }
            // Translate fragment's first glyph back to a character index,
            // then to a logical line number.
            let firstCharIndex = layoutManager.characterIndexForGlyph(at: glyphSubRange.location)
            let logicalLineIdx = lineIndex.lineIndex(forOffset: firstCharIndex)
            let isFirst = logicalLineIdx != lastSeenLogicalLine
            let visualRowIndex = isFirst ? 0 : (result.last?.visualRowIndex ?? 0) + 1
            lastSeenLogicalLine = logicalLineIdx

            // Fragment y is in container coords; shift to document coords.
            let frameInDoc = NSRect(
                x: fragRect.minX,
                y: fragRect.minY + self.topInset,
                width: fragRect.width,
                height: fragRect.height
            )
            result.append(LineFragmentInfo(
                logicalLine: logicalLineIdx,
                visualRowIndex: visualRowIndex,
                isFirstFragmentOfLogicalLine: isFirst,
                frame: frameInDoc
            ))
        }

        // Special case — last logical line is empty (trailing newline).
        // `NSLayoutManager` does not produce a fragment for the
        // virtual empty trailing line, so we synthesise one if the
        // y-range extends past the last fragment.
        if let textStorage = textView.textStorage,
           textStorage.length > 0,
           let lastChar = (textView.string as NSString?).map({ $0.length - 1 }),
           lastChar >= 0 {
            let nsString = textView.string as NSString
            let trailingChar = nsString.character(at: lastChar)
            let endsWithBreak = (trailingChar == 0x0A || trailingChar == 0x0D)
            if endsWithBreak {
                let virtualLine = lineIndex.lineCount - 1
                let alreadyEmitted = result.contains(where: { $0.logicalLine == virtualLine })
                if !alreadyEmitted, let lastFrag = result.last {
                    let synthY = lastFrag.frame.maxY
                    let synthH = lastFrag.frame.height
                    if synthY <= yRange.upperBound + synthH {
                        result.append(LineFragmentInfo(
                            logicalLine: virtualLine,
                            visualRowIndex: 0,
                            isFirstFragmentOfLogicalLine: true,
                            frame: NSRect(
                                x: lastFrag.frame.minX,
                                y: synthY,
                                width: lastFrag.frame.width,
                                height: synthH
                            )
                        ))
                    }
                }
            }
        }

        return result
    }
}
