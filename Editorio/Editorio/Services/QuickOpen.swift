//
//  QuickOpen.swift
//  Editorio
//
//  The rows of Quick Open: open files, recent files, then every file in the folder and the folders in it.
//  `name:42` opens the file at line 42.
//

import Foundation

final class QuickOpen: PaletteSource {
    struct File {
        let url: URL
        let name: String
        let path: String
    }

    private let folder: URL?
    private var files: [File]
    private var isLoading = false
    private let token = ProjectSearchToken()
    private var last: (query: String, deliver: ([PaletteItem], String) -> Void)?
    private let lastRow: PaletteItem?
    private let choose: (URL, _ line: Int?) -> Void
    private let queue = DispatchQueue(label: "com.editorio.quickopen", qos: .userInitiated)

    /// `known` files come first, in their order. `lastRow` stands below all files, whatever the text is.
    init(known: [URL], folder: URL?, lastRow: PaletteItem? = nil, choose: @escaping (URL, _ line: Int?) -> Void) {
        self.folder = folder
        self.lastRow = lastRow
        self.choose = choose
        files = Self.files(known, in: folder, except: [])
        guard let folder else { return }
        isLoading = true
        let paths = Set(files.map(\.url.standardizedFileURL.path))
        queue.async { [weak self, token] in
            let found = Self.files(FolderWalk.editableFiles(in: folder, isCancelled: { token.isCancelled }), in: folder, except: paths)
            DispatchQueue.main.async {
                guard let self else { return }
                self.files += found
                self.isLoading = false
                if let last = self.last { self.paletteResults(for: last.query, deliver: last.deliver) }
            }
        }
    }

    private static func files(_ urls: [URL], in folder: URL?, except known: Set<String>) -> [File] {
        var seen = known
        return urls.compactMap { url in
            guard seen.insert(url.standardizedFileURL.path).inserted else { return nil }
            return File(url: url, name: url.lastPathComponent, path: FolderWalk.shortPath(url, in: folder))
        }
    }

    func paletteDidClose() {
        token.cancel()
        last = nil
    }

    func paletteResults(for query: String, deliver: @escaping ([PaletteItem], String) -> Void) {
        last = (query, deliver)
        let files = self.files
        let (name, line) = Self.split(query)
        let title = isLoading ? "Quick Open: reading the folder…" : "Quick Open"
        let work = { [weak self] in
            let found = Self.search(name, in: files)
            DispatchQueue.main.async {
                guard let self, !self.token.isCancelled else { return }
                let rows = found.map { file in
                    PaletteItem(id: file.url.absoluteString, title: file.name, subtitle: file.path) { self.choose(file.url, line) }
                }
                let isEmpty = rows.isEmpty && !self.isLoading && !name.isEmpty
                deliver(rows + (self.lastRow.map { [$0] } ?? []), isEmpty ? "Quick Open: no file has this name" : title)
            }
        }
        // A queue of its own: the walk through a large folder must not hold the first rows back.
        DispatchQueue.global(qos: .userInitiated).async(execute: work)
    }

    /// `main.swift:42` is line 42 of main.swift.
    static func split(_ query: String) -> (name: String, line: Int?) {
        let query = query.trimmingCharacters(in: .whitespaces)
        guard let colon = query.lastIndex(of: ":") else { return (query, nil) }
        let number = query[query.index(after: colon)...]
        guard number.allSatisfy(\.isNumber) else { return (query, nil) }
        return (String(query[..<colon]), Int(number).flatMap { $0 > 0 ? $0 : nil })
    }

    /// The best matches first: a match in the name counts more than one in the path.
    static func search(_ query: String, in files: [File], limit: Int = 100) -> [File] {
        guard !query.isEmpty else { return Array(files.prefix(limit)) }
        let letters = Array(query.lowercased().utf8)
        var hits: [(file: File, score: Int, order: Int)] = []
        for (order, file) in files.enumerated() where contains(letters, in: file.path) {
            if let match = FuzzyMatcher.score(query: query, candidate: file.name) {
                let isStart = file.name.range(of: query, options: [.caseInsensitive, .anchored]) != nil
                let isPart = file.name.range(of: query, options: .caseInsensitive) != nil
                hits.append((file, match.score + 1_000 + (isStart ? 2_000 : isPart ? 1_000 : 0), order))
            } else if let match = FuzzyMatcher.score(query: query, candidate: file.path) {
                hits.append((file, match.score, order))
            }
        }
        hits.sort { ($0.score, $1.order) > ($1.score, $0.order) }
        return hits.prefix(limit).map(\.file)
    }

    /// A quick no for most files: the letters are not all there in this order.
    private static func contains(_ letters: [UInt8], in path: String) -> Bool {
        var index = 0
        for letter in path.lowercased().utf8 {
            if letter == letters[index] {
                index += 1
                if index == letters.count { return true }
            }
        }
        return false
    }
}
