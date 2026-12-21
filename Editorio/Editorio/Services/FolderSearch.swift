//
//  FolderSearch.swift
//  Editorio
//
//  The rows of Search in Folder. The lines come in while the person types.
//

import Foundation

final class FolderSearch: PaletteSource {
    static let limit = 500

    private let folder: URL
    private let openTexts: () -> [String: String]
    private let choose: (ProjectSearchHit) -> Void
    private var token = ProjectSearchToken()
    private let queue = DispatchQueue(label: "com.editorio.search", qos: .userInitiated)
    /// The last text, for the next time.
    private(set) static var lastQuery = ""

    init(folder: URL, openTexts: @escaping () -> [String: String], choose: @escaping (ProjectSearchHit) -> Void) {
        self.folder = folder
        self.openTexts = openTexts
        self.choose = choose
    }

    func paletteDidClose() { token.cancel() }

    func paletteResults(for text: String, deliver: @escaping ([PaletteItem], String) -> Void) {
        token.cancel()
        let token = ProjectSearchToken()
        self.token = token
        Self.lastQuery = text
        let name = folder.lastPathComponent
        let (query, isPattern) = Self.split(text)
        guard !query.isEmpty else { return deliver([], "Search in “\(name)”") }
        guard !isPattern || (try? NSRegularExpression(pattern: query)) != nil else { return deliver([], "This pattern is not complete.") }
        let texts = openTexts()
        // Typing on stops a search before it has begun.
        queue.asyncAfter(deadline: .now() + 0.12) { [folder, choose] in
            guard !token.isCancelled else { return }
            var rows: [PaletteItem] = []
            var paths = Set<String>()
            var shown = Date()
            func show(_ isDone: Bool) {
                let rows = rows, title = Self.title(lines: rows.count, files: paths.count, folder: name, isDone: isDone)
                DispatchQueue.main.async { if !token.isCancelled || rows.count >= Self.limit { deliver(rows, title) } }
            }
            ProjectSearchEngine.search(query: query, in: folder, regex: isPattern, openTexts: texts, token: token) { hit in
                guard rows.count < Self.limit else { return }
                rows.append(Self.row(hit, in: folder) { choose(hit) })
                paths.insert(hit.url.path)
                if rows.count == Self.limit { token.cancel() }
                if shown.timeIntervalSinceNow < -0.15 {
                    shown = Date()
                    show(false)
                }
            }
            show(true)
        }
    }

    static func title(lines: Int, files: Int, folder: String, isDone: Bool) -> String {
        if lines >= limit { return "The first \(limit) lines in “\(folder)”. Type more to find less." }
        let count = "\(lines) line\(lines == 1 ? "" : "s") in \(files) file\(files == 1 ? "" : "s")"
        if !isDone { return "\(count), still searching “\(folder)”…" }
        return lines == 0 ? "Nothing found in “\(folder)”" : "\(count) of “\(folder)”"
    }

    /// `/pattern/` is a regular expression.
    static func split(_ text: String) -> (query: String, isPattern: Bool) {
        guard text.count > 2, text.hasPrefix("/"), text.hasSuffix("/") else { return (text, false) }
        return (String(text.dropFirst().dropLast()), true)
    }

    /// The line without its indent. From a long line, the part around the match.
    static func row(_ hit: ProjectSearchHit, in folder: URL, action: (() -> Void)? = nil) -> PaletteItem {
        let line = hit.preview as NSString
        var start = 0
        while start < hit.matchRange.location, [0x20, 0x09].contains(line.character(at: start)) { start += 1 }
        let isCut = hit.matchRange.location - start > 60
        if isCut { start = line.rangeOfComposedCharacterSequence(at: hit.matchRange.location - 40).location }
        var end = line.length
        if end - start > 300 { end = line.rangeOfComposedCharacterSequence(at: start + 300).location }
        let title = (isCut ? "…" : "") + line.substring(with: NSRange(location: start, length: end - start)).replacingOccurrences(of: "\t", with: " ")
        let match = NSRange(location: hit.matchRange.location - start + (isCut ? 1 : 0), length: hit.matchRange.length)
        let highlight = NSIntersectionRange(match, NSRange(location: 0, length: title.utf16.count))
        return PaletteItem(id: "\(hit.url.path):\(hit.lineNumber)", title: title,
                           subtitle: "\(FolderWalk.shortPath(hit.url, in: folder)):\(hit.lineNumber)",
                           highlight: highlight.length > 0 ? highlight : nil, action: action)
    }
}
