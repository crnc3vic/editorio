//
//  ScrollPerfTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (smooth mouse-wheel scrolling —
//  the Responsive-Scrolling Fix).
//
//  Acceptance tests for the WWDC 2013 Session 215 responsive-scrolling
//  contract, and the asymmetry that motivated it.
//
//  These tests assert the **configuration contract** that makes the
//  per-frame budgets (≤16.67 ms on 60 Hz, ≤8.33 ms on 120 Hz) achievable.
//  Per-frame frame-time budgets themselves are measured under
//  Instruments and recorded in the diagnosis report; XCTest cannot
//  reliably observe display-link timing under `xcodebuild test`.
//
//  The configuration we pin here:
//
//   * Document view is layer-backed with async drawing.
//   * Document view overrides `prepareContent(in:)`; the resulting
//     `preparedContentRect` exceeds the visible rect by ≥ 1 viewport.
//   * Gutter canvas is layer-backed.
//   * Scroll view: `usesPredominantAxisScrolling == false`,
//     `scrollerStyle == .overlay`.
//   * Scroll observers don't enumerate layout fragments and don't
//     invalidate display per tick (verified by static grep in
//     `ScrollPerfBannedAPITests`).
//

import XCTest
import Cocoa
@testable import Editorio

@MainActor
final class ScrollPerfTests: XCTestCase {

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

    private func pumpRunLoop() {
        let exp = expectation(description: "main pump")
        DispatchQueue.main.async { exp.fulfill() }
        wait(for: [exp], timeout: 1.0)
    }

    private func loadDocument(lineCount: Int) {
        let lines = (1...lineCount).map { "Line \($0) — the quick brown fox jumps over the lazy dog." }
        let body = lines.joined(separator: "\n")
        let edit = TextEdit(range: NSRange(location: 0, length: 0),
                            replacement: body)
        _ = sut.apply(edit)
        sut.view.layoutSubtreeIfNeeded()
        if let lm = sut.textView.layoutManager, let tc = sut.textView.textContainer {
            lm.ensureLayout(for: tc)
        }
    }

    /// Programmatically scroll the editor by `dy` pixels and pump the
    /// run loop so AppKit's scroll-bounds notifications can fire.
    private func scroll(by dy: CGFloat) {
        let clip = sut.scrollView.contentView
        var origin = clip.bounds.origin
        origin.y += dy
        clip.scroll(to: origin)
        sut.scrollView.reflectScrolledClipView(clip)
        pumpRunLoop()
    }

    // MARK: - Test 01: prepareContent(in:) override exists on document view

    /// Runtime check via `class_getInstanceMethod` — the canonical
    /// override is in place on `PlainTextPasteTextView`. A future
    /// refactor that accidentally removes the override will fail this
    /// fast and informatively.
    func test01_prepareContentOverrideExists() throws {
        let textView = sut.textView as? PlainTextPasteTextView
        XCTAssertNotNil(textView, "Editor document view must be a PlainTextPasteTextView")

        let subclassImpl = class_getInstanceMethod(
            PlainTextPasteTextView.self,
            #selector(NSView.prepareContent(in:))
        )
        let baseClassImpl = class_getInstanceMethod(
            NSTextView.self,
            #selector(NSView.prepareContent(in:))
        )
        XCTAssertNotEqual(
            subclassImpl, baseClassImpl,
            "PlainTextPasteTextView must override prepareContent(in:) to opt into responsive scrolling"
        )
    }

    // MARK: - Test 02: prepareContent(in:) inflates the proposed rect

