//
//  LongParagraphs.swift
//  Editorio
//
//  Bounds paragraph length in the large-file preview.
//

import Foundation

enum LongParagraphs {
    /// Paragraphs longer than this (UTF-16 units) are split for display.
    static let limit = 16_384

    /// `text` with a line break after the first space past every `limit / 2`
    /// units of a paragraph longer than `limit` (or after `limit` units when
    /// no space comes); `text` itself when no paragraph is that long.
    ///
    /// TextKit 2 lays out and draws a paragraph as one fragment, so a single
    /// 4.8 MB line (04-long-lines-no-newlines.md) drew for 4–5 s on the main
    /// thread at every redraw. Pieces of ~8 K characters keep each fragment
    /// small; the text reads the same, with a wrap at each break.
    static func split(_ text: NSAttributedString) -> NSAttributedString {
        let string = text.string as NSString
        let breaks = breakOffsets(in: string)
        guard !breaks.isEmpty else { return text }
        let result = NSMutableAttributedString(attributedString: text)
        result.beginEditing()
        for offset in breaks.reversed() {  // from the end: earlier offsets stay valid
            let attributes = result.attributes(at: offset - 1, effectiveRange: nil)
            result.insert(NSAttributedString(string: "\n", attributes: attributes), at: offset)
        }
        result.endEditing()
        return result
    }

    /// Offsets where a long paragraph gets a break, in paragraphs over `limit` only.
    static func breakOffsets(in string: NSString) -> [Int] {
        var offsets: [Int] = [], candidates: [Int] = []
        let length = string.length
        var paragraphStart = 0, pieceStart = 0, index = 0
        var buffer = [unichar](repeating: 0, count: 4096)
        func endParagraph(at end: Int) {
            if end - paragraphStart > limit { offsets += candidates }
            candidates.removeAll(keepingCapacity: true)
            paragraphStart = end + 1; pieceStart = end + 1
        }
        while index < length {
            let count = min(buffer.count, length - index)
            string.getCharacters(&buffer, range: NSRange(location: index, length: count))
            for k in 0..<count {
                let c = buffer[k], at = index + k
                if c == 0x0A || c == 0x0D || c == 0x2029 {
                    endParagraph(at: at)
                } else if c == 0x20, at - pieceStart >= limit / 2, length - at > limit / 4 {
                    candidates.append(at + 1); pieceStart = at + 1
                } else if at - pieceStart >= limit, !(0xDC00...0xDFFF).contains(c) {
                    candidates.append(at); pieceStart = at  // no space: a hard break
                }
            }
            index += count
        }
        endParagraph(at: length)
        return offsets
    }
}
