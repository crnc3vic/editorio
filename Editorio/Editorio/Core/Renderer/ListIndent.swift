//
//  ListIndent.swift
//  Editorio
//
//  Where the lines of a list item stand: the sign hangs to the left of the text, more
//  paragraphs start where the text starts, and an inner list stands further in.
//

import AppKit

struct ListIndent {
    /// How far the text of the item is from the left.
    let text: CGFloat
    private let lineSpacing: CGFloat
    private static let step: CGFloat = 24
    /// Room for the sign.
    private static let hang: CGFloat = 16

    /// - Parameter depth: 1 for a list that is in no other list.
    init(depth: Int, lineSpacing: CGFloat) {
        text = Self.step * CGFloat(max(depth, 1))
        self.lineSpacing = lineSpacing
    }

    /// A sign for each depth, so the levels are easy to tell apart.
    static func bullet(depth: Int) -> String { ["•  ", "◦  ", "▪  "][(max(depth, 1) - 1) % 3] }

    /// Places the item that starts at `start` and is the end of `result`. Inner items have their place already.
    func apply(to result: NSMutableAttributedString, from start: Int) {
        guard result.length > start else { return }
        let string = result.string as NSString
        let first = NSMaxRange(string.paragraphRange(for: NSRange(location: start, length: 0)))
        let hanging = style(firstLine: text - Self.hang), following = style(firstLine: text)
        result.enumerateAttributes(in: NSRange(location: start, length: result.length - start)) { attributes, range, _ in
            let old = attributes[.paragraphStyle] as? NSParagraphStyle
            if attributes[.editorioCode] != nil {
                guard let old, old == CodeSource.paragraphStyle else { return }
                let code = old.mutableCopy() as! NSMutableParagraphStyle
                code.headIndent += text
                code.firstLineHeadIndent += text
                result.addAttribute(.paragraphStyle, value: code, range: range)
                return
            }
            // A quote or an alert: its bar moves in with the text.
            if let bar = old?.textBlocks.first, !(bar is NSTextTableBlock) {
                if bar.width(for: .margin, edge: .minX) == 0 { bar.setWidth(text, type: .absoluteValueType, for: .margin, edge: .minX) }
                return
            }
            // The thin lines over and under a code block: with an indent its box would have a step.
            if attributes[.backgroundColor] != nil, string.substring(with: range).allSatisfy(\.isNewline) { return }
            guard old == nil || (old?.headIndent == 0 && old?.textBlocks.isEmpty == true) else { return }
            for (part, style) in [(NSIntersectionRange(range, NSRange(location: 0, length: first)), hanging),
                                  (NSIntersectionRange(range, NSRange(location: first, length: max(0, string.length - first))), following)]
            where part.length > 0 { result.addAttribute(.paragraphStyle, value: style, range: part) }
        }
    }

    private func style(firstLine: CGFloat) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = lineSpacing
        style.firstLineHeadIndent = firstLine
        style.headIndent = text
        return style
    }
}
