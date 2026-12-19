//
//  CommentSyntax.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Used by `Cmd+/` (line comment) and `Cmd+Shift+/` (block comment).
//

import Foundation

/// Comment delimiters for a programming language.
///
/// `line` is the line-comment marker (e.g. `//`, `#`, `--`). `nil` if the
/// language has no line-comment syntax (HTML, CSS, etc.).
///
/// `blockOpen` / `blockClose` are the block-comment delimiters. Both must be
/// non-`nil` for block comments to be supported. If either is `nil` the language
/// has no block-comment syntax (most shell-style languages).
struct CommentSyntax: Equatable {

    /// Line-comment marker (e.g. `"//"` or `"#"`). `nil` if the language has none.
    let line: String?

    /// Opening delimiter of a block comment (e.g. `"/*"`). `nil` if none.
    let blockOpen: String?

    /// Closing delimiter of a block comment (e.g. `"*/"`). `nil` if none.
    let blockClose: String?

    /// `true` when the language has at least one comment style.
    var hasAnyComment: Bool {
        return line != nil || (blockOpen != nil && blockClose != nil)
    }

    /// `true` when the language supports block comments.
    var hasBlockComment: Bool {
        return blockOpen != nil && blockClose != nil
    }

    // MARK: - Common syntaxes

    /// `// … /* … */` — most C-family languages.
    static let cFamily = CommentSyntax(line: "//", blockOpen: "/*", blockClose: "*/")
    /// `# …` only — Python/Ruby/Shell/YAML/TOML/Make/Dockerfile/R/Perl/etc.
    static let hashOnly = CommentSyntax(line: "#", blockOpen: nil, blockClose: nil)
    /// `<!-- … -->` block only — HTML/XML/SVG/Markdown.
    static let xmlStyle = CommentSyntax(line: nil, blockOpen: "<!--", blockClose: "-->")
    /// `/* … */` block only — CSS.
    static let cssStyle = CommentSyntax(line: nil, blockOpen: "/*", blockClose: "*/")
    /// `-- …` line + `/* … */` block — SQL.
    static let sqlStyle = CommentSyntax(line: "--", blockOpen: "/*", blockClose: "*/")
    /// `-- …` line + `--[[ … ]]` block — Lua.
    static let luaStyle = CommentSyntax(line: "--", blockOpen: "--[[", blockClose: "]]")
    /// `;` line only — Lisp/INI.
    static let semicolon = CommentSyntax(line: ";", blockOpen: nil, blockClose: nil)
    /// No comment syntax at all — JSON, plain text.
    static let none = CommentSyntax(line: nil, blockOpen: nil, blockClose: nil)

    // MARK: - Lookup

    /// Returns the comment syntax for a language identifier.
    /// Returns `nil` when the language has no comment syntax (e.g. JSON, plain text).
    /// The caller (UI handler) should beep / no-op on `nil`.
    static func forLanguage(_ id: String) -> CommentSyntax? {
        let lowered = id.lowercased()
        // `.none` for `CommentSyntax` is shadowed by `Optional.none` in
        // equality comparisons, so we detect "no syntax" via `hasAnyComment`
        // rather than an `==` check.
        guard let entry = languageMap[lowered], entry.hasAnyComment else {
            return nil
        }
        return entry
    }

    /// Mapping from language ID → `CommentSyntax`.
    /// Keep in sync with `FileTypeDescriptor.extensionMap` languages.
    /// Languages missing from this table fall through to `nil` (no comments).
    private static let languageMap: [String: CommentSyntax] = [
        // C-family — `//` line + `/* */` block
        "swift":      .cFamily,
        "javascript": .cFamily,
        "typescript": .cFamily,
        "java":       .cFamily,
        "kotlin":     .cFamily,
        "scala":      .cFamily,
        "go":         .cFamily,
        "rust":       .cFamily,
        "c":          .cFamily,
        "cpp":        .cFamily,
        "csharp":     .cFamily,
        "objectivec": .cFamily,
        "dart":       .cFamily,
        "php":        .cFamily,
        "scss":       .cFamily,
        "less":       .cFamily,

        // Hash-only — `#`
        "python":     .hashOnly,
        "ruby":       .hashOnly,
        "bash":       .hashOnly,
        "shell":      .hashOnly,
        "zsh":        .hashOnly,
        "yaml":       .hashOnly,
        "perl":       .hashOnly,
        "elixir":     .hashOnly,
        "r":          .hashOnly,
        "makefile":   .hashOnly,
        "dockerfile": .hashOnly,
        "ini":        .hashOnly,
        "toml":       .hashOnly,
        "powershell": .hashOnly,

        // XML-style — `<!-- -->`
        "html":       .xmlStyle,
        "xml":        .xmlStyle,
        "markdown":   .xmlStyle,

        // CSS — `/* */` only
        "css":        .cssStyle,

        // SQL — `--` line + `/* */` block
        "sql":        .sqlStyle,

        // Lua — `--` line + `--[[ ]]` block
        "lua":        .luaStyle,

        // Haskell — `--` line + `{- -}` block
        "haskell":    CommentSyntax(line: "--", blockOpen: "{-", blockClose: "-}"),

        // Languages with no comment syntax (still listed → resolved to nil)
        "json":       .none,
        "plaintext":  .none,
    ]
}
