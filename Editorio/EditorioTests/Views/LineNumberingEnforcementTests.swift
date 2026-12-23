//
//  LineNumberingEnforcementTests.swift
//  Editorio Tests
//
//  Hard-reset line-numbering — static enforcement.
//  Tests F & G from the directive: the funnel and the single line counter
//  are enforced by the test suite, not by convention.
//
//  Strategy: scan every `.swift` file in the production target with a
//  series of regex probes. Allow-list narrowly-scoped exceptions.
//

import XCTest
@testable import Editorio

final class LineNumberingEnforcementTests: XCTestCase {

    // MARK: - Helpers

    /// Every `.swift` file in the production target, absolute paths.
    private static func productionSwiftFiles() throws -> [URL] {
        let root = repoRoot()
        let prodDir = root.appendingPathComponent("Editorio/Editorio", isDirectory: true)
        return try collectSwiftFiles(under: prodDir)
    }

    /// Resolves `<repo>` from this test file's location at compile time.
    /// `#filePath` keeps the test hermetic — independent of CWD / sandbox.
    private static func repoRoot() -> URL {
        // This file lives at <repo>/Editorio/EditorioTests/Views/...
        return URL(fileURLWithPath: #filePath, isDirectory: false)
            .deletingLastPathComponent()  // .../Views
            .deletingLastPathComponent()  // .../EditorioTests
            .deletingLastPathComponent()  // .../Editorio
            .deletingLastPathComponent()  // <repo>
    }

    private static func collectSwiftFiles(under dir: URL) throws -> [URL] {
        var result: [URL] = []
        let fm = FileManager.default
        guard let enumerator = fm.enumerator(at: dir,
                                             includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else { return [] }
        for case let url as URL in enumerator {
            let isFile = (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile ?? false
            guard isFile, url.pathExtension == "swift" else { continue }
            result.append(url)
        }
        return result
    }

    private func read(_ url: URL) -> String {
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    // MARK: - Test F — Single mutation funnel

    /// No file outside the funnel may call mutating methods on
    /// `NSTextStorage` (`replaceCharacters(in:with:)`,
    /// `setAttributedString(_:)`, `insert(_:at:)`, etc.).
    ///
    /// Allow-list:
    ///   * `Document/MarkdownDocument.swift` — owns `apply(_:)` (the funnel).
    ///   * `Views/SourceViewController.swift` — implements the AppKit-side
    ///     funnel. Mutates storage **only** inside `apply(_:)`,
    ///     `displayContent`, the syntax-highlight reapply path inside
    ///     `textDidChange`, the comment-toggle helper, smart-pair
    ///     `deleteBackward`, and the zoom path. These call sites are
    ///     audited.
    ///   * `Views/PreviewViewController.swift` — preview-only text view;
    ///     does not own a gutter, never mutates the source editor's
    ///     storage.
    ///   * `Views/PrintableMarkdownView.swift` — print preview only;
    ///     never edits user content.
    ///   * `Views/Preferences/ThemePreviewView.swift`, `ThemeCardItem.swift`
    ///     — read-only theme preview, mutates its own preview text view.
    ///
    /// Any new file calling these APIs must be added to the allow-list
    /// **and** justified in the diagnosis report.
    func test_F_singleMutationFunnel_noUnsanctionedTextStorageMutations() throws {
        let files = try Self.productionSwiftFiles()
        XCTAssertFalse(files.isEmpty, "Could not enumerate production Swift files")

        let mutatingPatterns = [
            "textStorage\\?\\.replaceCharacters",
            "textStorage\\?\\.setAttributedString",
            "textStorage\\?\\.append\\(",
            "textStorage\\?\\.insert\\(",
            "textStorage\\?\\.deleteCharacters",
            "textStorage\\.replaceCharacters",
            "textStorage\\.setAttributedString",
        ]

        // Allow-list — paths relative to repo root.
        let allowList: Set<String> = [
            "Editorio/Editorio/Document/MarkdownDocument.swift",
            "Editorio/Editorio/Views/SourceViewController.swift",
            "Editorio/Editorio/Views/PreviewViewController.swift",
            "Editorio/Editorio/Views/PrintableMarkdownView.swift",
            "Editorio/Editorio/Views/Preferences/ThemePreviewView.swift",
            "Editorio/Editorio/Views/Preferences/ThemeCardItem.swift",
            // Find-replace and editing commands on the large-file
            // `EditorTextView`. Its storage reports every edit through
            // `editorTextView(_:didReplaceCharactersIn:with:)`, which
            // forwards the `TextEdit` into the document funnel.
            "Editorio/Editorio/Views/Components/FindTarget.swift",
            "Editorio/Editorio/Views/SourceViewController+EditingCommands.swift",
            // Plugins, Format commands and reloads: one replacement between
            // `shouldChangeText` and `didChangeText`, the path that typing takes.
            "Editorio/Editorio/Views/SourceViewController+Replace.swift",
            // The same path, for Replace All and the keys that work on whole lines.
            "Editorio/Editorio/Views/Components/LineEditing.swift",
            // Preview only, like PreviewViewController.swift.
            "Editorio/Editorio/Views/PreviewViewController+Zoom.swift",
        ]

        let repoRoot = Self.repoRoot().path

        var violations: [(file: String, line: Int, snippet: String)] = []
        for url in files {
            let relative = url.path.replacingOccurrences(of: repoRoot + "/", with: "")
            if allowList.contains(relative) { continue }

            let contents = read(url)
            let lines = contents.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                for pattern in mutatingPatterns {
                    if line.range(of: pattern, options: .regularExpression) != nil {
                        violations.append((file: relative, line: idx + 1, snippet: line.trimmingCharacters(in: .whitespaces)))
                    }
                }
            }
        }

        XCTAssertTrue(violations.isEmpty,
                      "Unsanctioned text-storage mutations found:\n"
                      + violations.map { "  \($0.file):\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    // MARK: - Test G — Single line counter

    /// No file may declare a property/variable named `lineCount`,
    /// `numberOfLines`, `numLines`, or `lineNumberCount` outside of
    /// `LineIndex`. Read-only computed proxies that delegate to
    /// `LineIndex` are allowed and listed below.
    func test_G_singleLineCounter_noUnsanctionedLineCountDeclarations() throws {
        let files = try Self.productionSwiftFiles()
        XCTAssertFalse(files.isEmpty, "Could not enumerate production Swift files")

        // Detect declarations of the forbidden names. We scan for the
        // patterns that introduce a new identifier with that name —
        // `var lineCount`, `let lineCount`, or function param style.
        // A bare *use* like `lineIndex.lineCount` is fine.
        let bannedNames = ["lineCount", "numberOfLines", "numLines", "lineNumberCount"]
        let declarationPatterns: [String] = bannedNames.flatMap { name in
            [
                "\\bvar\\s+\(name)\\b",
                "\\blet\\s+\(name)\\b",
                "\\bprivate(?:\\(set\\))?\\s+(?:var|let)\\s+\(name)\\b",
                "\\bfileprivate(?:\\(set\\))?\\s+(?:var|let)\\s+\(name)\\b",
                "\\binternal\\s+(?:var|let)\\s+\(name)\\b",
                "\\bpublic\\s+(?:var|let)\\s+\(name)\\b",
                "\\bstatic\\s+(?:var|let)\\s+\(name)\\b",
                "\\bclass\\s+(?:var|let)\\s+\(name)\\b",
            ]
        }

        // Allow-list — files that declare a sanctioned read-only proxy,
        // paths relative to repo root.
        //
        //  * `LineIndex.swift` — declares the canonical `lineCount`.
        //  * `LineNumberRulerView.swift` — declares
        //    `func numberOfLines() -> Int` which is the gutter's
        //    *function* (not a stored property) that reads through to
        //    `lineIndexProvider?.lineIndex.lineCount`. Sanctioned — it is
        //    the read-only proxy required by the directive.
        //  * `PieceTree.swift` — declares the piece-tree-internal
        //    `lineCount` derived from the augmented tree metadata
        //    (`totalLineFeeds + 1`). This is the new storage layer's
        //    own line counter; `LineIndex` reads through to it (via
        //    the funnel). Sanctioned.
        //  * `SourceViewController.swift` — declares
        //    `var numberOfRenderedLineNumbers: Int` (delegates to gutter)
        //    which is a *different* identifier and not banned, so does
        //    not need to be listed here. This entry exists only to make
        //    audit easier when scanning matches.
        let allowList: Set<String> = [
            "Editorio/Editorio/Models/LineIndex.swift",
            "Editorio/Editorio/Views/Components/LineNumberRulerView.swift",
            "Editorio/Editorio/Core/Storage/PieceTree.swift",
            "Editorio/Editorio/Core/Storage/MemoryMappedTextFile.swift",
            // Read-only proxy onto the Rust core's own line index.
            "Editorio/Editorio/Core/Storage/RustCoreAdapter.swift",
            // The large-file editor's ruler, derived from its own newline
            // table (the large-file editor does not use `LineIndex`).
            "Editorio/Editorio/Views/Components/EditorLineNumberRuler.swift",
        ]

        let repoRoot = Self.repoRoot().path

        var violations: [(file: String, line: Int, snippet: String)] = []
        for url in files {
            let relative = url.path.replacingOccurrences(of: repoRoot + "/", with: "")
            if allowList.contains(relative) { continue }

            let contents = read(url)
            let lines = contents.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                // Skip comments — `//` and `///` lines mention `lineCount`
                // freely in documentation prose.
                if trimmed.hasPrefix("//") { continue }
                for pattern in declarationPatterns {
                    if line.range(of: pattern, options: .regularExpression) != nil {
                        violations.append((file: relative, line: idx + 1, snippet: trimmed))
                    }
                }
            }
        }

        XCTAssertTrue(violations.isEmpty,
                      "Unsanctioned line-count declarations found:\n"
                      + violations.map { "  \($0.file):\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    // MARK: - Sanity — the canonical declaration *does* exist

    func test_canonicalLineCount_existsInLineIndex() throws {
        let url = Self.repoRoot()
            .appendingPathComponent("Editorio/Editorio/Models/LineIndex.swift")
        let contents = read(url)
        XCTAssertTrue(contents.contains("var lineCount: Int"),
                      "LineIndex must declare `var lineCount: Int` as the canonical authority")
    }

    // MARK: - Gutter alignment enforcement

    /// Test G.1 — the gutter source file contains zero
    /// occurrences of row-stepping math (`* rowHeight`, `rowHeight *`,
    /// `* lineHeight`, `lineHeight *`). The gutter must consume
    /// `LineLayout` fragments — never compute `i × rowHeight`.
    func test_gutterFile_containsNoRowSteppingMath() throws {
        let url = Self.repoRoot()
            .appendingPathComponent("Editorio/Editorio/Views/Components/LineNumberRulerView.swift")
        let contents = read(url)
        let bannedPatterns = [
            "\\*\\s*rowHeight\\b",
            "\\browHeight\\s*\\*",
            "\\*\\s*lineHeight\\b",
            "\\blineHeight\\s*\\*",
        ]
        let lines = contents.components(separatedBy: "\n")
        var violations: [(line: Int, snippet: String)] = []
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            for pattern in bannedPatterns {
                if line.range(of: pattern, options: .regularExpression) != nil {
                    violations.append((line: idx + 1, snippet: trimmed))
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Gutter file must not contain row-stepping math:\n"
                      + violations.map { "  LineNumberRulerView.swift:\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    /// Test G.2 — the gutter source file does not read any
    /// `NSFont` metric properties (`ascender`, `descender`, `leading`,
    /// `lineHeight`, `xHeight`). All height values must come from
    /// `LineLayout`.
    func test_gutterFile_doesNotReadFontMetrics() throws {
        let url = Self.repoRoot()
            .appendingPathComponent("Editorio/Editorio/Views/Components/LineNumberRulerView.swift")
        let contents = read(url)
        let bannedPatterns = [
            "\\bfont\\.ascender\\b",
            "\\bfont\\.descender\\b",
            "\\bfont\\.leading\\b",
            "\\bfont\\.lineHeight\\b",
            "\\bfont\\.xHeight\\b",
            "\\bdefaultLineHeight\\b",
        ]
        let lines = contents.components(separatedBy: "\n")
        var violations: [(line: Int, snippet: String)] = []
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            for pattern in bannedPatterns {
                if line.range(of: pattern, options: .regularExpression) != nil {
                    violations.append((line: idx + 1, snippet: trimmed))
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Gutter file must not read NSFont metric properties:\n"
                      + violations.map { "  LineNumberRulerView.swift:\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    /// Test G.3 — exactly one `LineLayout` implementation file.
    /// `protocol LineLayout` is declared in `Models/LineLayout.swift`;
    /// the only conforming class is `LayoutManagerLineLayout` in the
    /// same file. A second declaration anywhere is a violation.
    func test_lineLayout_exactlyOneImplementationFile() throws {
        let files = try Self.productionSwiftFiles()
        let repoRoot = Self.repoRoot().path

        var conformanceFiles: [String] = []
        for url in files {
            let relative = url.path.replacingOccurrences(of: repoRoot + "/", with: "")
            let contents = read(url)
            // Scan for class declarations that conform to LineLayout.
            // Pattern: `class FooLayout: LineLayout` or `: LineLayout {`
            // or `: LineLayout,` etc. Must be a real conformance, not a
            // protocol/extension reference.
            let conformancePattern = "class\\s+\\w+\\s*:\\s*[^{]*\\bLineLayout\\b"
            if contents.range(of: conformancePattern, options: .regularExpression) != nil {
                conformanceFiles.append(relative)
            }
        }
        XCTAssertEqual(conformanceFiles.count, 1,
                       "Exactly one file must implement `LineLayout`. Found: \(conformanceFiles)")
        XCTAssertEqual(conformanceFiles.first, "Editorio/Editorio/Models/LineLayout.swift",
                       "The single `LineLayout` implementation file must be `Models/LineLayout.swift`. Found: \(conformanceFiles)")
    }

    /// Test G.4 — `enumerateLineFragments` (TextKit 1) is
    /// called only by `LineLayout` (which feeds both views) and by the
    /// editor's own current-line tint paint. The gutter never calls
    /// this API directly.
    func test_enumerateLineFragments_calledOnlyByLineLayout_orEditorTint() throws {
        let files = try Self.productionSwiftFiles()
        let repoRoot = Self.repoRoot().path

        // Files allowed to call `enumerateLineFragments(forGlyphRange:)`:
        //  * `LineLayout.swift` — the layout authority.
        //  * `SourceViewController.swift` — only inside the editor's
        //    current-line tint paint (`drawBackground(in:)` of
        //    `PlainTextPasteTextView`); not in the gutter draw path.
        //  * The large-file editor's TextKit 2 viewport walkers
        //    (`enumerateTextLayoutFragments` over the visible range only):
        //    its line-number ruler and the scroll geometry / split anchor
        //    helpers. They never touch the small-file gutter.
        let allowList: Set<String> = [
            "Editorio/Editorio/Models/LineLayout.swift",
            "Editorio/Editorio/Views/SourceViewController.swift",
            "Editorio/Editorio/Views/Components/EditorLineNumberRuler.swift",
            "Editorio/Editorio/Views/Components/StableScrollGeometry.swift",
            "Editorio/Editorio/Views/Components/SplitAnchorScroll.swift",
            // The minimap: the text at the top of the viewport, and the rows of the preview's own copy.
            "Editorio/Editorio/Views/Components/Minimap/MinimapTopLine.swift",
            "Editorio/Editorio/Views/Components/Minimap/PreviewRows.swift",
        ]

        var violations: [(file: String, line: Int, snippet: String)] = []
        for url in files {
            let relative = url.path.replacingOccurrences(of: repoRoot + "/", with: "")
            if allowList.contains(relative) { continue }
            let contents = read(url)
            let lines = contents.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                if line.contains("enumerateLineFragments")
                    || line.contains("enumerateTextLayoutFragments") {
                    let trimmed = line.trimmingCharacters(in: .whitespaces)
                    if !trimmed.hasPrefix("//") {
                        violations.append((file: relative, line: idx + 1, snippet: trimmed))
                    }
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "enumerateLineFragments must only be called by LineLayout / editor tint:\n"
                      + violations.map { "  \($0.file):\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    /// Test §7 — gutter draws no vertical divider on its right edge.
    /// The gutter source file contains zero of: `divider`, `separator`,
    /// `borderRight`, `rightBorder`, `NSBox`, and zero calls to
    /// `setStroke()` / `NSBezierPath.stroke()` related to a vertical
    /// edge.
    func test_gutterFile_drawsNoVerticalDivider() throws {
        let url = Self.repoRoot()
            .appendingPathComponent("Editorio/Editorio/Views/Components/LineNumberRulerView.swift")
        let contents = read(url)
        let bannedTokens = [
            "\\bdivider\\b",
            "\\bseparator\\b",
            "\\bborderRight\\b",
            "\\brightBorder\\b",
            "\\bNSBox\\b",
            "\\.stroke\\(\\)",
            "\\bsetStroke\\(",
            "\\bNSBezierPath\\b",
        ]
        let lines = contents.components(separatedBy: "\n")
        var violations: [(line: Int, snippet: String)] = []
        for (idx, line) in lines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("//") { continue }
            for pattern in bannedTokens {
                if line.range(of: pattern, options: .regularExpression) != nil {
                    violations.append((line: idx + 1, snippet: trimmed))
                }
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Gutter file must not paint a vertical divider:\n"
                      + violations.map { "  LineNumberRulerView.swift:\($0.line): \($0.snippet)" }.joined(separator: "\n"))
    }

    /// Test §7 — no theme JSON declares a `gutter.border` (or
    /// `gutter.divider`, `gutter.separator`) key.
    func test_themeJSONs_haveNoGutterBorderKey() throws {
        let themesDir = Self.repoRoot()
            .appendingPathComponent("Editorio/Editorio/Resources/Themes")
        let fm = FileManager.default
        guard fm.fileExists(atPath: themesDir.path),
              let enumerator = fm.enumerator(at: themesDir,
                                             includingPropertiesForKeys: nil) else {
            // Themes directory missing — the bundled themes ship as
            // built-ins; nothing to scan. Pass.
            return
        }
        let bannedKeys = ["gutter.border", "gutter.divider", "gutter.separator"]
        var violations: [(file: String, key: String)] = []
        for case let url as URL in enumerator {
            guard ["json", "css"].contains(url.pathExtension) else { continue }
            let contents = read(url)
            for key in bannedKeys where contents.contains(key) {
                violations.append((file: url.lastPathComponent, key: key))
            }
        }
        XCTAssertTrue(violations.isEmpty,
                      "Theme files must not declare gutter divider/border keys:\n"
                      + violations.map { "  \($0.file): \($0.key)" }.joined(separator: "\n"))
    }
}
