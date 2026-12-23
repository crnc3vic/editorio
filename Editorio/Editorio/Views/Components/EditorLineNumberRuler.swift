//
//  EditorLineNumberRuler.swift
//  Editorio
//
//  Line-number gutter for `EditorTextView`, drawn as the scroll view's
//  vertical ruler. Only the fragments TextKit 2 has laid out in the viewport
//  are numbered, so the cost per redraw is O(visible lines · log lines).
//

import AppKit

/// Line breaks of the text, kept current with O(lines after the edit) work
/// per edit — a memmove-sized shift, independent of how much text there is.
/// A break is "\n", "\r" or "\r\n" (one break), as in `LineIndex`, so the
/// gutter and the status bar's `Ln` count the same lines.
struct EditorLineStarts: Sendable {
    /// UTF-16 offset of each break's last unit. Line n (0-based) starts after break n-1.
    private(set) var breaks: [Int] = []

    init(_ text: NSString) {
        breaks = Self.scan(text, in: NSRange(location: 0, length: text.length))
    }

    var lineCount: Int { breaks.count + 1 }

    /// 1-based line holding `offset`.
    func lineNumber(at offset: Int) -> Int {
        indexOfFirst(atOrAfter: offset) + 1  // breaks strictly before `offset`
    }

    /// Apply an edit: `range` (pre-edit) now holds `replacementLength` units of
    /// `text` (the text after the edit). The unit before and after the edit
    /// are scanned again: an edit can split or join a "\r\n".
    mutating func replace(_ range: NSRange, replacementLength: Int, in text: NSString) {
        let start = max(0, range.location - 1)
        let end = min(text.length, range.location + replacementLength + 1)
        let first = indexOfFirst(atOrAfter: start)
        let last = indexOfFirst(atOrAfter: NSMaxRange(range) + 1)
        let delta = replacementLength - range.length
        if delta != 0 {
            for i in last..<breaks.count { breaks[i] += delta }
        }
        let rescanned = end > start ? Self.scan(text, in: NSRange(location: start, length: end - start)) : []
        breaks.replaceSubrange(first..<last, with: rescanned)
    }

