//
//  PreviewRows.swift
//  Editorio
//
//  The rows of the rendered text: where each one is, and which characters it holds. The
//  preview lays out only what is on screen and guesses the rest, so its height changes while
//  the reader scrolls. These rows come from one layout of the whole text, off the main
//  thread, and stay the same until the text or the width changes.
//

import AppKit

struct PreviewRows {
    struct Row {
        /// UTF-16 offsets.
        let start: Int, end: Int
        let x: CGFloat, y: CGFloat
        let height: CGFloat
        /// From the row's top.
        let baseline: CGFloat
    }

    let rows: [Row]
    let height: CGFloat
    /// The lowest point up to a row, and the highest from it on: the cells of a table stand side by side.
    private let bottoms: [CGFloat]
    private let tops: [CGFloat]

    private init(_ rows: [Row]) {
        self.rows = rows
        var bottoms = rows.map { $0.y + $0.height }, tops = rows.map(\.y)
        for index in bottoms.indices.dropFirst() { bottoms[index] = max(bottoms[index], bottoms[index - 1]) }
        for index in tops.indices.dropLast().reversed() { tops[index] = min(tops[index], tops[index + 1]) }
        (self.bottoms, self.tops) = (bottoms, tops)
        height = bottoms.last ?? 0
    }

    /// The rows that can touch a stretch of the text's height.
    func range(from y: CGFloat, to end: CGFloat) -> Range<Int> {
        let first = Self.first(rows.count) { bottoms[$0] > y }
        return first..<max(first, Self.first(rows.count) { tops[$0] >= end })
    }

    /// The row that holds a character.
    func index(containing offset: Int) -> Int { max(0, Self.first(rows.count) { rows[$0].start > offset } - 1) }

    /// The first row at a height.
    func index(at y: CGFloat) -> Int { min(max(0, rows.count - 1), Self.first(rows.count) { bottoms[$0] > y }) }

    private static func first(_ count: Int, where test: (Int) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let mid = (low + high) / 2
            if test(mid) { high = mid } else { low = mid + 1 }
        }
        return low
    }

    // MARK: - Layout, off the main thread

    /// `usesTextKit2` says which text system shows the text: the first one lays out tables.
    static func build(_ text: NSAttributedString, width: CGFloat, padding: CGFloat, usesTextKit2: Bool) -> PreviewRows {
        usesTextKit2 ? typeset(text, width: width) : layOut(text, width: width, padding: padding)
    }

    private static func layOut(_ text: NSAttributedString, width: CGFloat, padding: CGFloat) -> PreviewRows {
        let copy = NSMutableAttributedString(attributedString: text)
        copy.enumerateAttribute(.attachment, in: NSRange(location: 0, length: copy.length)) { value, range, _ in
            guard let image = value as? InlineImageAttachment else { return }  // its cell belongs to the main thread
            let stand = NSTextAttachment()
            stand.image = NSImage(size: NSSize(width: 1, height: 1))
            stand.bounds = image.fittedBounds(lineWidth: width)
            copy.addAttribute(.attachment, value: stand, range: range)
        }
        limitBars(in: copy, width: width)
        let storage = NSTextStorage(attributedString: copy), manager = NSLayoutManager()
        manager.limitsLayoutForSuspiciousContents = false
        let container = NSTextContainer(size: NSSize(width: width + 2 * padding, height: .greatestFiniteMagnitude))
        container.lineFragmentPadding = padding
        manager.addTextContainer(container)
        storage.addLayoutManager(manager)
        manager.ensureLayout(for: container)
        var rows: [Row] = []
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { rect, used, _, glyphs, _ in
            let characters = manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
            rows.append(Row(start: characters.location, end: NSMaxRange(characters), x: used.minX, y: rect.minY,
                            height: rect.height, baseline: manager.location(forGlyphAt: glyphs.location).y))
        }
        return PreviewRows(rows)
    }

    /// AppKit's layout never ends once the bars of nested quotes are wider than the text: the innermost
    /// ones go, so that some room stays.
    private static func limitBars(in text: NSMutableAttributedString, width: CGFloat) {
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let style = value as? NSParagraphStyle, style.textBlocks.count > 1 else { return }
            var room = width - 40
            let kept = style.textBlocks.prefix { block in
                if !(block is NSTextTableBlock) {
                    room -= [.margin, .border, .padding].map { block.width(for: $0, edge: .minX) }.reduce(0, +)
                }
                return room > 0
            }
            guard kept.count < style.textBlocks.count, let narrow = style.mutableCopy() as? NSMutableParagraphStyle else { return }
            narrow.textBlocks = Array(kept)
            text.addAttribute(.paragraphStyle, value: narrow, range: range)
        }
    }

    /// One paragraph at a time, on all cores: the way the second text system lays them out.
    private static func typeset(_ text: NSAttributedString, width: CGFloat) -> PreviewRows {
        let string = text.string as NSString
        var starts = [0]
        while starts.last! < string.length { starts.append(NSMaxRange(string.paragraphRange(for: NSRange(location: starts.last!, length: 0)))) }
        let count = starts.count - 1, parts = min(max(1, count), ProcessInfo.processInfo.activeProcessorCount * 4)
        var found = [[Row]](repeating: [], count: parts)
        found.withUnsafeMutableBufferPointer { results in
            nonisolated(unsafe) let results = results
            DispatchQueue.concurrentPerform(iterations: parts) { part in
                let typesetter = PreviewTypesetter(width: width)
                var rows: [Row] = [], y: CGFloat = 0
                for index in (count * part / parts)..<(count * (part + 1) / parts) {
                    autoreleasepool {
                        typesetter.add(text, NSRange(location: starts[index], length: starts[index + 1] - starts[index]), at: &y, to: &rows)
                    }
                }
                results[part] = rows
            }
        }
        var rows: [Row] = [], y: CGFloat = 0
        for part in found {
            rows += part.map { Row(start: $0.start, end: $0.end, x: $0.x, y: $0.y + y, height: $0.height, baseline: $0.baseline) }
            y = rows.last.map { $0.y + $0.height } ?? 0
        }
        return PreviewRows(rows)
    }
}

