//
//  MarkdownFenceIndex.swift
//  Editorio
//
//  Fenced-code-block lines of the editor's text, so the viewport highlighter
//  knows whether the band it colours starts inside a code block. The band
//  starts at an arbitrary line: highlighted on its own, a closing fence reads
//  as an opening one and every block after it is coloured inside out (seen as
//  whole screens of code colour after Go To Line in 15 MB and 60 MB files).
//

import Foundation

/// A fence line (CommonMark: up to 3 spaces, then 3 or more "`" or "~").
struct MarkdownFence: Equatable, Sendable {
    let marker: UInt16
    let length: Int
    let hasInfo: Bool

    /// Parse one line (code units up to, not past, its newline).
    static func parse<C: Collection>(_ line: C) -> MarkdownFence? where C.Element: BinaryInteger {
        var index = line.startIndex
        var spaces = 0
        while index != line.endIndex, line[index] == 0x20 {
            spaces += 1
            if spaces > 3 { return nil }
            index = line.index(after: index)
        }
        guard index != line.endIndex else { return nil }
        let marker = UInt16(truncatingIfNeeded: line[index])
        guard marker == 0x60 || marker == 0x7E else { return nil }
        var length = 0
        while index != line.endIndex, UInt16(truncatingIfNeeded: line[index]) == marker {
            length += 1
            index = line.index(after: index)
        }
        guard length >= 3 else { return nil }
        var hasInfo = false
        while index != line.endIndex {
            let unit = UInt16(truncatingIfNeeded: line[index])
            if unit == 0x0A || unit == 0x0D { break }
            if unit != 0x20 && unit != 0x09 {
                hasInfo = true
                if marker == 0x60 && unit == 0x60 { return nil }  // "`" in a "`" fence's info: inline code
            }
            index = line.index(after: index)
        }
        return MarkdownFence(marker: marker, length: length, hasInfo: hasInfo)
    }

    func closes(_ open: MarkdownFence) -> Bool {
        marker == open.marker && length >= open.length && !hasInfo
    }
}

/// Fence lines of a text, kept current per edit.
struct MarkdownFenceIndex: Sendable {
    struct Mark: Sendable {
        var offset: Int  // UTF-16 start of the fence line
        let fence: MarkdownFence
    }

    private(set) var marks: [Mark]
    /// Opening line of a block already open where the text starts (the text
    /// is a window of a larger file), or nil.
    var leadingOpener: String? {
        didSet { leadingFence = leadingOpener.flatMap { MarkdownFence.parse(Array($0.utf16)) } }
    }
    private var leadingFence: MarkdownFence?

    init(_ text: String, leadingOpener: String? = nil) {
        marks = Self.scan(text.utf16, base: 0)
        self.leadingOpener = leadingOpener
        leadingFence = leadingOpener.flatMap { MarkdownFence.parse(Array($0.utf16)) }
    }

    /// The opening line of the block that is open at `offset` (a line
    /// start), or nil when `offset` is outside every code block.
    func opener(at offset: Int, in text: NSString) -> String? {
        var leading = leadingFence
        var open: Mark?
        for mark in marks {
            if mark.offset >= offset { break }
            if let fence = leading {
                if mark.fence.closes(fence) { leading = nil }
            } else if let current = open {
                if mark.fence.closes(current.fence) { open = nil }
            } else {
                open = mark
            }
        }
        if leading != nil { return leadingOpener }
        guard let open, open.offset < text.length else { return nil }
        let line = text.lineRange(for: NSRange(location: open.offset, length: 0))
        return text.substring(with: line).trimmingCharacters(in: .newlines)
    }

    /// Apply an edit: `range` (pre-edit) now holds `replacementLength` code
    /// units; `text` is the text after the edit. Rescans the edited lines (and
    /// the line after them: a fence can begin right after an inserted newline),
    /// shifts the later marks in place: O(log fences + later fences), no copy.
    mutating func replace(_ range: NSRange, replacementLength: Int, in text: NSString) {
        let delta = replacementLength - range.length
        let location = min(range.location, text.length)
        let span = Self.lines(of: NSRange(location: location, length: min(replacementLength + 1, text.length - location)), in: text)
        let oldEnd = NSMaxRange(range)
        let first = index(atOrAfter: span.location)
        var tail = index(atOrAfter: oldEnd)
        while tail < marks.count, marks[tail].offset + delta < NSMaxRange(span) { tail += 1 }
        for i in tail..<marks.count { marks[i].offset += delta }
        marks.replaceSubrange(first..<max(first, tail), with: Self.scan(text, in: span))
    }

    private func index(atOrAfter offset: Int) -> Int {
        var low = 0, high = marks.count
        while low < high {
            let mid = (low + high) / 2
            if marks[mid].offset < offset { low = mid + 1 } else { high = mid }
        }
        return low
    }

    /// The whole lines (split at "\n" only, as `scan` splits) holding `range`.
    static func lines(of range: NSRange, in text: NSString) -> NSRange {
        let before = text.range(of: "\n", options: .backwards, range: NSRange(location: 0, length: range.location))
        let start = before.location == NSNotFound ? 0 : NSMaxRange(before)
        let searchFrom = max(start, NSMaxRange(range) - 1)
        let after = text.range(of: "\n", options: [], range: NSRange(location: searchFrom, length: text.length - searchFrom))
        let end = after.location == NSNotFound ? text.length : NSMaxRange(after)
        return NSRange(location: start, length: end - start)
    }

    /// Fence lines starting in `range` (which starts at a line start).
    static func scan(_ text: NSString, in range: NSRange) -> [Mark] {
        guard range.length > 0 else { return [] }
        var units = [UInt16](repeating: 0, count: range.length)
        units.withUnsafeMutableBufferPointer { text.getCharacters($0.baseAddress!, range: range) }
        return scan(units, base: range.location)
    }

    /// Fence lines of `units`, whose first unit is at UTF-16 offset `base`
    /// (a line start). One pass; only lines that open with a marker are kept.
    static func scan<S: Sequence>(_ units: S, base: Int) -> [Mark] where S.Element == UInt16 {
        var found: [Mark] = []
        var line: [UInt16] = []
        var lineStart = base
        var position = base
        var collecting = true  // the line can still be a fence
        var candidate = false  // a "`" or "~" followed the indent
        for unit in units {
            defer { position += 1 }
            if unit == 0x0A {
                if candidate, let fence = MarkdownFence.parse(line) {
                    found.append(Mark(offset: lineStart, fence: fence))
                }
                line.removeAll(keepingCapacity: true)
                lineStart = position + 1
                collecting = true
                candidate = false
                continue
            }
            guard collecting else { continue }
            if !candidate {  // indent: at most 3 spaces, then the marker
                if unit == 0x60 || unit == 0x7E {
                    candidate = true
                } else if unit != 0x20 || line.count >= 3 {
                    collecting = false
                    continue
                }
            }
            if line.count < 4096 { line.append(unit) }
        }
        if candidate, let fence = MarkdownFence.parse(line) {
            found.append(Mark(offset: lineStart, fence: fence))
        }
        return found
    }
}
