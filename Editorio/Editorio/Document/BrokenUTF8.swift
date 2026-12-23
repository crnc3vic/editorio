//
//  BrokenUTF8.swift
//  Editorio
//
//  Tells UTF-8 with damaged bytes from legacy single-byte text.
//

import Foundation

enum BrokenUTF8 {
    /// The encoding a document decoded by `decodeKeepingBytes` records, so a
    /// save goes through `encodeKeepingBytes` (a private marker value).
    static let encoding = String.Encoding(rawValue: 0x7E45_0008)

    /// Each invalid byte b (0x80–0xFF) becomes the private-use character
    /// U+F700 + b, so the damaged bytes show as marks, every valid character
    /// stays intact, and a save writes the original bytes back. A valid character
    /// from that same range would be taken for a mark, so its bytes get marks too.
    static func decodeKeepingBytes(_ data: Data) -> String {
        var scalars = String.UnicodeScalarView()
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < bytes.count {
                let lead = bytes[i]
                if lead < 0x80 { scalars.append(Unicode.Scalar(lead)); i += 1; continue }
                let length = sequenceLength(bytes, at: i)
                if length > 1, !isMark(bytes, at: i) {
                    var decoder = UTF8()
                    var iterator = UnsafeBufferPointer(rebasing: bytes[i..<i + length]).makeIterator()
                    if case .scalarValue(let scalar) = decoder.decode(&iterator) { scalars.append(scalar) }
                    i += length
                } else {
                    scalars.append(Unicode.Scalar(0xF700 + UInt32(lead))!)
                    i += 1
                }
            }
        }
        return String(scalars)
    }

    /// U+F780–U+F7FF: EF 9E 80 to EF 9F BF.
    private static func isMark(_ b: UnsafeBufferPointer<UInt8>, at i: Int) -> Bool {
        b[i] == 0xEF && (b[i + 1] == 0x9E || b[i + 1] == 0x9F)
    }

    /// The inverse of `decodeKeepingBytes`.
    static func encodeKeepingBytes(_ text: String) -> Data {
        var data = Data(capacity: text.utf8.count)
        for scalar in text.unicodeScalars {
            if (0xF780...0xF7FF).contains(scalar.value) {
                data.append(UInt8(scalar.value - 0xF700))
            } else {
                UTF8.encode(scalar) { data.append($0) }
            }
        }
        return data
    }

    /// True when `data` (already known not to be valid UTF-8) holds at least
    /// one valid multi-byte UTF-8 character, and either those characters
    /// outnumber the invalid lead bytes (a cut sequence in UTF-8 text) or the
    /// invalid bytes are mostly lone continuation bytes 0x80–0xBF (stray bytes).
    ///
    /// Legacy single-byte text (Latin-1, Windows-1251, …) puts its letters in
    /// 0xC0–0xFF, which then fail as UTF-8 lead bytes, and rarely forms a
    /// valid multi-byte sequence. Damaged UTF-8 (a cut sequence, a stray
    /// byte) keeps its valid characters and fails mostly on continuation bytes.
    static func isLikely(_ data: Data) -> Bool {
        var validMultiByte = 0, loneContinuation = 0, badLead = 0
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            var i = 0
            while i < bytes.count {
                let lead = bytes[i]
                if lead < 0x80 { i += 1; continue }
                let length = sequenceLength(bytes, at: i)
                if length > 1 {
                    validMultiByte += 1; i += length
                } else {
                    if lead < 0xC0 { loneContinuation += 1 } else { badLead += 1 }
                    i += 1
                }
            }
        }
        return validMultiByte > 0 && (validMultiByte >= badLead || loneContinuation > badLead)
    }

    /// Length of the valid UTF-8 sequence at `i`, or 0 (RFC 3629: no
    /// overlongs, no surrogates, nothing above U+10FFFF).
    private static func sequenceLength(_ b: UnsafeBufferPointer<UInt8>, at i: Int) -> Int {
        let lead = b[i]
        let (length, low, high): (Int, UInt8, UInt8)
        switch lead {
        case 0xC2...0xDF: (length, low, high) = (2, 0x80, 0xBF)
        case 0xE0: (length, low, high) = (3, 0xA0, 0xBF)
        case 0xED: (length, low, high) = (3, 0x80, 0x9F)
        case 0xE1...0xEF: (length, low, high) = (3, 0x80, 0xBF)
        case 0xF0: (length, low, high) = (4, 0x90, 0xBF)
        case 0xF4: (length, low, high) = (4, 0x80, 0x8F)
        case 0xF1...0xF3: (length, low, high) = (4, 0x80, 0xBF)
        default: return 0
        }
        guard i + length <= b.count, (low...high).contains(b[i + 1]) else { return 0 }
        for k in 2..<max(2, length) where !(0x80...0xBF).contains(b[i + k]) { return 0 }
        return length
    }
}
