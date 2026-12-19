//
//  PreviewCapabilityRegistry.swift
//  Editorio
//
//  Created on 2026-05-14 (tab-bar follow-up §4).
//
//  Single source of truth: which file types declare preview support.
//  Default policy: NOT previewable. Types must explicitly opt in by
//  registering an extension or language id with the registry.
//
//  This file is the registry — and only the registry. The view layer
//  (`TabBarView`) consults `isPreviewable(...)` to decide whether to
//  render the trailing Source/Preview pills. There must be no other
//  decision site. Extending the whitelist later goes through this
//  registry, not via UI patches.
//
//  **Markdown only.** The
//  production whitelist is narrowed to the seven Markdown extensions
//  plus the `markdown` language ID. Other types (rich-text, vector,
//  frontmatter-driven plain text) are explicitly out of scope. Adding
//  a new type is a deliberate decision that requires editing this
//  file.
//

import Foundation

// MARK: - Capability flag

/// Discrete capabilities a document type can advertise. Today only
/// preview is interesting; declared as an enum for forward-compat with
/// future capabilities (e.g. `.outline`, `.minimap`).
enum DocumentCapability: String {
    case previewable
}

// MARK: - PreviewCapabilityRegistry

/// Per-extension capability registry. The backing dictionary is a
/// runtime-mutable static so tests can register / unregister types
/// without touching the production whitelist; the production app
/// consults the default whitelist seeded in `register(default:)`.
///
/// Registry semantics:
///
///   • Lookup is by **file extension** (case-insensitive, leading dot
///     optional) and by **language id** (highlightr language id).
///   • Default for unknown types: `false` (not previewable).
///   • A document with no fileURL is never previewable unless it
///     explicitly carries a previewable language id (e.g. an untitled
///     markdown buffer).
final class PreviewCapabilityRegistry {

    // MARK: Singleton

    /// Shared registry. The default whitelist is installed lazily on
    /// first access so tests that swap a fresh registry into place via
    /// `replaceShared(with:)` start from a clean slate.
    static let shared: PreviewCapabilityRegistry = {
        let registry = PreviewCapabilityRegistry()
        registry.registerDefaults()
        return registry
    }()

    // MARK: Private state

    private var capableExtensions: Set<String> = []
    private var capableLanguageIDs: Set<String> = []

    /// Lock for thread-safe mutation. The registry is read on the main
    /// thread by the view, but tests may mutate from any thread.
    private let lock = NSLock()

    // MARK: Init

    /// Empty registry. Tests build one of these with `init()` to bypass
    /// the default whitelist.
    init() {}

    // MARK: Lookup

    /// Returns `true` when documents with the given file extension are
    /// declared previewable. Pass either `"md"` or `".md"` — both work.
    /// Empty/whitespace input returns `false`.
    func isPreviewable(extension ext: String) -> Bool {
        let key = normalisedExtension(ext)
        guard !key.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return capableExtensions.contains(key)
    }

    /// Returns `true` for documents whose highlightr language id (e.g.
    /// `"markdown"`, `"html"`) appears in the registry. Used for
    /// untitled buffers that don't yet have a fileURL.
    func isPreviewable(languageID id: String) -> Bool {
        let key = id.lowercased()
        guard !key.isEmpty else { return false }
        lock.lock()
        defer { lock.unlock() }
        return capableLanguageIDs.contains(key)
    }

    /// Convenience: tests / view layer pass either a fileURL or a
    /// language id and let the registry decide. URL takes priority when
    /// both are supplied.
    func isPreviewable(fileURL: URL?, languageID: String?) -> Bool {
        if let url = fileURL {
            let ext = url.pathExtension
            if !ext.isEmpty {
                return isPreviewable(extension: ext)
            }
        }
        if let id = languageID {
            return isPreviewable(languageID: id)
        }
        return false
    }

    // MARK: Registration

    /// Register a single extension. Idempotent.
    func register(extension ext: String) {
        let key = normalisedExtension(ext)
        guard !key.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        capableExtensions.insert(key)
    }

    /// Register multiple extensions in one call.
    func register(extensions: [String]) {
        for ext in extensions {
            register(extension: ext)
        }
    }

    /// Register a single highlightr language id. Idempotent.
    func register(languageID id: String) {
        let key = id.lowercased()
        guard !key.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        capableLanguageIDs.insert(key)
    }

    /// Wipe the registry. Tests use this to start from an empty
    /// registry; the default whitelist is reinstalled with
    /// `registerDefaults()`.
    func unregisterAll() {
        lock.lock()
        defer { lock.unlock() }
        capableExtensions.removeAll()
        capableLanguageIDs.removeAll()
    }

    /// Install the production whitelist. Called once on the shared
    /// registry; tests can call it explicitly if they want the same
    /// defaults.
    ///
    /// **Markdown only** — Source / Preview pills appear exclusively on
    /// Markdown documents. Every other file type (HTML, SVG, plain
    /// text, source code) renders without the trailing zone.
    func registerDefaults() {
        // The complete previewable set.
        register(extensions: Self.markdownExtensions)
        register(languageID: "markdown")
    }

    /// The seven Markdown file extensions the app considers
    /// previewable. Single source of truth; tests assert the registry
    /// contains exactly this set after `registerDefaults()`.
    static let markdownExtensions: [String] = [
        "md", "markdown", "mdown", "mkd", "mkdn", "mdtxt", "mdwn",
    ]

    /// Snapshot of the registered extensions (lower-cased, no leading
    /// dot). Tests use this to assert the production whitelist contains
    /// only the Markdown set after `registerDefaults()`.
    var registeredExtensions: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return capableExtensions
    }

    /// Snapshot of the registered language IDs.
    var registeredLanguageIDs: Set<String> {
        lock.lock()
        defer { lock.unlock() }
        return capableLanguageIDs
    }

    // MARK: Helpers

    /// Strip leading dot, lowercase, trim whitespace.
    private func normalisedExtension(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix(".") { s.removeFirst() }
        return s.lowercased()
    }
}
