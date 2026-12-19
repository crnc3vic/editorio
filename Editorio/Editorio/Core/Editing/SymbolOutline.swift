//
//  SymbolOutline.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Lightweight symbol outline extraction. Spec §11 (symbol outline).
//
//  Heuristic — works well enough for markdown and most languages:
//  - Markdown: every `^#+ ` heading line.
//  - Source files: lines whose first non-whitespace token is a recognised
//    declaration keyword (class, struct, enum, func, def, fn, type, fn, public, etc.)
//

import Foundation

struct DocumentSymbol: Equatable {
    enum Kind: Equatable {
        case heading(level: Int)
        case `function`
        case type
        case unknown
    }

    let name: String
    let kind: Kind
    let lineNumber: Int    // 1-indexed
    let location: Int      // UTF-16 offset of line start
}

enum SymbolOutline {

    private static let typeKeywords: Set<String> = [
        "class", "struct", "enum", "interface", "protocol", "trait", "type",
        "extension", "actor", "object",
    ]
    private static let funcKeywords: Set<String> = [
        "func", "fn", "def", "function", "method",
    ]

    /// Extract symbols from `text`. `language` tunes the parser:
    /// - `"markdown"` → headings only.
    /// - any other → declaration keywords + heading-style comments.
    static func symbols(in text: String, language: String) -> [DocumentSymbol] {
        let isMarkdown = language.lowercased() == "markdown"
        let nsText = text as NSString
        let length = nsText.length
        var symbols: [DocumentSymbol] = []
        var lineStart = 0
        var lineNumber = 0
        while lineStart < length {
            var lineEnd = lineStart
            while lineEnd < length, nsText.character(at: lineEnd) != 0x0A {
                lineEnd += 1
            }
            lineNumber += 1
            let line = nsText.substring(with: NSRange(location: lineStart, length: lineEnd - lineStart))
            if isMarkdown {
                if let heading = parseMarkdownHeading(line) {
                    symbols.append(DocumentSymbol(
                        name: heading.title,
                        kind: .heading(level: heading.level),
                        lineNumber: lineNumber,
                        location: lineStart
                    ))
                }
            } else {
                if let sym = parseDeclaration(line) {
                    symbols.append(DocumentSymbol(
                        name: sym.name,
                        kind: sym.kind,
                        lineNumber: lineNumber,
                        location: lineStart
                    ))
                }
            }
            lineStart = lineEnd + 1
        }
        return symbols
    }

    private static func parseMarkdownHeading(_ line: String) -> (level: Int, title: String)? {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        guard trimmed.hasPrefix("#") else { return nil }
        var level = 0
        var iter = trimmed.startIndex
        while iter < trimmed.endIndex, trimmed[iter] == "#", level < 6 {
            level += 1
            iter = trimmed.index(after: iter)
        }
        guard iter < trimmed.endIndex, trimmed[iter] == " " else { return nil }
        let title = String(trimmed[trimmed.index(after: iter)...]).trimmingCharacters(in: .whitespaces)
        if title.isEmpty { return nil }
        return (level, title)
    }

    private static func parseDeclaration(_ line: String) -> (name: String, kind: DocumentSymbol.Kind)? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        // Skip pure comment lines.
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("#") || trimmed.hasPrefix("--") {
            return nil
        }
        let tokens = trimmed.split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        guard !tokens.isEmpty else { return nil }
        // Strip leading visibility / annotation keywords.
        var idx = 0
        let modifiers: Set<String> = [
            "public", "private", "internal", "fileprivate", "open", "static", "final",
            "override", "async", "throws", "rethrows", "extension",
            "@objc", "@inlinable", "@discardableResult", "@MainActor", "@Sendable",
            "export", "default", "abstract", "virtual", "inline", "extern",
        ]
        while idx < tokens.count, modifiers.contains(tokens[idx]) {
            idx += 1
        }
        guard idx < tokens.count else { return nil }
        let keyword = tokens[idx]
        if typeKeywords.contains(keyword), idx + 1 < tokens.count {
            let raw = tokens[idx + 1]
            let name = stripPunctuation(raw)
            if !name.isEmpty {
                return (name, .type)
            }
        }
        if funcKeywords.contains(keyword), idx + 1 < tokens.count {
            let raw = tokens[idx + 1]
            let name = stripPunctuation(raw).split(separator: "(").first.map(String.init) ?? ""
            if !name.isEmpty {
                return (name, .function)
            }
        }
        return nil
    }

    private static func stripPunctuation(_ s: String) -> String {
        var out = ""
        for ch in s {
            if ch.isLetter || ch.isNumber || ch == "_" {
                out.append(ch)
            } else {
                break
            }
        }
        return out
    }
}
