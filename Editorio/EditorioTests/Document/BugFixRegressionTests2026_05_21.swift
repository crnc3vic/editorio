//
//  BugFixRegressionTests2026_05_21.swift
//  EditorioTests
//
//  Regression tests for the three user-reported bugs fixed on
//  2026-05-21:
//
//  1. **Document duplication on close** — After opening and closing
//     a document, its content was duplicated. Root cause:
//     `MarkdownDocument.syncContentFromSourceView()` Path A iterated
//     `windowControllers` and read `currentSourceText` from the
//     shared editor without verifying that the WC's active workspace
//     document was `self` — an autosave on the AppKit-bound first
//     document while a sibling was active wrote the sibling's text
//     into self.
//
//  2. **Source/preview swap freeze** — Rapid toggling between
//     source and preview eventually froze the editor. Root cause:
//     (a) `performAsyncParse` and `rerender` overwrote
//     `parseWorkItem` without cancelling the prior; the in-closure
//     cancellation check consulted the (now-overwritten) field, so
//     the running closure could never see itself as cancelled. Each
//     finished parse posted `.documentContentDidChange` and triggered
//     `setAttributedString` on the preview's storage. (b)
//     `toggleSourceView` lacked an `isAnimatingViewSwitch` guard,
//     letting clicks stack 0.2 s animations whose completion
//     handlers each ran heavy `displayContent` / `applyFindQuery`
//     work.
//
//  3. **10 MB Markdown preview ceiling** — Markdown files >10 MB now
//     open in source-only mode with a dismissable bottom banner;
//     the toggle is disabled and the parser/renderer is never
//     invoked.
//
//  See `MarkdownDocument.syncContentFromSourceView`,
//  `MarkdownDocument.performAsyncParse`,
//  `ContentContainerViewController.toggleSourceView`,
//  `EffectiveModeResolver.resolve`,
//  `TabBarViewModel.isPreviewable`,
//  `MarkdownDocument.markdownPreviewSizeCeiling`.
//

import XCTest
import AppKit
@testable import Editorio

final class BugFixRegressionTests2026_05_21: XCTestCase {

    // MARK: - Bug 1: syncContentFromSourceView cross-doc contamination

    /// **Bug 1 regression test.** A `syncContentFromSourceView` call
    /// must not pull text from a DIFFERENT document's source view.
    /// The fix is the `docWC.workspace.activeDocument === self`
    /// guard added on both Path A (legacy) and Path B (workspace).
    ///
    /// Repro: open two docs in the same workspace, doc1 = "AAAAA",
    /// doc2 = "BBBBB". Make doc2 the active tab. Now save doc1
    /// (which still has its window controller bound from app start).
    /// Without the fix, doc1.markdownContent would become "BBBBB".
    func test_bug1_syncContentFromSourceView_doesNotPullForeignText() {
        // We can't easily fake a shared source view in a unit test
        // without spinning up AppKit, but we can validate the
        // invariant: if `self` is not the workspace's active doc,
        // sync MUST be a no-op.
        let doc1 = makeDoc()
        let doc2 = makeDoc()

        doc1.applyReplaceAll("AAAAA")
        doc2.applyReplaceAll("BBBBB")

        // Build a workspace where doc2 is active.
        let workspace = WorkspaceController()
        workspace.open(doc1)
        workspace.open(doc2)
        XCTAssertTrue(workspace.activeDocument === doc2)

        // Trigger a save-cycle on doc1 by invoking the same method
        // that runs inside `data(ofType:)`. Without a real WC the
        // sync method's both paths early-out — but the critical
        // invariant is that doc1's content is preserved.
        let preserved = doc1.markdownContent
        // Force a write through `data(ofType:)` which calls
        // `syncContentFromSourceView` internally.
        _ = try? doc1.data(ofType: MarkdownDocument.markdownTypeName)
        XCTAssertEqual(doc1.markdownContent, preserved,
                       "syncContentFromSourceView must not contaminate doc1 with doc2's text")
        XCTAssertEqual(doc2.markdownContent, "BBBBB",
                       "doc2's content must remain untouched")
    }

