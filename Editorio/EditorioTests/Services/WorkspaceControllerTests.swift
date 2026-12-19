//
//  WorkspaceControllerTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (in-window-tabs Phase 1).
//
//  Pure-logic tests for the WorkspaceController API: open / close /
//  activate / reorder / last-tab placeholder rule.
//

import XCTest
@testable import Editorio

final class WorkspaceControllerTests: XCTestCase {

    var sut: WorkspaceController!

    override func setUp() {
        super.setUp()
        // Ensure shared NSDocumentController is our subclass so
        // `defaultType` resolves correctly for the placeholder rule.
        if !(NSDocumentController.shared is MDDocumentController) {
            _ = MDDocumentController()
        }
        sut = WorkspaceController()
    }

    override func tearDown() {
        // Clean up any documents we added so they don't leak across
        // tests. Use a snapshot of the documents to avoid mutating the
        // array while iterating.
        for doc in sut.documents {
            NSDocumentController.shared.removeDocument(doc)
        }
        sut = nil
        super.tearDown()
    }

    private func makeDoc() -> MarkdownDocument {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        NSDocumentController.shared.addDocument(doc)
        return doc
    }

    // MARK: - open

    func test_open_appendsAndActivates() {
        let docA = makeDoc()
        let docB = makeDoc()

        sut.open(docA)
        XCTAssertEqual(sut.documents.count, 1)
        XCTAssertEqual(sut.activeIndex, 0)
        XCTAssertTrue(sut.activeDocument === docA)

        sut.open(docB)
        XCTAssertEqual(sut.documents.count, 2)
        XCTAssertEqual(sut.activeIndex, 1)
        XCTAssertTrue(sut.activeDocument === docB)
    }

    func test_open_isIdempotent() {
        let docA = makeDoc()
        sut.open(docA)
        sut.open(docA)
        XCTAssertEqual(sut.documents.count, 1, "Opening the same doc twice must be a no-op")
    }

    func test_open_withoutActivate_doesNotShiftActiveIndex() {
        let docA = makeDoc()
        let docB = makeDoc()
        sut.open(docA)
        XCTAssertEqual(sut.activeIndex, 0)
        sut.open(docB, activate: false)
        XCTAssertEqual(sut.activeIndex, 0,
                        "open(_:activate:false) must not shift the active index")
    }

    // MARK: - activate

    func test_activate_changesActiveIndex() {
        let docA = makeDoc()
        let docB = makeDoc()
        sut.open(docA)
        sut.open(docB, activate: false)
        XCTAssertEqual(sut.activeIndex, 0)
        sut.activate(at: 1)
        XCTAssertEqual(sut.activeIndex, 1)
    }

    func test_activate_outOfBounds_isNoOp() {
        let docA = makeDoc()
        sut.open(docA)
        sut.activate(at: 5)
        XCTAssertEqual(sut.activeIndex, 0)
        sut.activate(at: -1)
        XCTAssertEqual(sut.activeIndex, 0)
    }

    // MARK: - close

    func test_close_active_picksRightNeighbour_else_left() {
        let a = makeDoc(), b = makeDoc(), c = makeDoc()
        sut.open(a); sut.open(b); sut.open(c)
        // Activate b.
        sut.activate(at: 1)
        XCTAssertTrue(sut.activeDocument === b)

        // Close b — should activate c (right neighbour).
        sut.close(at: 1)
        XCTAssertEqual(sut.documents.count, 2)
        XCTAssertTrue(sut.activeDocument === c)
        XCTAssertEqual(sut.activeIndex, 1)

        // Close c (now active, last in list) — should activate a (left).
        sut.close(at: 1)
        XCTAssertEqual(sut.documents.count, 1)
        XCTAssertTrue(sut.activeDocument === a)
        XCTAssertEqual(sut.activeIndex, 0)
    }

    func test_close_inactive_shiftsActiveIndex_whenLeftOfActive() {
        let a = makeDoc(), b = makeDoc(), c = makeDoc()
        sut.open(a); sut.open(b); sut.open(c)
        sut.activate(at: 2)
        XCTAssertTrue(sut.activeDocument === c)
        XCTAssertEqual(sut.activeIndex, 2)

        // Close a (left of active) — active doc stays c, but index shifts.
        sut.close(at: 0)
        XCTAssertTrue(sut.activeDocument === c)
        XCTAssertEqual(sut.activeIndex, 1, "Closing left-of-active must shift activeIndex down")
    }

    func test_close_lastDocument_insertsPlaceholder() {
        let a = makeDoc()
        sut.open(a)
        XCTAssertEqual(sut.documents.count, 1)

        // Close the only document — placeholder rule should kick in.
        sut.close(at: 0)
        XCTAssertEqual(sut.documents.count, 1,
                        "Closing the last document must insert a placeholder, not leave the workspace empty")
        let placeholder = sut.activeDocument
        XCTAssertNotNil(placeholder)
        XCTAssertNil(placeholder?.fileURL, "Placeholder must have nil fileURL")
        XCTAssertFalse(placeholder === a, "Placeholder must be a different instance")
    }

    // MARK: - reorder

    func test_reorder_swapsAdjacent_keepsActiveDocument() {
        let a = makeDoc(), b = makeDoc()
        sut.open(a); sut.open(b)
        sut.activate(at: 0)
        XCTAssertTrue(sut.activeDocument === a)

        sut.reorder(from: 0, to: 1)
        XCTAssertTrue(sut.activeDocument === a, "Reorder must keep the active document the same")
        XCTAssertEqual(sut.activeIndex, 1)
    }

    func test_reorder_outOfBounds_isNoOp() {
        let a = makeDoc()
        sut.open(a)
        sut.reorder(from: 0, to: 5)
        XCTAssertEqual(sut.documents.count, 1)
    }

    // MARK: - notification

    func test_open_postsNotification() {
        let exp = expectation(forNotification: .workspaceDidChange,
                               object: sut,
                               handler: nil)
        let a = makeDoc()
        sut.open(a)
        wait(for: [exp], timeout: 1)
    }
}
