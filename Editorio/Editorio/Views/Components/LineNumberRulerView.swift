//
//  LineNumberRulerView.swift
//  Editorio
//
//  gutter / editor vertical alignment.
//  This view is a **pure function of `LineLayout`**.
//  It does not compute y-positions, does not know about fonts, and
//  does not step rows at a fixed cadence. Every y it paints comes
//  from `lineLayout.fragments(in:)` — the same source the editor
//  consults for its own row painting.
//
//  Contracts (enforced by static tests in `LineNumberingEnforcementTests`):
//   * No `i * rowHeight` or `i * lineHeight` math anywhere in this file.
//   * No reads of `NSFont.ascender` / `descender` / `leading` /
//     `lineHeight` / `xHeight`.
//   * Exactly one `LineLayout` implementation file (this is *not* it —
//     the implementation lives in `Models/LineLayout.swift`).
//   * No vertical divider painted on the gutter's right edge.
//
//  Coordinate system: gutter shares the editor's text-container y
//  origin. The gutter's frame's y matches the editor's frame's y, the
//  scroll view scrolls both, and a fragment whose document y is `Y`
//  is drawn by the gutter at `Y - bounds.origin.y`.
//

import Cocoa

/// Source of truth for "how many logical lines are there?"
/// Implemented by `SourceViewController` (live) and by mock harnesses
/// (tests). Kept on this protocol so `LineLayout` depends only on a
/// minimal contract.
protocol LineIndexProvider: AnyObject {
    var lineIndex: LineIndex { get }
}

/// Custom-drawn gutter. The drawing path is *only* a `for` over
/// `lineLayout.fragments(in:)` — there is no per-row arithmetic.
final class LineNumberGutterView: NSView {

    // MARK: - Coordinate System

    override var isFlipped: Bool { true }

    // MARK: - Inputs

    /// **The** layout authority. The gutter has no other source of
    /// y-coordinates. Set by `SourceViewController` immediately after
    /// the gutter is created and never replaced.
    weak var lineLayout: LineLayout?

    /// Foreground color for inactive line numbers.
    var lineNumberColor: NSColor = .tertiaryLabelColor { didSet { needsDisplay = true } }

    /// Foreground color for the active (caret-containing) line numbers.
    var activeLineNumberColor: NSColor = .secondaryLabelColor { didSet { needsDisplay = true } }

    /// Background color (matches editor / theme).
    var gutterBackgroundColor: NSColor = .clear { didSet { needsDisplay = true } }

    /// Set of 1-indexed line numbers that should be rendered with
    /// `activeLineNumberColor`.
    var activeLineNumbers: Set<Int> = [] {
        didSet {
            guard activeLineNumbers != oldValue else { return }
            needsDisplay = true
        }
    }

    /// Font for line numbers. Not used to compute y; only to draw glyphs.
    /// Set by `SourceViewController` to match the editor's current size.
    var font: NSFont = .monospacedSystemFont(ofSize: 11, weight: .regular) {
        didSet {
            guard font != oldValue else { return }
            invalidateIntrinsicContentSize()
            needsDisplay = true
        }
    }

    /// Padding between the rightmost digit and the right edge.
    var rightPadding: CGFloat = 12

    // MARK: - Derived state — single expression for the whole app

    /// **The** line count for this gutter. Reads through to `LineLayout`.
    func numberOfLines() -> Int {
        return lineLayout?.logicalLineCount ?? 1
    }

    /// **The** content height. Mirrors the editor's content height
    /// because both come from the same `LineLayout`.
    var contentHeight: CGFloat {
        return lineLayout?.totalHeight ?? 0
    }

    /// y-coordinate of the top of 1-indexed line `n` in **gutter-local**
    /// coordinates (already adjusted for `bounds.origin.y`). Returns
    /// `nil` if the line doesn't exist.
    func y(forLineNumber n: Int) -> CGFloat? {
        guard let layout = lineLayout else { return nil }
        return layout.yTop(forLogicalLine: n - 1)
    }

    /// Test hook — y of the rendered number for visual row `row`
    /// (0-indexed within the *visible* range). The "rendered number"
    /// here means: the number drawn at the first fragment in or after
    /// the visible y range.
    func renderedNumber(forVisualRow row: Int) -> Int {
        let visible = visibleLineRange
        guard !visible.isEmpty, row >= 0, row < visible.count else { return 0 }
        return visible.lowerBound + row
    }

    /// Half-open range of 1-indexed logical line numbers visible in the
    /// gutter's `visibleRect`.
    var visibleLineRange: Range<Int> {
        guard let layout = lineLayout else { return 0..<0 }
        let visible = visibleRect
        let yRange = visible.minY...max(visible.minY, visible.maxY)
        let frags = layout.fragments(in: yRange).filter { $0.isFirstFragmentOfLogicalLine }
        guard let first = frags.first?.logicalLine,
              let last = frags.last?.logicalLine else { return 0..<0 }
        return (first + 1)..<(last + 2)
    }

    // MARK: - Layout

    /// Resize this view to the layout's `totalHeight` and request redraw.
    /// Called by `SourceViewController` inside the same `CATransaction`
    /// as the editor's content-size update so the two cannot disagree
    /// mid-frame.
    func sizeToContentHeight() {
        var newFrame = frame
        newFrame.size.height = contentHeight
        if newFrame != frame {
            frame = newFrame
        }
        invalidateIntrinsicContentSize()
        needsDisplay = true
    }

    /// Returns the gutter container width necessary to fit the largest
    /// expected line number.
    var widthForCurrentLineCount: CGFloat {
        let digits = max(2, String(numberOfLines()).count)
        let sample = String(repeating: "8", count: digits) as NSString
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let measured = sample.size(withAttributes: attrs).width
        return ceil(measured + rightPadding + 8)
    }

    override var intrinsicContentSize: NSSize {
        return NSSize(width: NSView.noIntrinsicMetric, height: contentHeight)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        // Background.
        gutterBackgroundColor.setFill()
        dirtyRect.fill()

        guard let layout = lineLayout else { return }

        // Iterate fragments in the dirty y range — document coords are
        // gutter-local because the gutter shares the document view's
        // origin (the gutter is a sibling of the textView inside the
        // scroll view's document chain).
        let yRange = dirtyRect.minY...max(dirtyRect.minY, dirtyRect.maxY)
        let inactiveAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: lineNumberColor,
        ]
        let activeAttrs: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: activeLineNumberColor,
        ]

        let viewWidth = bounds.width
        for fragment in layout.fragments(in: yRange) {
            // Wrapped rows produce no number — only the FIRST visual
            // row of a logical line gets a number. This is the soft-wrap
            // alignment guarantee.
            guard fragment.isFirstFragmentOfLogicalLine else { continue }

            let lineNumber = fragment.logicalLine + 1
            let attrs = activeLineNumbers.contains(lineNumber) ? activeAttrs : inactiveAttrs
            let text = "\(lineNumber)" as NSString
            let textSize = text.size(withAttributes: attrs)
            let x = viewWidth - textSize.width - rightPadding
            // y is the same y the editor painted this fragment at —
            // queried from the same `LineLayout`. Pixel-perfect
            // alignment is automatic because the values are literally
            // the same number.
            let y = fragment.frame.minY + (fragment.frame.height - textSize.height) / 2
            text.draw(at: NSPoint(x: x, y: y), withAttributes: attrs)
        }
    }
}
