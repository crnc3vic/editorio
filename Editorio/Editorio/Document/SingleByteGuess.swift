//
//  SingleByteGuess.swift
//  Editorio
//
//  Corrects the system's guess for text in an old single-byte encoding.
//

import Foundation

/// The system takes KOI8-R for ISO 8859-5, Windows-1255 for Windows-1251 and Mac Roman for ISO 8859-14.
/// The words tell them apart: in the right encoding a word has letters of one script, and a capital
/// letter stands only at its start.
enum SingleByteGuess {
    private static let candidates: [CFStringEncodings] = [.KOI8_R, .windowsHebrew]
    private static let sampleSize = 64 * 1024

    /// An encoding in which the text reads clearly better than in `guess`, or nil.
    static func better(than guess: String.Encoding?, for data: Data) -> String.Encoding? {
        let bytes = [UInt8](data.prefix(sampleSize))
        let baseline = guess.flatMap { score(bytes, in: $0) } ?? 0
        let all = candidates.map { String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(CFStringEncoding($0.rawValue))) }
            + [.macOSRoman]
        let scored = all.filter { $0 != guess }.compactMap { encoding in score(bytes, in: encoding).map { (encoding, $0) } }
        guard let best = scored.max(by: { $0.1 < $1.1 }), best.1 > 0.5, best.1 > baseline + 0.2 else { return nil }
        return best.0
    }

    /// From -1 to 1 or so: how well the pairs of neighbours that include a non-ASCII letter fit together.
    private static func score(_ bytes: [UInt8], in encoding: String.Encoding) -> Double? {
        let table = (0...255).map { byte in String(data: Data([UInt8(byte)]), encoding: encoding)?.unicodeScalars.first }
        let kinds = table.map(Kind.init)
        var total = 0.0, pairs = 0
        for i in bytes.indices.dropFirst() where bytes[i] >= 0x80 || bytes[i - 1] >= 0x80 {
            let next = i + 1 < bytes.count ? kinds[Int(bytes[i + 1])] : .space
            guard let value = kinds[Int(bytes[i - 1])].fit(kinds[Int(bytes[i])], before: next) else { continue }
            total += value
            pairs += 1
        }
        // Text in an old encoding is mostly letters. Anything else is no text in this encoding, and a few words prove nothing.
        let foreign = bytes.filter { $0 >= 0x80 }
        let letters = foreign.filter { if case .letter = kinds[Int($0)] { return true } else { return false } }
        guard letters.count >= 8, letters.count * 10 > foreign.count * 6 else { return nil }
        return total / Double(pairs)
    }

    private enum Script { case latin, greek, cyrillic, hebrew, other }

    private enum Kind: Equatable {
        case space, symbol, control
        case letter(Script, isUpper: Bool, isFinal: Bool)

        init(_ scalar: Unicode.Scalar?) {
            guard let scalar else { self = .control; return }
            switch scalar.value {
            case 0x80...0x9F: self = .control
            case 0x05D0...0x05EA:
                self = .letter(.hebrew, isUpper: false, isFinal: [0x05DA, 0x05DD, 0x05DF, 0x05E3, 0x05E5].contains(scalar.value))
            case _ where scalar.properties.isAlphabetic:
                let script: Script
                switch scalar.value {
                case ..<0x0250, 0x1E00..<0x1F00: script = .latin
                case 0x0370..<0x0400: script = .greek
                case 0x0400..<0x0530: script = .cyrillic
                default: script = .other
                }
                self = .letter(script, isUpper: scalar.properties.isUppercase, isFinal: false)
            case _ where scalar.properties.isWhitespace || scalar.value < 0x80 || scalar.properties.generalCategory.isPunctuation:
                self = .space
            default: self = .symbol
            }
        }

        /// How well `next` follows in a word; nil when the pair says nothing.
        func fit(_ next: Kind, before after: Kind) -> Double? {
            switch (self, next) {
            case (.control, _), (_, .control): return -3
            case let (.letter(script, isUpper, isFinal), .letter(nextScript, nextIsUpper, _)):
                if script != nextScript { return -3 }
                if isFinal { return -8 }  // these Hebrew letters stand only at the end of a word
                if nextIsUpper && !isUpper { return -3 }
                return 1
            case (.letter(_, _, true), _): return 4
            case (.letter, .symbol):
                if case .letter = after { return -3 }
                return -0.5
            default: return nil
            }
        }
    }
}

private extension Unicode.GeneralCategory {
    var isPunctuation: Bool {
        [.connectorPunctuation, .dashPunctuation, .openPunctuation, .closePunctuation, .initialPunctuation,
         .finalPunctuation, .otherPunctuation].contains(self)
    }
}