    private func indexOfFirst(atOrAfter offset: Int) -> Int {
        var low = 0, high = breaks.count
        while low < high {
            let mid = (low + high) / 2
            if breaks[mid] < offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    private static func scan(_ text: NSString, in range: NSRange) -> [Int] {
        var result: [Int] = []
        let chunk = 64 * 1024
        let buffer = UnsafeMutablePointer<unichar>.allocate(capacity: chunk)
        defer { buffer.deallocate() }
        var position = range.location
        while position < NSMaxRange(range) {
            let length = min(chunk, NSMaxRange(range) - position)
            text.getCharacters(buffer, range: NSRange(location: position, length: length))
            var i = 0
            while i < length {
                let unit = buffer[i]
                if unit == 0x0A {
                    result.append(position + i)
                } else if unit == 0x0D {
                    let at = position + i + 1
                    let next: unichar = i + 1 < length ? buffer[i + 1] : (at < text.length ? text.character(at: at) : 0)
                    if next != 0x0A { result.append(position + i) }  // "\r\n" breaks at its "\n"
                }
                i += 1
            }
            position += length
        }
        return result
    }
}

final class EditorLineNumberRuler: NSRulerView {
    private weak var textView: EditorTextView?

    var font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) { didSet { updateThickness() } }
    var textColor = NSColor.secondaryLabelColor { didSet { needsDisplay = true } }
    var highlightSelectedLine = true { didSet { needsDisplay = true } }
    var drawSeparator = false { didSet { needsDisplay = true } }
    var leadingInset: CGFloat = 6 { didSet { updateThickness() } }
    var trailingInset: CGFloat = 6 { didSet { updateThickness() } }
    var minimumThickness: CGFloat = 36 { didSet { updateThickness() } }
    /// Lines of the file above the text shown (a window of a memory-mapped file).
    private(set) var lineNumberBase = 0
    /// Lines of that whole file, 0 for a text in memory. The gutter has room for the last one from the
    /// start: a gutter that grows on the way down wraps the text anew.
    private var fileLineCount = 0

    init(textView: EditorTextView) {
        self.textView = textView
        super.init(scrollView: textView.enclosingScrollView, orientation: .verticalRuler)
        clientView = textView
        clipsToBounds = true  // labels and fills stay in the gutter
        ruleThickness = minimumThickness
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var isFlipped: Bool { true }
    override var requiredThickness: CGFloat { ruleThickness }

    func numberLines(from base: Int, of total: Int) {
        guard (base, total) != (lineNumberBase, fileLineCount) else { return }
        (lineNumberBase, fileLineCount) = (base, total)
        updateThickness()
    }

    /// Widen to fit the largest line number. While the lines are counted the width stays.
    func updateThickness() {
        needsDisplay = true
        guard fileLineCount > 0 || textView?.lineStarts != nil else { return }
        let lines = max(fileLineCount, lineNumberBase + (textView?.lineStarts?.lineCount ?? 1))
        let digits = String(repeating: "8", count: max(2, String(lines).count)) as NSString
        let width = ceil(digits.size(withAttributes: [.font: font]).width) + leadingInset + trailingInset
        let thickness = max(minimumThickness, width)
        if abs(thickness - ruleThickness) > 0.5 { ruleThickness = thickness }
    }

    func textDidChange() {
        updateThickness()
    }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let textView else { return }
        // AppKit can pass a rect as wide as the whole scroll view, and the
        // ruler can sit over the clip view: filling all of it paints over the
        // text. Fill the gutter only.
        textView.backgroundColor.setFill()
        rect.intersection(bounds).fill()
        guard let lineStarts = textView.lineStarts else { return }  // still building
        if drawSeparator {
            NSColor.separatorColor.setFill()
            NSRect(x: bounds.maxX - 1, y: rect.minY, width: 1, height: rect.height).fill()
        }
        let textLayout = textView.textKit2LayoutManager
        guard let viewport = textLayout.textViewportLayoutController.viewportRange else { return }
        let visible = textView.visibleRect
        let caretLine = highlightSelectedLine ? lineStarts.lineNumber(at: textView.selectedRange().location) : -1
        let origin = textView.textContainerOrigin
        let normal: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: textColor]
        let current: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.labelColor]
        textLayout.enumerateTextLayoutFragments(from: viewport.location, options: []) { fragment in
            let frame = fragment.layoutFragmentFrame.offsetBy(dx: origin.x, dy: origin.y)
            if frame.minY > visible.maxY { return false }
            if frame.maxY >= visible.minY, let line = fragment.textLineFragments.first {
                let offset = textView.offset(of: fragment.rangeInElement.location)
                let number = lineStarts.lineNumber(at: offset)  // in the shown text
                drawLabel(number, line: line, in: frame, attributes: number == caretLine ? current : normal)
                // Text ending in a line break: the empty last line is an extra
                // line fragment of the last paragraph, not a fragment of its own.
                if let extra = fragment.textLineFragments.last, fragment.textLineFragments.count > 1,
                   extra.characterRange.length == 0, number < lineStarts.lineCount,
                   fragment.rangeInElement.endLocation.compare(viewport.endLocation) != .orderedAscending {
                    let last = lineStarts.lineCount
                    drawLabel(last, line: extra, in: frame, attributes: last == caretLine ? current : normal)
                }
            }
            return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
        }
    }

    private func drawLabel(_ number: Int, line: NSTextLineFragment, in frame: NSRect,
                           attributes: [NSAttributedString.Key: Any]) {
        guard let textView else { return }
        let label = String(lineNumberBase + number) as NSString
        let size = label.size(withAttributes: attributes)
        let lineBounds = line.typographicBounds
        let yInView = frame.minY + lineBounds.minY + (lineBounds.height - size.height) / 2
        let y = convert(NSPoint(x: 0, y: yInView), from: textView).y
        label.draw(at: NSPoint(x: ruleThickness - trailingInset - size.width, y: y), withAttributes: attributes)
    }
}
