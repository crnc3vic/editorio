//
//  MinimapRowWalk.swift
//  Editorio
//
//  The wrap itself: one pass over the characters, the same for each kind of text.
//  A row ends at the last place that allows it; a word longer than a row is cut
//  at the edge. Spaces hang over the edge, as in the text views.
//

import AppKit

enum MinimapRowWalk {
    typealias Mark = MinimapRowIndex.Mark

    /// Where the characters of one row are, for a character that takes room of its own.
    struct Advance {
        private var joined = false
        private var openFlag = false

        /// The width of a character after the ones before it, or nil for a part of the character before.
        @inline(__always)
        mutating func width(of scalar: UInt32, _ kind: MinimapLineBreaks.Class, in table: MinimapWrap.Table) -> Double? {
            if scalar < 0x300 { joined = false; openFlag = false; return Double(table.advance(scalar)) }
            return wide(scalar, kind, table)
        }

        private mutating func wide(_ scalar: UInt32, _ kind: MinimapLineBreaks.Class, _ table: MinimapWrap.Table) -> Double? {
            if scalar == 0x200D { joined = true; return nil }
            if kind == .mark { return nil }
            defer { joined = false }
            if joined, scalar >= 0x2190 { return nil }  // a joined emoji
            if scalar >= 0x1F1E6, scalar <= 0x1F1FF {  // two letters are one flag
                openFlag.toggle()
                return openFlag ? Double(table.advance(scalar)) : nil
            }
            openFlag = false
            return Double(table.advance(scalar))
        }
    }

    @inline(__always)
    static func run<Units: MinimapUnits>(_ source: Units, from start: Mark, to end: Int, wrap: MinimapWrap,
                                         onRow: (Mark) -> Bool) -> Mark {
        var units = source
        let table = wrap.table, asciiWidth = table.ascii, asciiClass = table.asciiClass
        let limit = wrap.width + 0.01, tab = wrap.tabWidth
        var current = start
        var at = start.unit, utf16 = start.utf16
        var x = 0.0
        var before = MinimapLineBreaks.Class.quote  // nothing breaks at the start of a row
        var afterNumber = false
        var breakUnit = -1, breakUTF16 = 0, breakX = 0.0
        var spaceUnit = -1, spaceUTF16 = 0, spaceX = 0.0  // after the spaces just read
        var beforeSpace = MinimapLineBreaks.Class.letter
        var startsWord = true
        var advance = Advance()

        @inline(__always) func isDigit(_ offset: Int) -> Bool {
            offset < end && units.character(at: offset, end: end).scalar &- 0x30 < 10
        }

        while at < end {
            let (scalar, count) = units.character(at: at, end: end)
            if scalar < 0x20 || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029, scalar != 0x09 {
                guard scalar == 0x0A || scalar == 0x0D || scalar >= 0x85 else {  // no width
                    at += count
                    utf16 += 1
                    continue
                }
                at += count
                utf16 += 1
                if scalar == 0x0D, at < end, units.character(at: at, end: end).scalar == 0x0A { at += 1; utf16 += 1 }
                current = Mark(unit: at, utf16: utf16, row: current.row + 1)
                guard onRow(current) else { return current }
                x = 0
                before = .quote
                breakUnit = -1
                spaceUnit = -1
                startsWord = true
                continue
            }
            let kind = scalar < 0x80 ? asciiClass[Int(scalar)] : table.lineBreakClass(scalar)
            let length = scalar < 0x10000 ? 1 : 2
            if kind == .complex {
                guard let next = typeset(&units, from: &current, to: end, wrap: wrap, onRow: onRow) else { return current }
                (at, utf16) = next
                continue  // at the end of the line
            }
            if kind == .space {
                if scalar == 0x09 { x += tab - x.truncatingRemainder(dividingBy: tab) } else { x += Double(table.advance(scalar)) }
                at += count
                utf16 += length
                if spaceUnit < 0 { beforeSpace = before }
                (spaceUnit, spaceUTF16, spaceX) = (at, utf16, x)
                afterNumber = false
                continue
            }
            let width: Double
            if scalar < 0x80 {
                width = Double(asciiWidth[Int(scalar)])
            } else if let own = advance.width(of: scalar, kind, in: table) {
                width = own
            } else {
                at += count
                utf16 += length
                continue
            }
            if spaceUnit >= 0 {
                // " .5" is a number, " ." is not.
                let startsNumber = kind == .closing && scalar < 0x40 && scalar != 0x29 && isDigit(at + count)
                if MinimapLineBreaks.allowsSpace(between: beforeSpace, and: kind, beforeDigit: startsNumber) {
                    (breakUnit, breakUTF16, breakX) = (spaceUnit, spaceUTF16, spaceX)
                }
                spaceUnit = -1
                startsWord = true
            } else {
                if MinimapLineBreaks.allows(before, kind, afterNumber: afterNumber, startsWord: startsWord),
                   !(before == .sign && kind == .opening && isDigit(at + count)) {  // "+(4)" is a number too
                    (breakUnit, breakUTF16, breakX) = (at, utf16, x)
                }
                startsWord = startsWord && at == current.unit
            }
            if x + width > limit, x > 0 {
                if breakUnit > current.unit, x - breakX + width <= limit {
                    current = Mark(unit: breakUnit, utf16: breakUTF16, row: current.row + 1)
                    x -= breakX
                } else {
                    current = Mark(unit: at, utf16: utf16, row: current.row + 1)
                    x = 0
                }
                breakUnit = -1
                guard onRow(current) else { return current }
            }
            x += width
            at += count
            utf16 += length
            before = kind
            afterNumber = kind == .digit || (afterNumber && (kind == .closing || kind == .brace || kind == .slash))
        }
        current.utf16 = utf16
        return current
    }

    // MARK: - Joined scripts

    private static let typesetUnits = 8192

    /// Wraps the rest of the line with a typesetter, from the row in `row`. The place where the line
    /// ends, or nil when `onRow` stopped.
    private static func typeset<Units: MinimapUnits>(_ units: inout Units, from row: inout Mark, to end: Int, wrap: MinimapWrap,
                                                     onRow: (Mark) -> Bool) -> (unit: Int, utf16: Int)? {
        while true {
            var text: [UInt16] = [], offsets: [Int] = []  // the unit offset of each UTF-16 unit
            var at = row.unit, isLineEnd = true
            while at < end {
                let (scalar, count) = units.character(at: at, end: end)
                if scalar == 0x0A || scalar == 0x0D || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029 { break }
                if text.count >= typesetUnits { isLineEnd = false; break }
                for unit in String(Unicode.Scalar(scalar) ?? "\u{FFFD}").utf16 {
                    text.append(unit)
                    offsets.append(at)
                }
                at += count
            }
            let start = row.utf16
            let string = NSAttributedString(string: String(decoding: text, as: UTF16.self), attributes: [.font: wrap.font])
            let typesetter = CTTypesetterCreateWithAttributedString(string)
            var index = 0
            while true {
                index += max(1, CTTypesetterSuggestLineBreak(typesetter, index, wrap.width))
                guard index < text.count else { break }
                row = Mark(unit: offsets[index], utf16: start + index, row: row.row + 1)
                guard onRow(row) else { return nil }
                if !isLineEnd, index > typesetUnits / 2 { break }  // read on from this row
            }
            if isLineEnd { return (at, start + text.count) }
        }
    }
}
