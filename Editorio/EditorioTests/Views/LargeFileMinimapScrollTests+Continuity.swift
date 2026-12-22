//
//  LargeFileMinimapScrollTests+Continuity.swift
//  EditorioTests
//
//  A fast wheel through a large file: the reader sees each next part of the
//  text, reaches both ends and never looks at an empty page.
//

import AppKit
import XCTest
@testable import Editorio

@MainActor
extension LargeFileMinimapScrollTests {
    /// The biggest step away from the wheel's direction and along it, in model points, over the
    /// states a layout pass has drawn (a clip without a pass is never on the screen).
    private func wheelSteps(_ editor: LargeFileEditorView, up: Bool, by delta: Int32) -> (back: CGFloat, ahead: CGFloat) {
        let geometry = editor.scrollGeometry!
        var passes = 0, ticks = 0
        var last: CGFloat?, back: CGFloat = 0, ahead: CGFloat = 0
        StableScrollGeometry.trace = { if $0.hasPrefix("layout") { passes += 1 } }
        defer { StableScrollGeometry.trace = nil }
        wheel(editor, up: up, by: delta) {
            ticks += 1
            let top = self.topChar(editor)
            guard passes > 0, top >= 0, let y = geometry.y(forOffset: top) else { return }
            if let last {
                let step = up ? last - y : y - last
                back = max(back, -step)
                ahead = max(ahead, step / CGFloat(ticks))
            }
            (last, passes, ticks) = (y, 0, 0)
        }
        return (back, ahead)
    }

    /// T14: TextKit estimates text again while the wheel turns. The reader still sees the next part,
    /// never one from many screens before or after, and gets to both ends.
    func test_T14_fastWheel_keepsTheReadersPlace() {
        for delta: Int32 in [300, 1200, 4000, 1200, 4000] {
            let (window, editor, _) = makeWindowedEditor(sections: 600)
            defer { window.orderOut(nil) }
            for up in [false, true] {
                let steps = wheelSteps(editor, up: up, by: delta)
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                let way = "wheel \(up ? "up" : "down") by \(delta)"
                XCTAssertLessThan(steps.back, 1_500 + CGFloat(delta) / 2, "\(way): the text jumped back")
                XCTAssertLessThan(steps.ahead, 3_000 + 1.5 * CGFloat(delta), "\(way): text was skipped")
                if up {
                    XCTAssertEqual(topChar(editor), 0, "\(way): the first line must show")
                } else {
                    XCTAssertTrue(showsDocumentEnd(editor), "\(way): the last line must show")
                }
            }
        }
    }

    /// T15: a clip below the last line shows no text and TextKit then stops its layout passes. The
    /// text comes back without help from the reader.
    func test_T15_emptyPageBelowTheEnd_showsTextAgain() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        XCTAssertTrue(editor.scrollGeometry!.scroll(toOffset: 100_000))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let before = topChar(editor)
        let clip = editor.editorScrollView.contentView
        editor.scrollGeometry!.ensureRoom(for: editor.editorView.frame.height * 3)
        clip.scroll(to: NSPoint(x: 0, y: editor.editorView.frame.height - clip.bounds.height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(CGFloat(topChar(editor)), CGFloat(before), accuracy: 2_000, "the page must show text")
    }

    /// T16: a very high row (a picture) counts as one row in the model. The wheel goes over it
    /// without a jump past the text behind it.
    func test_T16_wheelOverAVeryHighRow_skipsNoText() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let storage = editor.editorView.textStorage!
        let row = (storage.string as NSString).lineRange(for: NSRange(location: 20_000, length: 0))
        let high = NSMutableParagraphStyle()
        high.minimumLineHeight = 6_000
        storage.addAttribute(.paragraphStyle, value: high, range: row)
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        for up in [false, true] {
            let steps = wheelSteps(editor, up: up, by: 300)
            XCTAssertLessThan(steps.back, 1_500, "up \(up)")
            XCTAssertLessThan(steps.ahead, 2_000, "up \(up)")
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        XCTAssertEqual(topChar(editor), 0)
    }

    /// T17: a drag of the scroll knob reports itself as live scroll too. The reader stays where the
    /// knob put them.
    func test_T17_knobDrag_isNotPulledBack() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        for target in [60_000, 120_000, 125_000, 200_000, 195_000] {
            XCTAssertTrue(editor.scrollGeometry!.scroll(toOffset: target))
            NotificationCenter.default.post(name: NSScrollView.didLiveScrollNotification, object: editor.editorScrollView)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            XCTAssertEqual(CGFloat(topChar(editor)), CGFloat(target), accuracy: 2_000)
        }
    }
}
