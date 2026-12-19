//
//  LargeEditorBenchmarkTests.swift
//  EditorioTests
//
//  Benchmark for the >100 K-char editor and preview backend. It only
//  measures and prints; it asserts nothing about speed, so it is safe to run
//  on any machine. Run it alone:
//
//    xcodebuild test -project Editorio/Editorio.xcodeproj -scheme Editorio \
//      -destination 'platform=macOS' \
//      -only-testing:EditorioTests/LargeEditorBenchmarkTests
//
//  Each metric is printed as `BENCH <name> <value> <unit>` and all of them are
//  written to $TMPDIR/editorio-bench.json, so two builds can be compared line
//  by line.
//

@testable import Editorio
import AppKit
import XCTest

@MainActor
private enum Backend {
    static let name = "EditorTextView"
    static func textView(_ e: LargeFileEditorView) -> NSView { e.editorView }
    static func scrollView(_ e: LargeFileEditorView) -> NSScrollView { e.editorScrollView }
    static func findTarget(_ e: LargeFileEditorView) -> FindTarget { EditorTextViewFindTarget(e.editorView) }
    static func insert(_ s: String, in e: LargeFileEditorView) { e.editorView.insertText(s, replacementRange: e.editorView.selectedRange()) }
    static func select(_ r: NSRange, in e: LargeFileEditorView) { e.editorView.setSelectedRange(r) }
    static func previewScrollView(_ p: PreviewViewController) -> NSScrollView? { p.largePreviewScrollView }
}

final class LargeEditorBenchmarkTests: XCTestCase {
    // Helpers below are only called from the @MainActor tests.

    nonisolated(unsafe) private static var results: [String: Double] = [:]

