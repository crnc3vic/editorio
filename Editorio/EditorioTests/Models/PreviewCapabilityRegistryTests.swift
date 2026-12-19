//
//  PreviewCapabilityRegistryTests.swift
//  EditorioTests
//
//  Created on 2026-05-14 (tab-bar follow-up §4 / acceptance test 14).
//  Updated on 2026-05-15 (markdown-only preview).
//
//  The registry is the single source of truth that decides whether the
//  trailing Source/Preview pills appear. These tests pin down its
//  behaviour:
//    • default-deny semantics
//    • case-insensitive extension lookup
//    • dot-prefix tolerance
//    • language-id lookup for untitled buffers
//    • production whitelist coverage — **Markdown only** as of Part I:
//      HTML, SVG, and frontmatter-driven plain text are NOT
//      previewable; the only previewable types are the seven Markdown
//      file extensions plus the `markdown` language ID.
//

import XCTest
@testable import Editorio

final class PreviewCapabilityRegistryTests: XCTestCase {

    // MARK: - Empty registry behaviour (acceptance test 14)

    func testEmptyRegistry_returnsFalseForEverything() {
        let r = PreviewCapabilityRegistry()
        // The .md case is the canonical "would-be previewable" file —
        // assert it is NOT previewable until explicitly registered.
        XCTAssertFalse(r.isPreviewable(extension: "md"))
        XCTAssertFalse(r.isPreviewable(extension: ".md"))
        XCTAssertFalse(r.isPreviewable(extension: "html"))
        XCTAssertFalse(r.isPreviewable(extension: "swift"))
        XCTAssertFalse(r.isPreviewable(extension: ""))
        XCTAssertFalse(r.isPreviewable(languageID: "markdown"))
        XCTAssertFalse(r.isPreviewable(languageID: ""))
    }

    func testEmptyRegistry_falseForUnknownXyz_andTrueAfterMdRegister() {
        let r = PreviewCapabilityRegistry()
        r.register(extension: "md")
        XCTAssertTrue(r.isPreviewable(extension: "md"))
        XCTAssertFalse(r.isPreviewable(extension: "xyz"))
        XCTAssertFalse(r.isPreviewable(extension: "swift"))
    }

    // MARK: - Case insensitivity & dot prefix

    func testRegisterAccepts_dotPrefix_uppercase_padding() {
        let r = PreviewCapabilityRegistry()
        r.register(extension: ".MD")
        XCTAssertTrue(r.isPreviewable(extension: "md"))
        XCTAssertTrue(r.isPreviewable(extension: "MD"))
        XCTAssertTrue(r.isPreviewable(extension: ".md"))

        r.register(extension: "  MARKDOWN  ")
        XCTAssertTrue(r.isPreviewable(extension: "markdown"))
        XCTAssertTrue(r.isPreviewable(extension: ".markdown"))
    }

    func testRegisterMultiple_extensions() {
        let r = PreviewCapabilityRegistry()
        r.register(extensions: ["md", "markdown", "mdown"])
        XCTAssertTrue(r.isPreviewable(extension: "md"))
        XCTAssertTrue(r.isPreviewable(extension: "markdown"))
        XCTAssertTrue(r.isPreviewable(extension: "mdown"))
        XCTAssertFalse(r.isPreviewable(extension: "txt"))
    }

    // MARK: - Language ID lookup

    func testLanguageID_isCaseInsensitive() {
        let r = PreviewCapabilityRegistry()
        r.register(languageID: "markdown")
        XCTAssertTrue(r.isPreviewable(languageID: "markdown"))
        XCTAssertTrue(r.isPreviewable(languageID: "MARKDOWN"))
        XCTAssertFalse(r.isPreviewable(languageID: "swift"))
    }

    // MARK: - Composite lookup (URL + language id)

    func testIsPreviewable_fileURL_takesPrecedenceOverLanguageID() {
        let r = PreviewCapabilityRegistry()
        r.register(extension: "md")
        // URL has md ext → previewable, regardless of language id.
        let mdURL = URL(fileURLWithPath: "/tmp/foo.md")
        XCTAssertTrue(r.isPreviewable(fileURL: mdURL, languageID: "swift"))
        // URL has swift ext → not previewable, even if language id is markdown.
        let swiftURL = URL(fileURLWithPath: "/tmp/foo.swift")
        XCTAssertFalse(r.isPreviewable(fileURL: swiftURL, languageID: "markdown"))
    }

    func testIsPreviewable_noURL_fallsBackToLanguageID() {
        let r = PreviewCapabilityRegistry()
        r.register(languageID: "markdown")
        XCTAssertTrue(r.isPreviewable(fileURL: nil, languageID: "markdown"))
        XCTAssertFalse(r.isPreviewable(fileURL: nil, languageID: "swift"))
        // No URL, no language id → not previewable.
        XCTAssertFalse(r.isPreviewable(fileURL: nil, languageID: nil))
    }

