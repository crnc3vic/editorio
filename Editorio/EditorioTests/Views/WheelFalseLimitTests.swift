//
//  WheelFalseLimitTests.swift
//  EditorioTests
//
//  Regression tests for the "wheel stops at a false top / bottom" bug.
//
//  Symptom: mouse-wheel scrolling in the source editor stops partway
//  through a document, as if it hit the top or the bottom. A drag of
//  the scroller knob moves past that point (the drag posts
//  `willStartLiveScroll`, which resets the wheel animator).
//
//  Root cause: `WheelInertiaAnimator` kept its own absolute scroll
//  position (`currentY` / `targetY`) and clamped the target against
//  it, but every scroll path that is not the wheel (caret reveal,
//  Find, split-view sync, a kernel clamp) moved the real clip-view
//  origin without telling the animator. The animator position then
//  drifted from the real one by a fixed offset, and its clamp to
//  [0, maxY] stopped the real view that offset early.
//
//  The tests send real wheel events through the editor's wheel
//  adapter (`PlainTextPasteTextView.scrollWheel(with:)`) and check
//  what the user sees: the first / last character of the document
//  must be visible after enough wheel notches.
//

import XCTest
import Cocoa
@testable import Editorio

@MainActor
final class WheelFalseLimitTests: XCTestCase {

    private var sut: SourceViewController!
    private var hostWindow: NSWindow!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        sut.view.frame = NSRect(x: 0, y: 0, width: 1200, height: 800)
        hostWindow = NSWindow(
            contentRect: sut.view.frame,
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        hostWindow.contentView = sut.view
        _ = sut.view
        sut.view.layoutSubtreeIfNeeded()
    }

    override func tearDown() {
        hostWindow = nil
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    private var textView: PlainTextPasteTextView {
        sut.textView as! PlainTextPasteTextView
    }

    private var originY: CGFloat { sut.scrollView.contentView.bounds.origin.y }

    private var documentLength: Int { (sut.textView.string as NSString).length }

    /// Character range drawn in the visible rect, from the same
    /// layout-manager query the text view uses to draw.
    private var visibleCharacterRange: NSRange {
        let tv = sut.textView!
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return NSRange() }
        var rect = tv.visibleRect
        rect.origin.y -= tv.textContainerInset.height
        let glyphs = lm.glyphRange(forBoundingRect: rect, in: tc)
        return lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }

    /// Loads a document through the production small-file path
    /// (`displayContent`). Every 10th line wraps several times, so
    /// lazy layout and the line-count height estimate disagree.
    private func loadDocument(lineCount: Int = 1_500) {
        let words = ["lorem", "ipsum", "dolor", "sit", "amet", "elit", "sed", "tempor"]
        let lines = (1...lineCount).map { i -> String in
            let n = i % 10 == 0 ? 40 : 4
            return "L\(i) " + (0..<n).map { words[($0 + i) % words.count] }.joined(separator: " ")
        }
        let text = lines.joined(separator: "\n")
        precondition((text as NSString).length < SourceViewController.largeFileHighlightThreshold)
        sut.displayContent(text)
        sut.view.layoutSubtreeIfNeeded()
        hostWindow.displayIfNeeded()
    }

    private func wheelEvent(lines: Int32) -> NSEvent {
        let cg = CGEvent(scrollWheelEvent2Source: nil, units: .line,
                         wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)!
        // A nil event source copies the live keyboard state; a held Cmd key
        // would route the event to the zoom branch. Set the flags explicitly.
        cg.flags = []
        return NSEvent(cgEvent: cg)!
    }

    private func settleAnimator() {
        let animator = sut.scrollView.wheelAnimator
        var frames = 0
        while animator.isAnimating && frames < 600 {
            animator.testTick(frameDuration: 1.0 / 60.0)
            frames += 1
        }
    }

    /// Sends `notches` discrete wheel notches. After each notch the
    /// animator runs until it settles, the same as the display link
    /// does in the app. `direction` -1 = towards the end.
    private func wheel(notches: Int, direction: Int32) {
        for _ in 0..<notches {
            textView.scrollWheel(with: wheelEvent(lines: direction))
            settleAnimator()
            hostWindow.displayIfNeeded()
        }
    }