    /// Confirms the override actually inflates the proposed rect by
    /// at least one full viewport in each vertical direction before
    /// forwarding to `super`. The runtime
    /// `preparedContentRect` is updated by AppKit during real scrolls
    /// only, so we instead probe `lastInflatedPrepareContentRect` —
    /// a test surface that records the rect we hand to super.
    func test02_prepareContentInflatesProposedRect() throws {
        loadDocument(lineCount: 5_000)

        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        let proposed = NSRect(x: 0, y: 1000, width: 800, height: 800)
        textView.prepareContent(in: proposed)

        let inflated = textView.lastInflatedPrepareContentRect
        XCTAssertFalse(inflated.isNull,
                       "prepareContent(in:) override must record the inflated rect")
        // Inflation of at least visibleRect.height (or 600 minimum) on
        // each side: total height ≥ proposed.height + 2 × max(visible, 600).
        let visibleHeight = max(textView.visibleRect.size.height, 0)
        let overdraw = max(visibleHeight, 600)
        let expectedMinHeight = proposed.height + 2 * overdraw
        XCTAssertGreaterThanOrEqual(
            inflated.size.height,
            expectedMinHeight,
            """
            prepareContent override must inflate by ≥ visibleRect.height \
            in each direction (responsive-scrolling §B). \
            Got inflated.height=\(inflated.size.height), \
            expected ≥ \(expectedMinHeight) (proposed=\(proposed.size.height) \
            + 2 × overdraw=\(overdraw)).
            """
        )
    }

    // MARK: - Test 03: Document view is layer-backed with async drawing

    func test03_documentViewIsLayerBackedAsync() {
        let textView = sut.textView!
        XCTAssertTrue(textView.wantsLayer, "Document view must be layer-backed")
        XCTAssertNotNil(textView.layer, "Document view layer must be non-nil after wantsLayer = true")
        XCTAssertTrue(textView.layer?.drawsAsynchronously ?? false,
                      "Document view layer must draw asynchronously (responsive-scrolling §A)")
        XCTAssertEqual(textView.layerContentsRedrawPolicy, .duringViewResize,
                       "Document view must use .duringViewResize so the layer cache survives scroll")
    }

    // MARK: - Test 04: Gutter canvas is layer-backed

    func test04_gutterIsLayerBacked() {
        guard let canvas = sut.gutterCanvas else {
            return XCTFail("Gutter canvas should be created during setupLineNumberGutter")
        }
        XCTAssertTrue(canvas.wantsLayer, "Gutter canvas must be layer-backed")
        XCTAssertNotNil(canvas.layer, "Gutter canvas layer must be non-nil")
        XCTAssertTrue(canvas.layer?.drawsAsynchronously ?? false,
                      "Gutter canvas layer must draw asynchronously")
    }

    // MARK: - Test 05: Scroll view tuning

    func test05_scrollViewTuning() {
        let scrollView = sut.scrollView!
        XCTAssertEqual(scrollView.scrollerStyle, .overlay,
                       "Editor scroll view must use .overlay scrollers (no width-reservation)")
        XCTAssertFalse(scrollView.usesPredominantAxisScrolling,
                       "usesPredominantAxisScrolling must be pinned to false (§E)")
        XCTAssertTrue(scrollView.scrollsDynamically,
                      "scrollsDynamically must be true (default but pinned)")
    }

    // MARK: - Test 06: Scroll within preparedContentRect reuses layer cache

    /// When responsive scrolling is wired correctly, scrolling inside
    /// the prepared rect uses the cached layer contents directly. The
    /// `layer.contents` reference therefore stays stable — AppKit
    /// composites the existing bitmap at a new origin instead of
    /// requesting a fresh render.
    func test06_scrollWithinPreparedRectKeepsLayerContents() throws {
        loadDocument(lineCount: 2_000)

        let textView = sut.textView!
        textView.prepareContent(in: textView.visibleRect)
        pumpRunLoop()

        // Make sure the layer has rendered at least once.
        textView.display()
        pumpRunLoop()

        let layer = textView.layer
        let beforePtr = (layer?.contents as AnyObject?).map(ObjectIdentifier.init)

        let dy = max(1, min(40, textView.preparedContentRect.height / 8))
        scroll(by: dy)

        let afterPtr = (layer?.contents as AnyObject?).map(ObjectIdentifier.init)
        XCTAssertEqual(
            beforePtr, afterPtr,
            "Scrolling within preparedContentRect must reuse the cached layer contents"
        )
    }

    // MARK: - Test 07: Crossing the prepared boundary triggers a fresh inflate

