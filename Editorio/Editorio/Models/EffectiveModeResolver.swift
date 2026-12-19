//
//  EffectiveModeResolver.swift
//  Editorio
//
//  Single source of truth for opening-mode resolution.
//  Created in Stage 3 of the
//  013-architectural-refactor-stop-the-regression-cycle brief.
//
//  This pure function is the canonical decision point that takes
//  `(documentKind, defaultDisplayMode, preferredDisplayMode)` and
//  returns a `TabDisplayMode`. Every code path that must decide
//  "source vs preview" routes through this resolver. The toggle's
//  visible state and the rendered view consult the SAME function
//  with the SAME inputs — making the regression
//  class (where the toggle and the rendered view disagreed)
//  structurally impossible.
//
//  Precedence (highest to lowest):
//   1. Non-Markdown clamp — `documentKind.supportsPreview == false`
//      ⇒ `.source` regardless of any other input. Preview is
//      meaningless on plain-text / code documents. Note `.untitled`
//      DOES support preview (markdown-first, 2026-08-23) and so is
//      not clamped here.
//   2. In-memory pin — `preferredDisplayMode != nil` (set by an
//      explicit user toggle during the current session). Wins over
//      the persisted default, never persisted to disk.
//   3. New-document default — `.untitled` ⇒ `.source`. An empty
//      preview is useless; the user needs the editor. Overridable by
//      (2), i.e. the toggle still works on a new document.
//   4. Persisted default — `defaultDisplayMode` raw value
//      ("source" | "preview"). The user's visible global preference.
//   5. Historic fallback — `.preview`.
//

import Foundation

/// Pure, side-effect-free resolver for the opening display mode of a
/// document. Always called with the minimum sufficient inputs; never
/// reads global state directly.
enum EffectiveModeResolver {

    /// Resolves the effective opening mode.
    ///
    /// - Parameters:
    ///   - documentKind: Detected kind of the document
    ///     (`MarkdownDocument.documentKind`).
    ///   - defaultDisplayMode: Raw value of the user's persisted
    ///     `defaultDisplayMode` preference
    ///     (`SettingsStore.shared.current.defaultDisplayMode`),
    ///     `"source"` or `"preview"`. `nil` falls through to the
    ///     historic default `.preview`.
    ///   - preferredDisplayMode: Optional in-memory session pin
    ///     (`MarkdownDocument.preferredDisplayMode`). When non-nil
    ///     and the document supports preview, this wins over the
    ///     persisted default. Never persisted to disk.
    ///   - previewDisabledForSize: When `true`, the document exceeds
    ///     the 10 MB Markdown preview ceiling and must open in
    ///     `.source` regardless of any other preference. Bug 3 fix
    ///     (2026-05-21).
    /// - Returns: The single effective `TabDisplayMode` for this
    ///   document at this moment.
    static func resolve(
        documentKind: DocumentKind,
        defaultDisplayMode: String?,
        preferredDisplayMode: TabDisplayMode? = nil,
        previewDisabledForSize: Bool = false
    ) -> TabDisplayMode {
        // (1) Non-Markdown clamp — preview is meaningless.
        guard documentKind.supportsPreview else { return .source }

        // (1.5) Size clamp — Markdown above the 10 MB ceiling is
        // source-only. Wins over the in-memory pin and the persisted
        // default.
        if previewDisabledForSize { return .source }

        // (2) Session-only in-memory pin. Checked BEFORE the untitled
        // rule below so an explicit toggle to Preview on a new
        // document is honoured — the "new docs start in source" rule
        // is a default, not a clamp.
        if let pinned = preferredDisplayMode { return pinned }

        // (2.5) New-document rule (2026-08-23). A never-saved document
        // starts in `.source` regardless of the persisted default:
        // rendering an empty preview gives the user a blank pane with
        // no way to type into it, which reads as a broken app. Source
        // is where typing happens. Preview and the toggle remain fully
        // AVAILABLE (`supportsPreview` is true for `.untitled`) — this
        // only chooses the *initial* surface.
        //
        // Keyed on `documentKind == .untitled`, deliberately NOT on
        // "content is empty". Memory-mapped documents (> 50 MB) report
        // an empty `markdownContent` by design because their text is
        // served from the mmap window, so an emptiness test would send
        // every very large file to source and re-open the
        // empty-preview default-mode regressions of earlier versions.
        if documentKind.isUntitled { return .source }

        // (3) Persisted user preference.
        if let raw = defaultDisplayMode,
           let mode = TabDisplayMode(rawValue: raw) {
            return mode
        }

        // (4) Historic fallback.
        return .preview
    }
}
