//
//  WritingDirection.swift
//  Editorio
//
//  Arabic, Hebrew and other paragraphs that are written from right to left start at the right.
//

import AppKit

enum WritingDirection {
    /// `.natural` is the direction of the app's language, not of the text, so each such paragraph says its own.
    static func apply(to text: NSMutableAttributedString) {
        let string = text.string as NSString
        guard string.rangeOfCharacter(from: rightToLeft).location != NSNotFound else { return }
        let whole = NSRange(location: 0, length: string.length)
        var paragraphs: [NSRange] = []
        string.enumerateSubstrings(in: whole, options: [.byParagraphs, .substringNotRequired]) { _, range, enclosing, _ in
            if isRightToLeft(string, in: range), text.attribute(.editorioCode, at: range.location, effectiveRange: nil) == nil {
                paragraphs.append(enclosing)
            }
        }
        for paragraph in paragraphs {
            text.enumerateAttribute(.paragraphStyle, in: paragraph) { value, range, _ in
                let style = ((value as? NSParagraphStyle) ?? .default).mutableCopy() as! NSMutableParagraphStyle
                style.baseWritingDirection = .rightToLeft
                text.addAttribute(.paragraphStyle, value: style, range: range)
            }
        }
    }

    /// The first letter decides, as in Unicode's rule for paragraphs.
    private static func isRightToLeft(_ string: NSString, in range: NSRange) -> Bool {
        let letter = string.rangeOfCharacter(from: .letters, range: range)
        guard letter.location != NSNotFound else { return false }
        return string.substring(with: letter).unicodeScalars.first.map(rightToLeft.contains) ?? false
    }

    private static let rightToLeft: CharacterSet = {
        var set = CharacterSet()
        for range in [0x0590...0x08FF, 0xFB1D...0xFDFF, 0xFE70...0xFEFC, 0x10800...0x10FFF, 0x1E800...0x1EFFF] {
            set.insert(charactersIn: Unicode.Scalar(range.lowerBound)!...Unicode.Scalar(range.upperBound)!)
        }
        return set
    }()
}
