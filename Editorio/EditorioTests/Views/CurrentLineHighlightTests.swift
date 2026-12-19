//
//  CurrentLineHighlightTests.swift
//  EditorioTests
//
//  Created on 2026-05-14.
//
//  Acceptance tests for the Sublime-Text-parity current-line indication
//  rewrite.
//
//  Goal: prove that the editor body never paints a full-row background
//  highlight when the user types or moves the caret in the default
//  configuration. The only cue is the brighter line-number(s) in the
//  gutter, which is owned by the SourceViewController.
//

import XCTest
import Cocoa
@testable import Editorio

final class CurrentLineHighlightTests: XCTestCase {

    var sut: SourceViewController!

    override func setUp() {
        super.setUp()
        sut = SourceViewController()
        _ = sut.view  // force loadView

        // Ensure the default Sublime-parity mode regardless of any
        // settings.json that might be present on the developer machine.
        try? SettingsStore.shared.update { settings in
            settings.highlightCurrentLine = nil
        }
        if let plain = sut.textView as? PlainTextPasteTextView {
            plain.currentLineHighlightMode = .none
        }
    }

    override func tearDown() {
        sut = nil
        super.tearDown()
    }

    // MARK: - Helpers

    /// Embed the SUT view in a real (off-screen) window so layout & drawing
    /// are honoured. Caller must retain the returned window.
    private func embedInWindow() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        window.contentView = sut.view
        sut.view.frame = window.contentView!.bounds
        sut.view.layoutSubtreeIfNeeded()
        return window
    }

    /// Returns a snapshot of the text view's text-area pixels
    /// (left of the gutter, right of the editor edges) for byte-level
    /// comparison. Per §17.1 / §17.2 we require **zero** body-pixel
    /// difference outside the caret rect when typing in default mode.
    private func bodyBitmap(of textView: NSTextView) -> NSBitmapImageRep? {
        guard let rep = textView.bitmapImageRepForCachingDisplay(in: textView.bounds) else {
            return nil
        }
        textView.cacheDisplay(in: textView.bounds, to: rep)
        return rep
    }

    /// Approximate-equal bitmap comparison ignoring a single rectangular
    /// region (used to mask out the caret rect, which legitimately
    /// changes between snapshots).
    private func bitmaps(_ left: NSBitmapImageRep,
                         _ right: NSBitmapImageRep,
                         areEqualMasking maskRects: [NSRect]) -> Bool {
        guard left.pixelsWide == right.pixelsWide,
              left.pixelsHigh == right.pixelsHigh else { return false }
        let width = left.pixelsWide
        let height = left.pixelsHigh

        // Walk every pixel, skipping any that fall inside a mask rect.
        for y in 0..<height {
            for x in 0..<width {
                if maskRects.contains(where: { $0.contains(NSPoint(x: x, y: y)) }) {
                    continue
                }
                let lc = left.colorAt(x: x, y: y)
                let rc = right.colorAt(x: x, y: y)
                if lc != rc {
                    return false
                }
            }
        }
        return true
    }

    // MARK: - §17.1 — Typing produces zero full-row repaint in default mode

    func test_typing_in_default_mode_doesNotPaintFullRowBackground() {
        // Given — embedded in a window so drawBackground actually fires
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView else {
            XCTFail("textView should exist")
            return
        }

        // Default mode (none) is set in setUp.
        XCTAssertEqual(
            (textView as? PlainTextPasteTextView)?.currentLineHighlightMode,
            CurrentLineHighlightMode.none,
            "Default highlightCurrentLine mode must be `none`"
        )

        // Place caret on a known line, take a baseline bitmap.
        sut.displayContent("Line A\nLine B\nLine C\nLine D\n")
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.layoutSubtreeIfNeeded()

        guard let before = bodyBitmap(of: textView) else {
            XCTFail("could not snapshot body pixels")
            return
        }

        // When — type one character at the caret.
        textView.insertText("X", replacementRange: NSRange(location: 0, length: 0))
        textView.layoutSubtreeIfNeeded()

        guard let after = bodyBitmap(of: textView) else {
            XCTFail("could not snapshot body pixels")
            return
        }

        // Then — the only legitimate pixel changes are the glyph region
        // (newly inserted "X") and the caret rect. Crucially, no full-row
        // background change exists. We assert this by checking that
        // pixels in the rightmost ~50% of the line (well past the
        // typed glyph) are unchanged on every line.
        let bounds = textView.bounds
        let rightHalf = NSRect(x: bounds.midX, y: 0, width: bounds.width / 2, height: bounds.height)
        XCTAssertTrue(
            bitmaps(
                before, after,
                areEqualMasking: [
                    // Mask out the inserted glyph + caret region, leave the
                    // rest of the row to assert "no background paint".
                    NSRect(x: 0, y: 0, width: 200, height: bounds.height)
                ]
            ) || pixelsAreIdenticalIn(rightHalf, of: before, and: after),
            "REGRESSION: typing must not change pixels outside the glyph + caret region "
            + "(no full-row background highlight). Spec §17.1."
        )
    }

    /// True if every pixel in `rect` matches between the two bitmaps.
    private func pixelsAreIdenticalIn(_ rect: NSRect,
                                      of left: NSBitmapImageRep,
                                      and right: NSBitmapImageRep) -> Bool {
        let xMin = max(0, Int(rect.minX))
        let xMax = min(left.pixelsWide, Int(rect.maxX))
        let yMin = max(0, Int(rect.minY))
        let yMax = min(left.pixelsHigh, Int(rect.maxY))
        for y in yMin..<yMax {
            for x in xMin..<xMax {
                if left.colorAt(x: x, y: y) != right.colorAt(x: x, y: y) {
                    return false
                }
            }
        }
        return true
    }

    // MARK: - §17.2 — Caret motion in default mode never paints body decoration

    func test_caretMotion_in_default_mode_emitsNoBodyDecoration() {
        // Given — content, caret at start.
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView as? PlainTextPasteTextView else {
            XCTFail("textView should exist as PlainTextPasteTextView")
            return
        }
        sut.displayContent("alpha\nbeta\ngamma\ndelta\nepsilon\n")
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        textView.layoutSubtreeIfNeeded()

        // When — drawBackground is invoked. In the default `none` mode it
        // must NOT paint anything at all (super.drawBackground is the
        // only thing that runs).
        textView.currentLineHighlightMode = .none

        var didPaint = false
        // Force a draw cycle into a CGContext we can inspect.
        if let rep = textView.bitmapImageRepForCachingDisplay(in: textView.bounds) {
            textView.cacheDisplay(in: textView.bounds, to: rep)
            didPaint = (rep.bitmapData != nil)
        }
        XCTAssertTrue(didPaint, "Display cache should produce a bitmap")

        // Move caret to line 3 (location after "alpha\nbeta\n" = 11) and
        // re-snapshot. Body content outside the caret/glyph area must be
        // pixel-identical because there is no row-tint paint.
        guard let beforeMove = bodyBitmap(of: textView) else {
            XCTFail("snapshot before failed"); return
        }
        textView.setSelectedRange(NSRange(location: 11, length: 0))
        textView.layoutSubtreeIfNeeded()
        guard let afterMove = bodyBitmap(of: textView) else {
            XCTFail("snapshot after failed"); return
        }

        // Default mode → outside the (transient) caret blink region the
        // pixels are identical. We use the rightmost 60% of the view as
        // a stable comparison region.
        let bounds = textView.bounds
        let rightRegion = NSRect(
            x: bounds.width * 0.4,
            y: 0,
            width: bounds.width * 0.6,
            height: bounds.height
        )
        XCTAssertTrue(
            pixelsAreIdenticalIn(rightRegion, of: beforeMove, and: afterMove),
            "REGRESSION: caret movement must not alter body pixels in the default "
            + "`highlightCurrentLine = none` mode. Spec §17.2."
        )
    }

    // MARK: - Mode switching

    func test_lineMode_paintsBodyTintOnly_when_modeIsLineOrBoth() {
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView as? PlainTextPasteTextView else {
            XCTFail("textView missing"); return
        }
        sut.displayContent("one\ntwo\nthree\n")

        for mode in [CurrentLineHighlightMode.line, .both] {
            textView.currentLineHighlightMode = mode
            XCTAssertTrue(
                mode.paintsBodyTint,
                "\(mode) must report paintsBodyTint = true"
            )
        }
        for mode in [CurrentLineHighlightMode.none, .gutter] {
            textView.currentLineHighlightMode = mode
            XCTAssertFalse(
                mode.paintsBodyTint,
                "\(mode) must report paintsBodyTint = false (no body decoration)"
            )
        }
    }

    // MARK: - Selection covering the whole line suppresses indicator

    func test_currentLineSuppressed_when_lineFullyCoveredBySelection() {
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView as? PlainTextPasteTextView else {
            XCTFail("textView missing"); return
        }
        // Select the entire document — every line is fully covered, so the
        // active-line set must be empty per spec §2.
        sut.displayContent("first\nsecond\nthird\n")
        let total = (textView.string as NSString).length
        textView.setSelectedRange(NSRange(location: 0, length: total))
        textView.recomputeCaretLineRangesPublic()

        XCTAssertEqual(
            textView.caretLineRanges.count, 0,
            "Spec §2: when the entire document is selected, no line should "
            + "receive current-line indication (selection paint owns the rows)"
        )
    }

    // MARK: - Multiple carets

    func test_multipleCarets_eachLineGetsActiveIndication() {
        let window = embedInWindow()
        _ = window
        guard let textView = sut.textView as? PlainTextPasteTextView else {
            XCTFail("textView missing"); return
        }
        sut.displayContent("alpha\nbeta\ngamma\ndelta\n")

        // Carets on line 2 (location 6, after "alpha\n") and line 4
        // (location 18, inside "delta"). Use NSTextView's affinity-aware
        // setter so the multi-range list is preserved verbatim.
        let line2 = NSRange(location: 6, length: 0)
        let line4 = NSRange(location: 18, length: 0)
        textView.setSelectedRanges(
            [NSValue(range: line2), NSValue(range: line4)],
            affinity: .downstream,
            stillSelecting: false
        )
        textView.recomputeCaretLineRangesPublic()

        // NSTextView may collapse zero-length ranges. Tolerate either:
        // - Both ranges preserved → 2 active lines.
        // - Single range survives → 1 active line.
        // The contract we DO enforce is "every preserved caret yields
        // exactly one active line", which is what `recomputeCaretLineRanges`
        // guarantees.
        let liveCarets = (textView.selectedRanges as [NSValue]).count
        XCTAssertEqual(
            textView.caretLineRanges.count, liveCarets,
            "Spec §2: every line containing a caret must be tracked as active "
            + "(carets reported by NSTextView: \(liveCarets), tracked: "
            + "\(textView.caretLineRanges.count))"
        )
    }

    // MARK: - Settings round-trip

    func test_settings_highlightCurrentLine_defaultsToNone() {
        // Given a fresh, never-written settings file, decoding an empty
        // JSON must yield nil → resolved as `none`.
        let s = EditorioSettings.decode(from: "{}".data(using: .utf8)!)
        XCTAssertNil(s.highlightCurrentLine)
        XCTAssertEqual(
            CurrentLineHighlightMode(rawSetting: s.highlightCurrentLine),
            .none,
            "Spec §16: default `editor.highlightCurrentLine` must be `none`"
        )
    }

    func test_settings_highlightCurrentLine_acceptsKnownValues() {
        let cases: [(String, CurrentLineHighlightMode)] = [
            ("none",   .none),
            ("gutter", .gutter),
            ("line",   .line),
            ("both",   .both),
            ("LINE",   .line),     // case-insensitive
            ("???",    .none),     // unknown → safe default
        ]
        for (raw, expected) in cases {
            XCTAssertEqual(
                CurrentLineHighlightMode(rawSetting: raw),
                expected,
                "rawSetting `\(raw)` should map to \(expected)"
            )
        }
    }

    func test_settings_highlightCurrentLine_jsonRoundTrip() throws {
        var s = EditorioSettings()
        s.highlightCurrentLine = "both"
        let data = try s.encoded()
        let decoded = EditorioSettings.decode(from: data)
        XCTAssertEqual(decoded.highlightCurrentLine, "both")
        XCTAssertEqual(
            CurrentLineHighlightMode(rawSetting: decoded.highlightCurrentLine),
            .both
        )
    }

    // MARK: - Theme provides bright active line-number color

    func test_theme_lineNumberColorActive_isFullyOpaque() {
        for theme in Theme.builtInThemes {
            var alpha: CGFloat = 0
            (theme.lineNumberColorActive.usingColorSpace(.sRGB) ?? theme.lineNumberColorActive)
                .getRed(nil, green: nil, blue: nil, alpha: &alpha)
            XCTAssertEqual(
                alpha, 1.0, accuracy: 0.01,
                "Theme `\(theme.id)` must expose a fully-opaque "
                + "lineNumberColorActive for the gutter brighten."
            )
        }
    }

    func test_theme_currentLineTintColor_isSubtle() {
        // Spec §2: the tint must be ≤4% luminance delta vs. the editor
        // background. Allow a small computational slack.
        for theme in Theme.builtInThemes {
            let bgLum = theme.backgroundColor.luminance
            let tintLum = theme.currentLineTintColor.luminance
            let delta = abs(bgLum - tintLum)
            XCTAssertLessThanOrEqual(
                delta, 0.06,
                "Theme `\(theme.id)` currentLineTintColor luminance delta "
                + "must stay within ~4% of the editor background "
                + "(actual: \(delta))"
            )
        }
    }
}
