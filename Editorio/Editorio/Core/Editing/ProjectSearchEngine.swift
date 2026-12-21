//
//  ProjectSearchEngine.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Cancellable, depth-first text search across a project directory.
//  Searches incrementally and can be cancelled at any point
//  (project-wide search).
//
//  One file at a time; the caller passes a `Token` to cancel mid-stream. Skips
//  binary and hidden files, and folders that tools fill (`FolderWalk`).
//

import Foundation

/// One match in the project search.
struct ProjectSearchHit: Equatable {
    let url: URL
    let lineNumber: Int
    let preview: String
    let matchRange: NSRange   // within `preview`
}

/// Cancellation handle. Caller flips `isCancelled` to abort the running search.
final class ProjectSearchToken {
    private let lock = NSLock()
    private var _cancelled = false
    var isCancelled: Bool {
        lock.lock(); defer { lock.unlock() }
        return _cancelled
    }
    func cancel() {
        lock.lock(); defer { lock.unlock() }
        _cancelled = true
    }
}

enum ProjectSearchEngine {

    /// Maximum file size considered for project search (avoid huge binaries / minified files).
    private static let maxFileBytes = 4 * 1024 * 1024  // 4 MB

    /// Run a cancellable search. `onHit` fires for every hit on the calling
    /// dispatch queue (caller's responsibility to bridge to main if needed).
    /// Returns when complete or cancelled. `openTexts` holds the text of open documents by path:
    /// what is on the screen is searched, not what was saved last.
    static func search(
        query: String,
        in root: URL,
        caseSensitive: Bool = false,
        regex: Bool = false,
        openTexts: [String: String] = [:],
        token: ProjectSearchToken,
        onHit: @escaping (ProjectSearchHit) -> Void
    ) {
        guard !query.isEmpty else { return }

        let options: NSRegularExpression.Options = [.anchorsMatchLines, caseSensitive ? [] : .caseInsensitive]
        let expression = regex ? try? NSRegularExpression(pattern: query, options: options) : nil
        if regex && expression == nil { return }   // invalid pattern

        FolderWalk.visit(root) { url, size in
            let open = openTexts[url.standardizedFileURL.path]
            if open == nil, size > maxFileBytes { return !token.isCancelled }
            autoreleasepool {
                guard let text = open ?? self.text(of: url) else { return }
                searchText(text as NSString, of: url, token: token, onHit: onHit) { range in
                    let text = text as NSString
                    return expression.map { $0.rangeOfFirstMatch(in: text as String, range: range) }
                        ?? text.range(of: query, options: caseSensitive ? [] : .caseInsensitive, range: range)
                }
            }
            return !token.isCancelled
        }
    }

    private static func text(of url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !BinaryDetector.isBinary(data) else { return nil }
        return String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1)
    }

    /// One hit for each line with a match.
    private static func searchText(_ text: NSString, of url: URL, token: ProjectSearchToken,
                                   onHit: (ProjectSearchHit) -> Void, find: (NSRange) -> NSRange) {
        var start = 0
        var lineNumber = 1
        var end = lineEnd(from: 0, in: text)
        while start < text.length, !token.isCancelled {
            let match = find(NSRange(location: start, length: text.length - start))
            guard match.location != NSNotFound else { return }
            // Counts the lines up to the match, as the editor counts them.
            while match.location >= end.next, end.next < text.length {
                start = end.next
                end = lineEnd(from: start, in: text)
                lineNumber += 1
            }
            let line = NSRange(location: start, length: end.contents - start)
            let location = min(match.location, NSMaxRange(line))
            onHit(ProjectSearchHit(url: url, lineNumber: lineNumber, preview: text.substring(with: line),
                                   matchRange: NSRange(location: location - start, length: min(NSMaxRange(match), NSMaxRange(line)) - location)))
            start = end.next
            end = lineEnd(from: start, in: text)
            lineNumber += 1
        }
    }

    private static func lineEnd(from start: Int, in text: NSString) -> (contents: Int, next: Int) {
        let end = text.rangeOfCharacter(from: lineBreaks, range: NSRange(location: start, length: text.length - start)).location
        guard end != NSNotFound else { return (text.length, text.length) }
        let isPair = text.character(at: end) == 0x0D && end + 1 < text.length && text.character(at: end + 1) == 0x0A
        return (end, end + (isPair ? 2 : 1))
    }

    private static let lineBreaks = CharacterSet(charactersIn: "\r\n")
}
