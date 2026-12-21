//
//  MarkdownFormat+Lines.swift
//  Editorio
//
//  Headings, lists, quotes and code blocks: the commands that work on whole lines.
//

import Foundation

extension MarkdownFormat {
    // MARK: - Lines

    private static let quotePrefix = try! NSRegularExpression(pattern: #"^(?:[ ]{0,3}>[ ]?)+"#)
    private static let listPrefix = try! NSRegularExpression(pattern: #"^([ \t]*)(?:([-*+])|(\d{1,9})[.)])(?:[ \t]+(\[[ xX]\])(?=[ \t]|$))?(?:[ \t]+|$)"#)
    private static let headingPrefix = try! NSRegularExpression(pattern: #"^[ ]{0,3}(#{1,6})(?:[ \t]+|$)"#)
    private static let underline = try! NSRegularExpression(pattern: #"^[ ]{0,3}(?:=+|-+)[ \t]*$"#)

    private static func match(_ expression: NSRegularExpression, _ text: String) -> NSTextCheckingResult? {
        expression.firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    /// The length of `> `, `- [ ] ` or `## ` at the start of a line.
    static func prefixLength(of line: String) -> Int {
        let quote = match(quotePrefix, line)?.range.length ?? 0
        let rest = (line as NSString).substring(from: quote)
        return quote + (match(listPrefix, rest)?.range.length ?? match(headingPrefix, rest)?.range.length ?? 0)
    }

    private struct Line {
        var text: String
        var ending: String
        var isBlank: Bool { text.allSatisfy { $0 == " " || $0 == "\t" } }
    }

    private static func lines(in range: NSRange, of text: NSString) -> [Line] {
        var lines: [Line] = []
        var position = range.location
        repeat {
            var end = 0, contentsEnd = 0
            text.getLineStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: position, length: 0))
            lines.append(Line(text: text.substring(with: NSRange(location: position, length: contentsEnd - position)),
                              ending: text.substring(with: NSRange(location: contentsEnd, length: end - contentsEnd))))
            position = end
        } while position < NSMaxRange(range)
        return lines
    }

    /// Changes the lines of the selection. A caret stays beside the same character, a selection covers the changed lines.
    private static func editLines(_ text: NSString, _ selection: NSRange, _ change: ([String]) -> [String]) -> MarkdownEdit {
        let range = text.lineRange(for: selection)
        let old = lines(in: range, of: text)
        let new = change(old.map(\.text))
        let result = zip(new, old).map { $0 + $1.ending }.joined()
        guard selection.length == 0 else {
            let length = result.utf16.count - (old.last?.ending.utf16.count ?? 0)
            return MarkdownEdit(range: range, text: result, selection: NSRange(location: range.location, length: length))
        }
        // The text behind the caret is the same before and after.
        let behind = range.location + old[0].text.utf16.count - selection.location
        let caret = max(0, new[0].utf16.count - behind)
        return MarkdownEdit(range: range, text: result, selection: NSRange(location: range.location + caret, length: 0))
    }

    /// Level 1 to 6 makes a heading, or body text again when it has that level already. Level 0 is always body text.
    static func heading(_ level: Int, in text: NSString, selection: NSRange) -> MarkdownEdit {
        var selection = selection
        let range = text.lineRange(for: selection)
        var dropsUnderline = false
        // A title over ===== : the line below goes, or it would be left over as text.
        if NSMaxRange(range) < text.length, let line = lines(in: range, of: text).last, !line.isBlank, prefixLength(of: line.text) == 0 {
            let next = text.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
            dropsUnderline = match(underline, lines(in: next, of: text)[0].text) != nil
            if dropsUnderline, selection.length == 0 {
                let edit = heading(level, in: text.replacingCharacters(in: next, with: "") as NSString, selection: selection)
                return MarkdownEdit(range: NSRange(location: range.location, length: range.length + next.length), text: edit.text, selection: edit.selection)
            }
        }
        if selection.length > 0, isLineStart(NSMaxRange(selection), in: text) { selection.length -= 1 }
        return editLines(text, selection) { lines in
            let levels = lines.filter { !isBlank($0) }.map { line -> Int in
                match(headingPrefix, splitQuote(line).rest)?.range(at: 1).length ?? 0
            }
            let level = !levels.isEmpty && levels.allSatisfy { $0 == level } ? 0 : level
            return lines.map { line in
                if isBlank(line), lines.count > 1 { return line }
                let (quote, rest) = splitQuote(line)
                let length = (match(headingPrefix, rest) ?? match(listPrefix, rest))?.range.length ?? 0
                if level == 0, match(headingPrefix, rest) == nil { return line }
                let title = (rest as NSString).substring(from: length)
                return quote + (level == 0 ? "" : String(repeating: "#", count: level) + " ") + title.drop { $0 == " " || $0 == "\t" }
            }
        }
    }

    private static func isLineStart(_ position: Int, in text: NSString) -> Bool {
        position > 0 && position <= text.length && [0x0A, 0x0D].contains(text.character(at: position - 1))
    }

    private static func isBlank(_ line: String) -> Bool { line.allSatisfy { $0 == " " || $0 == "\t" } }

    private static func splitQuote(_ line: String) -> (quote: String, rest: String) {
        let length = match(quotePrefix, line)?.range.length ?? 0
        return ((line as NSString).substring(to: length), (line as NSString).substring(from: length))
    }

    static func toggle(_ block: Block, in text: NSString, selection: NSRange) -> MarkdownEdit {
        block == .quote ? toggleQuote(in: text, selection: selection) : toggleList(block, in: text, selection: selection)
    }

    private static func toggleQuote(in text: NSString, selection: NSRange) -> MarkdownEdit {
        editLines(text, selection) { lines in
            let isQuoted = lines.contains { !isBlank($0) } && lines.allSatisfy { match(quotePrefix, $0) != nil || isBlank($0) }
            return lines.map { line in
                guard isQuoted else { return isBlank(line) && lines.count > 1 ? ">" : "> " + line }
                guard let mark = line.firstIndex(of: ">"), !isBlank(line) else { return line }
                let rest = line[line.index(after: mark)...]
                return String(line[..<mark] + (rest.first == " " ? rest.dropFirst() : rest))
            }
        }
    }

    private static func toggleList(_ block: Block, in text: NSString, selection: NSRange) -> MarkdownEdit {
        func kind(_ rest: String) -> Block? {
            guard let hit = match(listPrefix, rest) else { return nil }
            return hit.range(at: 4).location != NSNotFound ? .tasks : hit.range(at: 3).location != NSNotFound ? .numbers : .bullets
        }
        let range = text.lineRange(for: selection)
        return editLines(text, selection) { lines in
            let filled = lines.filter { !isBlank(splitQuote($0).rest) }
            let isOff = !filled.isEmpty && filled.allSatisfy { kind(splitQuote($0).rest) == block }
            // The numbers go on from the list above, each depth on its own.
            var numbers: [Int: Int] = [:]
            if block == .numbers, range.location > 0 {
                let above = text.lineRange(for: NSRange(location: range.location - 1, length: 0))
                let rest = splitQuote(self.lines(in: above, of: text)[0].text).rest
                if let hit = match(listPrefix, rest), hit.range(at: 3).location != NSNotFound {
                    numbers[hit.range(at: 1).length] = Int((rest as NSString).substring(with: hit.range(at: 3)))
                }
            }
            return lines.map { line in
                let (quote, rest) = splitQuote(line)
                if isBlank(rest), lines.count > 1 { return line }
                let hit = match(listPrefix, rest)
                let indent = hit.map { (rest as NSString).substring(with: $0.range(at: 1)) } ?? String(rest.prefix { $0 == " " || $0 == "\t" })
                let length = hit?.range.length ?? match(headingPrefix, rest)?.range.length ?? indent.utf16.count
                let content = (rest as NSString).substring(from: length)
                let bullet = hit.flatMap { $0.range(at: 2).location == NSNotFound ? nil : (rest as NSString).substring(with: $0.range(at: 2)) } ?? "-"
                if isOff { return quote + indent + (block == .tasks ? bullet + " " : "") + content }
                switch block {
                case .bullets, .quote: return quote + indent + bullet + " " + content
                case .tasks: return kind(rest) == .tasks ? line : quote + indent + bullet + " [ ] " + content
                case .numbers:
                    let depth = indent.utf16.count
                    numbers = numbers.filter { $0.key <= depth }
                    numbers[depth, default: 0] += 1
                    return quote + indent + "\(numbers[depth]!). " + content
                }
            }
        }
    }

    // MARK: - Code block

    static func codeBlock(in text: NSString, selection: NSRange) -> MarkdownEdit {
        var selection = selection
        if selection.length > 0, isLineStart(NSMaxRange(selection), in: text) { selection.length -= 1 }
        let range = text.lineRange(for: selection)
        let lines = self.lines(in: range, of: text)
        func isFence(_ line: String) -> Bool { line.drop { $0 == " " }.hasPrefix("```") || line.drop { $0 == " " }.hasPrefix("~~~") }
        // The fences are in the selection, or directly around it.
        if lines.count >= 2, isFence(lines[0].text), isFence(lines.last!.text) {
            return unfenced(lines.dropFirst().dropLast(), range, ending: lines.last!.ending)
        }
        if range.location > 0, NSMaxRange(range) < text.length, !lines.contains(where: { isFence($0.text) }) {
            let above = text.lineRange(for: NSRange(location: range.location - 1, length: 0))
            let below = text.lineRange(for: NSRange(location: NSMaxRange(range), length: 0))
            let closing = self.lines(in: below, of: text)[0]
            if isFence(self.lines(in: above, of: text)[0].text), isFence(closing.text) {
                return unfenced(lines[...], NSUnionRange(above, below), ending: closing.ending)
            }
        }
        let newline = lines.first { !$0.ending.isEmpty }?.ending ?? (text.range(of: "\r\n").location == NSNotFound ? "\n" : "\r\n")
        var longest = 2, run = 0
        for character in text.substring(with: range) { run = character == "`" ? run + 1 : 0; longest = max(longest, run) }
        let fence = String(repeating: "`", count: longest + 1)
        let indent = String(lines[0].text.prefix { $0 == " " || $0 == "\t" })
        let body = lines.map(\.text).joined(separator: newline)
        let ending = lines.last!.ending
        let head = indent + fence + newline
        return MarkdownEdit(range: range, text: head + body + newline + indent + fence + ending,
                            selection: NSRange(location: range.location + head.utf16.count + (selection.length == 0 ? selection.location - range.location : 0),
                                               length: selection.length == 0 ? 0 : body.utf16.count))
    }

    /// `ending` is the line break behind the closing fence: the last line of the code takes it over.
    private static func unfenced(_ lines: ArraySlice<Line>, _ range: NSRange, ending: String) -> MarkdownEdit {
        let body = lines.dropLast().map { $0.text + $0.ending }.joined() + (lines.last?.text ?? "")
        return MarkdownEdit(range: range, text: body + ending, selection: NSRange(location: range.location, length: body.utf16.count))
    }
}
