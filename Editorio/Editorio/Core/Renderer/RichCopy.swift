//
//  RichCopy.swift
//  Editorio
//
//  Text copied from the preview keeps its headings, lists, tables and links in Mail, Word or
//  Notes. The theme's colours stay behind: light text from a dark theme is unreadable there.
//

import AppKit

enum RichCopy {
    /// Longer text is copied without formatting: writing the formatting would stop the app for seconds.
    static let maxLength = 200_000

    static func write(_ text: NSAttributedString, to pasteboard: NSPasteboard) {
        pasteboard.clearContents()
        let formatted = text.length <= maxLength ? rtf(of: text) : nil
        pasteboard.declareTypes(formatted == nil ? [.string] : [.rtf, .string], owner: nil)
        if let formatted { pasteboard.setData(formatted, forType: .rtf) }
        pasteboard.setString(plain(text.string), forType: .string)
    }

    /// Without the characters that stand for pictures.
    static func plain(_ text: String) -> String {
        text.contains("\u{FFFC}") ? text.replacingOccurrences(of: "\u{FFFC}", with: "") : text
    }

    static func rtf(of text: NSAttributedString) -> Data? {
        let result = NSMutableAttributedString(string: text.string)
        let all = NSRange(location: 0, length: text.length)
        result.beginEditing()
        text.enumerateAttributes(in: all) { attributes, range, _ in
            var kept: [NSAttributedString.Key: Any] = [:]
            if let font = attributes[.font] as? NSFont { kept[.font] = known(font) }
            kept[.paragraphStyle] = (attributes[.paragraphStyle] as? NSParagraphStyle).map(QuoteBar.asIndent)
            for key in [NSAttributedString.Key.strikethroughStyle, .superscript, .baselineOffset] { kept[key] = attributes[key] }
            if let address = attributes[.editorioLinkURL] as? String, let url = URL(string: address), url.scheme != nil { kept[.link] = url }
            result.setAttributes(kept, range: range)
        }
        result.endEditing()
        result.mutableString.replaceOccurrences(of: "\u{FFFC}", with: "", options: .literal, range: all)
        return result.rtf(from: NSRange(location: 0, length: result.length), documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf])
    }

    /// Other apps do not know the fonts of the system by their hidden names (`.AppleSystemUIFont`).
    private static func known(_ font: NSFont) -> NSFont {
        guard font.fontName.hasPrefix(".") else { return font }
        let traits = font.fontDescriptor.symbolicTraits
        var wanted: NSFontTraitMask = []
        if traits.contains(.bold) { wanted.insert(.boldFontMask) }
        if traits.contains(.italic) { wanted.insert(.italicFontMask) }
        let family = traits.contains(.monoSpace) ? "Menlo" : "Helvetica Neue"
        return NSFontManager.shared.font(withFamily: family, traits: wanted, weight: 5, size: font.pointSize) ?? font
    }
}
