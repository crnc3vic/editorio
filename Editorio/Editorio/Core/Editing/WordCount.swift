//
//  WordCount.swift
//  Editorio
//
//  How long a Markdown text is for its reader: the words of the text, not its marks,
//  addresses or settings at the top.
//

import Foundation

struct WordCount: Equatable {
    var words = 0
    var characters = 0

    /// Words that a grown-up reads in a minute (Brysbaert 2019: 238 in English).
    private static let wordsPerMinute = 238
    /// Longer text is not counted: nobody reads it from start to end.
    static let maxBytes = 4 * 1024 * 1024

    var minutes: Int { max(1, Int((Double(words) / Double(Self.wordsPerMinute)).rounded())) }

    static func of(markdown: String) -> WordCount? {
        guard markdown.utf8.count <= maxBytes else { return nil }
        var body = markdown
        if let settings = FrontMatter(in: markdown) { body = String(markdown.utf8.dropFirst(settings.byteCount)) ?? markdown }
        guard let document = MarkdownParser.parse(body) else { return nil }
        return of(text: DeepStack.run(for: document) {
            var text = ""
            append(PreviewTree.prepared(document), to: &text, depth: 0)
            return text
        })
    }

    static func of(text: String) -> WordCount {
        var count = WordCount()
        for character in text where !character.isNewline { count.characters += 1 }
        let string = text as CFString
        // Finds the words of Chinese, Japanese and Thai too, which have no spaces between them.
        guard let tokenizer = CFStringTokenizerCreate(nil, string, CFRangeMake(0, CFStringGetLength(string)), kCFStringTokenizerUnitWord, nil) else { return count }
        while CFStringTokenizerAdvanceToNextToken(tokenizer) != [] { count.words += 1 }
        return count
    }

    /// The text as it is read: a line for each block.
    private static func append(_ node: MarkdownAST, to text: inout String, depth: Int) {
        guard depth < 200 else { return }
        switch node.type {
        case .text, .code, .codeBlock: text += node.content.literal ?? ""
        case .softBreak: text += " "
        case .lineBreak: text += "\n"
        case .htmlInline, .htmlBlock: break
        case .alert:
            text += (node.content.title ?? "") + "\n"
            fallthrough
        default: for child in node.children { append(child, to: &text, depth: depth + 1) }
        }
        switch node.type {
        case .paragraph, .heading, .codeBlock, .tableCell, .listItem, .taskListItem:
            if !text.isEmpty, text.last != "\n" { text += "\n" }
        default: break
        }
    }

    // MARK: Status bar

    private static func number(_ value: Int) -> String { value.formatted(.number) }

    /// "1,234 words · 5 min", or "12 of 1,234 words" with a selection.
    func label(selected: WordCount?) -> String {
        guard words > 0 else { return "" }
        let noun = words == 1 ? "word" : "words"
        if let selected, selected.words > 0 { return "\(Self.number(selected.words)) of \(Self.number(words)) \(noun)" }
        return "\(Self.number(words)) \(noun) · \(Self.number(minutes)) min"
    }

    var explanation: String {
        "\(Self.number(words)) \(words == 1 ? "word" : "words"), \(Self.number(characters)) \(characters == 1 ? "character" : "characters"). "
            + "About \(minutes) \(minutes == 1 ? "minute" : "minutes") to read."
    }
}
