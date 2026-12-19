//
//  SplitViewSizeGuardTests.swift
//  EditorioTests
//
//  Created on 2026-08-23.
//
//  Regression guard for the split-view size ceiling hole.
//
//  `docs/design/split-view.md` §5 fixes the v1 rule as
//  "split availability equals preview availability": a markdown
//  document past the existing 10 MB preview ceiling cannot enter split,
//  exactly as it cannot enter preview mode. `toggleSourceView()` has
//  enforced the ceiling since 2026-05-21, but `setSplitView(true)`
//  guarded only `documentKind.supportsPreview` — so ⌘\ was a back door
//  into a preview pane the tier logic had already ruled out, on the
//  single most performance-sensitive document class in the app.
//
//  This is deliberately narrow. It asserts the ceiling behaviour of
//  `setSplitView` only; it does NOT touch `defaultDisplayMode`,
//  `EffectiveModeResolver`, or `TabModel.persistedDisplayMode` — split
//  is an orthogonal app-level boolean and the four shipped regressions
//  all came from entangling view state
//  with the opening-mode contract.
//

import XCTest
import Cocoa
@testable import Editorio

final class SplitViewSizeGuardTests: XCTestCase {

    private var container: ContentContainerViewController!

    override func setUp() {
        super.setUp()
        container = ContentContainerViewController()
        _ = container.view
    }

    override func tearDown() {
        container = nil
        super.tearDown()
    }

    /// Build a markdown document whose byte count trips
    /// `markdownPreviewDisabledForSize`, without touching the disk.
    /// `read(from:ofType:)`'s data overload applies the same ceiling as
    /// the URL path (MarkdownDocument.swift ~:619).
    private func makeOversizedMarkdownDocument() throws -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        let bytes = 11 * 1024 * 1024  // 11 MB — one MB past the ceiling
        let data = Data(repeating: UInt8(ascii: "a"), count: bytes)
        try doc.read(from: data, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertTrue(doc.markdownPreviewDisabledForSize,
                      "Fixture precondition: 11 MB markdown must be preview-disabled")
        return doc
    }

    private func makeSmallMarkdownDocument() throws -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        let data = Data("# Hello\n\nSmall document.\n".utf8)
        try doc.read(from: data, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertFalse(doc.markdownPreviewDisabledForSize)
        return doc
    }

    // MARK: - The guard

    func test_setSplitViewTrue_isRefusedForOversizedMarkdown() throws {
        let doc = try makeOversizedMarkdownDocument()
        container.configure(for: .markdown)
        container.sourceViewController?.activeDocument = doc

        container.setSplitView(true)

        XCTAssertFalse(container.isSplitView,
                       "A markdown document past the 10 MB preview ceiling must not enter split view")
    }

    func test_toggleSplitView_isRefusedForOversizedMarkdown() throws {
        // Same guard via the ⌘\ path.
        let doc = try makeOversizedMarkdownDocument()
        container.configure(for: .markdown)
        container.sourceViewController?.activeDocument = doc

        container.toggleSplitView()

        XCTAssertFalse(container.isSplitView)
    }

    func test_setSplitViewFalse_isAlwaysAllowedOnOversizedMarkdown() throws {
        // The guard must be entry-only. `applyDocument(_:)` force-exits
        // split when the user switches to an oversized tab; if the guard
        // also blocked disabling, split would latch on permanently.
        let small = try makeSmallMarkdownDocument()
        container.configure(for: .markdown)
        container.sourceViewController?.activeDocument = small
        container.setSplitView(true)
        XCTAssertTrue(container.isSplitView, "Precondition: small doc enters split")

        let big = try makeOversizedMarkdownDocument()
        container.sourceViewController?.activeDocument = big
        container.setSplitView(false)

        XCTAssertFalse(container.isSplitView,
                       "Exiting split must never be blocked by the size guard")
    }

    func test_setSplitViewTrue_stillWorksForSmallMarkdown() throws {
        let doc = try makeSmallMarkdownDocument()
        container.configure(for: .markdown)
        container.sourceViewController?.activeDocument = doc

        container.setSplitView(true)

        XCTAssertTrue(container.isSplitView,
                      "Under the ceiling, split must remain available")
    }

    func test_setSplitViewTrue_isRefusedForNonPreviewableKinds() {
        // Pre-existing guard — asserted here so the new size check cannot
        // accidentally replace it.
        container.configure(for: .code(language: "swift"))
        container.setSplitView(true)
        XCTAssertFalse(container.isSplitView)
    }

    // MARK: - Fraction clamping through the container

    func test_setSplitFraction_clampsToLegalRange() {
        container.setSplitFraction(9.0)
        XCTAssertEqual(container.splitFraction, SplitViewPreferences.maxFraction)
        container.setSplitFraction(-1.0)
        XCTAssertEqual(container.splitFraction, SplitViewPreferences.minFraction)
    }

    func test_defaultSplitFractionIsFiftyFifty() {
        // Spec §"How it should look": 50/50 by default.
        XCTAssertEqual(container.splitFraction, 0.5, accuracy: 0.0001)
    }
}
