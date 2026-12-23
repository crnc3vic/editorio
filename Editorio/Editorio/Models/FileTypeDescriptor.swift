//
//  FileTypeDescriptor.swift
//  Editorio
//
//  Created on 2026-02-07.
//

import Foundation

// MARK: - DocumentKind

/// Describes the kind of document being edited.
enum DocumentKind: Equatable {
    case untitled               // No type assigned yet (new document)
    case markdown
    case code(language: String)   // language identifier
    case plainText

    // MARK: Computed Properties

    /// Whether the markdown feature set applies to this document —
    /// parsing, preview rendering, the source/preview toggle, and
    /// markdown syntax highlighting.
    ///
    /// **Includes `.untitled` (2026-08-23).** A brand-new document is
    /// markdown-first: Editorio is a markdown editor, so ⌘N must give
    /// the user markdown, not plain text. Previously `.untitled`
    /// answered `false` here, which disabled preview and the toggle
    /// until the document was saved with a `.md` extension — three
    /// 1-star App Store reviews described exactly that.
    ///
    /// Every parse gate in `MarkdownDocument` reads this same property,
    /// so preview availability and parse availability flip together.
    /// That coupling is deliberate: enabling the preview pane without
    /// enabling the parser is how the empty-preview regressions of
    /// earlier versions happened.
    var isMarkdown: Bool {
        switch self {
        case .markdown, .untitled: return true
        case .code, .plainText:    return false
        }
    }

    /// Whether this document has not yet been assigned a type, i.e. it
    /// has never been saved. Distinct from `isMarkdown`: an untitled
    /// document is treated *as* markdown for editing purposes while
    /// still needing "pick a name and type" behaviour on save.
    var isUntitled: Bool {
        if case .untitled = self { return true }
        return false
    }

    /// Whether this document supports the preview pane (markdown, and
    /// new untitled documents which are markdown-first).
    var supportsPreview: Bool {
        return isMarkdown
    }

    /// The language identifier for syntax highlighting.
    var highlightLanguage: String {
        switch self {
        case .untitled:
            // Markdown-first: a new document highlights as markdown so
            // headings/emphasis style correctly as the user types.
            return "markdown"
        case .markdown:
            return "markdown"
        case .code(let language):
            return language
        case .plainText:
            return "plaintext"
        }
    }

    /// Human-readable display name for the document kind.
    var displayName: String {
        switch self {
        case .untitled:
            // Reflects the markdown-first treatment above so the status
            // bar doesn't claim "Text Document" while the editor is
            // offering markdown preview.
            return "Markdown"
        case .markdown:
            return "Markdown"
        case .code(let language):
            // Look up the display name from the descriptor table
            return FileTypeDescriptor.displayName(for: language) ?? language.capitalized
        case .plainText:
            return "Plain Text"
        }
    }
}

// MARK: - FileTypeDescriptor

/// Maps file extensions to languages and document capabilities.
/// Provides O(1) lookup from file extension to `DocumentKind`.
struct FileTypeDescriptor {

    // MARK: - Extension Registry

