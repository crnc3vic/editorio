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
//  Strategy: serial dispatch on a low-priority queue; one file at a time;
//  the caller passes a `Token` to cancel mid-stream. Skips obvious noise
//  (binary files, hidden files, build artefacts).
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

    /// Folders that should never be searched.
    private static let skipDirectoryNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", "build", "DerivedData", ".build",
        ".idea", "Pods", "vendor", ".venv", "__pycache__", ".DS_Store"
    ]

    /// Maximum file size considered for project search (avoid huge binaries / minified files).
    private static let maxFileBytes = 4 * 1024 * 1024  // 4 MB

    /// Run a cancellable search. `onHit` fires for every hit on the calling
    /// dispatch queue (caller's responsibility to bridge to main if needed).
    /// Returns when complete or cancelled.
    static func search(
        query: String,
        in root: URL,
        caseSensitive: Bool = false,
        regex: Bool = false,
        token: ProjectSearchToken,
        onHit: @escaping (ProjectSearchHit) -> Void
    ) {
        guard !query.isEmpty else { return }

        let regexObj: NSRegularExpression? = {
            guard regex else { return nil }
            let opts: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
            return try? NSRegularExpression(pattern: query, options: opts)
        }()
        if regex && regexObj == nil { return }   // invalid pattern

        let fm = FileManager.default
        var stack: [URL] = [root]
        while !stack.isEmpty {
            if token.isCancelled { return }
            let dir = stack.removeLast()
            guard let entries = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants]
            ) else { continue }
            for url in entries {
                if token.isCancelled { return }
                let values = (try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])) ?? URLResourceValues()
                if values.isDirectory == true {
                    if !skipDirectoryNames.contains(url.lastPathComponent) {
                        stack.append(url)
                    }
                    continue
                }
                let size = values.fileSize ?? 0
                if size > maxFileBytes { continue }
                searchFile(at: url, query: query, regex: regexObj, caseSensitive: caseSensitive, token: token, onHit: onHit)
            }
        }
    }

    private static func searchFile(
        at url: URL,
        query: String,
        regex: NSRegularExpression?,
        caseSensitive: Bool,
        token: ProjectSearchToken,
        onHit: @escaping (ProjectSearchHit) -> Void
    ) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return }
        if BinaryDetector.isBinary(data) { return }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }

        let nsText = text as NSString
        let length = nsText.length

        // Walk lines.
        var lineStart = 0
        var lineNumber = 0
        while lineStart < length {
            if token.isCancelled { return }
            var lineEnd = lineStart
            while lineEnd < length, nsText.character(at: lineEnd) != 0x0A {
                lineEnd += 1
            }
            lineNumber += 1
            let lineRange = NSRange(location: lineStart, length: lineEnd - lineStart)
            let line = nsText.substring(with: lineRange)
            if let match = matchRange(in: line, query: query, regex: regex, caseSensitive: caseSensitive) {
                onHit(ProjectSearchHit(
                    url: url,
                    lineNumber: lineNumber,
                    preview: line,
                    matchRange: match
                ))
            }
            lineStart = lineEnd + 1
        }
    }

    private static func matchRange(in line: String, query: String, regex: NSRegularExpression?, caseSensitive: Bool) -> NSRange? {
        if let regex = regex {
            let r = NSRange(location: 0, length: (line as NSString).length)
            return regex.firstMatch(in: line, options: [], range: r)?.range
        }
        let opts: NSString.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        let r = (line as NSString).range(of: query, options: opts)
        return r.location == NSNotFound ? nil : r
    }
}
