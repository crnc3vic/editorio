//
//  MinimapLineBreaks.swift
//  Editorio
//
//  Where a line may wrap. Both text engines follow the Unicode line-breaking rules;
//  this table holds what they do for the characters of ordinary text, checked
//  against a real layout in `MinimapRowIndexTests`.
//

enum MinimapLineBreaks {
    /// How a character takes part in wrapping.
    enum Class: UInt8 {
        case letter, digit, space, mark
        /// `! ?`: a line may end after them, and not even a space before them ends one.
        case ending
        /// `}`: as `ending`, and part of a number.
        case brace
        /// `/`: as `brace`, but it holds two numbers together.
        case slash
        /// `—`: a line may end before it and after it.
        case dash
        /// `|` and other dashes: a line may end after them.
        case after
        /// `-`: as `after`, but a number stays on its sign, and so does a word on a hyphen that starts it.
        case hyphen
        /// `) , . : ; ]`: never at the start of a line.
        case closing
        /// `" '`: never at the start of a line, and nothing ends after them.
        case quote
        /// `( [ {`
        case opening
        /// `$ % + \`
        case sign
        /// Han, kana, hangul, emoji: a line may break on both sides.
        case ideograph
        /// `、 。 ）`: as `ideograph`, but never at the start of a line.
        case wideClosing
        /// `（ 「`: as `ideograph`, but nothing ends after them.
        case wideOpening
        /// Scripts whose letters join, stack or move: only a typesetter knows their width.
        case complex
        case unknown = 255
    }

    /// Whether a line may end between two characters. `afterNumber`: `before` belongs to a number.
    /// `startsWord`: `before` is the first character after a space.
    @inline(__always)
    static func allows(_ before: Class, _ after: Class, afterNumber: Bool, startsWord: Bool) -> Bool {
        switch after {
        case .letter:
            return endsLine(before) && !(before == .hyphen && startsWord)
        case .digit:
            return endsLine(before) && before != .hyphen && !(before == .slash && afterNumber)
        case .dash:
            return before != .opening && before != .wideOpening && before != .quote && before != .dash && before != .sign
        case .opening:
            return before.rawValue >= Class.ending.rawValue && before != .quote && before != .opening && before != .wideOpening
        case .sign:
            return (before == .closing || before == .sign || (endsLine(before) && before.rawValue <= Class.hyphen.rawValue)) && !afterNumber
        case .ideograph, .wideOpening:
            return before != .opening && before != .wideOpening && before != .quote && before != .sign
        default:
            return false
        }
    }

    @inline(__always)
    private static func endsLine(_ before: Class) -> Bool {
        (before.rawValue >= Class.ending.rawValue && before.rawValue <= Class.hyphen.rawValue)
            || before == .ideograph || before == .wideClosing
    }

    /// Whether the spaces between two characters may end the line. `beforeDigit`: a digit follows `after`.
    @inline(__always)
    static func allowsSpace(between before: Class, and after: Class, beforeDigit: Bool) -> Bool {
        if before == .opening || before == .wideOpening { return false }
        switch after {
        case .ending, .brace, .slash, .wideClosing: return false
        case .closing: return beforeDigit
        default: return true
        }
    }

    static func classify(_ scalar: UInt32) -> Class {
        if scalar < 0x80 { return ascii[Int(scalar)] }
        switch scalar {
        case 0x2014: return .dash
        case 0x00AD, 0x200B, 0x2010, 0x2012, 0x2013, 0x2026, 0x201D: return .after
        case 0x00A0, 0x202F, 0x2060, 0xFEFF: return .letter
        case 0x1680, 0x2000...0x2006, 0x2008...0x200A, 0x205F: return .space
        case 0x200C...0x200F, 0x202A...0x202E, 0xFE00...0xFE0F, 0x20D0...0x20F0, 0x1F3FB...0x1F3FF, 0xE0020...0xE01EF: return .mark
        case 0x201C, 0x2018, 0x00AB, 0x00BB, 0x2019: return .quote
        case 0x00A3, 0x00A5, 0x00B0, 0x20AC: return .sign
        case 0x3001, 0x3002, 0x3005, 0x3009, 0x300B, 0x300D, 0x300F, 0x3011, 0x3015, 0x3017, 0x301B, 0x30FB, 0x30FC,
             0xFF01, 0xFF09, 0xFF0C, 0xFF0E, 0xFF1A, 0xFF1B, 0xFF1F, 0xFF3D, 0xFF5D, 0xFF61: return .wideClosing
        case 0x3008, 0x300A, 0x300C, 0x300E, 0x3010, 0x3014, 0x3016, 0x301A, 0xFF08, 0xFF3B, 0xFF5B: return .wideOpening
        case 0x2E80...0xA4CF, 0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFF00...0xFFEF, 0x1F000...0x1FAFF, 0x20000...0x3FFFF: return .ideograph
        default:
            guard scalar >= 0x0300, let value = Unicode.Scalar(scalar) else { return .letter }
            if isComplex(scalar) { return .complex }
            switch value.properties.generalCategory {
            case .nonspacingMark, .enclosingMark, .spacingMark: return .complex
            default: return value.properties.isEmojiPresentation ? .ideograph : .letter
            }
        }
    }

    private static func isComplex(_ scalar: UInt32) -> Bool {
        switch scalar {
        case 0x0590...0x109F, 0x1200...0x139F, 0x1680...0x18AF, 0x1900...0x1C7F, 0xA800...0xABFF, 0xFB1D...0xFDFF,
             0xFE70...0xFEFC, 0x10800...0x11FFF, 0x16000...0x16FFF, 0x1E000...0x1EFFF: return true
        default: return false
        }
    }

    static let ascii: [Class] = (0..<128).map { code in
        switch Character(Unicode.Scalar(UInt8(code))) {
        case " ", "\t": return .space
        case "0"..."9": return .digit
        case "!", "?": return .ending
        case "}": return .brace
        case "/": return .slash
        case "|": return .after
        case "-": return .hyphen
        case ")", ",", ".", ":", ";", "]": return .closing
        case "\"", "'": return .quote
        case "(", "[", "{": return .opening
        case "$", "%", "+", "\\": return .sign
        default: return .letter
        }
    }
}
