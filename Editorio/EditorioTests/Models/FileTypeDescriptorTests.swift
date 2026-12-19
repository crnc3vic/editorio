//
//  FileTypeDescriptorTests.swift
//  Editorio Tests
//
//  Created on 2026-02-07.
//

import XCTest
@testable import Editorio

class FileTypeDescriptorTests: XCTestCase {
    
    // MARK: - DocumentKind Properties
    
    func testMarkdownKindProperties() {
        let kind = DocumentKind.markdown
        XCTAssertTrue(kind.isMarkdown)
        XCTAssertTrue(kind.supportsPreview)
        XCTAssertEqual(kind.highlightLanguage, "markdown")
        XCTAssertEqual(kind.displayName, "Markdown")
    }
    
    func testCodeKindProperties() {
        let kind = DocumentKind.code(language: "javascript")
        XCTAssertFalse(kind.isMarkdown)
        XCTAssertFalse(kind.supportsPreview)
        XCTAssertEqual(kind.highlightLanguage, "javascript")
        XCTAssertEqual(kind.displayName, "JavaScript")
    }
    
    func testPlainTextKindProperties() {
        let kind = DocumentKind.plainText
        XCTAssertFalse(kind.isMarkdown)
        XCTAssertFalse(kind.supportsPreview)
        XCTAssertEqual(kind.highlightLanguage, "plaintext")
        XCTAssertEqual(kind.displayName, "Plain Text")
    }
    
    // MARK: - DocumentKind.untitled Properties
    
    /// **Contract changed 2026-08-23 (App Store feedback fix A1).**
    /// `.untitled` is now markdown-FIRST: a new document gets the full
    /// markdown feature set (parse, preview, toggle, md highlighting)
    /// instead of behaving as plain text until saved as `.md`. Three
    /// 1-star reviews described the old behaviour. The assertions below
    /// previously asserted the defect.
    func testUntitledKindProperties() {
        let kind = DocumentKind.untitled
        XCTAssertTrue(kind.isMarkdown, ".untitled is markdown-first")
        XCTAssertTrue(kind.isUntitled, ".untitled should report isUntitled == true")
        XCTAssertTrue(kind.supportsPreview, ".untitled must offer preview + toggle")
        XCTAssertEqual(kind.highlightLanguage, "markdown", ".untitled should use markdown highlighting")
        XCTAssertEqual(kind.displayName, "Markdown", ".untitled display name should be 'Markdown'")
    }
    
    func testIsUntitled_returnsTrue_onlyForUntitled() {
        XCTAssertTrue(DocumentKind.untitled.isUntitled, ".untitled.isUntitled should be true")
        XCTAssertFalse(DocumentKind.markdown.isUntitled, ".markdown.isUntitled should be false")
        XCTAssertFalse(DocumentKind.plainText.isUntitled, ".plainText.isUntitled should be false")
        XCTAssertFalse(DocumentKind.code(language: "swift").isUntitled, ".code.isUntitled should be false")
    }
    
    /// `isUntitled` and `isMarkdown` are now orthogonal: an untitled
    /// document is markdown for *editing* purposes while still needing
    /// name-and-type selection on save. Both must be true together.
    func testIsMarkdown_returnsTrue_forUntitled() {
        XCTAssertTrue(DocumentKind.untitled.isMarkdown, ".untitled is markdown-first")
        XCTAssertTrue(DocumentKind.untitled.isUntitled, "…and still reports untitled for save logic")
    }
    
    func testSupportsPreview_returnsTrue_forUntitled() {
        XCTAssertTrue(DocumentKind.untitled.supportsPreview, ".untitled must support preview")
    }
    
    /// Non-markdown kinds must remain clamped — this is the guard that
    /// keeps the A1 change from leaking preview onto code/plain text.
    func testSupportsPreview_remainsFalse_forNonMarkdownKinds() {
        XCTAssertFalse(DocumentKind.plainText.supportsPreview, ".plainText must not support preview")
        XCTAssertFalse(DocumentKind.code(language: "swift").supportsPreview, ".code must not support preview")
    }
    
    func testDocumentKindEquality_withUntitled() {
        XCTAssertEqual(DocumentKind.untitled, DocumentKind.untitled, ".untitled should equal .untitled")
        XCTAssertNotEqual(DocumentKind.untitled, DocumentKind.plainText, ".untitled should not equal .plainText")
        XCTAssertNotEqual(DocumentKind.untitled, DocumentKind.markdown, ".untitled should not equal .markdown")
        XCTAssertNotEqual(DocumentKind.untitled, DocumentKind.code(language: "swift"), ".untitled should not equal .code")
    }
    
