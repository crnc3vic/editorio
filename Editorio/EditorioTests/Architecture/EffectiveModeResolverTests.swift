//
//  EffectiveModeResolverTests.swift
//  EditorioTests
//
//  Architectural regression test (Stage 2 of the
//  013-architectural-refactor-stop-the-regression-cycle brief).
//
//  Invariant: `EffectiveModeResolver.resolve(...)` is a pure function
//  of `(documentKind, defaultDisplayMode, preferredDisplayMode)` and
//  returns the same `TabDisplayMode` regardless of file size, file
//  path, or any hidden persisted state. Routing both the toggle
//  display and the rendered view through this single resolver makes
//  the regression class — where the visible toggle and
//  the rendered view disagreed — structurally impossible.
//
//  Precedence under test (extended 2026-08-23 by App Store
//  feedback fix A1):
//    1. Non-Markdown clamp: documentKind.supportsPreview == false ⇒ .source
//       (`.untitled` is markdown-first and is NOT clamped here)
//    1.5 Size clamp: previewDisabledForSize ⇒ .source
//    2. In-memory pin (preferredDisplayMode != nil) ⇒ pinned mode
//    3. New-document default: .untitled ⇒ .source
//    4. Persisted default (defaultDisplayMode is "source" or "preview")
//    5. Historic fallback ⇒ .preview
//

import XCTest
@testable import Editorio

final class EffectiveModeResolverTests: XCTestCase {

    // MARK: - Default mode honored on Markdown documents (no pin).

    func test_markdown_defaultPreview_resolvesToPreview() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "preview",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .preview)
    }

    func test_markdown_defaultSource_resolvesToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "source",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .source)
    }

    /// When no default is persisted, the historic fallback `.preview`
    /// is returned (matches `TabModel.persistedDisplayMode` line 237).
    func test_markdown_defaultNil_resolvesToPreview() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: nil,
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .preview)
    }

    // MARK: - Non-Markdown clamp (preview is meaningless).

    func test_plainText_defaultPreview_resolvesToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .plainText,
            defaultDisplayMode: "preview",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .source,
                       "Non-Markdown documents must always open in source — preview is meaningless")
    }

    func test_code_defaultPreview_resolvesToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .code(language: "swift"),
            defaultDisplayMode: "preview",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .source,
                       "Code documents must always open in source — preview is meaningless")
    }

    // MARK: - In-memory pin overrides default.

    func test_markdown_pinSource_overridesDefaultPreview() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "preview",
            preferredDisplayMode: .source
        )
        XCTAssertEqual(mode, .source,
                       "In-memory pin (set by user toggle) wins over default")
    }

    func test_markdown_pinPreview_overridesDefaultSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "source",
            preferredDisplayMode: .preview
        )
        XCTAssertEqual(mode, .preview,
                       "In-memory pin (set by user toggle) wins over default")
    }

    // MARK: - Non-Markdown clamp wins over pin (clamp is invariant).

    func test_plainText_pinPreview_isClampedToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .plainText,
            defaultDisplayMode: "preview",
            preferredDisplayMode: .preview
        )
        XCTAssertEqual(mode, .source,
                       "Non-Markdown clamp is structural — wins over pin")
    }

    // MARK: - Invalid default string falls through to .preview.

    func test_markdown_invalidDefault_resolvesToPreview() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "garbage",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .preview,
                       "Unknown default-mode raw value falls through to historic fallback .preview")
    }

    // MARK: - New-document rule (App Store feedback fix A1, 2026-08-23).
    //
    // `.untitled` supports preview (it is markdown-first) but OPENS in
    // source: an empty preview pane is a blank, untypeable surface that
    // reads as a broken app. Preview stays reachable via the toggle.

    func test_untitled_defaultPreview_resolvesToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .untitled,
            defaultDisplayMode: "preview",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .source,
                       "A new document opens in source even when the default is preview — "
                       + "an empty preview has nothing to show and nowhere to type")
    }

    func test_untitled_defaultSource_resolvesToSource() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .untitled,
            defaultDisplayMode: "source",
            preferredDisplayMode: nil
        )
        XCTAssertEqual(mode, .source)
    }

    /// The new-document rule is a DEFAULT, not a clamp: an explicit
    /// toggle to Preview on a new document must be honoured. If this
    /// ever fails, the untitled check has been placed above the pin
    /// check and the toggle is dead on new documents.
    func test_untitled_pinPreview_overridesNewDocumentSourceRule() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .untitled,
            defaultDisplayMode: "source",
            preferredDisplayMode: .preview
        )
        XCTAssertEqual(mode, .preview,
                       "Explicit toggle must beat the new-document source default")
    }

    /// `.untitled` must NOT be caught by the non-Markdown clamp — that
    /// clamp disabling preview on new documents is the exact defect the
    /// App Store reviews reported.
    func test_untitled_supportsPreview_soToggleIsAvailable() {
        XCTAssertTrue(DocumentKind.untitled.supportsPreview,
                      "Untitled documents are markdown-first; the preview toggle must be enabled")
        XCTAssertTrue(DocumentKind.untitled.isMarkdown,
                      "Parse gates read isMarkdown; it must agree with supportsPreview or "
                      + "preview renders empty")
    }

    /// Size clamp still wins over everything for real markdown files —
    /// guards against the empty-preview regression class.
    func test_markdown_oversized_isClampedToSource_evenWithPin() {
        let mode = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "preview",
            preferredDisplayMode: .preview,
            previewDisabledForSize: true
        )
        XCTAssertEqual(mode, .source,
                       "The 10 MB size clamp is structural — wins over pin and default")
    }
}
