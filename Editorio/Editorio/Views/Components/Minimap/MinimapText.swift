//
//  MinimapText.swift
//  Editorio
//
//  The source text as the minimap reads it: the editor's own text in memory, or
//  a file that stays on disk. Only the characters that are asked for are read.
//

import Foundation

struct MinimapText: @unchecked Sendable {
    enum Storage {
        case utf16(NSString)
        case utf8(Data)
        case latin1(Data)
        case utf16File(Data, bigEndian: Bool)
    }
    let storage: Storage

    init(_ text: NSString) { storage = .utf16(text) }

    init(_ file: MemoryMappedTextFile) {
        switch file.encoding {
        case .utf16LittleEndian: storage = .utf16File(file.data, bigEndian: false)
        case .utf16BigEndian: storage = .utf16File(file.data, bigEndian: true)
        case .utf8: storage = .utf8(file.data)
        default: storage = .latin1(file.data)
        }
    }

    /// Length in the text's own units.
    var length: Int {
        switch storage {
        case .utf16(let text): return text.length
        case .utf8(let data), .latin1(let data): return data.count
        case .utf16File(let data, _): return data.count / 2
        }
    }

    var isUTF16: Bool { if case .utf16 = storage { return true } else { return false } }

    /// The characters between two unit offsets.
    func string(_ range: Range<Int>) -> String {
        switch storage {
        case .utf16(let text): return text.substring(with: NSRange(range))
        case .utf8(let data): return String(decoding: data[range], as: UTF8.self)
        case .latin1(let data): return String(String.UnicodeScalarView(data[range].map { Unicode.Scalar($0) }))
        case .utf16File(let data, let bigEndian):
            let bytes = data[(range.lowerBound * 2)..<(range.upperBound * 2)]
            let units = stride(from: bytes.startIndex, to: bytes.endIndex - 1, by: 2).map { at in
                bigEndian ? UInt16(bytes[at]) << 8 | UInt16(bytes[at + 1]) : UInt16(bytes[at + 1]) << 8 | UInt16(bytes[at])
            }
            return String(decoding: units, as: UTF16.self)  // half a character becomes one sign, not an empty text
        }
    }

    // MARK: - Lines (UTF-16 text in memory)

    static func isLineEnd(_ unit: unichar) -> Bool {
        unit == 0x0A || unit == 0x0D || unit == 0x2028 || unit == 0x2029 || unit == 0x85
    }

    /// The last start of a line at or before `offset`.
    func lineStart(before offset: Int) -> Int {
        guard case .utf16(let text) = storage else { return 0 }
        var at = min(offset, text.length)
        while at > 0 {
            let before = text.character(at: at - 1)
            if Self.isLineEnd(before), !(before == 0x0D && at < text.length && text.character(at: at) == 0x0A) { return at }
            at -= 1
        }
        return 0
    }

    /// The first start of a line at or after `offset`, or the end of the text.
    func lineEnd(after offset: Int) -> Int {
        guard case .utf16(let text) = storage else { return length }
        var at = max(1, offset)
        while at < text.length {
            let before = text.character(at: at - 1)
            if Self.isLineEnd(before), !(before == 0x0D && text.character(at: at) == 0x0A) { return at }
            at += 1
        }
        return text.length
    }

    // MARK: - Rows

    /// Wraps the text from the start of a row up to `end` and reports each row that starts
    /// on the way; `onRow` returns false to stop. The result is the last row started, with
    /// `utf16` at the end of what was read.
    func walk(from start: MinimapRowIndex.Mark, to end: Int, wrap: MinimapWrap,
              onRow: (MinimapRowIndex.Mark) -> Bool) -> MinimapRowIndex.Mark {
        switch storage {
        case .utf16(let text):
            return withUnsafeTemporaryAllocation(of: unichar.self, capacity: NSStringUnits.chunk) { buffer in
                MinimapRowWalk.run(NSStringUnits(text, buffer.baseAddress!), from: start, to: end, wrap: wrap, onRow: onRow)
            }
        case .utf8(let data):
            return data.withUnsafeBytes {
                MinimapRowWalk.run(UTF8Units(bytes: $0), from: start, to: end, wrap: wrap, onRow: onRow)
            }
        case .latin1(let data):
            return data.withUnsafeBytes {
                MinimapRowWalk.run(Latin1Units(bytes: $0), from: start, to: end, wrap: wrap, onRow: onRow)
            }
        case .utf16File(let data, let bigEndian):
            return data.withUnsafeBytes {
                MinimapRowWalk.run(UTF16FileUnits(bytes: $0, bigEndian: bigEndian), from: start, to: end, wrap: wrap, onRow: onRow)
            }
        }
    }
}

