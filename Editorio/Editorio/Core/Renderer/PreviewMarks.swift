//
//  PreviewMarks.swift
//  Editorio
//
//  Attributes that tell the preview what a piece of rendered text is.
//

import AppKit

extension NSAttributedString.Key {
    /// The source of a code block, on its whole block: for its copy button.
    static let editorioCode = NSAttributedString.Key("EditorioCode")
    /// The number (`NSNumber`) of a task's checkbox, on the box.
    static let editorioTask = NSAttributedString.Key("EditorioTask")
    /// The title of a heading, on its first character. `.editorioHeadingAnchor` marks only the top-level ones.
    static let editorioHeading = NSAttributedString.Key("EditorioHeading")
    /// Its level (`NSNumber`), at the same place.
    static let editorioHeadingLevel = NSAttributedString.Key("EditorioHeadingLevel")
}

extension NSMutableAttributedString {
    /// Marks the first character of a heading.
    func markHeading(_ title: String, level: Int, isTopLevel: Bool, at location: Int) {
        var marks: [NSAttributedString.Key: Any] = [.editorioHeading: title, .editorioHeadingLevel: level]
        if isTopLevel { marks[.editorioHeadingAnchor] = title }
        addAttributes(marks, range: NSRange(location: location, length: 1))
    }
}

/// Compared by identity, so two equal code blocks in a row stay two blocks.
final class CodeSource: NSObject {
    let text: String
    init(_ text: String) { self.text = text }

    /// Without the line break at the end: a pasted command must not run by itself.
    var copied: String { text.hasSuffix("\n") ? String(text.dropLast()) : text }

    /// The indent of a code block.
    static let paragraphStyle: NSParagraphStyle = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        style.headIndent = 16
        style.firstLineHeadIndent = 16
        style.tailIndent = -16
        // NOTE: `\n` inside the highlighted code starts a NEW paragraph
        // in NSAttributedString/CoreText terms. With non-zero
        // `paragraphSpacing` / `paragraphSpacingBefore`, AppKit inserted
        // a 12pt blank line between every two source lines of the
        // code block (e.g. each `let foo = …` line gained an empty
        // line above and below it in the preview). Outer spacing
        // around the whole code block is already provided by the
        // 0.3×-font spacer lines that bracket the block (below) plus
        // the `\n\n` separators emitted between sibling block-level
        // children. Keep these zeroed; rely on `lineSpacing` for the
        // tight inter-line breathing room within the block.
        style.paragraphSpacingBefore = 0
        style.paragraphSpacing = 0
        return style
    }()
}

extension Alert {
    var symbol: String {
        switch self {
        case .note: return "ⓘ"
        case .tip: return "✦"
        case .important: return "◆"
        case .warning: return "⚠\u{FE0E}"
        case .caution: return "⊘"
        }
    }

    /// GitHub's colours, which people already know.
    func color(onDark: Bool) -> NSColor {
        let hex: Int
        switch self {
        case .note: hex = onDark ? 0x4493F8 : 0x0969DA
        case .tip: hex = onDark ? 0x3FB950 : 0x1A7F37
        case .important: hex = onDark ? 0xAB7DF8 : 0x8250DF
        case .warning: hex = onDark ? 0xD29922 : 0x9A6700
        case .caution: hex = onDark ? 0xF85149 : 0xD1242F
        }
        return NSColor(red: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}