    func testIsPreviewable_noExtensionFile_fallsBackToLanguageID() {
        let r = PreviewCapabilityRegistry()
        r.register(languageID: "markdown")
        // File with no extension (e.g. a shebang script).
        let url = URL(fileURLWithPath: "/tmp/foo")
        XCTAssertTrue(r.isPreviewable(fileURL: url, languageID: "markdown"))
        XCTAssertFalse(r.isPreviewable(fileURL: url, languageID: "bash"))
    }

    // MARK: - Production whitelist (acceptance test 1, 8 — Markdown only)

    func testProductionWhitelist_coversMarkdownVariants() {
        // Acceptance test 1: every one of the seven Markdown extensions
        // is previewable; non-Markdown extensions are not.
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        for ext in ["md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn"] {
            XCTAssertTrue(r.isPreviewable(extension: ext),
                          "Default whitelist should treat \(ext) as previewable")
        }
        XCTAssertFalse(r.isPreviewable(extension: "xyz"))
        XCTAssertFalse(r.isPreviewable(extension: "swift"))
        XCTAssertFalse(r.isPreviewable(extension: "json"))
    }

    /// Acceptance test 2 + 3 (Part I): HTML and SVG are NOT previewable.
    /// This test is the regression guard against re-introducing the
    /// HTML / SVG entries that used to live in `registerDefaults()`.
    func testProductionWhitelist_excludesHTMLAndSVG() {
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        XCTAssertFalse(r.isPreviewable(extension: "html"),
                       "HTML must not be previewable after Part I")
        XCTAssertFalse(r.isPreviewable(extension: "htm"),
                       ".htm must not be previewable after Part I")
        XCTAssertFalse(r.isPreviewable(extension: "svg"),
                       "SVG must not be previewable after Part I")
        XCTAssertFalse(r.isPreviewable(languageID: "html"),
                       "html language id must not be previewable after Part I")
    }

    /// Acceptance test 4 (Part I): plain text is NOT previewable, even
    /// when the file used to opt in via a `render: markdown` frontmatter
    /// block. The registration path was deleted, so `txt` must be false.
    func testProductionWhitelist_excludesPlainText() {
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        XCTAssertFalse(r.isPreviewable(extension: "txt"),
                       ".txt must not be previewable after Part I")
        XCTAssertFalse(r.isPreviewable(extension: "text"))
        XCTAssertFalse(r.isPreviewable(languageID: "plaintext"))
    }

    /// Acceptance test 5 (Part I): source-code extensions are not
    /// previewable.
    func testProductionWhitelist_excludesSourceCode() {
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        for ext in ["swift", "json", "py", "rs", "ts", "go", "java", "cpp", "c", "rb"] {
            XCTAssertFalse(r.isPreviewable(extension: ext),
                           ".\(ext) must not be previewable after Part I")
        }
    }

    /// Acceptance test 8 (Part I): the registry's registered set
    /// contains exactly the seven Markdown extensions and exactly
    /// `["markdown"]` as the language-id set. Drift fails the test.
    func testProductionWhitelist_isExactlyTheMarkdownSet() {
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        let expectedExts: Set<String> = [
            "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn",
        ]
        XCTAssertEqual(r.registeredExtensions, expectedExts,
                       "Default whitelist must contain exactly the seven Markdown extensions")
        XCTAssertEqual(r.registeredLanguageIDs, Set(["markdown"]),
                       "Default whitelist must contain exactly the markdown language id")
    }

    /// Acceptance test 8 also pins the shared singleton to the same
    /// invariant — defence against accidental mutation at runtime.
    func testSharedRegistry_matchesMarkdownOnlyContract() {
        let shared = PreviewCapabilityRegistry.shared
        let expectedExts: Set<String> = [
            "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn",
        ]
        // Shared registry must contain at least the Markdown set;
        // anything beyond it is an unintended side-channel registration.
        XCTAssertEqual(shared.registeredExtensions.intersection(expectedExts), expectedExts,
                       "Shared registry must contain the seven Markdown extensions")
        XCTAssertFalse(shared.registeredExtensions.contains("html"),
                       "Shared registry must not contain html")
        XCTAssertFalse(shared.registeredExtensions.contains("svg"),
                       "Shared registry must not contain svg")
        XCTAssertFalse(shared.registeredExtensions.contains("txt"),
                       "Shared registry must not contain txt")
    }

    // MARK: - Mutation safety

    func testUnregisterAll_emptiesRegistry() {
        let r = PreviewCapabilityRegistry()
        r.registerDefaults()
        XCTAssertTrue(r.isPreviewable(extension: "md"))
        r.unregisterAll()
        XCTAssertFalse(r.isPreviewable(extension: "md"))
        XCTAssertFalse(r.isPreviewable(languageID: "markdown"))
    }

    func testRegister_isIdempotent() {
        let r = PreviewCapabilityRegistry()
        r.register(extension: "md")
        r.register(extension: "md")
        r.register(extension: "MD")
        // Still one logical entry; lookup still true.
        XCTAssertTrue(r.isPreviewable(extension: "md"))
    }
}
