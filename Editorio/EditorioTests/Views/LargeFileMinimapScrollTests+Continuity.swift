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
    /// states a layout pass has drawn (a clip without a pass is never on the screen). A pass can still show
    /// the text from before a wheel step, and a later one brings the rest: `ahead` leaves out what the text
    /// still owed the wheel, one step at most, as in `keptPlace`.
    private func wheelSteps(_ editor: LargeFileEditorView, up: Bool, by delta: Int32) -> (back: CGFloat, ahead: CGFloat) {
        let geometry = editor.scrollGeometry!
        var passes = 0, ticks = 0
        var last: CGFloat?, back: CGFloat = 0, ahead: CGFloat = 0, owed: CGFloat = 0
        StableScrollGeometry.trace = { if $0.hasPrefix("layout") { passes += 1 } }
        defer { StableScrollGeometry.trace = nil }
        wheel(editor, up: up, by: delta) {
            ticks += 1
            let top = self.topChar(editor)
            guard passes > 0, top >= 0, let y = geometry.y(forOffset: top) else { return }
            if let last {
                let step = up ? last - y : y - last
                back = max(back, -step)
                ahead = max(ahead, (step - owed) / CGFloat(ticks))
                owed = max(0, min(owed + CGFloat(delta) * CGFloat(ticks) - step, CGFloat(delta)))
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

    /// T15: a jump below the last line shows no text and TextKit then stops its layout passes. The
    /// end of the document comes back without help from the reader.
    func test_T15_emptyPageBelowTheEnd_showsTextAgain() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        XCTAssertTrue(editor.scrollGeometry!.scroll(toOffset: 100_000))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let clip = editor.editorScrollView.contentView
        editor.scrollGeometry!.ensureRoom(for: editor.editorView.frame.height * 3)
        clip.scroll(to: NSPoint(x: 0, y: editor.editorView.frame.height - clip.bounds.height))
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertTrue(showsDocumentEnd(editor), "the page must show the end of the text")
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
        for delta: Int32 in [300, 4000] {
            for up in [false, true] {
                let steps = wheelSteps(editor, up: up, by: delta)
                XCTAssertLessThan(steps.back, 1_500, "up \(up) by \(delta)")
                XCTAssertLessThan(steps.ahead, 3_000 + 1.5 * CGFloat(delta), "up \(up) by \(delta)")
            }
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

    /// A place deep in one very long line, as the character at the clip top.
    private func charAtTop(_ editor: LargeFileEditorView) -> Int {
        let view: EditorTextView = editor.editorView
        return view.characterIndexForInsertion(at: NSPoint(x: 40, y: editor.editorScrollView.contentView.bounds.minY + 4))
    }

    /// T18: an edit deep in a very long line gives a new model. The reader stays in the line.
    func test_T18_editDeepInALongLine_doesNotMoveTheReader() {
        let long = String(repeating: "\"key\": 12345, ", count: 8_000)
        let (window, editor, _) = makeWindowedEditor(sections: 0, text: "first\n\(long)\nlast\n\(long)\n")
        defer { window.orderOut(nil) }
        for _ in 0..<8 { sendWheel(editor, by: -700) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let before = charAtTop(editor)
        XCTAssertGreaterThan(before, 10_000, "the reader must be deep in the line")
        editor.editorView.setSelectedRange(NSRange(location: before + 500, length: 0))
        editor.editorView.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        XCTAssertEqual(CGFloat(charAtTop(editor)), CGFloat(before), accuracy: 400)
    }

    /// T19: one huge line without a newline at its end. A fast wheel reads all of it.
    func test_T19_fastWheel_readsOneHugeLineToItsEnd() {
        let line = String(repeating: "\"key\": 12345, ", count: 20_000)
        let (window, editor, length) = makeWindowedEditor(sections: 0, text: line)
        defer { window.orderOut(nil) }
        var last = 0, back = 0
        wheel(editor, up: false, by: 4000) {
            let top = self.charAtTop(editor)
            (back, last) = (max(back, last - top), top)
        }
        XCTAssertGreaterThan(last, length - 10_000, "the end of the line must show")
        XCTAssertLessThan(back, 5_000, "the text jumped back")
    }

    /// T20: text that comes into an empty editor shows from its first line.
    func test_T20_textIntoAnEmptyEditor_opensAtTheTop() {
        let (window, editor, _) = makeWindowedEditor(sections: 0, text: "")
        defer { window.orderOut(nil) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        editor.setContent(String(repeating: "A line of text\n", count: 20_000), document: nil as AnyObject?)
        RunLoop.main.run(until: Date().addingTimeInterval(0.8))
        XCTAssertEqual(topChar(editor), 0)
        XCTAssertEqual(editor.editorScrollView.contentView.bounds.minY, 0, accuracy: 0.5)
    }

    /// T21: a fast wheel up can bring the clip to the top while TextKit still has later text there.
    /// The first line must show at once, and the reader is not thrown back from it.
    func test_T21_fastWheelUp_showsTheFirstLineAndStaysThere() {
        for (at, height, delta) in [(45_170, 4_847, 3_516), (27_593, 8_193, 5_849), (25_046, 7_142, 1_788)] {
            let (window, editor, _) = makeWindowedEditor(sections: 600)
            defer { window.orderOut(nil) }
            let storage = editor.editorView.textStorage!
            let high = NSMutableParagraphStyle()
            high.minimumLineHeight = CGFloat(height)
            storage.addAttribute(.paragraphStyle, value: high,
                                 range: (storage.string as NSString).lineRange(for: NSRange(location: at, length: 0)))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            for _ in 0..<2 {
                wheel(editor, up: false, by: Int32(delta))
                var passes = 0, wrong = 0, isThere = false
                StableScrollGeometry.trace = { if $0.hasPrefix("layout") { passes += 1 } }
                defer { StableScrollGeometry.trace = nil }
                wheel(editor, up: true, by: Int32(delta), tick: 0.001) {
                    guard passes > 0 else { return }
                    passes = 0
                    let top = self.topChar(editor), isAtTop = editor.editorScrollView.contentView.bounds.minY < 0.5
                    if top > 0, isAtTop || isThere { wrong += 1 }
                    isThere = isThere || (isAtTop && top == 0)
                }
                XCTAssertEqual(wrong, 0, "by \(delta): later text at the top of the document")
                RunLoop.main.run(until: Date().addingTimeInterval(0.3))
                XCTAssertEqual(topChar(editor), 0, "by \(delta): the first line must show")
            }
        }
    }

    /// T22: when the first line does not come, the next pass does not try again (that would never
    /// end). The next turn of the wheel does.
    func test_T22_firstLineThatDoesNotCome_isTriedOncePerWheelStep() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let geometry = editor.scrollGeometry!, clip = editor.editorScrollView.contentView
        XCTAssertTrue(geometry.scroll(toOffset: 60_000))
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        let there = clip.bounds.minY
        let atTop = NSRect(x: 0, y: 0, width: clip.bounds.width, height: clip.bounds.height)  // the text there is a later one
        geometry.forgetPlace()
        geometry.gaveUpAtTop = true
        XCTAssertFalse(geometry.keptPlace(clip: atTop, hasText: true))
        XCTAssertEqual(clip.bounds.minY, there, accuracy: 0.5, "no new try")
        geometry.noteWheel()
        geometry.wheelStep = nil
        XCTAssertTrue(geometry.keptPlace(clip: atTop, hasText: true))
        XCTAssertEqual(topChar(editor), 0)
        XCTAssertEqual(clip.bounds.minY, 0, accuracy: 0.5)
    }

    /// T23: after a wheel step, TextKit can show the text from before it once more and the right text
    /// in the pass after that. The right text stays: the wheel was stuck when it was put back.
    func test_T23_textThatComesOnePassLate_isNotPutBack() {
        let (window, editor, _) = makeWindowedEditor(sections: 600)
        defer { window.orderOut(nil) }
        let geometry = editor.scrollGeometry!, clip = editor.editorScrollView.contentView
        for step: CGFloat in [-4_000, 4_000] {
            XCTAssertTrue(geometry.scroll(toOffset: 100_000))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let before = geometry.modelYAtTop(of: clip.bounds)!
            geometry.readerPlace = (before, clip.bounds.minY - step, 0)
            geometry.wheelStep = step
            XCTAssertFalse(geometry.keptPlace(clip: clip.bounds, hasText: true), "the first pass: still the old text")
            let place = geometry.readerPlace!
            XCTAssertTrue(geometry.scroll(toOffset: geometry.offset(atY: before + step)!))
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            let there = clip.bounds.minY
            geometry.readerPlace = (place.modelY, there, place.owed)
            geometry.wheelStep = nil
            XCTAssertFalse(geometry.keptPlace(clip: clip.bounds, hasText: true), "the second pass, by \(step)")
            XCTAssertEqual(clip.bounds.minY, there, accuracy: 0.5)
        }
    }

    private func sendWheel(_ editor: LargeFileEditorView, by delta: Int32) {
        let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)!
        editor.editorScrollView.scrollWheel(with: NSEvent(cgEvent: event)!)
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
    }

    /// T24: on a slow machine the model of a large file comes seconds after the load, and a jump can be
    /// faster. TextKit put its text at its own estimates, here below the modelled end: the shorter
    /// frame must not take the reader along.
    func test_T24_jumpBeforeTheModel_staysWhenTheModelArrives() throws {
        let long = String(repeating: "word ", count: 420)
        let lines = (0..<2_700).map { "M\($0) " + ($0 < 2_600 ? long : "short") }
        let text = lines.joined(separator: "\n")
        let target = lines[..<2_590].reduce(0) { $0 + ($1 as NSString).length + 1 }
        let (window, editor, _) = makeWindowedEditor(sections: 0, text: text)
        defer { window.orderOut(nil) }
        let geometry = try XCTUnwrap(editor.scrollGeometry)
        let clip = editor.editorScrollView.contentView

        geometry.contentDidReset(text)  // the new model waits for the next turn of the run loop
        SplitAnchorScroll.scroll(editor.editorScrollView, documentView: editor.editorView, toOffset: target)
        editor.layoutSubtreeIfNeeded()
        XCTAssertNil(geometry.documentHeight, "precondition: no model yet")
        XCTAssertNil(geometry.widthAnchor, "precondition: no width change keeps the line")
        XCTAssertEqual(topChar(editor), target, "precondition: the jump")
        let bottom = clip.bounds.maxY

        let deadline = Date().addingTimeInterval(20)
        while geometry.documentHeight == nil, Date() < deadline { RunLoop.main.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertGreaterThan(bottom, try XCTUnwrap(geometry.paddedModelHeight), "precondition: below the modelled end")
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        XCTAssertEqual(topChar(editor), target)
    }

    /// T25: in a wider pane the text is shorter. The frame gets shorter with it under a reader who
    /// scrolled to the end, and leaves no empty pages below the text.
    func test_T25_widerPaneAtTheEnd_leavesNoEmptyPages() throws {
        let text = (0..<3_000).map { "M\($0) " + String(repeating: "word ", count: 50) }.joined(separator: "\n")
        let (window, editor, _) = makeWindowedEditor(sections: 0, text: text)
        defer { window.orderOut(nil) }
        let geometry = try XCTUnwrap(editor.scrollGeometry)
        window.setContentSize(NSSize(width: 500, height: 700))
        let narrow = try XCTUnwrap(geometry.paddedModelHeight)
        waitForModel(geometry) { $0 > narrow * 1.2 }
        wheel(editor, up: false, by: 4_000)
        let clip = editor.editorScrollView.contentView
        XCTAssertEqual(clip.bounds.maxY, editor.editorView.frame.height, accuracy: 1, "precondition: at the end")

        window.setContentSize(NSSize(width: 1_400, height: 700))
        waitForModel(geometry) { $0 < narrow }
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))
        let model = try XCTUnwrap(geometry.paddedModelHeight)
        XCTAssertLessThan(model, narrow, "precondition: the model of the wider pane")
        XCTAssertLessThan(editor.editorView.frame.height, model * 1.25)
    }

    private func waitForModel(_ geometry: StableScrollGeometry, until isNew: (CGFloat) -> Bool) {
        let deadline = Date().addingTimeInterval(20)
        while !(geometry.paddedModelHeight.map(isNew) ?? false), Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
    }
}
