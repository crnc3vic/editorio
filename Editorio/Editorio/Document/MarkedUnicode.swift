//
//  MarkedUnicode.swift
//  Editorio
//
//  Unicode text that starts with a byte-order mark, read so that a save gives the same bytes.
//

import Foundation

/// The mark is not text, so decoding takes it off. The encoding that a document records says that
/// it was there, and what else the text cannot say: an odd last byte, or half of a character.
/// These encodings are private values: only `FileEncodingDetector` turns text into bytes with them.
enum MarkedUnicode {
    static let utf8Mark = Data([0xEF, 0xBB, 0xBF])
    static let utf8WithMark = String.Encoding(rawValue: base)

    private static let base: UInt = 0x7E46_0000
    private static let utf16: UInt = 0x1000
    private static let utf32: UInt = 0x2000
    private static let bigEndian: UInt = 0x0400
    private static let hasLoneSurrogates: UInt = 0x0200
    private static let hasLastByte: UInt = 0x0100  // the byte itself is in the lowest eight bits

    /// Half of a surrogate pair u (U+D800–U+DFFF) shows as the private character U+10F000 + (u − 0xD800).
    private static let loneSurrogateMarks: ClosedRange<UInt32> = 0x10_F000...0x10_F7FF

    static func isMarked(_ encoding: String.Encoding) -> Bool { encoding.rawValue & 0xFFFF_0000 == base }

    static func displayName(_ encoding: String.Encoding) -> String {
        let flags = encoding.rawValue
        guard flags & (utf16 | utf32) != 0 else { return "UTF-8 with BOM" }
        return (flags & utf32 != 0 ? "UTF-32 " : "UTF-16 ") + (flags & bigEndian != 0 ? "BE" : "LE")
            + (flags & (hasLoneSurrogates | hasLastByte) != 0 ? " (invalid bytes)" : "")
    }

    /// UTF-32 or UTF-16 by its mark. The UTF-32 LE mark starts with the UTF-16 LE one, so it goes first.
    static func decode(_ data: Data) -> (content: String, encoding: String.Encoding)? {
        for flags in [utf32, utf32 | bigEndian] where data.starts(with: mark(flags)) && data.count % 4 == 0 {
            if let content = String(data: data.dropFirst(4), encoding: foundationEncoding(flags)) {
                return (content, String.Encoding(rawValue: base | flags))
            }
        }
        for flags in [utf16, utf16 | bigEndian] where data.starts(with: mark(flags)) {
            return decodeUTF16(data.dropFirst(2), flags: flags)
        }
        return nil
    }

    static func encode(_ content: String, as encoding: String.Encoding) -> Data? {
        let flags = encoding.rawValue & 0xFFFF
        guard flags & (utf16 | utf32) != 0 else { return utf8Mark + Data(content.utf8) }
        var data = mark(flags)
        if flags & hasLoneSurrogates != 0 {
            for scalar in content.unicodeScalars {
                let units = loneSurrogateMarks.contains(scalar.value)
                    ? [UInt16(scalar.value - loneSurrogateMarks.lowerBound + 0xD800)] : Array(String(scalar).utf16)
                for unit in units {
                    let (high, low) = (UInt8(unit >> 8), UInt8(unit & 0xFF))
                    data.append(contentsOf: flags & bigEndian != 0 ? [high, low] : [low, high])
                }
            }
        } else {
            guard let text = content.data(using: foundationEncoding(flags)) else { return nil }
            data.append(text)
        }
        if flags & hasLastByte != 0 { data.append(UInt8(flags & 0xFF)) }
        return data
    }

    private static func decodeUTF16(_ data: Data, flags: UInt) -> (String, String.Encoding) {
        var flags = flags
        var data = data
        if data.count % 2 == 1, let last = data.popLast() { flags |= hasLastByte | UInt(last) }
        if let content = String(data: data, encoding: foundationEncoding(flags)) {
            return (content, String.Encoding(rawValue: base | flags))
        }
        flags |= hasLoneSurrogates
        let bytes = [UInt8](data)
        let (high, low) = flags & bigEndian != 0 ? (0, 1) : (1, 0)
        let units = stride(from: 0, to: bytes.count, by: 2).map { UInt16(bytes[$0 + high]) << 8 | UInt16(bytes[$0 + low]) }
        var scalars = String.UnicodeScalarView()
        func appendMark(_ unit: UInt16) {
            scalars.append(Unicode.Scalar(loneSurrogateMarks.lowerBound + UInt32(unit) - 0xD800)!)
        }
        var i = 0
        while i < units.count {
            let unit = units[i]
            i += 1
            if let scalar = Unicode.Scalar(unit) { scalars.append(scalar); continue }
            guard unit < 0xDC00, i < units.count, (0xDC00...0xDFFF).contains(units[i]) else { appendMark(unit); continue }
            let scalar = Unicode.Scalar(0x10000 + (UInt32(unit) - 0xD800) << 10 + UInt32(units[i]) - 0xDC00)!
            // A real character from the range of the marks would be taken for one: its halves get marks.
            if loneSurrogateMarks.contains(scalar.value) { appendMark(unit); appendMark(units[i]) } else { scalars.append(scalar) }
            i += 1
        }
        return (String(scalars), String.Encoding(rawValue: base | flags))
    }

    private static func mark(_ flags: UInt) -> Data {
        switch (flags & utf32 != 0, flags & bigEndian != 0) {
        case (true, false): return Data([0xFF, 0xFE, 0, 0])
        case (true, true): return Data([0, 0, 0xFE, 0xFF])
        case (false, false): return Data([0xFF, 0xFE])
        case (false, true): return Data([0xFE, 0xFF])
        }
    }

    private static func foundationEncoding(_ flags: UInt) -> String.Encoding {
        switch (flags & utf32 != 0, flags & bigEndian != 0) {
        case (true, false): return .utf32LittleEndian
        case (true, true): return .utf32BigEndian
        case (false, false): return .utf16LittleEndian
        case (false, true): return .utf16BigEndian
        }
    }
}