    @MainActor
    private func record(_ name: String, _ value: Double, _ unit: String) {
        Self.results[name] = value
        print(String(format: "BENCH %@ %.2f %@ [%@]", name, value, unit, Backend.name))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("editorio-bench.json")
        var out = Self.results.mapValues { $0 as Any }
        out["backend"] = Backend.name
        if let data = try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys, .prettyPrinted]) {
            try? data.write(to: url)
        }
    }

    // MARK: - Fixtures

    /// ~15 MB of varied markdown: headings, wrapped paragraphs of uneven
    /// length, lists, code blocks (what makes TextKit 2's estimate swing).
    private static let markdown15MB: String = {
        var parts: [String] = []
        var size = 0, i = 0
        while size < 15_000_000 {
            let para = String(repeating: "Lorem **ipsum** dolor sit `amet`, consectetur adipiscing elit. ",
                              count: 1 + (i * 7919) % 13)
            let s = "## Heading \(i)\n\n\(para)\n\n- item a\n- item b with [a link](https://example.com)\n\n```swift\nlet x = \(i)\n```\n"
            parts.append(s); size += s.utf8.count; i += 1
        }
        return parts.joined(separator: "\n")
    }()

    private func now() -> CFTimeInterval { CACurrentMediaTime() }
    private func ms(_ t0: CFTimeInterval) -> Double { (CACurrentMediaTime() - t0) * 1000 }
    private func pump(_ s: TimeInterval) { RunLoop.main.run(until: Date().addingTimeInterval(s)) }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : -1
    }

    @MainActor
    private func makeWindow() -> NSWindow {
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1200, height: 800),
                         styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        w.orderFront(nil)
        return w
    }

    /// Layout + display of whatever the scroll view shows now.
    @MainActor
    private func render(_ view: NSView) {
        view.layoutSubtreeIfNeeded()
        view.displayIfNeeded()
    }

    @MainActor
    private func wheelTicks(_ scrollView: NSScrollView, count: Int, delta: Int32, render target: NSView) -> [Double] {
        var times: [Double] = []
        for _ in 0..<count {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: delta, wheel2: 0, wheel3: 0)!
            let t0 = now()
            scrollView.scrollWheel(with: NSEvent(cgEvent: event)!)
            render(target)
            times.append(ms(t0))
            RunLoop.main.run(until: Date().addingTimeInterval(0.001))
        }
        return times
    }

    private func p95(_ xs: [Double]) -> Double {
        let s = xs.sorted(); return s.isEmpty ? 0 : s[min(s.count - 1, Int(Double(s.count) * 0.95))]
    }

    // MARK: - Source editor (15 MB)

    @MainActor
    func test_B1_sourceEditor_15MB() {
        let text = Self.markdown15MB
        let window = makeWindow()
        defer { window.orderOut(nil) }
        let mem0 = footprintMB()

        let t0 = now()
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        window.contentView = editor
        editor.syntaxHighlighter = SyntaxHighlighter()
        editor.highlightLanguage = "markdown"
        editor.setContent(text, document: nil as AnyObject?)
        render(editor)
        record("source_open_first_frame_ms", ms(t0), "ms")

        let deadline = Date().addingTimeInterval(20)
        while editor.scrollGeometry?.documentHeight == nil, Date() < deadline { pump(0.01) }
        record("source_height_model_ready_ms", ms(t0), "ms")
        pump(0.3)
        record("source_memory_after_open_mb", footprintMB() - mem0, "MB")

        let sv = Backend.scrollView(editor)
        let down = wheelTicks(sv, count: 300, delta: -120, render: editor)
        record("source_scroll_tick_mean_ms", down.reduce(0, +) / Double(down.count), "ms")
        record("source_scroll_tick_p95_ms", p95(down), "ms")
        record("source_scroll_tick_max_ms", down.max() ?? 0, "ms")

        var t = now()
        editor.scrollToFraction(0.5)
        render(editor)
        record("source_jump_to_middle_ms", ms(t), "ms")
        let mid = wheelTicks(sv, count: 100, delta: 120, render: editor)
        record("source_scroll_up_from_middle_p95_ms", p95(mid), "ms")

        let tv = Backend.textView(editor)
        window.makeFirstResponder(tv)
        t = now()
        tv.perform(#selector(NSResponder.moveToEndOfDocument(_:)), with: nil)
        render(editor)
        record("source_cmd_down_ms", ms(t), "ms")
        t = now()
        tv.perform(#selector(NSResponder.moveToBeginningOfDocument(_:)), with: nil)
        render(editor)
        record("source_cmd_up_ms", ms(t), "ms")

        // Typing in the middle of the document, one character at a time.
        let midOffset = (text as NSString).length / 2
        Backend.select(NSRange(location: midOffset, length: 0), in: editor)
        render(editor)
        var keys: [Double] = []
        for ch in "The quick brown fox jumps over the lazy dog. " {
            let k = now()
            Backend.insert(String(ch), in: editor)
            render(editor)
            keys.append(ms(k))
        }
        record("source_keystroke_mean_ms", keys.reduce(0, +) / Double(keys.count), "ms")
        record("source_keystroke_p95_ms", p95(keys), "ms")
        XCTAssertEqual((editor.text as NSString).length, (text as NSString).length + 45)

        // Find: paint every match near the viewport, then clear.
        let target = Backend.findTarget(editor)
        let snapshot = target.contentSnapshot
        t = now()
        var matches: [NSRange] = []
        var r = NSRange(location: 0, length: snapshot.length)
        while matches.count < 300_000 {
            let f = snapshot.range(of: "ipsum", options: [.literal], range: r)
            if f.location == NSNotFound { break }
            matches.append(f)
            r = NSRange(location: NSMaxRange(f), length: snapshot.length - NSMaxRange(f))
        }
        record("find_scan_ms", ms(t), "ms")
        record("find_match_count", Double(matches.count), "")
        let visible = Array(matches.prefix(5_000))
        t = now()
        let painted = target.applyMatchHighlights(visible, color: .systemYellow, previouslyPainted: [])
        render(editor)
        record("find_paint_5k_ms", ms(t), "ms")
        t = now()
        target.clearMatchHighlights(painted: painted)
        render(editor)
        record("find_clear_5k_ms", ms(t), "ms")
        t = now()
        target.reveal(matches[matches.count * 3 / 4])
        let revealCall = ms(t)
        render(editor)
        record("find_reveal_far_match_ms", ms(t), "ms")
        print(String(format: "DIAG reveal_call %.1f ms (render %.1f ms)", revealCall, ms(t) - revealCall))
        t = now()
        _ = target.replaceText(in: matches[10], with: "IPSUM")
        render(editor)
        record("find_replace_one_ms", ms(t), "ms")
    }

    // MARK: - Preview (15 MB rendered)

    @MainActor
    func test_B2_preview_15MB() {
        let base = Self.markdown15MB
        let body = NSFont.systemFont(ofSize: 14)
        let bold = NSFont.boldSystemFont(ofSize: 14)
        let heading = NSFont.boldSystemFont(ofSize: 22)
        let mono = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
        let rendered = NSMutableAttributedString(string: base, attributes: [.font: body, .foregroundColor: NSColor.textColor])
        let ns = base as NSString
        var lineStart = 0
        rendered.beginEditing()
        while lineStart < ns.length {
            let line = ns.lineRange(for: NSRange(location: lineStart, length: 0))
            let s = ns.substring(with: line)
            if s.hasPrefix("## ") { rendered.addAttribute(.font, value: heading, range: line) }
            else if s.hasPrefix("let ") { rendered.addAttribute(.font, value: mono, range: line) }
            else if s.hasPrefix("Lorem") {
                rendered.addAttribute(.font, value: bold, range: NSRange(location: line.location + 6, length: min(9, line.length - 6)))
            }
            lineStart = NSMaxRange(line)
        }
        rendered.endEditing()

        let window = makeWindow()
        defer { window.orderOut(nil) }
        let preview = PreviewViewController()
        preview.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        window.contentView = preview.view
        let mem0 = footprintMB()
        let t0 = now()
        preview.displayContent(rendered)
        render(preview.view)
        record("preview_open_first_frame_ms", ms(t0), "ms")
        pump(0.5)
        record("preview_memory_after_open_mb", footprintMB() - mem0, "MB")
        guard let sv = Backend.previewScrollView(preview), let doc = sv.documentView else {
            return XCTFail("large preview backend not active")
        }
        let ticks = wheelTicks(sv, count: 300, delta: -120, render: preview.view)
        record("preview_scroll_tick_mean_ms", ticks.reduce(0, +) / Double(ticks.count), "ms")
        record("preview_scroll_tick_p95_ms", p95(ticks), "ms")
        window.makeFirstResponder(doc)
        let t = now()
        doc.perform(#selector(NSResponder.moveToEndOfDocument(_:)), with: nil)
        render(preview.view)
        record("preview_cmd_down_ms", ms(t), "ms")

        // Swap to a second large render (RC-2: populated → populated).
        let second = NSMutableAttributedString(attributedString: rendered)
        second.append(NSAttributedString(string: "\nend"))
        let t2 = now()
        preview.displayContent(second)
        render(preview.view)
        record("preview_swap_ms", ms(t2), "ms")
    }
}
