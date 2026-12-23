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

    /// The row that is being filled.
    private struct Row {
        var x = 0.0
        /// The character before; nothing breaks at the start of a row.
        var before = MinimapLineBreaks.Class.quote
        var startsWord = true
        /// The last place where the row can end, and its x.
        var breakUnit = -1, breakUTF16 = 0, breakX = 0.0
        /// The place after the spaces just read, and the character before them.
        var spaceUnit = -1, spaceUTF16 = 0, spaceX = 0.0
        var beforeSpace = MinimapLineBreaks.Class.letter

        @inline(__always)
        mutating func addSpace(_ width: Double, endUnit: Int, endUTF16: Int) {
            x += width
            if spaceUnit < 0 { beforeSpace = before }
            (spaceUnit, spaceUTF16, spaceX) = (endUnit, endUTF16, x)
        }

        /// The row can end before the character at `unit`, after the spaces if there are any.
        @inline(__always)
        mutating func allowBreak(unit: Int, utf16: Int) {
            (breakUnit, breakUTF16, breakX) = spaceUnit >= 0 ? (spaceUnit, spaceUTF16, spaceX) : (unit, utf16, x)
        }

        /// Where the row ends when a character of `width` at `unit` does not fit any more: at the last
        /// place that allows it, or before that character. The rest goes on in the next row.
        @inline(__always)
        mutating func end(before unit: Int, _ utf16: Int, width: Double, limit: Double, start: Int) -> (unit: Int, utf16: Int) {
            defer { breakUnit = -1 }
            guard breakUnit > start, x - breakX + width <= limit else {
                x = 0
                return (unit, utf16)
            }
            x -= breakX
            return (breakUnit, breakUTF16)
        }
    }

    /// The end of a line, or a character without width: how many units it takes, and whether the line ends.
    @inline(__always)
    private static func control<Units: MinimapUnits>(_ units: inout Units, _ scalar: UInt32, at: Int, count: Int, end: Int) -> (units: Int, endsLine: Bool) {
        guard scalar == 0x0A || scalar == 0x0D || scalar >= 0x85 else { return (count, false) }
        let isPair = scalar == 0x0D && at + count < end && units.character(at: at + count, end: end).scalar == 0x0A
        return (isPair ? count + 1 : count, true)
    }

    @inline(__always)
    static func run<Units: MinimapUnits>(_ source: Units, from start: Mark, to end: Int, wrap: MinimapWrap,
                                         onRow: (Mark) -> Bool) -> Mark {
        var units = source
        let table = wrap.table, asciiWidth = table.ascii, asciiClass = table.asciiClass
        let limit = wrap.width + 0.01, tab = wrap.tabWidth
        var current = start, at = start.unit, utf16 = start.utf16
        var row = Row(), afterNumber = false, advance = Advance()

        @inline(__always) func isDigit(_ offset: Int) -> Bool {
            offset < end && units.character(at: offset, end: end).scalar &- 0x30 < 10
        }

        while at < end {
            let (scalar, count) = units.character(at: at, end: end)
            if scalar < 0x20 || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029, scalar != 0x09 {
                let control = control(&units, scalar, at: at, count: count, end: end)
                at += control.units
                utf16 += control.endsLine ? control.units - count + 1 : 1
                guard control.endsLine else { continue }
                current = Mark(unit: at, utf16: utf16, row: current.row + 1)
                guard onRow(current) else { return current }
                row = Row()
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
                at += count
                utf16 += length
                row.addSpace(scalar == 0x09 ? tab - row.x.truncatingRemainder(dividingBy: tab) : Double(table.advance(scalar)), endUnit: at, endUTF16: utf16)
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
            if row.spaceUnit >= 0 {
                // " .5" is a number, " ." is not.
                let startsNumber = kind == .closing && scalar < 0x40 && scalar != 0x29 && isDigit(at + count)
                if MinimapLineBreaks.allowsSpace(between: row.beforeSpace, and: kind, beforeDigit: startsNumber) { row.allowBreak(unit: at, utf16: utf16) }
                row.spaceUnit = -1
                row.startsWord = true
            } else {
                if MinimapLineBreaks.allows(row.before, kind, afterNumber: afterNumber, startsWord: row.startsWord)
                    && !(row.before == .sign && kind == .opening && isDigit(at + count)) {  // "+(4)" is a number too
                    row.allowBreak(unit: at, utf16: utf16)
                }
                row.startsWord = row.startsWord && at == current.unit
            }
            if row.x + width > limit, row.x > 0 {
                let next = row.end(before: at, utf16, width: width, limit: limit, start: current.unit)
                current = Mark(unit: next.unit, utf16: next.utf16, row: current.row + 1)
                guard onRow(current) else { return current }
            }
            row.x += width
            at += count
            utf16 += length
            row.before = kind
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
        var piece = typesetUnits
        while true {
            let first = row.unit
            var text: [UInt16] = [], offsets: [Int] = []  // the unit offset of each UTF-16 unit
            var at = row.unit, isLineEnd = true
            while at < end {
                let (scalar, count) = units.character(at: at, end: end)
                if scalar == 0x0A || scalar == 0x0D || scalar == 0x85 || scalar == 0x2028 || scalar == 0x2029 { break }
                if text.count >= piece { isLineEnd = false; break }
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
                if !isLineEnd, index > piece / 2 { break }  // read on from this row
            }
            if isLineEnd { return (at, start + text.count) }
            piece = row.unit == first ? piece * 2 : typesetUnits  // one row can hold more than a piece: spaces and marks hang on
        }
    }
}