    /// Maps a lowercase file extension → (highlightr language ID, human-readable name).
    private static let extensionMap: [String: (language: String, displayName: String)] = {
        var map = [String: (language: String, displayName: String)]()

        // Swift
        map["swift"]    = ("swift", "Swift")

        // JavaScript
        map["js"]       = ("javascript", "JavaScript")
        map["jsx"]      = ("javascript", "JavaScript")
        map["mjs"]      = ("javascript", "JavaScript")
        map["cjs"]      = ("javascript", "JavaScript")

        // TypeScript
        map["ts"]       = ("typescript", "TypeScript")
        map["tsx"]      = ("typescript", "TypeScript")

        // Python
        map["py"]       = ("python", "Python")
        map["pyw"]      = ("python", "Python")

        // Ruby
        map["rb"]       = ("ruby", "Ruby")
        map["erb"]      = ("ruby", "Ruby")

        // Go
        map["go"]       = ("go", "Go")

        // Rust
        map["rs"]       = ("rust", "Rust")

        // C
        map["c"]        = ("c", "C")
        map["h"]        = ("c", "C")

        // C++
        map["cpp"]      = ("cpp", "C++")
        map["cc"]       = ("cpp", "C++")
        map["cxx"]      = ("cpp", "C++")
        map["hpp"]      = ("cpp", "C++")
        map["hh"]       = ("cpp", "C++")

        // C#
        map["cs"]       = ("csharp", "C#")

        // Java
        map["java"]     = ("java", "Java")

        // Kotlin
        map["kt"]       = ("kotlin", "Kotlin")
        map["kts"]      = ("kotlin", "Kotlin")

        // Scala
        map["scala"]    = ("scala", "Scala")
        map["sc"]       = ("scala", "Scala")

        // PHP
        map["php"]      = ("php", "PHP")

        // HTML
        map["html"]     = ("html", "HTML")
        map["htm"]      = ("html", "HTML")

        // CSS
        map["css"]      = ("css", "CSS")

        // SCSS
        map["scss"]     = ("scss", "SCSS")

        // LESS
        map["less"]     = ("less", "LESS")

        // JSON
        map["json"]     = ("json", "JSON")

        // YAML
        map["yml"]      = ("yaml", "YAML")
        map["yaml"]     = ("yaml", "YAML")

        // TOML
        map["toml"]     = ("ini", "TOML")

        // XML
        map["xml"]      = ("xml", "XML")
        map["plist"]    = ("xml", "XML")
        map["svg"]      = ("xml", "XML")
        map["xsd"]      = ("xml", "XML")
        map["xsl"]      = ("xml", "XML")

        // SQL
        map["sql"]      = ("sql", "SQL")

        // Shell
        map["sh"]       = ("bash", "Shell")
        map["bash"]     = ("bash", "Shell")
        map["zsh"]      = ("bash", "Shell")
        map["fish"]     = ("bash", "Shell")

        // PowerShell
        map["ps1"]      = ("powershell", "PowerShell")
        map["psm1"]     = ("powershell", "PowerShell")

        // Perl
        map["pl"]       = ("perl", "Perl")
        map["pm"]       = ("perl", "Perl")

        // R
        map["r"]        = ("r", "R")

        // Lua
        map["lua"]      = ("lua", "Lua")

        // Dart
        map["dart"]     = ("dart", "Dart")

        // Elixir
        map["ex"]       = ("elixir", "Elixir")
        map["exs"]      = ("elixir", "Elixir")

        // Haskell
        map["hs"]       = ("haskell", "Haskell")
        map["lhs"]      = ("haskell", "Haskell")

        // Objective-C
        map["m"]        = ("objectivec", "Objective-C")
        map["mm"]       = ("objectivec", "Objective-C")

        // Julia (2026-05-22). Language ID `julia` is the canonical
        // language ID; `.jl` is the official source-file extension
        // (per https://docs.julialang.org/). Without this entry the
        // Open dialog's UTType filter rejects `.jl` files because no
        // app on the system claims the extension and Editorio's
        // CFBundleDocumentTypes don't list it — the user reported
        // exactly this symptom.
        map["jl"]       = ("julia", "Julia")

        // TeX / LaTeX (2026-05-21). Registered as a first-class
        // language so the editor highlights, gutter-numbers, and
        // syntax-treats `.tex` / `.latex` / `.bib` / `.cls` / `.sty`
        // documents as code rather than degrading to plain text.
        // Language ID `latex` covers the LaTeX dialect (and is a
        // superset compatible with plain TeX).
        map["tex"]      = ("latex", "TeX/LaTeX")
        map["latex"]    = ("latex", "TeX/LaTeX")
        map["ltx"]      = ("latex", "TeX/LaTeX")
        map["sty"]      = ("latex", "TeX/LaTeX")
        map["cls"]      = ("latex", "TeX/LaTeX")
        map["dtx"]      = ("latex", "TeX/LaTeX")
        map["bib"]      = ("bibtex", "BibTeX")

        // Markdown (handled separately as .markdown kind, but registered here for completeness).
        // Seven canonical extensions.
        map["md"]       = ("markdown", "Markdown")
        map["markdown"] = ("markdown", "Markdown")
        map["mdown"]    = ("markdown", "Markdown")
        map["mkd"]      = ("markdown", "Markdown")
        map["mkdn"]     = ("markdown", "Markdown")
        map["mdtxt"]    = ("markdown", "Markdown")
        map["mdwn"]     = ("markdown", "Markdown")

        // Plain Text
        map["txt"]      = ("plaintext", "Plain Text")
        map["text"]     = ("plaintext", "Plain Text")
        map["log"]      = ("plaintext", "Plain Text")
        map["conf"]     = ("plaintext", "Plain Text")
        map["cfg"]      = ("plaintext", "Plain Text")
        map["ini"]      = ("plaintext", "Plain Text")
        map["env"]      = ("plaintext", "Plain Text")
        map["gitignore"] = ("plaintext", "Plain Text")

        return map
    }()