/// Lays out paragraphs with Core Text.
private final class PreviewTypesetter {
    private let width: CGFloat
    private let manager = NSLayoutManager()
    private var heights: [NSFont: (height: CGFloat, ascent: CGFloat)] = [:]

    init(width: CGFloat) { self.width = width }

    func add(_ text: NSAttributedString, _ range: NSRange, at y: inout CGFloat, to rows: inout [PreviewRows.Row]) {
        let part = NSMutableAttributedString(attributedString: text.attributedSubstring(from: range))
        let style = part.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle ?? .default
        PreviewLine.giveImagesTheirSize(in: part, width: width)
        let typesetter = CTTypesetterCreateWithAttributedString(part)
        let right = style.tailIndent > 0 ? style.tailIndent : width + style.tailIndent
        y += style.paragraphSpacingBefore
        var start = 0
        while start < range.length {
            let indent = start == 0 ? style.firstLineHeadIndent : style.headIndent
            let clips = style.lineBreakMode == .byClipping
            let length = clips ? range.length - start
                : max(1, CTTypesetterSuggestLineBreakWithOffset(typesetter, start, max(1, right - indent), indent))
            let metrics = metrics(of: part, NSRange(location: start, length: min(length, range.length - start)))
            let height = metrics.height + style.lineSpacing
            rows.append(.init(start: range.location + start, end: range.location + start + length, x: indent, y: y,
                              height: height, baseline: metrics.ascent))
            start += length
            y += height
        }
        y += style.paragraphSpacing
    }

    private func metrics(of text: NSAttributedString, _ range: NSRange) -> (height: CGFloat, ascent: CGFloat) {
        var ascent: CGFloat = 0, below: CGFloat = 0
        text.enumerateAttributes(in: range, options: .longestEffectiveRangeNotRequired) { attributes, _, _ in
            if let image = attributes[.attachment] as? InlineImageAttachment {
                return ascent = max(ascent, image.fittedBounds(lineWidth: width).height)
            }
            let font = attributes[.font] as? NSFont ?? .systemFont(ofSize: 12)
            let known = heights[font] ?? (manager.defaultLineHeight(for: font), font.ascender)
            heights[font] = known
            ascent = max(ascent, known.ascent)
            below = max(below, known.height - known.ascent)
        }
        return (max(1, ascent + below), ascent)
    }
}

/// A row as Core Text sees it.
enum PreviewLine {
    /// Core Text gives a picture no room of its own.
    static func giveImagesTheirSize(in text: NSMutableAttributedString, width: CGFloat) {
        text.enumerateAttribute(.attachment, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let image = value as? InlineImageAttachment else { return }
            var callbacks = CTRunDelegateCallbacks(version: kCTRunDelegateCurrentVersion, dealloc: { $0.deallocate() }, getAscent: { _ in 0 },
                                                   getDescent: { _ in 0 }, getWidth: { $0.assumingMemoryBound(to: CGFloat.self).pointee })
            let room = UnsafeMutablePointer<CGFloat>.allocate(capacity: 1)
            room.initialize(to: image.fittedBounds(lineWidth: width).width)
            guard let delegate = CTRunDelegateCreate(&callbacks, room) else { return room.deallocate() }
            text.addAttribute(kCTRunDelegateAttributeName as NSAttributedString.Key, value: delegate, range: range)
        }
    }
}