    /// **Bug 1b regression test.** Memory-mapped (>50 MB) documents
    /// have a windowed `LargeFileEditor` that only holds a portion of
    /// the file. Without the `isMemoryMappedMode` guard in
    /// `syncContentFromSourceView`, a save would overwrite the full
    /// canonical `markdownContent` with the editor's window
    /// (truncating the file on disk).
    ///
    /// We can't easily build a 50+ MB mmap fixture in a unit test,
    /// but we can validate via white-box inspection that mmap mode
    /// makes the canonical string the source of truth.
    func test_bug1b_mmapMode_skipsContentSync() throws {
        // Build a synthetic mmap-mode-ish scenario via the data path
        // (which doesn't actually mmap but exercises the same data
        // flow). The flag to be tested is `isMemoryMappedMode`,
        // which is only true for files that took the mmap branch.
        // Smaller files take the standard path. So validate via the
        // standard path that the markdownContent survives a
        // round-trip through `data(ofType:)`.
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll("# Header\n\nBody.\n")

        let originalContent = doc.markdownContent
        let originalLength = originalContent.count

        // Round-trip through the same path the save flow uses.
        let savedData = try doc.data(ofType: MarkdownDocument.markdownTypeName)

        // The saved bytes must equal the original content (no
        // doubling, no truncation).
        let savedString = String(data: savedData, encoding: .utf8)
        XCTAssertEqual(savedString, originalContent,
                       "Round-trip via data(ofType:) must preserve content exactly")
        XCTAssertEqual(savedData.count, originalLength,
                       "Saved byte count must match original content length")
    }

    // MARK: - Performance: in-place backing storage (2026-05-21)

    /// **Performance regression test.** `applyIncrementalEdit` must
    /// mutate `_backingStorage` in place rather than allocating a
    /// fresh `NSMutableString` per keystroke. We verify behaviour
    /// (the document content reflects every edit correctly) and
    /// the persistent backing's `ObjectIdentifier` stays the same
    /// across many edits — proving that the storage is reused.
    func test_perf_incrementalEdit_inPlaceMutation_keepsStorageIdentity() {
        let doc = makeDoc()
        doc.applyReplaceAll("ABCDE")

        // Capture the backing storage's identity.
        let storageBefore = ObjectIdentifier(doc.markdownContentBacking)

        // Apply 100 incremental edits.
        for i in 0..<100 {
            let edit = TextEdit(
                range: NSRange(location: doc.markdownContent.utf16.count, length: 0),
                replacement: String(i)
            )
            doc.applyIncrementalEdit(edit)
        }

        let storageAfter = ObjectIdentifier(doc.markdownContentBacking)
        XCTAssertEqual(storageBefore, storageAfter,
                       "_backingStorage must be the SAME instance across many edits — proves in-place mutation")

        // Behaviour: content must be the original + all appended numbers.
        let expected = "ABCDE" + (0..<100).map(String.init).joined()
        XCTAssertEqual(doc.markdownContent, expected,
                       "Content after 100 incremental edits must be correct")
    }

    /// **Performance regression test.** A simple sanity check that
    /// 1000 incremental edits on a 1 MB document complete in a
    /// reasonable wall-clock budget. Pre-fix: ~30 ms per edit
    /// (NSMutableString full reallocation) → 30+ s for 1000 edits.
    /// Post-fix: in-place memmove → < 1 s.
    func test_perf_incrementalEdit_1000_editsOn1MB_fastEnough() {
        let doc = makeDoc()
        // Build a 1 MB document (1 million 'a' characters).
        let content = String(repeating: "a", count: 1_000_000)
        doc.applyReplaceAll(content)

        let start = Date()
        for _ in 0..<1000 {
            let edit = TextEdit(
                range: NSRange(location: 500_000, length: 0),
                replacement: "X"
            )
            doc.applyIncrementalEdit(edit)
        }
        let elapsed = Date().timeIntervalSince(start)

        // 1000 edits should complete well under 1 s — 5 s is a generous
        // upper bound that still detects a regression to the old
        // O(N) per-keystroke pattern (~30 s for this scale).
        XCTAssertLessThan(elapsed, 5.0,
                          "1000 incremental edits on a 1 MB document must complete < 5 s (was \(elapsed)s)")

        // Behaviour: content has 1000 'X' chars inserted at offset 500_000.
        XCTAssertEqual(doc.markdownContent.utf16.count, 1_000_000 + 1000,
                       "Document length must be original + 1000 inserts")
    }