/// Reads one character at a unit offset.
protocol MinimapUnits {
    /// The character at `at`, and how many units it takes.
    mutating func character(at offset: Int, end: Int) -> (scalar: UInt32, units: Int)
}

struct NSStringUnits: MinimapUnits {
    static let chunk = 8192
    let text: NSString
    let buffer: UnsafeMutablePointer<unichar>
    private var base = 0, count = 0
    private let length: Int

    init(_ text: NSString, _ buffer: UnsafeMutablePointer<unichar>) {
        (self.text, self.buffer, length) = (text, buffer, text.length)
    }

    @inline(__always)
    mutating func character(at offset: Int, end: Int) -> (scalar: UInt32, units: Int) {
        if offset - base >= count - 1 || offset < base { fill(offset) }
        let unit = buffer[offset - base]
        if unit & 0xF800 != 0xD800 { return (UInt32(unit), 1) }
        guard unit < 0xDC00, offset + 1 < length, buffer[offset - base + 1] & 0xFC00 == 0xDC00 else { return (0xFFFD, 1) }
        return (0x10000 + (UInt32(unit & 0x3FF) << 10 | UInt32(buffer[offset - base + 1] & 0x3FF)), 2)
    }

    private mutating func fill(_ offset: Int) {
        guard offset < base || offset - base >= count || base + count < length else { return }
        base = offset
        count = min(Self.chunk, length - offset)
        text.getCharacters(buffer, range: NSRange(location: base, length: count))
    }
}

struct UTF8Units: MinimapUnits {
    let bytes: UnsafeRawBufferPointer

    @inline(__always)
    func character(at offset: Int, end: Int) -> (scalar: UInt32, units: Int) {
        let first = bytes[offset]
        return first < 0x80 ? (UInt32(first), 1) : long(first, offset)
    }

    private func long(_ first: UInt8, _ offset: Int) -> (scalar: UInt32, units: Int) {
        let count = first >= 0xF0 && first < 0xF5 ? 4 : first >= 0xE0 && first < 0xF0 ? 3 : first >= 0xC2 && first < 0xE0 ? 2 : 1
        guard count > 1, offset + count <= bytes.count else { return (0xFFFD, 1) }
        var scalar = UInt32(first) & (0x7F >> UInt32(count))
        for index in 1..<count {
            guard bytes[offset + index] & 0xC0 == 0x80 else { return (0xFFFD, index) }
            scalar = scalar << 6 | UInt32(bytes[offset + index] & 0x3F)
        }
        return Unicode.Scalar(scalar) == nil ? (0xFFFD, 1) : (scalar, count)
    }
}

struct Latin1Units: MinimapUnits {
    let bytes: UnsafeRawBufferPointer

    @inline(__always)
    func character(at offset: Int, end: Int) -> (scalar: UInt32, units: Int) { (UInt32(bytes[offset]), 1) }
}

struct UTF16FileUnits: MinimapUnits {
    let bytes: UnsafeRawBufferPointer
    let bigEndian: Bool

    @inline(__always)
    private func unit(_ offset: Int) -> UInt32 {
        let value = bytes.loadUnaligned(fromByteOffset: offset * 2, as: UInt16.self)
        return UInt32(bigEndian ? UInt16(bigEndian: value) : UInt16(littleEndian: value))
    }

    @inline(__always)
    func character(at offset: Int, end: Int) -> (scalar: UInt32, units: Int) {
        let first = unit(offset)
        if first & 0xF800 != 0xD800 { return (first, 1) }
        guard first < 0xDC00, (offset + 2) * 2 <= bytes.count, unit(offset + 1) & 0xFC00 == 0xDC00 else { return (0xFFFD, 1) }
        return (0x10000 + ((first & 0x3FF) << 10 | (unit(offset + 1) & 0x3FF)), 2)
    }
}
