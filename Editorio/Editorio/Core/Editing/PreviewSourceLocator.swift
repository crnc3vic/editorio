//
//  PreviewSourceLocator.swift
//  Editorio
//
//  Finds the place in the Markdown source that a place in the preview shows, by the text around it.
//

import Foundation

enum PreviewSourceLocator {
    /// Characters before and after the place that are looked for together, most telling first.
    private static let windows = [(24, 24), (16, 16), (10, 10), (24, 0), (0, 24), (12, 0), (0, 12), (6, 6), (6, 0), (0, 6), (3, 3), (3, 0), (0, 3)]

    /// The offset in `source` that shows as `position` in `rendered`, or nil when no text around it is unique enough.
    /// - Parameter guess: the rough place in the source, for text that comes up more than once.
    static func offset(of position: Int, in rendered: NSString, source: NSString, guess: Int) -> Int? {
        if rendered.length == 0 { return source.length }
        let position = min(max(position, 0), rendered.length)
        let shown = plainQuotes(rendered)
        let line = shown.paragraphRange(for: NSRange(location: position, length: 0))
        var lineEnd = NSMaxRange(line)
        while lineEnd > line.location, isLineBreak(shown.character(at: lineEnd - 1)) { lineEnd -= 1 }
        let place = min(position, lineEnd)

        var tried = Set<NSRange>()
        for (before, after) in windows {
            let start = max(line.location, place - before)
            let end = min(lineEnd, place + after)
            guard start < end else { continue }
            let window = shown.rangeOfComposedCharacterSequences(for: NSRange(location: start, length: end - start))
            guard tried.insert(window).inserted else { continue }
            let text = shown.substring(with: window)
            guard text.contains(where: { $0.isLetter || $0.isNumber || $0.unicodeScalars.contains { $0.properties.isEmoji } }) else { continue }
            guard let match = match(of: text, at: window.location, in: shown, source: source, guess: guess) else { continue }
            return match + place - window.location
        }
        return nil
    }

    /// The occurrence in the source with the same number as in the preview. When the counts differ
    /// (the text is also in a link target, say) the nearest one counts, if the text is long enough to trust.
    private static func match(of text: String, at location: Int, in shown: NSString, source: NSString, guess: Int) -> Int? {
        let places = occurrences(of: text, in: source)
        guard !places.isEmpty else { return nil }
        let shownPlaces = occurrences(of: text, in: shown)
        if places.count == shownPlaces.count, let number = shownPlaces.firstIndex(of: location) { return places[number] }
        guard places.count == 1 || (text as NSString).length >= 10 else { return nil }
        return places.min { abs($0 - guess) < abs($1 - guess) }
    }

    /// At most 500: a text that common says nothing about the place.
    private static func occurrences(of text: String, in string: NSString) -> [Int] {
        var places: [Int] = []
        var start = 0
        while start < string.length, places.count < 500 {
            let found = string.range(of: text, options: .literal, range: NSRange(location: start, length: string.length - start))
            guard found.location != NSNotFound else { break }
            places.append(found.location)
            start = found.location + 1
        }
        return places
    }

    /// The preview shows ’ for ' and “ for ". One character stays one character.
    private static func plainQuotes(_ text: NSString) -> NSString {
        guard text.rangeOfCharacter(from: CharacterSet(charactersIn: "‘’“”")).location != NSNotFound else { return text }
        let result = NSMutableString(string: text)
        for (curly, plain) in [("‘", "'"), ("’", "'"), ("“", "\""), ("”", "\"")] {
            result.replaceOccurrences(of: curly, with: plain, options: .literal, range: NSRange(location: 0, length: result.length))
        }
        return result
    }

    private static func isLineBreak(_ character: unichar) -> Bool {
        character == 0x0A || character == 0x0D || character == 0x2028 || character == 0x2029
    }
}