    /// Wheel notches enough to cross the whole document twice.
    private var notchesForWholeDocument: Int {
        let lineHeight = NSLayoutManager().defaultLineHeight(for: sut.textView.font!)
        let perNotch = lineHeight * textView.linesPerWheelNotch
        return Int(sut.textView.frame.height * 2 / perNotch) + 50
    }

    private func assertTopVisible(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(originY, 0, accuracy: 0.5,
                       "\(message): false top at y=\(originY)", file: file, line: line)
        XCTAssertEqual(visibleCharacterRange.location, 0,
                       "\(message): first character not visible", file: file, line: line)
    }

    private func assertEndVisible(_ message: String, file: StaticString = #filePath, line: UInt = #line) {
        let visible = visibleCharacterRange
        XCTAssertEqual(NSMaxRange(visible), documentLength,
                       "\(message): false bottom at y=\(originY), last visible char \(NSMaxRange(visible)) of \(documentLength)",
                       file: file, line: line)
    }

    // MARK: - Tests

    /// Baseline: wheel from the top to the end and back, with no other
    /// scroll in between.
    func test_wheel_reachesEndAndTop_withoutOtherScrolls() {
        loadDocument()
        wheel(notches: notchesForWholeDocument, direction: -1)
        assertEndVisible("Wheel down")
        wheel(notches: notchesForWholeDocument, direction: 1)
        assertTopVisible("Wheel up")
    }

    /// Caret reveal (typing, click, Find next) moves the view without
    /// the wheel. The wheel must then still reach the true top.
    func test_wheel_reachesTop_afterCaretRevealAtEnd() {
        loadDocument()
        wheel(notches: 5, direction: -1)
        XCTAssertGreaterThan(originY, 0)

        sut.textView.scrollRangeToVisible(NSRange(location: documentLength, length: 0))
        hostWindow.displayIfNeeded()
        XCTAssertGreaterThan(originY, 5_000, "Precondition: caret reveal moved the view to the end")

        wheel(notches: notchesForWholeDocument, direction: 1)
        assertTopVisible("Wheel up after caret reveal")
    }

    /// The view jumps to the top without the wheel (caret reveal,
    /// split-view sync). The wheel must then still reach the end.
    func test_wheel_reachesEnd_afterCaretRevealAtTop() {
        loadDocument()
        wheel(notches: notchesForWholeDocument / 4, direction: -1)
        XCTAssertGreaterThan(originY, 1_000)

        sut.textView.scrollRangeToVisible(NSRange(location: 0, length: 0))
        hostWindow.displayIfNeeded()
        XCTAssertEqual(originY, 0, accuracy: 0.5, "Precondition: view moved to the top")

        wheel(notches: notchesForWholeDocument, direction: -1)
        assertEndVisible("Wheel down after caret reveal")
    }

    /// The document height drops while a wheel ease is in flight
    /// (lazy layout corrects its estimate), so the kernel clamp cuts
    /// the move short. The animator must not count the part that
    /// was cut.
    func test_wheel_reachesEnd_afterKernelClampDuringEase() {
        loadDocument()
        let sv = sut.scrollView!
        let tv = sut.textView!
        let fullHeight = tv.frame.height
        let maxY = fullHeight - sv.contentView.bounds.height
        sv.scrollByAbsolute(toY: maxY - 2_000, source: .programmatic)

        // Queue a long ease to the bottom.
        for _ in 0..<60 { textView.scrollWheel(with: wheelEvent(lines: -1)) }
        // Height drops by 1 500 pt mid-ease; the kernel clamps.
        var f = tv.frame
        f.size.height = fullHeight - 1_500
        tv.frame = f
        settleAnimator()
        XCTAssertEqual(originY, maxY - 1_500, accuracy: 0.5, "Precondition: kernel clamped the ease")
        // Height comes back.
        f.size.height = fullHeight
        tv.frame = f
        hostWindow.displayIfNeeded()

        wheel(notches: notchesForWholeDocument, direction: -1)
        XCTAssertEqual(originY, maxY, accuracy: 0.5,
                       "Wheel down after kernel clamp: false bottom at y=\(originY), end is \(maxY)")
        assertEndVisible("Wheel down after kernel clamp")
    }
}
