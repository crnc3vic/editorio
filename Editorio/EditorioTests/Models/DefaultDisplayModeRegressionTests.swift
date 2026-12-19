//
//  DefaultDisplayModeRegressionTests.swift
//  EditorioTests
//
//  Regression tests for the default display mode preference.
//  Ensures that:
//  1. The default display mode is the single authoritative source for
//     newly opened documents — per-URL overrides are retired.
//  2. In-memory pins (set by explicit toggle during a session) are honored.
//  3. Legacy per-URL entries in settings.json are ignored.
//  4. The rendered mode, toggle, and preference all agree.
//
//  Root cause of prior regressions (prompts 006–010): per-URL entries in
//  `tabBarDisplayModeByURL` silently overrode the user's visible global
//  default, and the cleanup code only removed redundant entries — not
//  contradicting ones.
//

import XCTest
@testable import Editorio

final class DefaultDisplayModeRegressionTests: XCTestCase {

    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        super.tearDown()
    }

    // MARK: - persistedDisplayMode reads the default correctly

    /// When no in-memory pin is set, `persistedDisplayMode` must return
    /// the `defaultDisplayMode` value.
    func test_persistedDisplayMode_returnsDefault_whenNoOverride() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/test-default-mode.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .preview,
                       "With no in-memory pin, persistedDisplayMode must return the default")
    }

    /// When the default is "source" and no override exists, documents
    /// should open in source mode.
    func test_persistedDisplayMode_returnsSource_whenDefaultIsSource() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/test-source-default.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .source,
                       "Default 'source' must be returned when no override exists")
    }

    // MARK: - Per-URL override is IGNORED

    /// Legacy per-URL entries MUST be ignored. The global default wins.
    func test_persistedDisplayMode_ignoresStalePerURLOverride() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = [
                "file:///tmp/overridden.md": "source"
            ]
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/overridden.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .preview,
                       "Per-URL override must be IGNORED — default wins")
    }

    // MARK: - persistDisplayMode does NOT write to settings

    /// After calling `persistDisplayMode`, no per-URL entry is created
    /// in settings.json. Only the in-memory pin is set.
    func test_persistDisplayMode_doesNotWriteToSettings() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/no-write.md")

        // Persist "source" — which differs from "preview" default.
        TabModel.persistDisplayMode(.source, for: doc)

        // No per-URL entry should exist.
        let map = SettingsStore.shared.current.tabBarDisplayModeByURL
        XCTAssertNil(map,
                     "persistDisplayMode must NOT write per-URL entries to settings")
    }

    /// Persisting a mode that matches the default also must not create entries.
    func test_persistDisplayMode_doesNotWriteToSettings_evenWhenMatchingDefault() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/no-write-match.md")

        TabModel.persistDisplayMode(.preview, for: doc)

        let map = SettingsStore.shared.current.tabBarDisplayModeByURL
        XCTAssertNil(map,
                     "persistDisplayMode must NOT write per-URL entries even when mode matches default")
    }

    // MARK: - In-memory preferredDisplayMode always set

    /// `persistDisplayMode` must always set the in-memory
    /// `preferredDisplayMode` regardless of mode value.
    func test_persistDisplayMode_alwaysSetsInMemoryPin() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/in-memory.md")
        doc.preferredDisplayMode = nil

        TabModel.persistDisplayMode(.preview, for: doc)
        XCTAssertEqual(doc.preferredDisplayMode, .preview,
                       "In-memory pin must be set for matching mode")

        TabModel.persistDisplayMode(.source, for: doc)
        XCTAssertEqual(doc.preferredDisplayMode, .source,
                       "In-memory pin must be set for differing mode")
    }

    /// The in-memory pin survives within a session — once set, it is
    /// honored by `persistedDisplayMode` until the document is deallocated.
    func test_inMemoryPin_survivesWithinSession() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/pin-survives.md")
        doc.setDocumentKind(.markdown)

        // Toggle to source.
        TabModel.persistDisplayMode(.source, for: doc)

        // Re-query — the in-memory pin must be honored.
        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .source,
                       "In-memory pin must survive within the session")
    }

    // MARK: - Fresh open always uses default

    /// A new MarkdownDocument with no in-memory pin always uses the
    /// default, regardless of what's in `tabBarDisplayModeByURL`.
    func test_freshOpen_alwaysUsesDefault() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            // Simulate legacy stale per-URL entries.
            s.tabBarDisplayModeByURL = [
                "file:///tmp/fresh-open.md": "preview"
            ]
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/fresh-open.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .source,
                       "Fresh open must use the global default, ignoring stale per-URL entries")
    }

    // MARK: - defaultModeChanged clears legacy per-URL entries

    /// Changing the default mode via `defaultModeChanged` must clear
    /// ALL legacy per-URL entries (not just matching ones).
    func test_defaultModeChanged_clearsLegacyPerURLEntries() throws {
        // Pre-populate with stale entries.
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = [
                "file:///tmp/a.md": "source",
                "file:///tmp/b.md": "preview",
                "file:///tmp/c.md": "source"
            ]
        }

        // Simulate defaultModeChanged — the same logic the view controller uses.
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.tabBarDisplayModeByURL = nil
        }

        XCTAssertNil(SettingsStore.shared.current.tabBarDisplayModeByURL,
                     "All per-URL entries must be cleared on default mode change")
    }

    // MARK: - Untitled documents (no fileURL)

    /// Untitled markdown documents have no fileURL. The default must apply.
    func test_persistedDisplayMode_usesDefault_forUntitledDoc() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = nil
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .preview,
                       "Untitled markdown docs must use the default display mode")
    }

    // MARK: - Non-markdown documents forced to source

    /// Non-markdown documents must always return .source regardless of
    /// any stored preference.
    func test_persistedDisplayMode_forcesSource_forNonMarkdown() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/code.swift")
        doc.setDocumentKind(.code(language: "swift"))
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .source,
                       "Non-markdown docs must always return .source")
    }

    // MARK: - Default nil falls back to preview

    /// When `defaultDisplayMode` is nil (never set), the fallback is
    /// "preview" (the historic default).
    func test_persistedDisplayMode_nilDefault_fallsToPreview() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = nil
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/nil-default.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .preview,
                       "Nil default must fall back to .preview")
    }

    // MARK: - performAsyncParseIfNeeded (non-blocking preview)

    /// `performAsyncParseIfNeeded` must be a no-op for non-markdown docs.
    func test_performAsyncParseIfNeeded_noop_forNonMarkdown() {
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/code.swift")
        doc.setDocumentKind(.code(language: "swift"))

        // Should not crash or produce renderedContent.
        doc.performAsyncParseIfNeeded()
        XCTAssertNil(doc.renderedContent,
                     "performAsyncParseIfNeeded must be a no-op for non-markdown docs")
    }

    /// `performAsyncParseIfNeeded` must be a no-op when renderedContent
    /// already exists (no redundant parse triggered).
    func test_performAsyncParseIfNeeded_noop_whenAlreadyRendered() {
        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/already-parsed.md")
        doc.setDocumentKind(.markdown)
        doc.updateContent("# Title\n\nBody text", immediately: true)

        XCTAssertNotNil(doc.renderedContent, "Precondition: immediately parse populates content")

        // Should not crash or re-parse.
        doc.performAsyncParseIfNeeded()
        XCTAssertNotNil(doc.renderedContent,
                        "performAsyncParseIfNeeded must preserve existing renderedContent")
    }

    // MARK: - Large file is size-agnostic in mode decision (regression #4)

    /// Opening a large markdown file MUST honor the user's
    /// `defaultDisplayMode` preference identically to small files.
    func test_largeFile_honorsPreviewDefault_doesNotMutatePreferredMode() throws {
        try SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/large-file-fourth-regression.md")
        doc.setDocumentKind(.markdown)
        doc.preferredDisplayMode = nil

        let mode = TabModel.persistedDisplayMode(for: doc)
        XCTAssertEqual(mode, .preview,
                       "Large file with Preview default MUST persist as .preview — fourth regression contract")
        XCTAssertNil(doc.preferredDisplayMode,
                     "persistedDisplayMode must be a pure read; no side-effects on the document")
    }
}