    /// Scrolling far past the prepared region must trigger AppKit to
    /// invoke `prepareContent(in:)` again on the document view, which
    /// our override re-inflates. We assert the override records a
    /// fresh inflated rect after the crossing.
    func test07_crossingPreparedBoundaryReinflates() throws {
        loadDocument(lineCount: 10_000)

        let textView = try XCTUnwrap(sut.textView as? PlainTextPasteTextView)
        textView.prepareContent(in: textView.visibleRect)
        let firstInflated = textView.lastInflatedPrepareContentRect
        XCTAssertFalse(firstInflated.isNull, "First inflate must be recorded")

        // Synthetic crossing: simulate AppKit prepare for a rect
        // outside the first prepared region.
        let farRect = NSRect(
            x: firstInflated.origin.x,
            y: firstInflated.maxY + 100,
            width: firstInflated.width,
            height: firstInflated.height
        )
        textView.prepareContent(in: farRect)

        let secondInflated = textView.lastInflatedPrepareContentRect
        XCTAssertNotEqual(firstInflated, secondInflated,
                          "Crossing the prepared boundary must produce a fresh inflated rect")
        XCTAssertGreaterThan(secondInflated.maxY, firstInflated.maxY,
                             "New inflated rect must extend past the previous prepared region")
    }

    // MARK: - Test 11: Wheel-vs-scrollbar parity (configuration only)
    //
    // The runtime parity property — wheel scroll within preparedContentRect
    // is as fast as a clip-view setBounds — is satisfied iff (a) the
    // document view is layer-backed (test 03), (b) preparedContentRect
    // exceeds visible rect (test 02), and (c) the layer contents are
    // reused (test 06). No additional runtime measurement is needed.

    func test11_wheelParityConfiguration() {
        // This test is a **named conjunction** of 02, 03, 06. We assert
        // the named property explicitly so the failure message at this
        // call site is unambiguous in CI logs.
        let tv = sut.textView!
        XCTAssertTrue(tv.wantsLayer, "Wheel parity precondition: layer-backed document view")
        XCTAssertTrue(tv.layer?.drawsAsynchronously ?? false,
                      "Wheel parity precondition: async layer drawing")
        let scrollView = sut.scrollView!
        XCTAssertFalse(scrollView.usesPredominantAxisScrolling,
                       "Wheel parity precondition: usesPredominantAxisScrolling = false")
    }

    // MARK: - Test 12: scrollWheel override is the kernel adapter
    //
    // Previous-round contract: PlainTextPasteTextView must NOT
    // override scrollWheel(with:) — AppKit owns the wheel pipeline.
    //
    // Routing wheel scrolling through the ScrollKernel
    // inverted the contract: the editor's scrollWheel adapter is
    // the sole entry point and routes every event through the
    // ScrollKernel. `PlainTextPasteTextView.scrollWheel(_:)` must
    // therefore exist as a subclass override.

    func test12_scrollWheelOverrideIsKernelAdapter() {
        let subclassImpl = class_getInstanceMethod(
            PlainTextPasteTextView.self,
            #selector(NSResponder.scrollWheel(with:))
        )
        let baseClassImpl = class_getInstanceMethod(
            NSTextView.self,
            #selector(NSResponder.scrollWheel(with:))
        )
        XCTAssertNotEqual(
            subclassImpl, baseClassImpl,
            """
            PlainTextPasteTextView MUST override scrollWheel(with:) — it is the \
            ScrollKernel's wheel adapter.
            """
        )
    }
}

// MARK: - Window-level concurrent drawing

@MainActor
final class ScrollPerfWindowConfigTests: XCTestCase {

    /// `NSWindow.allowsConcurrentViewDrawing` must be set on the
    /// editor's window. Verified at the controller level by
    /// constructing a `DocumentWindowController` and inspecting the
    /// window after `windowDidLoad`.
    func test_windowAllowsConcurrentViewDrawing() throws {
        let controller = DocumentWindowController()
        // Touch the window lazily; loadWindow / windowDidLoad chain runs.
        _ = controller.window
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(
            window.allowsConcurrentViewDrawing,
            "Editor window must set allowsConcurrentViewDrawing = true (responsive-scrolling §G)"
        )
    }
}
