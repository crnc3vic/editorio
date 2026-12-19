//
//  FastPathEngagementTests.swift
//  EditorioTests
//
//  Architectural regression test (Stage 2 of the
//  013-architectural-refactor-stop-the-regression-cycle brief).
//
//  Invariant: every Tier 1 fast-path property the EditorTextView API
//  exposes must be set on `LargeFileEditorView.editorView` to its
//  fast-path value (false for spell-checking / autocorrect / grammar
//  / substitution / completion; false for usesFontPanel). Any
//  property NOT set defaults to AppKit's user-aware default
//  (typically inherited from `NSSpellChecker` static state) and may
//  silently scan the FULL document on every keystroke — exactly the
//  Tier 1 violation previously found on Path B.
//
//  `EditorTextView` is an `NSTextView` (TextKit 2 mode), so every Tier 1
//  property is available and asserted here.
//

import XCTest
@testable import Editorio

final class FastPathEngagementTests: XCTestCase {

    /// Construct a fresh `LargeFileEditorView`. Its `init(frame:)`
    /// calls `setupEditorView()`, which is where the fast-path
    /// machinery must be engaged.
    private func makeSubject() -> LargeFileEditorView {
        return LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 800, height: 600))
    }

    // MARK: - Tier 1 properties — must be false.

    func test_isContinuousSpellCheckingEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isContinuousSpellCheckingEnabled,
                       "Tier 1: continuous spell-check must be OFF on the large-file EditorTextView path")
    }

    func test_isAutomaticSpellingCorrectionEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isAutomaticSpellingCorrectionEnabled,
                       "Tier 1: automatic spelling correction must be OFF on the large-file EditorTextView path")
    }

    func test_isGrammarCheckingEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isGrammarCheckingEnabled,
                       "Tier 1: grammar checking must be OFF on the large-file EditorTextView path")
    }

    func test_isAutomaticTextReplacementEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isAutomaticTextReplacementEnabled,
                       "Tier 1: automatic text replacement must be OFF on the large-file EditorTextView path")
    }

    func test_isAutomaticQuoteSubstitutionEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isAutomaticQuoteSubstitutionEnabled,
                       "Tier 1: automatic quote substitution must be OFF on the large-file EditorTextView path")
    }

    func test_isAutomaticTextCompletionEnabled_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.isAutomaticTextCompletionEnabled,
                       "Tier 1: automatic text completion must be OFF on the large-file EditorTextView path")
    }

    func test_usesFontPanel_isFalse() {
        let view = makeSubject()
        XCTAssertFalse(view.editorView.usesFontPanel,
                       "Tier 1: font panel scanning must be OFF on the large-file EditorTextView path")
    }

    func test_isAutomaticDashSubstitutionEnabled_isFalse() {
        XCTAssertFalse(makeSubject().editorView.isAutomaticDashSubstitutionEnabled)
    }

    func test_isAutomaticLinkDetectionEnabled_isFalse() {
        XCTAssertFalse(makeSubject().editorView.isAutomaticLinkDetectionEnabled)
    }

    /// Line numbers are a scroll-view ruler (`EditorLineNumberRuler`), not
    /// the text view's own paragraph ruler.
    func test_usesRuler_isFalse() {
        XCTAssertFalse(makeSubject().editorView.usesRuler)
    }

    /// The large-file view must never fall back to TextKit 1.
    func test_staysOnTextKit2() {
        XCTAssertNotNil(makeSubject().editorView.textLayoutManager)
    }
}