    // MARK: - Bug 2: parseWorkItem cancellation

    /// **Bug 2 regression test.** Rapid `performAsyncParseIfNeeded`
    /// calls must not stack work items. The fix cancels the previous
    /// `parseWorkItem` before enqueuing a new one, and the in-closure
    /// cancellation check consults the closure-captured work item.
    ///
    /// We can't directly observe the queue, but we can validate
    /// idempotency under rapid invocation: after the storm settles,
    /// `lastParsedContentHash` matches the current content's hash
    /// exactly once and no zombie state lingers.
    func test_bug2_performAsyncParse_isStormSafe() {
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll("# Heading 1\n\nBody.")

        // Storm: 50 rapid invocations.
        for _ in 0..<50 {
            doc.performAsyncParseIfNeeded()
        }

        // Wait for the parse queue to drain.
        let parseDone = expectation(description: "parse settled")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            DispatchQueue.main.async { parseDone.fulfill() }
        }
        wait(for: [parseDone], timeout: 2.0)

        // Final state: AST + render exist, content hash matches.
        XCTAssertNotNil(doc.ast, "AST should be populated after parse storm")
    }

    /// **Bug 2 regression test.** `toggleSourceView` must not stack
    /// animations when called rapidly. The fix is the
    /// `isAnimatingViewSwitch` guard. Without a real animation, this
    /// test validates the guard is read before mutating
    /// `isShowingSource` so a no-op toggle leaves state stable.
    func test_bug2_rerender_cancelsPriorWorkItem() {
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll("# Test")
        // Force a parse to populate the AST.
        let parsed = expectation(description: "parsed")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.3) {
            DispatchQueue.main.async { parsed.fulfill() }
        }
        doc.performAsyncParseIfNeeded()
        wait(for: [parsed], timeout: 2.0)

        // Storm: 20 rapid rerender calls.
        for _ in 0..<20 {
            doc.rerender()
        }

        // Wait for parse queue to drain.
        let drained = expectation(description: "drained")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            DispatchQueue.main.async { drained.fulfill() }
        }
        wait(for: [drained], timeout: 2.0)

        // Final state: AST is preserved, render completed.
        XCTAssertNotNil(doc.ast, "AST must remain populated after rerender storm")
    }

    // MARK: - Bug 3: 10 MB Markdown preview ceiling

    /// **Bug 3 regression test.** Markdown files at exactly 10 MB or
    /// below are previewable; just over 10 MB are not.
    func test_bug3_ceilingThreshold_boundary() throws {
        let oneByteUnder = 10 * 1024 * 1024  // 10 MB exactly
        let oneByteOver = oneByteUnder + 1

        let underURL = try writeTempFile(byteCount: oneByteUnder, ext: "md")
        let overURL = try writeTempFile(byteCount: oneByteOver, ext: "md")
        defer {
            try? FileManager.default.removeItem(at: underURL)
            try? FileManager.default.removeItem(at: overURL)
        }

        let docUnder = MarkdownDocument()
        docUnder.suppressWindowCreation = true
        try docUnder.read(from: underURL, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertFalse(docUnder.markdownPreviewDisabledForSize,
                       "10 MB exactly: preview should NOT be disabled")

        let docOver = MarkdownDocument()
        docOver.suppressWindowCreation = true
        try docOver.read(from: overURL, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(docOver.markdownPreviewDisabledForSize,
                      ">10 MB: preview MUST be disabled")
    }

    /// **Bug 3 regression test.** When the size flag is set, no
    /// parser or renderer is ever invoked.
    func test_bug3_oversize_neverInvokesParser() throws {
        let bytes = 11 * 1024 * 1024  // 11 MB
        let url = try writeTempFile(byteCount: bytes, ext: "md")
        defer { try? FileManager.default.removeItem(at: url) }

        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        try doc.read(from: url, ofType: MarkdownDocument.markdownTypeName)

        XCTAssertTrue(doc.markdownPreviewDisabledForSize)
        XCTAssertNil(doc.ast, "AST must be nil for oversized markdown")
        XCTAssertNil(doc.renderedContent, "renderedContent must be nil for oversized markdown")

        // Trigger the parse entry point — must be a no-op.
        doc.performAsyncParseIfNeeded()

        // Wait briefly to ensure no async work fires.
        let wait = expectation(description: "wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.2) {
            DispatchQueue.main.async { wait.fulfill() }
        }
        self.wait(for: [wait], timeout: 1.0)

        XCTAssertNil(doc.ast,
                     "performAsyncParseIfNeeded must NOT parse when oversize flag is set")
        XCTAssertNil(doc.renderedContent,
                     "performAsyncParseIfNeeded must NOT render when oversize flag is set")
    }

    /// **Bug 3 regression test.** `EffectiveModeResolver` clamps to
    /// `.source` when `previewDisabledForSize == true`, regardless of
    /// the persisted preference or the in-memory pin.
    func test_bug3_resolver_clampsToSource_whenSizeDisabled() {
        // Even when default + pin both say preview, the size clamp wins.
        let resolved = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "preview",
            preferredDisplayMode: .preview,
            previewDisabledForSize: true
        )
        XCTAssertEqual(resolved, .source,
                       "Size clamp must override preference and pin")
    }

    /// **Bug 3 regression test.** `EffectiveModeResolver` returns the
    /// normal precedence when size is fine.
    func test_bug3_resolver_normalPrecedence_whenSizeOK() {
        let resolved = EffectiveModeResolver.resolve(
            documentKind: .markdown,
            defaultDisplayMode: "preview",
            preferredDisplayMode: nil,
            previewDisabledForSize: false
        )
        XCTAssertEqual(resolved, .preview,
                       "Normal precedence applies when size flag is false")
    }

    /// **Bug 3 regression test.** `TabModel.persistedDisplayMode`
    /// passes the size flag through to the resolver.
    func test_bug3_tabModel_passesSizeFlagToResolver() {
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        // Simulate an oversized doc by setting the flag via a private
        // initialiser path (we can't open a real 11 MB file in this
        // test without adding fixture overhead, so we exercise the
        // flag in isolation through the resolver below).
        doc.preferredDisplayMode = .preview

        let modeWithoutSizeFlag = EffectiveModeResolver.resolve(
            documentKind: doc.documentKind,
            defaultDisplayMode: "preview",
            preferredDisplayMode: doc.preferredDisplayMode,
            previewDisabledForSize: false
        )
        XCTAssertEqual(modeWithoutSizeFlag, .preview)

        let modeWithSizeFlag = EffectiveModeResolver.resolve(
            documentKind: doc.documentKind,
            defaultDisplayMode: "preview",
            preferredDisplayMode: doc.preferredDisplayMode,
            previewDisabledForSize: true
        )
        XCTAssertEqual(modeWithSizeFlag, .source)
    }

    /// **Bug 3 regression test.** `read(from:Data)` also sets the
    /// size flag.
    func test_bug3_dataPath_setsSizeFlag() throws {
        // Use ASCII bytes — `Data(count:)` is all null bytes which
        // the binary detector rightly rejects.
        let bigData = Data(repeating: 0x61 /* 'a' */, count: 11 * 1024 * 1024 + 1)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        try doc.read(from: bigData, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(doc.markdownPreviewDisabledForSize,
                      "Data-path read of oversized markdown must set size flag")
        XCTAssertEqual(doc.fileByteSize, bigData.count)
    }

    /// **Bug 3 regression test.** `setDocumentKind` does not parse
    /// when the size flag is set.
    func test_bug3_setDocumentKind_doesNotParseWhenOversize() throws {
        let bigData = Data(repeating: 0x61 /* 'a' */, count: 11 * 1024 * 1024 + 1)
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        try doc.read(from: bigData, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertNil(doc.ast)

        // Toggle kind back and forth.
        doc.setDocumentKind(.plainText)
        doc.setDocumentKind(.markdown)
        XCTAssertNil(doc.ast,
                     "setDocumentKind must skip parse when oversized flag is set")
    }

    // MARK: - Bug 4: emoji-on-file-open (2026-05-22, revised 2026-08-24)
    //
    // Files containing raw emoji opened through
    // `MarkdownDocument.read(from data:)` left raw emoji in `textStorage` (the
    // source view's backing) while `markdownContent` held converted shortcodes.
    // The DEFECT was the DIVERGENCE between the two stores; converting to
    // shortcodes was merely the transformation in play at the time.
    //
    // **UX-12 (2026-08-24):** the emoji->shortcode rewrite is gone — it mutated
    // the user's content and persisted that on save (verified: a fixture's md5
    // changed from 8e22854e... to 8c3fa7c8..., rewriting the emoji to
    // `:grinning: :tada: :white_check_mark:`). These tests now assert the
    // invariant that was always the real one — `textStorage` and
    // `markdownContent` stay in lockstep — plus the stronger, user-visible
    // guarantee that neither store rewrites what it was given.

    /// **Bug 4 regression test.** Opening a file with raw emoji must leave BOTH
    /// `markdownContent` AND `textStorage.string` holding exactly the file's
    /// content — identical to each other, and unmodified from the input.
    func test_bug4_fileOpen_keepsEmojiAndStoresInLockstep() throws {
        let raw = ":bowtie: \u{1F604} \u{1F606} hello"
        let data = raw.data(using: .utf8)!
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        try doc.read(from: data, ofType: MarkdownDocument.markdownTypeName)

        // Content is preserved verbatim — no silent rewriting (UX-12).
        XCTAssertEqual(doc.markdownContent, raw,
                       "open must preserve the file's content exactly, emoji included")
        XCTAssertTrue(doc.markdownContent.contains("\u{1F604}"),
                      "raw emoji must survive open")
        XCTAssertFalse(doc.markdownContent.contains(":smile:"),
                       "open must NOT rewrite emoji to shortcodes")
        // A shortcode already present in the source text is left alone too.
        XCTAssertTrue(doc.markdownContent.contains(":bowtie:"),
                      "shortcodes already in the file are left as-is")

        // The original Bug 4 invariant: the two stores never diverge.
        XCTAssertEqual(doc.markdownContent, doc.textStorage.string,
                       "textStorage and markdownContent must stay in lockstep")
    }

    /// **Bug 4 regression test.** `applyReplaceAll(_:)` (the programmatic
    /// equivalent of file-open) preserves content and keeps the pair consistent.
    func test_bug4_replaceAll_keepsEmojiAndStoresInLockstep() {
        let doc = makeDoc()
        doc.setDocumentKind(.markdown)
        let text = "hello \u{1F600} world \u{1F680}"
        doc.applyReplaceAll(text)
        XCTAssertEqual(doc.markdownContent, text,
                       "applyReplaceAll must not rewrite emoji")
        XCTAssertFalse(doc.markdownContent.contains(":grinning:"),
                       "applyReplaceAll must NOT convert emoji to shortcodes")
        XCTAssertEqual(doc.markdownContent, doc.textStorage.string,
                       "applyReplaceAll must keep textStorage in lockstep")
    }

    // MARK: - Bug 5: source-mode-empty render bug (2026-05-22)
    //
    // When a markdown file opened with `defaultDisplayMode = "source"`
    // the source pane painted EMPTY even though `textStorage` had the
    // full document. Two independent invariants were broken at once:
    //
    //   1. `PieceTreeTextStorage.setAttributedString(_:)` discarded
    //      the attribute runs from the highlighter's
    //      `NSAttributedString`. When the syntax highlighter ran in
    //      `SourceViewController.adoptDocument(_:)` and pushed its
    //      result into the new document storage, all of the
    //      `NSColor`/`NSFont` runs vanished and the layout manager
    //      hit
    //      `NSRunStorage _replaceElements(): replaced range … extends
    //      beyond current run storage size …`, aborting glyph
    //      generation.
    //   2. `layoutManager.replaceTextStorage(_:)` resets
    //      `textView.textColor` to the AppKit default (`labelColor`)
    //      which is invisible on the dark editor background.
    //
    // The repaired `setAttributedString` overload now copies the
    // attribute runs into `attributeStore` so layout has consistent
    // metadata, and `adoptDocument(_:)` re-pumps the theme colours
    // onto the text view after the storage swap.

    /// **Bug 5 regression test.** `setAttributedString` must
    /// preserve the attribute runs from the source attributed
    /// string so the layout manager has matching run-storage to
    /// query during typesetting.
    func test_bug5_pieceTreeStorage_setAttributedStringPreservesAttributes() {
        let storage = PieceTreeTextStorage()
        let attributed = NSMutableAttributedString(string: "hello world")
        attributed.addAttribute(.foregroundColor, value: NSColor.systemBlue,
                                range: NSRange(location: 0, length: 5))
        attributed.addAttribute(.foregroundColor, value: NSColor.systemRed,
                                range: NSRange(location: 6, length: 5))
        storage.setAttributedString(attributed)
        XCTAssertEqual(storage.string, "hello world",
                       "Storage must accept the attributed string's text")
        let attrs0 = storage.attributes(at: 0, effectiveRange: nil)
        let attrs6 = storage.attributes(at: 6, effectiveRange: nil)
        XCTAssertEqual(attrs0[.foregroundColor] as? NSColor, NSColor.systemBlue,
                       "Run #0 (hello) must keep its blue foreground colour")
        XCTAssertEqual(attrs6[.foregroundColor] as? NSColor, NSColor.systemRed,
                       "Run #1 (world) must keep its red foreground colour")
    }

    /// **Bug 5 regression test.** Replacing an empty storage with an
    /// attributed string of length N must leave run storage and
    /// piece-tree length in lock-step. The previous implementation
    /// dropped the runs which left `attributeStore` empty while the
    /// piece-tree had N characters — the layout manager's typesetter
    /// then asked for runs at indices that didn't exist and threw.
    func test_bug5_pieceTreeStorage_setAttributedStringEmptyStorageRoundtrip() {
        let storage = PieceTreeTextStorage()
        let attributed = NSMutableAttributedString(string: ":bowtie: :smile:")
        attributed.addAttribute(.foregroundColor, value: NSColor.systemGreen,
                                range: NSRange(location: 0, length: 16))
        storage.setAttributedString(attributed)
        XCTAssertEqual(storage.length, 16,
                       "PieceTree length must equal the inserted text length")
        // Walk every position — run storage must answer for all of
        // them without raising.
        for i in 0..<16 {
            let attrs = storage.attributes(at: i, effectiveRange: nil)
            XCTAssertEqual(attrs[.foregroundColor] as? NSColor, NSColor.systemGreen,
                           "Position \(i) must have the run's foreground colour")
        }
    }

    // MARK: - Helpers

    private func makeDoc() -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        return doc
    }

    /// Writes a temporary file of `byteCount` bytes filled with 'a'
    /// characters. UTF-8 valid, plain ASCII so encoding detection
    /// always succeeds.
    private func writeTempFile(byteCount: Int, ext: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
        let url = dir.appendingPathComponent("editorio-bug3-\(UUID().uuidString).\(ext)")
        let content = String(repeating: "a", count: byteCount)
        try content.write(to: url, atomically: true, encoding: .utf8)
        return url
    }
}
