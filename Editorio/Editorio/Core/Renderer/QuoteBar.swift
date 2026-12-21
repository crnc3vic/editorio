//
//  QuoteBar.swift
//  Editorio
//
//  The coloured bar beside a block quote or an alert, over its whole height.
//

import AppKit

enum QuoteBar {
    private static let indent: CGFloat = 17

    /// `text` with a bar on its left side. A quote in a quote gets two.
    static func applied(to text: NSAttributedString, color: NSColor) -> NSAttributedString {
        let bar = NSTextBlock()
        // Without a width TextKit makes the block as narrow as one letter.
        bar.setContentWidth(100, type: .percentageValueType)
        bar.setWidth(3, type: .absoluteValueType, for: .border, edge: .minX)
        bar.setWidth(14, type: .absoluteValueType, for: .padding, edge: .minX)
        bar.setBorderColor(color, for: .minX)
        return mapped(text) { style in style.textBlocks = [bar] + style.textBlocks }
    }

    /// The same bars as characters, for the view of large files, which draws no text blocks.
    static func asCharacters(in text: NSMutableAttributedString) -> NSMutableAttributedString {
        var found = false
        text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, stop in
            guard hasBar(value) else { return }
            found = true
            stop.pointee = true
        }
        guard found else { return text }
        let result = NSMutableAttributedString()
        let string = text.mutableString
        var lineStart = true
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let part = string.substring(with: range)
            defer { lineStart = part.hasSuffix("\n") }
            guard let style = attributes[.paragraphStyle] as? NSParagraphStyle, hasBar(style) else {
                result.append(NSAttributedString(string: part, attributes: attributes))
                return
            }
            let bars = style.textBlocks.filter { !($0 is NSTextTableBlock) }
            let flat = style.mutableCopy() as! NSMutableParagraphStyle
            flat.textBlocks = style.textBlocks.filter { $0 is NSTextTableBlock }
            flat.headIndent += indent * CGFloat(bars.count)
            flat.firstLineHeadIndent += indent * CGFloat(bars.count - 1)
            var attributes = attributes
            attributes[.paragraphStyle] = flat
            if lineStart, part != "\n", flat.textBlocks.isEmpty {
                var mark = attributes
                mark[.foregroundColor] = bars.last?.borderColor(for: .minX)
                mark[.editorioLinkURL] = nil
                mark[.underlineStyle] = nil
                mark[.strikethroughStyle] = nil
                mark[.backgroundColor] = nil
                mark[.editorioHeadingAnchor] = nil
                result.append(NSAttributedString(string: "│ ", attributes: mark))
            }
            result.append(NSAttributedString(string: part, attributes: attributes))
        }
        return result
    }

    private static func hasBar(_ style: Any?) -> Bool {
        (style as? NSParagraphStyle)?.textBlocks.contains { !($0 is NSTextTableBlock) } ?? false
    }

    private static func mapped(_ text: NSAttributedString, _ change: (NSMutableParagraphStyle) -> Void) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let string = text.string as NSString
        var known: [NSParagraphStyle: NSParagraphStyle] = [:]
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attributes, range, _ in
            let old = attributes[.paragraphStyle] as? NSParagraphStyle ?? NSParagraphStyle.default
            let style = known[old] ?? {
                let new = old.mutableCopy() as! NSMutableParagraphStyle
                change(new)
                known[old] = new
                return new
            }()
            var attributes = attributes
            attributes[.paragraphStyle] = style
            result.append(NSAttributedString(string: string.substring(with: range), attributes: attributes))
        }
        return result
    }
}
