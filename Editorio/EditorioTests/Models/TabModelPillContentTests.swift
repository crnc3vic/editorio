//
//  TabModelPillContentTests.swift
//  EditorioTests
//
//  D-079 (2026-09-29): `TabBarViewModel.refreshNow()` fired
//  `tabBarViewModelDidChangeTabs` on `oldTabs != tabs`, and `TabModel`'s
//  Equatable includes `displayMode` — so a mode-only change (⌘U, pill click,
//  ⌘⇧V) tore down and rebuilt every tab pill, although tab pills never render
//  the mode (10–34 ms per toggle). `TabModel.pillContentDiffers` is the
//  narrower comparison `refreshNow()` now uses. These tests pin its contract:
//  everything a tab pill renders counts, `displayMode` alone does not.
//

@testable import Editorio
import XCTest

final class TabModelPillContentTests: XCTestCase {

    private func makeDoc(_ kind: DocumentKind = .markdown, text: String = "# T\n") -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(kind)
        doc.applyReplaceAll(text)
        return doc
    }

    func test_modeOnlyChange_isNotPillContent() {
        let doc = makeDoc()
        TabModel.persistDisplayMode(.preview, for: doc)
        let a = [TabModel(document: doc)]
        TabModel.persistDisplayMode(.source, for: doc)
        let b = [TabModel(document: doc)]
        XCTAssertNotEqual(a, b, "precondition: Equatable still sees the mode change")
        XCTAssertFalse(TabModel.pillContentDiffers(a, b), "displayMode alone must not rebuild pills")
    }

    func test_dirtyChange_isPillContent() {
        let doc = makeDoc()
        let a = [TabModel(document: doc)]
        doc.updateChangeCount(.changeDone)
        let b = [TabModel(document: doc)]
        XCTAssertTrue(TabModel.pillContentDiffers(a, b))
    }

    func test_differentDocument_isPillContent() {
        let a = [TabModel(document: makeDoc())]
        let b = [TabModel(document: makeDoc(.plainText, text: "x"))]
        XCTAssertTrue(TabModel.pillContentDiffers(a, b), "id/icon/supportsPreview differ")
    }

    func test_countChange_isPillContent() {
        let d1 = makeDoc(), d2 = makeDoc()
        XCTAssertTrue(TabModel.pillContentDiffers([TabModel(document: d1)],
                                                  [TabModel(document: d1), TabModel(document: d2)]))
    }

    func test_reorder_isPillContent() {
        let d1 = makeDoc(), d2 = makeDoc()
        let a = [TabModel(document: d1), TabModel(document: d2)]
        let b = [TabModel(document: d2), TabModel(document: d1)]
        XCTAssertTrue(TabModel.pillContentDiffers(a, b), "order is rendered order")
    }

    func test_identical_isNotPillContent() {
        let doc = makeDoc()
        let a = [TabModel(document: doc)]
        XCTAssertFalse(TabModel.pillContentDiffers(a, [TabModel(document: doc)]))
        XCTAssertFalse(TabModel.pillContentDiffers([], []))
    }
}
