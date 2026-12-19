//
//  EditorTextView+Content.swift
//  Editorio
//
//  Content loading, NSRange ↔ TextKit 2 conversions and display-only
//  (rendering) attributes for `EditorTextView`.
//

import AppKit

extension EditorTextView {

    // MARK: - Content

    /// Replace the whole text with plain `string` styled by `typingAttributes`.
    /// Undo registration is off: a load is never an edit the user steps back through.
    func setPlainContent(_ string: String) {
        var attributes = typingAttributes
        attributes[.paragraphStyle] = Self.plainParagraphStyle
        replaceAllContent(with: NSAttributedString(string: string, attributes: attributes))
    }

    /// Plain greedy word wrap. TextKit's standard line-break strategy pushes
    /// a lone last word down a row (and reflows Hangul); the source editor's
    /// row model (`StableHeightModel`) simulates the greedy wrap, so the text
    /// must break the same way or every jump lands short.
    static let plainParagraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byWordWrapping
        style.lineBreakStrategy = []
        return style.copy() as! NSParagraphStyle
    }()

    /// Replace everything shown with `content`, in linear time.
    ///
    /// RC-2 (2026-09-30): replacing a POPULATED storage's whole range with a
    /// many-run attributed string costs O(old runs × new runs) inside the run
    /// array (80 K → 80 K runs: 1,011 ms; into an EMPTY storage: 6 ms), and a
    /// 10 MB rendered preview has millions of runs. Emptying first, then
    /// inserting, is linear. The caret is carried across (clamped).
    func replaceAllContent(with content: NSAttributedString) {
        guard let storage = textStorage else { return }
        undoManager?.disableUndoRegistration()
        defer { undoManager?.enableUndoRegistration() }
        let caret = selectedRange().location
        isReloadingContent = true
        defer { isReloadingContent = false }
        if storage.length > 0 {
            storage.beginEditing()
            storage.replaceCharacters(in: NSRange(location: 0, length: storage.length), with: "")
            storage.endEditing()
        }
        storage.beginEditing()
        storage.replaceCharacters(in: NSRange(location: 0, length: 0), with: content)
        storage.endEditing()
        if caret != NSNotFound {
            setSelectedRange(NSRange(location: min(caret, content.length), length: 0))
        }
        contentDidReload()
    }

    /// Apply `attributes` to `range` of the stored text (syntax colours).
    func addAttributes(_ attributes: [NSAttributedString.Key: Any], range: NSRange) {
        guard let storage = textStorage, NSMaxRange(range) <= storage.length else { return }
        storage.addAttributes(attributes, range: range)
    }

    // MARK: - Ranges

    /// TextKit 2 range for a UTF-16 range, or nil when out of bounds.
    func textRange(for range: NSRange) -> NSTextRange? {
        let content = textContentManager
        let start = content.documentRange.location
        guard range.location >= 0,
              let from = content.location(start, offsetBy: range.location),
              let to = content.location(from, offsetBy: range.length) else { return nil }
        return NSTextRange(location: from, end: to)
    }

    /// UTF-16 offset of `location` from the document start.
    func offset(of location: NSTextLocation) -> Int {
        let content = textContentManager
        return content.offset(from: content.documentRange.location, to: location)
    }

    /// UTF-16 range of a TextKit 2 range.
    func nsRange(for textRange: NSTextRange) -> NSRange {
        let content = textContentManager
        let location = offset(of: textRange.location)
        return NSRange(location: location, length: content.offset(from: textRange.location, to: textRange.endLocation))
    }

    /// The laid-out viewport as a UTF-16 range, or nil before the first layout pass.
    var viewportCharacterRange: NSRange? {
        guard let viewport = textKit2LayoutManager.textViewportLayoutController.viewportRange else { return nil }
        let range = nsRange(for: viewport)
        return range.location >= 0 && range.length >= 0 ? range : nil
    }

    /// Frame of the zero-length segment at `offset` (its line), laying it out
    /// first. View coordinates.
    func segmentFrame(at offset: Int) -> NSRect? {
        let textLayout = textKit2LayoutManager
        guard let range = textRange(for: NSRange(location: max(0, min(offset, textLength)), length: 0)) else { return nil }
        textLayout.ensureLayout(for: range)
        guard let frame = textLayout.textSegmentFrame(in: range, type: .standard) else { return nil }
        return frame.offsetBy(dx: textContainerOrigin.x, dy: textContainerOrigin.y)
    }

    // MARK: - Rendering attributes (display only — find highlights)

    func addRenderingAttributes(_ attributes: [NSAttributedString.Key: Any], range: NSRange) {
        guard let textRange = textRange(for: range) else { return }
        let textLayout = textKit2LayoutManager
        for (key, value) in attributes {
            textLayout.addRenderingAttribute(key, value: value, for: textRange)
        }
    }

    func removeRenderingAttribute(_ key: NSAttributedString.Key, range: NSRange) {
        guard let textRange = textRange(for: range) else { return }
        textKit2LayoutManager.removeRenderingAttribute(key, for: textRange)
    }

    /// Redraw the text on screen after a rendering-attribute change. The
    /// views TextKit 2 has already drawn the laid-out text into are not
    /// always redrawn (a > 50 MB file showed its first screen without
    /// colours until the first scroll), so mark them all.
    func redisplayLaidOutText() {
        needsDisplay = true
        var views = subviews
        while let view = views.popLast() {
            view.needsDisplay = true
            views.append(contentsOf: view.subviews)
        }
    }
}

// MARK: - Accessibility range guard

/// RC-7 (2026-09-30): assistive technology issues position → range → string
/// sequences, and `AXRangeForPosition` between two lines can answer
/// `{NSNotFound, 0}`; passed on, `location + length` overflows. Only ranges
/// that cannot be valid are refused; finite out-of-bounds ranges keep
/// AppKit's own clamping.
extension EditorTextView {
    static func isRepresentable(_ range: NSRange) -> Bool {
        guard range.location != NSNotFound, range.location >= 0, range.length >= 0 else { return false }
        return !range.location.addingReportingOverflow(range.length).overflow
    }

    override func accessibilityString(for range: NSRange) -> String? {
        Self.isRepresentable(range) ? super.accessibilityString(for: range) : nil
    }

    override func accessibilityAttributedString(for range: NSRange) -> NSAttributedString? {
        Self.isRepresentable(range) ? super.accessibilityAttributedString(for: range) : nil
    }

    override func setAccessibilitySelectedTextRange(_ range: NSRange) {
        guard Self.isRepresentable(range) else { return }
        super.setAccessibilitySelectedTextRange(range)
    }

    override func accessibilityFrame(for range: NSRange) -> NSRect {
        Self.isRepresentable(range) ? super.accessibilityFrame(for: range) : .zero
    }
}

// MARK: - Segment frames

extension NSTextLayoutManager {
    /// Bounding rect of the text segments TextKit 2 reports for `range`
    /// (for an empty range: the caret-height rect at its location), or nil
    /// when nothing there is laid out. Layout-manager coordinates.
    func textSegmentFrame(in range: NSTextRange, type: NSTextLayoutManager.SegmentType) -> CGRect? {
        var union: CGRect?
        enumerateTextSegments(in: range, type: type, options: [.rangeNotRequired]) { _, rect, _, _ in
            union = union.map { $0.union(rect) } ?? rect
            return true
        }
        return union
    }
}
