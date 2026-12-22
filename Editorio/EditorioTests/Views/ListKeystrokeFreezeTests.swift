//
//  ListKeystrokeFreezeTests.swift
//  EditorioTests
//
//  D1 (RC sweep 01e9f30, HIGH, 5.7 identical): one keystroke in a 2,000-line
//  list (`- [ ] task N`) froze the main thread 15–19 s. A list has no blank
//  line, so `enclosingParagraph` widened the scoped highlight to the whole
//  document, and re-applying its per-token colours through the piece-tree
//  attribute store was super-linear (each `addAttribute` rebuilt and
//  re-coalesced the whole span array: O(tokens × spans)).
//

@testable import Editorio
import XCTest

final class ListKeystrokeFreezeTests: XCTestCase {
    private var container: ContentContainerViewController!
    private var workspace: WorkspaceController!
    private var savedSettings: EditorioSettings!

    override func setUp() {
        super.setUp()
        savedSettings = SettingsStore.shared.current
        try? SettingsStore.shared.update { s in
            s.defaultDisplayMode = "source"
            s.sideBySideEnabled = false
        }
    }

    override func tearDown() {
        try? SettingsStore.shared.update { $0 = savedSettings }
        container = nil
        workspace = nil
        super.tearDown()
    }

    private func openInSource(_ text: String) throws -> SourceViewController {
        let doc = MarkdownDocument()
        doc.suppressWindowCreation = true
        doc.setDocumentKind(.markdown)
        doc.applyReplaceAll(text)
        doc.preferredDisplayMode = .source
        workspace = WorkspaceController()
        workspace.open(doc)
        container = ContentContainerViewController()
        container.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        _ = container.view
        container.view.layoutSubtreeIfNeeded()
        container.tabBarView!.attach(to: workspace)
        container.applyDocument(workspace.activeDocument)
        RunLoop.main.run(until: Date().addingTimeInterval(0.4))
        let source = try XCTUnwrap(container.sourceViewController)
        XCTAssertNil(source.largeFileEditor, "precondition: the small-file (NSTextView) tier")
        return source
    }

    /// The keystroke's synchronous highlight: what `textDidChange` runs.
    private func keystrokeMillis(_ source: SourceViewController, atLine line: Int) -> Double {
        let ns = source.textView.string as NSString
        let lineStart = ns.range(of: "task \(line)\n").location
        let edit = NSRange(location: lineStart + 3, length: 1)
        let start = CFAbsoluteTimeGetCurrent()
        source.applyScopedHighlight(for: edit)
        return (CFAbsoluteTimeGetCurrent() - start) * 1000
    }

    func test_keystrokeInA2000LineList_highlightsWithinTheTypingBudget() throws {
        try PerfBudget.skipUnlessEnforced()
        let text = (1...2_000).map { "- [ ] task \($0)" }.joined(separator: "\n") + "\n"
        let source = try openInSource(text)
        let ms = (0..<3).map { _ in keystrokeMillis(source, atLine: 1000) }.sorted()[1]
        print("[perf] D1 list keystroke scoped highlight median ms = \(String(format: "%.2f", ms))")
        // Typing budget (AGENTS §1: native feel). Debug build, so generous;
        // the defect was 15,000–19,000 ms.
        XCTAssertLessThan(ms, 50, "D1: a keystroke in a 2,000-line list took \(Int(ms)) ms")
    }

    func test_keystrokeInLongProseParagraph_staysBounded() throws {
        try PerfBudget.skipUnlessEnforced()
        let text = (1...1_500).map { "l \($0) **b** `c` [k](x)" }.joined(separator: "\n") + "\n"
        let source = try openInSource(text)
        let ns = source.textView.string as NSString
        let at = ns.range(of: "l 1000 ").location
        let start = CFAbsoluteTimeGetCurrent()
        source.applyScopedHighlight(for: NSRange(location: at, length: 1))
        let ms = (CFAbsoluteTimeGetCurrent() - start) * 1000
        XCTAssertLessThan(ms, 50, "D1: a keystroke in a 2,000-line paragraph took \(Int(ms)) ms")
    }
}
