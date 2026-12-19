//
//  LargeEditorDiagnosticsTests.swift
//  EditorioTests
//
//  Breaks the large-file editor's synchronous open into its steps and prints
//  `DIAG <step> <ms>` for each, so a slow open can be attributed. Prints only.
//

@testable import Editorio
import AppKit
import XCTest

final class LargeEditorDiagnosticsTests: XCTestCase {

    private static let text: String = {
        let line = "Lorem ipsum dolor sit amet, consectetur adipiscing elit. Quixote rode through La Mancha."
        let block = (1...370).map { "\($0). \(line)" }.joined(separator: "\n")
        return (1...100).map { "## Chapter \($0)\n\n\(block)" }.joined(separator: "\n\n")
    }()

    @MainActor
    private func time(_ name: String, _ body: () -> Void) {
        let t0 = CACurrentMediaTime()
        body()
        print(String(format: "DIAG %@ %.1f ms", name, (CACurrentMediaTime() - t0) * 1000))
    }

    @MainActor
    func test_openSteps_2MB() {
        let text = Self.text
        time("factory") { _ = EditorTextView.scrollableTextView() }
        let scroll = EditorTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        let view = scroll.documentView as! EditorTextView
        time("setPlainContent_noWindow_noRuler") { view.setPlainContent(text) }
        time("setPlainContent_again") { view.setPlainContent(text) }
        time("layout_noWindow") { scroll.layoutSubtreeIfNeeded() }
        time("lineStarts_build") { _ = EditorLineStarts(text as NSString) }
        view.showsLineNumbers = true
        time("setPlainContent_withRuler") { view.setPlainContent(text) }
        time("selection_set") { view.setSelectedRange(NSRange(location: 0, length: 0)) }
        view.highlightSelectedLine = true
        time("selection_set_highlight") { view.setSelectedRange(NSRange(location: 10, length: 0)) }

        time("largeEditor_init") { _ = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800)) }
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 1200, height: 800))
        time("largeEditor_setContent") { editor.setContent(text, document: nil as AnyObject?) }
        time("largeEditor_setContent_second") { editor.setContent(text + " ", document: nil as AnyObject?) }

        let sut = SourceViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        sut.view.layoutSubtreeIfNeeded()
        time("source_displayContent") { sut.displayContent(text) }
    }

    /// Compares the row model with TextKit's actual wrap on prose: prints
    /// `DIAG rows ...` with the first paragraphs whose row counts differ.
    @MainActor
    func test_rowModel_matchesLayout() {
        let words = ["the", "river", "Virginia", "evening", "gentleman", "and", "shadow", "of",
                     "Weyanoke", "minister", "said", "with", "a", "letter", "cavalier", "upon"]
        var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
        func next() -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int(seed >> 33) }
        var text = ""
        while text.utf16.count < 600_000 {
            text += (0..<(8 + next() % 180)).map { _ in words[next() % words.count] }.joined(separator: " ")
            text += ".\n\n"
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 900),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        let editor = LargeFileEditorView(frame: NSRect(x: 0, y: 0, width: 1100, height: 900))
        window.contentView = editor
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        editor.setFont(EditorFontProvider.editorFont(size: 16.9))
        editor.setContent(text, document: nil as AnyObject?)
        editor.layoutSubtreeIfNeeded()
        let deadline = Date().addingTimeInterval(20)
        while editor.scrollGeometry?.documentHeight == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        RunLoop.main.run(until: Date().addingTimeInterval(1))
        guard let geometry = editor.scrollGeometry, let model = geometry.model else {
            print("DIAG rows no model"); return
        }
        guard let view = editor.editorView else { return }
        let lm: NSTextLayoutManager = view.textKit2LayoutManager
        guard let content = lm.textContentManager, let font = view.font else { return }
        let advance = ("0" as NSString).size(withAttributes: [.font: font]).width
        let style = view.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        let containerWidth = view.textContainer?.size.width ?? -1
        let padding = view.textContainer?.lineFragmentPadding ?? -1
        let strategy = style?.lineBreakStrategy.rawValue ?? 999
        let mode = style?.lineBreakMode.rawValue ?? 999
        let setup1 = "columns=\(model.columns) container=\(containerWidth) padding=\(padding) frameW=\(view.frame.width)"
        let setup2 = "advance=\(advance) font=\(font.fontName) \(font.pointSize) rowHeight=\(geometry.rowHeight)"
        let setup3 = "strategy=\(strategy) mode=\(mode) modelRows=\(model.totalRows) height=\(geometry.documentHeight ?? -1)"
        print("DIAG rows setup \(setup1) \(setup2) \(setup3)")
        var checked = 0, mismatched = 0, extraRows = 0, printed = 0
        var heights: [CGFloat: Int] = [:]
        for fraction in [0.0, 0.3, 0.6, 0.9] as [CGFloat] {
            _ = geometry.scroll(toFraction: fraction)
            RunLoop.main.run(until: Date().addingTimeInterval(0.4))
            guard let viewport = lm.textViewportLayoutController.viewportRange else { continue }
            lm.enumerateTextLayoutFragments(from: viewport.location, options: NSTextLayoutFragment.EnumerationOptions.ensuresLayout) { (fragment: NSTextLayoutFragment) -> Bool in
                let start = content.offset(from: content.documentRange.location, to: fragment.rangeInElement.location)
                let length = content.offset(from: fragment.rangeInElement.location, to: fragment.rangeInElement.endLocation)
                var low = 0, high = model.lineStarts.count - 1
                while low < high { let mid = (low + high + 1) / 2; if model.lineStarts[mid] <= start { low = mid } else { high = mid - 1 } }
                let modelRows = model.rowPrefix[low + 1] - model.rowPrefix[low]
                let lines = fragment.textLineFragments.filter { $0.characterRange.length > 0 || length <= 1 }
                checked += 1
                for line in fragment.textLineFragments { heights[(line.typographicBounds.height * 100).rounded() / 100, default: 0] += 1 }
                if lines.count != modelRows {
                    mismatched += 1
                    extraRows += lines.count - modelRows
                    if printed < 6 {
                        printed += 1
                        let lens = fragment.textLineFragments.map { $0.characterRange.length }
                        print("DIAG rows mismatch at \(start) len=\(length) model=\(modelRows) actual=\(lines.count) lineLens=\(lens)")
                    }
                }
                return fragment.rangeInElement.endLocation.compare(viewport.endLocation) == .orderedAscending
            }
        }
        print("DIAG rows checked=\(checked) mismatched=\(mismatched) extraRows=\(extraRows) lineHeights=\(heights)")
    }
}
