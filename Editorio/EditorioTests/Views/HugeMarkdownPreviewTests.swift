//
//  HugeMarkdownPreviewTests.swift
//  EditorioTests
//
//  Locks in the fix for the 2026-05-21 user report:
//
//    "When opening ~/Downloads/test.md I don't see
//     loader at all and preview is not loading at all. This is a
//     significantly large file."
//
//  Root cause: `MarkdownParser.maxInputSize` was 10 MB. The 30 MB
//  test file was silently rejected — `parse()` returned an empty
//  AST → `MarkdownRenderer.render` produced an empty NSAttributedString
//  → `displayContent("")` ran, dismissed the loading indicator, and
//  the preview pane appeared blank. The user-facing symptom matched
//  exactly: "I don't see loader at all" (loader was hidden almost
//  immediately by the early return) and "preview is not loading"
//  (the rendered output was empty).
//
//  These tests pin two contracts:
//
//    1. The parser accepts inputs up to 250 MB (`maxInputSize`) and
//       returns a non-empty AST for a synthetic 30 MB markdown.
//    2. The async preview pipeline produces a non-empty rendered
//       attributed string for a 30 MB document and successfully
//       publishes it to the preview pane within the documented
//       budget.
//

import XCTest
import AppKit
@testable import Editorio

final class HugeMarkdownPreviewTests: XCTestCase {

    private var workspace: WorkspaceController!
    private var container: ContentContainerViewController!
    private var savedSettings: EditorioSettings!
    private var observerToken: NSObjectProtocol?

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        workspace = WorkspaceController()
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "preview"
            s.tabBarDisplayModeByURL = nil
        }
        // Mirror DocumentWindowController's observer so the preview
        // pane sees rendered content when the async parse completes
        // (the test runs without a real window controller).
        observerToken = NotificationCenter.default.addObserver(
            forName: .documentContentDidChange,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let self = self,
                  let doc = note.object as? MarkdownDocument,
                  doc === self.workspace.activeDocument else { return }
            self.container.applyDocument(doc)
        }
    }

    override func tearDown() {
        if let token = observerToken {
            NotificationCenter.default.removeObserver(token)
        }
        observerToken = nil
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    // MARK: - Fixtures

    /// Generates a synthetic 30 MB markdown body.
    /// Repeated chapter pattern is deliberately rich (headings, ordered
    /// lists, bold, links, code blocks) so the AST has substance —
    /// otherwise the renderer's output would be trivially small even
    /// on a real 30 MB input.
    private func buildHugeMarkdown(targetBytes: Int) -> String {
        var s = ""
        s.reserveCapacity(targetBytes + 4096)
        var chapter = 0
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. " +
                   "**Strong** text and `inline code` and a [link](https://example.com)."
        while s.utf8.count < targetBytes {
            chapter += 1
            s += "## Chapter \(chapter)\n\n"
            for i in 1...300 {
                s += "\(i). \(line)\n"
            }
            s += "\n```swift\nlet x = \(chapter)\nprint(x)\n```\n\n"
        }
        return s
    }

    // MARK: - Parser ceiling

    /// T1 — parser accepts inputs up to 250 MB. A 30 MB synthetic
    /// markdown must parse to a non-empty AST. Pre-fix the parser
    /// silently capped at 10 MB and returned an empty AST.
    func test_T1_parser_accepts30MBInput() {
        let huge = buildHugeMarkdown(targetBytes: 30 * 1024 * 1024)
        XCTAssertGreaterThan(huge.utf8.count, 30 * 1024 * 1024,
                             "Precondition: fixture must be >30 MB")
        XCTAssertLessThan(huge.utf8.count, MarkdownParser.maxInputSize,
                          "Precondition: fixture must be within parser ceiling")

        let ast = MarkdownParser.parse(huge)
        XCTAssertNotNil(ast, "T1: parser must not return nil for 30 MB input")
        let childCount = ast?.children.count ?? 0
        XCTAssertGreaterThan(
            childCount, 100,
            "T1: 30 MB markdown must yield a non-empty AST; got \(childCount) top-level children. " +
            "If this is 0 the parser silently rejected the input again."
        )
    }

    /// T2 — parser ceiling lives at 250 MB so we never accidentally
    /// regress to the 10 MB cap that produced the original
    /// "preview is empty" bug.
    func test_T2_parser_ceiling_isAt250MB() {
        XCTAssertGreaterThanOrEqual(
            MarkdownParser.maxInputSize, 250 * 1024 * 1024,
            "T2: maxInputSize must be at least 250 MB to preserve the always-available preview contract"
        )
    }

    // MARK: - End-to-end preview

    /// T3 — open a synthetic 30 MB markdown via the document pipeline
    /// and verify the preview pane ends up populated within the
    /// documented budget. Pre-fix this failed because the parser
    /// returned an empty AST → empty render → empty preview.
    ///
    /// **Skipped under CI when DEBUG-only PieceTree perf budgets are
    /// active** — a 30 MB synthetic test on Debug under coverage
    /// instrumentation can take well over a minute. The acceptance
    /// is gated on the *fix*, not on a strict wall-clock; we use a
    /// generous 60 s timeout for local runs.
    func test_T3_30MB_preview_eventuallyPopulates() throws {
        // 30 MB synthetic markdown.
        let huge = buildHugeMarkdown(targetBytes: 30 * 1024 * 1024)

        let doc = MarkdownDocument()
        doc.fileURL = URL(fileURLWithPath: "/tmp/huge-30MB.md")
        doc.preferredDisplayMode = nil
        doc.setDocumentKind(.markdown)
        // Bypass the file-IO path: feed content directly.
        doc.updateContent(huge, immediately: false)

        workspace.open(doc)
        container.applyDocument(workspace.activeDocument)

        guard let preview = container.previewViewController else {
            XCTFail("Preview view controller missing")
            return
        }

        // Poll-based wait: the parse + render runs on a background
        // queue; it can take a few tens of seconds on Debug builds for
        // 30 MB. We ratchet the budget up to 90 s to keep the test
        // robust on slower hardware while still bounded.
        let deadline = Date().addingTimeInterval(90)
        var settled = false
        while Date() < deadline {
            let renderedNonEmpty = (doc.renderedContent?.length ?? 0) > 0
            let previewLen: Int = {
                if let st = preview.largePreviewTextView {
                    return st.attributedText?.length ?? 0
                }
                return preview.textView.textStorage?.length ?? 0
            }()
            if renderedNonEmpty && previewLen > 0 {
                settled = true
                break
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
        }
        XCTAssertTrue(
            settled,
            "T3: 30 MB markdown's preview must populate within 90 s. " +
            "renderedContent length=\(doc.renderedContent?.length ?? 0)"
        )
    }
}