    /// Set of markdown extensions for fast lookup. Seven canonical
    /// variants.
    private static let markdownExtensions: Set<String> = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn",
    ]

    /// Set of plain text extensions for fast lookup.
    private static let plainTextExtensions: Set<String> = ["txt", "text", "log", "conf", "cfg", "ini", "env", "gitignore"]

    /// Filenames (without extensions) that map to specific languages.
    private static let filenameMap: [String: (language: String, displayName: String)] = [
        "Makefile":   ("makefile", "Makefile"),
        "Dockerfile": ("dockerfile", "Dockerfile"),
    ]

    /// Maps a language ID → its primary extension.
    private static let primaryExtensionMap: [String: String] = [
        "swift": "swift",
        "javascript": "js",
        "typescript": "ts",
        "python": "py",
        "ruby": "rb",
        "go": "go",
        "rust": "rs",
        "c": "c",
        "cpp": "cpp",
        "csharp": "cs",
        "java": "java",
        "kotlin": "kt",
        "scala": "scala",
        "php": "php",
        "html": "html",
        "css": "css",
        "scss": "scss",
        "less": "less",
        "json": "json",
        "yaml": "yml",
        "ini": "toml",
        "xml": "xml",
        "sql": "sql",
        "bash": "sh",
        "powershell": "ps1",
        "perl": "pl",
        "r": "r",
        "lua": "lua",
        "dart": "dart",
        "elixir": "ex",
        "haskell": "hs",
        "objectivec": "m",
        "julia": "jl",
        "latex": "tex",
        "bibtex": "bib",
        "makefile": "Makefile",
        "dockerfile": "Dockerfile",
        "markdown": "md",
        "plaintext": "txt",
    ]

    // MARK: - Detection

    /// Detects the `DocumentKind` from a file URL.
    /// Checks the file extension first, then falls back to filename matching
    /// (for `Makefile`, `Dockerfile`, etc.), and finally to `.plainText`.
    static func detect(from url: URL) -> DocumentKind {
        // First, try extension-based detection
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty {
            return detect(fromExtension: ext)
        }

        // No extension — check filename
        let filename = url.lastPathComponent
        if let entry = filenameMap[filename] {
            return .code(language: entry.language)
        }

        // Unknown → plain text
        return .plainText
    }

    /// Detects the `DocumentKind` from a file extension string (case-insensitive).
    static func detect(fromExtension ext: String) -> DocumentKind {
        let lowered = ext.lowercased()

        // Markdown?
        if markdownExtensions.contains(lowered) {
            return .markdown
        }

        // Plain text?
        if plainTextExtensions.contains(lowered) {
            return .plainText
        }

        // Known code language?
        if let entry = extensionMap[lowered], entry.language != "markdown" && entry.language != "plaintext" {
            return .code(language: entry.language)
        }

        // Unknown extension → plain text
        return .plainText
    }

    // MARK: - Queries

    /// Returns the primary (most common) extension for a given language ID.
    static func primaryExtension(for language: String) -> String {
        return primaryExtensionMap[language] ?? "txt"
    }

    /// Returns the human-readable display name for a language ID.
    static func displayName(for language: String) -> String? {
        // Search the extension map for the first entry with this language
        for (_, entry) in extensionMap where entry.language == language {
            return entry.displayName
        }
        return nil
    }

    /// All registered file extensions the app can handle.
    static var allSupportedExtensions: [String] {
        return Array(extensionMap.keys).sorted()
    }

    /// All supported languages with their associated extensions, the usual one first, suitable for UI display.
    static var supportedLanguages: [(name: String, extensions: [String])] {
        // Group extensions by language
        var grouped = [String: (name: String, extensions: [String])]()
        for (ext, entry) in extensionMap {
            if var existing = grouped[entry.language] {
                existing.extensions.append(ext)
                grouped[entry.language] = existing
            } else {
                grouped[entry.language] = (name: entry.displayName, extensions: [ext])
            }
        }

        // Add filename-based entries
        for (filename, entry) in filenameMap {
            if var existing = grouped[entry.language] {
                existing.extensions.append(filename)
                grouped[entry.language] = existing
            } else {
                grouped[entry.language] = (name: entry.displayName, extensions: [filename])
            }
        }

        return grouped
            .map { language, entry in
                let usual = primaryExtensionMap[language]
                return (name: entry.name, extensions: entry.extensions.sorted { ($0 != usual ? 1 : 0, $0) < ($1 != usual ? 1 : 0, $1) })
            }
            .sorted { $0.name.lowercased() < $1.name.lowercased() }
    }

    // MARK: - Extension Classification (for MDDocumentController)

    /// Whether the given extension belongs to a code file (not markdown, not plain text).
    static func isCodeExtension(_ ext: String) -> Bool {
        let lowered = ext.lowercased()
        guard let entry = extensionMap[lowered] else { return false }
        return entry.language != "markdown" && entry.language != "plaintext"
    }

    /// Whether the given extension belongs to a plain text file.
    static func isPlainTextExtension(_ ext: String) -> Bool {
        return plainTextExtensions.contains(ext.lowercased())
    }

    /// Whether the given extension belongs to a markdown file.
    static func isMarkdownExtension(_ ext: String) -> Bool {
        return markdownExtensions.contains(ext.lowercased())
    }

    // MARK: - Editable-file gate (sidebar filtering)

    /// Returns `true` when the editor can usefully open the file at
    /// `url`. Used by the project sidebar to filter out binary
    /// formats (PDFs, images, archives, audio/video, executables)
    /// while still surfacing every text-based file the user might
    /// want to edit — markdown, plain text, configuration files,
    /// shell scripts, source code, dotfiles, and the well-known
    /// extensionless filenames in `filenameMap` (Makefile,
    /// Dockerfile, …).
    ///
    /// Strategy:
    ///   1. Extensionless files: editable when the basename is in
    ///      `filenameMap`, OR the basename starts with `.` (a
    ///      dotfile like `.zshrc` / `.gitignore` is virtually
    ///      always editable).
    ///   2. Files with an extension: editable when the extension
    ///      sits in any of `markdownExtensions`,
    ///      `plainTextExtensions`, the code `extensionMap`, or the
    ///      curated `additionalEditableExtensions` list below
    ///      (filenames whose extensions imply text but aren't a
    ///      first-class language — e.g. `.yaml`, `.toml`).
    static func isEditableFile(at url: URL) -> Bool {
        let filename = url.lastPathComponent
        let ext = url.pathExtension.lowercased()

        if ext.isEmpty {
            // Extensionless: only editable when we know the
            // canonical filename (Makefile, Dockerfile) or it's a
            // dotfile.
            if filenameMap[filename] != nil { return true }
            if filename.hasPrefix(".") && filename.count > 1 { return true }
            return false
        }

        if markdownExtensions.contains(ext) { return true }
        if plainTextExtensions.contains(ext) { return true }
        if extensionMap[ext] != nil { return true }
        if additionalEditableExtensions.contains(ext) { return true }

        return false
    }

    /// Extra plain-text-ish extensions that aren't first-class
    /// languages but are virtually always plain text. Kept separate
    /// from `plainTextExtensions` so the existing detect-by-extension
    /// path (which falls back to `.plainText` for unknown extensions
    /// anyway) is unaffected — this list ONLY influences the
    /// sidebar's editable-file gate.
    private static let additionalEditableExtensions: Set<String> = [
        // Config / data
        "yaml", "yml", "toml", "json", "json5", "xml", "plist",
        "properties", "csv", "tsv",
        // Shell / scripts
        "sh", "bash", "zsh", "fish", "ksh", "ps1", "psm1",
        // Web
        "html", "htm", "css", "scss", "sass", "less",
        "vue", "svelte", "njk", "jinja", "jinja2", "tpl",
        // Build / package files
        "lock", "gradle", "sbt", "cmake", "mk",
        // Docs / prose
        "rst", "asciidoc", "adoc", "tex", "bib", "org",
        // Misc
        "diff", "patch", "sql", "graphql", "gql", "proto",
        "dockerignore", "editorconfig", "npmrc", "nvmrc",
        "babelrc", "eslintrc", "prettierrc",
    ]
}