    // MARK: - Extension Detection
    
    func testDetectMarkdownExtensions() {
        for ext in ["md", "markdown", "mdown", "mkdn"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .markdown, "Extension .\(ext) should detect as markdown")
        }
    }
    
    func testDetectSwiftExtension() {
        let kind = FileTypeDescriptor.detect(fromExtension: "swift")
        XCTAssertEqual(kind, .code(language: "swift"))
    }
    
    func testDetectJavaScriptExtensions() {
        for ext in ["js", "jsx", "mjs", "cjs"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .code(language: "javascript"), "Extension .\(ext) should be JavaScript")
        }
    }
    
    func testDetectTypeScriptExtensions() {
        for ext in ["ts", "tsx"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .code(language: "typescript"), "Extension .\(ext) should be TypeScript")
        }
    }
    
    func testDetectPythonExtension() {
        let kind = FileTypeDescriptor.detect(fromExtension: "py")
        XCTAssertEqual(kind, .code(language: "python"))
    }
    
    func testDetectRubyExtension() {
        let kind = FileTypeDescriptor.detect(fromExtension: "rb")
        XCTAssertEqual(kind, .code(language: "ruby"))
    }
    
    func testDetectGoExtension() {
        let kind = FileTypeDescriptor.detect(fromExtension: "go")
        XCTAssertEqual(kind, .code(language: "go"))
    }
    
    func testDetectRustExtension() {
        let kind = FileTypeDescriptor.detect(fromExtension: "rs")
        XCTAssertEqual(kind, .code(language: "rust"))
    }
    
    func testDetectCExtensions() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "c"), .code(language: "c"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "h"), .code(language: "c"))
    }
    
    func testDetectCppExtensions() {
        for ext in ["cpp", "cc", "cxx", "hpp", "hh"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .code(language: "cpp"), "Extension .\(ext) should be C++")
        }
    }
    
    func testDetectJavaExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "java"), .code(language: "java"))
    }
    
    func testDetectHTMLExtensions() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "html"), .code(language: "html"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "htm"), .code(language: "html"))
    }
    
    func testDetectCSSExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "css"), .code(language: "css"))
    }
    
    func testDetectJSONExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "json"), .code(language: "json"))
    }
    
    func testDetectYAMLExtensions() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "yml"), .code(language: "yaml"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "yaml"), .code(language: "yaml"))
    }
    
    func testDetectShellExtensions() {
        for ext in ["sh", "bash", "zsh", "fish"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .code(language: "bash"), "Extension .\(ext) should be Shell")
        }
    }
    
    func testDetectSQLExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "sql"), .code(language: "sql"))
    }
    
    func testDetectPlainTextExtensions() {
        for ext in ["txt", "text", "log", "conf", "cfg", "ini", "env", "gitignore"] {
            let kind = FileTypeDescriptor.detect(fromExtension: ext)
            XCTAssertEqual(kind, .plainText, "Extension .\(ext) should be plain text")
        }
    }
    
    // MARK: - Case Insensitivity
    
    func testCaseInsensitiveDetection() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "JS"), .code(language: "javascript"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "PY"), .code(language: "python"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "MD"), .markdown)
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "Swift"), .code(language: "swift"))
    }
    
    // MARK: - Unknown Extensions
    
    func testUnknownExtensionFallsBackToPlainText() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "xyz"), .plainText)
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "zzz"), .plainText)
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "foo"), .plainText)
    }
    
    // MARK: - URL Detection
    
    func testDetectFromURLWithExtension() {
        let url = URL(fileURLWithPath: "/tmp/test.js")
        XCTAssertEqual(FileTypeDescriptor.detect(from: url), .code(language: "javascript"))
    }
    
    func testDetectFromURLMarkdown() {
        let url = URL(fileURLWithPath: "/tmp/README.md")
        XCTAssertEqual(FileTypeDescriptor.detect(from: url), .markdown)
    }
    
    func testDetectFromURLMakefile() {
        let url = URL(fileURLWithPath: "/tmp/Makefile")
        XCTAssertEqual(FileTypeDescriptor.detect(from: url), .code(language: "makefile"))
    }
    
    func testDetectFromURLDockerfile() {
        let url = URL(fileURLWithPath: "/tmp/Dockerfile")
        XCTAssertEqual(FileTypeDescriptor.detect(from: url), .code(language: "dockerfile"))
    }
    
    func testDetectFromURLNoExtension() {
        let url = URL(fileURLWithPath: "/tmp/unknownfile")
        XCTAssertEqual(FileTypeDescriptor.detect(from: url), .plainText)
    }
    
    // MARK: - Primary Extension
    
    func testPrimaryExtensionForLanguage() {
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "javascript"), "js")
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "python"), "py")
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "swift"), "swift")
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "markdown"), "md")
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "rust"), "rs")
    }
    
    func testPrimaryExtensionFallback() {
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "unknown_language"), "txt")
    }
    
    // MARK: - All Supported Extensions
    
    func testAllSupportedExtensionsNotEmpty() {
        let extensions = FileTypeDescriptor.allSupportedExtensions
        XCTAssertFalse(extensions.isEmpty)
        XCTAssertTrue(extensions.count > 50, "Should support 50+ extensions, got \(extensions.count)")
    }
    
    func testAllSupportedExtensionsContainsCommonTypes() {
        let extensions = FileTypeDescriptor.allSupportedExtensions
        XCTAssertTrue(extensions.contains("swift"))
        XCTAssertTrue(extensions.contains("js"))
        XCTAssertTrue(extensions.contains("py"))
        XCTAssertTrue(extensions.contains("md"))
        XCTAssertTrue(extensions.contains("html"))
    }
    
    // MARK: - Supported Languages
    
    func testSupportedLanguagesNotEmpty() {
        let languages = FileTypeDescriptor.supportedLanguages
        XCTAssertFalse(languages.isEmpty)
        XCTAssertTrue(languages.count > 25, "Should support 25+ languages, got \(languages.count)")
    }
    
    // MARK: - Classification Helpers
    
    func testIsCodeExtension() {
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("swift"))
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("js"))
        XCTAssertFalse(FileTypeDescriptor.isCodeExtension("md"))
        XCTAssertFalse(FileTypeDescriptor.isCodeExtension("txt"))
    }
    
    func testIsPlainTextExtension() {
        XCTAssertTrue(FileTypeDescriptor.isPlainTextExtension("txt"))
        XCTAssertTrue(FileTypeDescriptor.isPlainTextExtension("log"))
        XCTAssertFalse(FileTypeDescriptor.isPlainTextExtension("js"))
        XCTAssertFalse(FileTypeDescriptor.isPlainTextExtension("md"))
    }
    
    func testIsMarkdownExtension() {
        XCTAssertTrue(FileTypeDescriptor.isMarkdownExtension("md"))
        XCTAssertTrue(FileTypeDescriptor.isMarkdownExtension("markdown"))
        XCTAssertFalse(FileTypeDescriptor.isMarkdownExtension("js"))
        XCTAssertFalse(FileTypeDescriptor.isMarkdownExtension("txt"))
    }
    
    // MARK: - DocumentKind Equatable
    
    func testDocumentKindEquality() {
        XCTAssertEqual(DocumentKind.markdown, DocumentKind.markdown)
        XCTAssertEqual(DocumentKind.plainText, DocumentKind.plainText)
        XCTAssertEqual(DocumentKind.code(language: "swift"), DocumentKind.code(language: "swift"))
        XCTAssertNotEqual(DocumentKind.code(language: "swift"), DocumentKind.code(language: "python"))
        XCTAssertNotEqual(DocumentKind.markdown, DocumentKind.plainText)
        XCTAssertNotEqual(DocumentKind.markdown, DocumentKind.code(language: "markdown"))
    }

    // MARK: - isEditableFile (sidebar filter, 2026-05-21)
    //
    // The sidebar uses `isEditableFile(at:)` to suppress binary
    // formats (PDFs, images, archives, executables) so the file
    // tree only surfaces files Editorio can usefully open. The
    // contract is intentionally generous on the editable side —
    // markdown, plain text, source code, common config / scripting
    // / web formats, dotfiles, and the well-known extensionless
    // filenames in `filenameMap` all return true.

    func test_isEditableFile_acceptsMarkdownExtensions() {
        for ext in ["md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                          "Markdown extension .\(ext) must be editable")
        }
    }

    func test_isEditableFile_acceptsPlainTextExtensions() {
        for ext in ["txt", "text", "log", "conf", "cfg", "ini", "env"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                          "Plain-text extension .\(ext) must be editable")
        }
    }

    func test_isEditableFile_acceptsCodeExtensions() {
        for ext in ["swift", "js", "ts", "tsx", "py", "rb", "go", "rs", "c", "cpp", "h", "java", "kt", "php"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                          "Code extension .\(ext) must be editable")
        }
    }

    func test_isEditableFile_acceptsAdditionalEditableExtensions() {
        for ext in ["yaml", "yml", "toml", "json", "html", "css", "sh", "bash", "sql", "tex"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                          "Additional editable extension .\(ext) must be editable")
        }
    }

    func test_isEditableFile_rejectsBinaryExtensions() {
        for ext in ["pdf", "png", "jpg", "jpeg", "gif", "mp3", "mp4", "mov", "zip", "tar", "gz", "dmg", "exe", "app"] {
            XCTAssertFalse(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                           "Binary extension .\(ext) must NOT be editable")
        }
    }

    func test_isEditableFile_acceptsKnownExtensionlessFilenames() {
        XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/Makefile")),
                      "Makefile must be editable")
        XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/Dockerfile")),
                      "Dockerfile must be editable")
    }

    func test_isEditableFile_acceptsDotfiles() {
        for name in [".gitignore", ".zshrc", ".bashrc", ".env", ".editorconfig"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/\(name)")),
                          "Dotfile \(name) must be editable")
        }
    }

    func test_isEditableFile_rejectsExtensionlessUnknownFilenames() {
        XCTAssertFalse(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/random_blob")),
                       "Extensionless unknown filename must NOT be editable")
    }

    // MARK: - TeX/LaTeX (2026-05-21)
    //
    // LaTeX authors expect the editor to treat `.tex` / `.latex` /
    // `.bib` / `.cls` / `.sty` / `.ltx` / `.dtx` as code documents
    // with appropriate syntax highlighting, not generic plain text.

    func testDetectTeXExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "tex"),
                       DocumentKind.code(language: "latex"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "latex"),
                       DocumentKind.code(language: "latex"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "ltx"),
                       DocumentKind.code(language: "latex"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "sty"),
                       DocumentKind.code(language: "latex"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "cls"),
                       DocumentKind.code(language: "latex"))
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "dtx"),
                       DocumentKind.code(language: "latex"))
    }

    func testDetectBibTeXExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "bib"),
                       DocumentKind.code(language: "bibtex"))
    }

    func testTeXIsRecognisedAsCodeExtension() {
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("tex"))
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("latex"))
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("bib"))
    }

    func test_isEditableFile_acceptsTeXFamily() {
        for ext in ["tex", "latex", "ltx", "sty", "cls", "dtx", "bib"] {
            XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.\(ext)")),
                          "TeX-family extension .\(ext) must be editable")
        }
    }

    // MARK: - Julia (2026-05-22)
    //
    // User feedback (Spanish): "¿Es posible abrir archivos *.jl
    // (extensión de Julia)? Cuando intento hacerlo desde abrir,
    // dicha extensión no se puede abrir." The root cause was a
    // missing `jl` entry in the `extensionMap` AND a missing entry
    // in `Info.plist`'s `CFBundleDocumentTypes` "Source Code
    // Document" — so the Open panel filtered the file out and the
    // sidebar's editable-file gate also rejected it. These tests
    // lock the regression so future changes can't silently undo it.

    func testDetectJuliaExtension() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "jl"),
                       DocumentKind.code(language: "julia"))
    }

    func testDetectJuliaExtension_caseInsensitive() {
        XCTAssertEqual(FileTypeDescriptor.detect(fromExtension: "JL"),
                       DocumentKind.code(language: "julia"))
    }

    func testJuliaIsRecognisedAsCodeExtension() {
        XCTAssertTrue(FileTypeDescriptor.isCodeExtension("jl"))
    }

    func test_isEditableFile_acceptsJulia() {
        XCTAssertTrue(FileTypeDescriptor.isEditableFile(at: URL(fileURLWithPath: "/tmp/sample.jl")),
                      "Julia extension .jl must be editable")
    }

    func testPrimaryExtensionForJulia() {
        XCTAssertEqual(FileTypeDescriptor.primaryExtension(for: "julia"), "jl")
    }

    func testJuliaDisplayName() {
        let kind = DocumentKind.code(language: "julia")
        XCTAssertEqual(kind.displayName, "Julia")
    }

    func testJulia_isInAllSupportedExtensions() {
        XCTAssertTrue(FileTypeDescriptor.allSupportedExtensions.contains("jl"),
                      "`jl` must be in allSupportedExtensions so MDDocumentController's Open panel includes it")
    }
}
