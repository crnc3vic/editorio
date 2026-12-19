//
//  InlineImageRenderingTests.swift
//  EditorioTests
//
//  Board #68: strip images drawn by the real text systems, so seams or
//  gaps between 256-row strips would show up as a break in a gradient.
//  TextKit 1 (the NSTextView preview), TextKit 2 (the layout the EditorTextView
//  preview uses above 100 K chars) and PDF export (PrintableMarkdownView).
//

@testable import Editorio
import XCTest

final class InlineImageRenderingTests: XCTestCase {
    /// 300×1100 vertical gradient: row y has gray y/5, so strip boundaries
    /// (rows 256, 512, 768, 1024) sit in the middle of smooth ramps.
    private func gradientAttachment(height h: Int = 1100, split: Bool = false) throws -> NSAttributedString {
        let w = 300
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w { let v = UInt8(y * 250 / h), i = (y * w + x) * 4; rgba[i] = v; rgba[i + 1] = v; rgba[i + 2] = v } }
        let provider = CGDataProvider(data: Data(rgba) as CFData)!
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.last.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        let strips = try XCTUnwrap(StripImage.make(from: image))
        XCTAssertGreaterThan((strips.height + StripImage.stripRows - 1) / StripImage.stripRows, 3, "several strips")
        let decoded = DecodedImage(strips: strips, pointSize: CGSize(width: w, height: h), naturalPixelWidth: w)
        return InlineImageAttachment.string(for: decoded, attributes: [.font: NSFont.systemFont(ofSize: 14)], split: split)
    }

    /// The image's middle column, top to bottom, from an RGBA bitmap; asserts a
    /// smooth ramp: no white or repeated-background gap rows, no jumps.
    private func assertSmoothRamp(_ bitmap: NSBitmapImageRep, column x: Int, rows: Range<Int>, _ label: String) {
        let values = rows.map { y -> Int in
            let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)
            return Int(((c?.redComponent ?? 1) * 255).rounded())
        }
        XCTAssertGreaterThan(values.count, 100, label)
        var worst = 0
        for i in 1..<values.count { worst = max(worst, abs(values[i] - values[i - 1])) }
        if worst > 3 {
            let jumps = (1..<values.count).filter { abs(values[$0] - values[$0 - 1]) > 3 }.prefix(8)
            print("SEAM \(label) rows \(rows) jumps at \(Array(jumps)) values around: \(jumps.map { Array(values[max(0, $0 - 3)..<min(values.count, $0 + 3)]) })")
        }
        XCTAssertLessThanOrEqual(worst, 3, "\(label): a seam would jump the ramp (worst step \(worst))")
        XCTAssertLessThan(values.first ?? 255, 40, "\(label): ramp starts dark")
        XCTAssertGreaterThan(values.last ?? 0, 150, "\(label): ramp reaches light")
    }

    /// Rows of `bitmap` that are part of the image (not the white page / background).
    private func imageRows(_ bitmap: NSBitmapImageRep, column x: Int) -> Range<Int> {
        let dark = (0..<bitmap.pixelsHigh).filter { y in
            guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return c.redComponent < 0.99 || c.alphaComponent < 0.5
        }
        guard let first = dark.first, let last = dark.last, last > first + 2 else { return 0..<0 }
        return (first + 1)..<(last - 1)  // skip edge rows blended with the background
    }

    func test_textKit1_drawsStripsWithoutSeams_atFractionalScale() throws {
        // 217 pt column: the 300 px image is drawn at 0.72×, so strip edges land on fractional rows.
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 217 + 10, height: 2000))
        view.textContainer?.lineFragmentPadding = 5
        view.textContainerInset = .zero
        view.drawsBackground = true
        view.backgroundColor = .white
        view.textStorage?.setAttributedString(try gradientAttachment())
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let x = rep.pixelsWide / 2
        assertSmoothRamp(rep, column: x, rows: imageRows(rep, column: x), "TextKit 1")
    }

    /// Lays `content` out with TextKit 2 (as EditorTextView does) and rasterises it.
    private func renderTextKit2(_ content: NSAttributedString, width: Int) throws -> (NSBitmapImageRep, [CGRect]) {
        let storage = NSTextContentStorage()
        let layout = NSTextLayoutManager()
        storage.addTextLayoutManager(layout)
        let container = NSTextContainer(size: CGSize(width: CGFloat(width), height: 0))
        container.lineFragmentPadding = 5
        layout.textContainer = container
        storage.textStorage?.setAttributedString(content)
        layout.ensureLayout(for: layout.documentRange)
        let height = Int(layout.usageBoundsForTextContainer.height.rounded(.up)) + 4
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep))
        var frames: [CGRect] = []
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.white.setFill()
        NSRect(x: 0, y: 0, width: width, height: height).fill()
        context.cgContext.translateBy(x: 0, y: CGFloat(height))
        context.cgContext.scaleBy(x: 1, y: -1)  // TextKit 2 lays out top-down
        layout.enumerateTextLayoutFragments(from: layout.documentRange.location, options: [.ensuresLayout]) { fragment in
            frames.append(fragment.layoutFragmentFrame)
            fragment.draw(at: fragment.layoutFragmentFrame.origin, in: context.cgContext)
            return true
        }
        NSGraphicsContext.restoreGraphicsState()
        return (rep, frames)
    }

    func test_textKit2_drawsStripsWithoutSeams() throws {
        let (rep, frames) = try renderTextKit2(try gradientAttachment(), width: 227)
        XCTAssertEqual(frames.first?.height ?? 0, (1100 * 217.0 / 300).rounded(), accuracy: 4, "fills the 217 pt column (227 − 2×5 padding), plus the line's descent")
        let x = rep.pixelsWide / 2
        assertSmoothRamp(rep, column: x, rows: imageRows(rep, column: x), "TextKit 2")
    }

    /// EditorTextView gives every paragraph one layer-backed view, so a tall image
    /// is split into band paragraphs; they must join without seams.
    func test_textKit2_tallImageBands_joinWithoutSeams_andKeepFragmentsSmall() throws {
        let (rep, frames) = try renderTextKit2(try gradientAttachment(height: 3000, split: true), width: 227)
        XCTAssertGreaterThanOrEqual(frames.count, 3, "one layout fragment per band")
        XCTAssertLessThanOrEqual(frames.map(\.height).max() ?? .infinity, InlineImageAttachment.bandHeight * (217.0 / 300) + 2, "no fragment taller than a band")
        let x = rep.pixelsWide / 2
        let rows = imageRows(rep, column: x)
        XCTAssertGreaterThan(rows.count, Int(3000 * 217.0 / 300) - 6, "bands stack to the image's full height")
        assertSmoothRamp(rep, column: x, rows: rows, "TextKit 2 bands")
    }

    func test_pdfExport_drawsStripsWithoutSeams() throws {
        let info = NSPrintInfo()
        info.paperSize = NSSize(width: 612, height: 3000)  // one tall page: no page break through the image
        info.topMargin = 36; info.bottomMargin = 36; info.leftMargin = 36; info.rightMargin = 36
        let view = PrintableMarkdownView(attributedString: try gradientAttachment(), printInfo: info)
        let data = view.dataWithPDF(inside: view.bounds)
        // Rasterise the PDF page 1:1 (a PDFKit thumbnail would downscale it).
        let page = try XCTUnwrap(CGPDFDocument(CGDataProvider(data: data as CFData)!)?.page(at: 1))
        let box = page.getBoxRect(.mediaBox)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(box.width), pixelsHigh: Int(box.height), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let context = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: rep)).cgContext
        context.setFillColor(.white)
        context.fill(box)
        context.drawPDFPage(page)
        let middle = (0..<rep.pixelsWide).filter { x in (rep.colorAt(x: x, y: 500)?.usingColorSpace(.sRGB)?.redComponent ?? 1) < 0.99 }
        let x = try XCTUnwrap(middle.isEmpty ? nil : middle[middle.count / 2], "image found on the page")
        assertSmoothRamp(rep, column: x, rows: imageRows(rep, column: x), "PDF export")
    }

    func test_svg_decodesCrisplyAtPreviewWidth() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("svg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let svg = ##"<svg xmlns="http://www.w3.org/2000/svg" width="400" height="200"><rect width="400" height="200" fill="#ffcc33"/></svg>"##
        try svg.write(to: folder.appendingPathComponent("鱼骨 diagram.svg"), atomically: true, encoding: .utf8)
        InlineImageDecoder.targetPixelWidth = 600
        let out = InlineImages.apply(to: MarkdownRenderer.render(MarkdownParser.parse("![d](./鱼骨%20diagram.svg)")!), baseURL: folder, decode: true)
        var found: DecodedImage?
        out.content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: out.content.length)) { v, _, _ in
            found = (v as? InlineImageAttachment)?.decoded
        }
        let decoded = try XCTUnwrap(found, "SVG renders as an image, not a link")
        XCTAssertEqual(decoded.pointSize, CGSize(width: 400, height: 200))
        XCTAssertEqual(decoded.pixelWidth, 600, "rasterised at the preview's pixel width")
    }

    private func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }

    /// The VM saw 2.68 GB after scrolling a 750×9978 screenshot: AppKit drew the
    /// attachment's `image`, rasterising all of it per draw and keeping the copies.
    /// Through `StripAttachmentCell` 40 partial redraws must not accumulate memory.
    func test_textKit1_partialRedrawsOfTallImage_doNotAccumulateMemory() throws {
        let w = 750, h = 9978
        let ctx = try XCTUnwrap(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        for y in stride(from: 0, to: h, by: 40) { ctx.setFillColor(gray: CGFloat(y % 255) / 255, alpha: 1); ctx.fill(CGRect(x: 0, y: y, width: w, height: 40)) }
        let strips = try XCTUnwrap(autoreleasepool { ctx.makeImage().flatMap(StripImage.make(from:)) })
        let decoded = DecodedImage(strips: strips, pointSize: CGSize(width: w, height: h), naturalPixelWidth: w)
        let text = NSMutableAttributedString(string: "top\n")
        text.append(InlineImageAttachment.string(for: decoded, attributes: [:]))
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 900, height: 700))
        let view = NSTextView(frame: scroll.bounds)
        view.isVerticallyResizable = true
        scroll.documentView = view
        view.textStorage?.setAttributedString(text)
        view.layoutManager?.ensureLayout(for: view.textContainer!)
        XCTAssertGreaterThan(view.frame.height, 9000, "laid out at full height")
        func redraw(_ i: Int) {
            autoreleasepool {
                let rect = NSRect(x: 0, y: CGFloat(i) * 240, width: 900, height: 700)
                let rep = view.bitmapImageRepForCachingDisplay(in: rect)!
                view.cacheDisplay(in: rect, to: rep)
            }
        }
        for i in 0..<5 { redraw(i) }  // warm caches
        let before = footprintMB()
        for i in 5..<45 { redraw(i) }
        XCTAssertLessThan(footprintMB() - before, 24, "redraws keep no whole-image bitmaps")
    }

    /// The minimap's viewport box comes from the preview's height. With
    /// non-contiguous layout that height is an estimate that ignores image
    /// heights, so a short document with a tall image must be laid out up to
    /// the image as soon as it is shown, not on the first scroll.
    func test_preview_heightIncludesImagesWithoutScrolling() throws {
        let decoded = DecodedImage(strips: try XCTUnwrap(StripImage.make(from: try XCTUnwrap(
            CGContext(data: nil, width: 300, height: 4000, bitsPerComponent: 8, bytesPerRow: 1200,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()))),
                                   pointSize: CGSize(width: 300, height: 4000), naturalPixelWidth: 300)
        let content = NSMutableAttributedString(string: "# Title\n\nIntro\n\n", attributes: [.font: NSFont.systemFont(ofSize: 14)])
        content.append(InlineImageAttachment.string(for: decoded, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
        content.append(NSAttributedString(string: "\n\nAfter"))
        let preview = PreviewViewController()
        preview.view.frame = NSRect(x: 0, y: 0, width: 900, height: 700)
        preview.view.layoutSubtreeIfNeeded()
        preview.displayContent(content)
        XCTAssertGreaterThan(preview.textView.frame.height, 4000, "height known at once: the minimap viewport is right before any scroll")
    }

    /// The real EditorTextView preview (as PreviewViewController configures it) with
    /// app-rendered content: a tall image's bands must join with no light row.
    /// The VM showed ~6 px gaps: line spacing TextKit 2 put above each band.
    @MainActor
    func test_largePreview_tallImageBands_haveNoGaps() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("bands-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // 2000 pt: two bands, so the junction above the LAST band (where the gap was) is on screen.
        let rep0 = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1200, pixelsHigh: 2000, bitsPerSample: 8, samplesPerPixel: 3,
                                    hasAlpha: false, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        memset(rep0.bitmapData!, 40, rep0.bytesPerRow * 2000)  // uniformly dark: any gap shows as a light row
        try rep0.representation(using: .png, properties: [:])!.write(to: folder.appendingPathComponent("tall.png"))
        let filler = String(repeating: "Filler paragraph so the document is over the TextKit 2 threshold.\n\n", count: 1700)
        InlineImageDecoder.targetPixelWidth = 640
        let rendered = NSMutableAttributedString(attributedString: MarkdownRenderer.render(MarkdownParser.parse("Intro\n\n![tall](tall.png)\n\n" + filler)!))
        let spaced = NSMutableParagraphStyle()
        spaced.lineSpacing = 7  // the renderer's spacing at the default 1.5 line-spacing preference
        spaced.paragraphSpacing = 4
        rendered.addAttribute(.paragraphStyle, value: spaced, range: NSRange(location: 0, length: rendered.length))
        XCTAssertTrue(PreviewTextBackend.usesTextKit2(for: rendered))
        let content = InlineImages.apply(to: rendered, baseURL: folder, decode: true).content
        let scroll = EditorTextView.scrollableTextView()
        scroll.frame = NSRect(x: 0, y: 0, width: 650, height: 1300)
        let view = try XCTUnwrap(scroll.documentView as? EditorTextView)
        view.isEditable = false
        view.isHorizontallyResizable = false
        // Transparent behind the text: a gap shows as a transparent row in
        // either appearance (a dark-mode background is itself "dark").
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.loadAttributedContent(content)
        scroll.layoutSubtreeIfNeeded()
        // The image's rows on screen: the union of its band paragraphs.
        let lm = view.textKit2LayoutManager
        let storage = try XCTUnwrap(view.textStorage)
        var imageRows: Range<Int>?
        lm.enumerateTextLayoutFragments(from: lm.documentRange.location, options: [.ensuresLayout]) { (fragment: NSTextLayoutFragment) -> Bool in
            let start = view.offset(of: fragment.rangeInElement.location)
            let f = fragment.layoutFragmentFrame
            if start < storage.length, storage.attribute(.attachment, at: start, effectiveRange: nil) != nil {
                // The line's own height: the fragment also holds the spacing after the image.
                let lineMaxY = fragment.textLineFragments.map { $0.typographicBounds.maxY }.max() ?? f.height
                let rows = Int(f.minY.rounded())..<Int((f.minY + lineMaxY).rounded())
                imageRows = imageRows.map { min($0.lowerBound, rows.lowerBound)..<max($0.upperBound, rows.upperBound) } ?? rows
            }
            return f.minY < scroll.bounds.height
        }
        let rep = try XCTUnwrap(scroll.bitmapImageRepForCachingDisplay(in: scroll.bounds))
        scroll.cacheDisplay(in: scroll.bounds, to: rep)
        let x = rep.pixelsWide / 4
        let scale = CGFloat(rep.pixelsHigh) / scroll.bounds.height
        let span = try XCTUnwrap(imageRows, "the image is laid out on screen")
        let pixelRows = Int(CGFloat(span.lowerBound) * scale)..<min(rep.pixelsHigh, Int(CGFloat(span.upperBound) * scale))
        let dark = pixelRows.filter { y in  // opaque and dark: a gap is transparent
            guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) else { return false }
            return c.alphaComponent > 0.9 && c.redComponent < 0.3
        }
        let first = try XCTUnwrap(dark.first), last = try XCTUnwrap(dark.last)
        var gaps: [String] = []
        for (a, b) in zip(dark, dark.dropFirst()) where b - a > 1 { gaps.append("\(a + 1)…\(b - 1)") }
        XCTAssertEqual(dark.count, pixelRows.count, "no light row inside the image (rows \(pixelRows), dark \(first)…\(last)) gaps \(gaps)")
        XCTAssertGreaterThan(last - first, rep.pixelsHigh / 2, "the image spans several bands on screen")
    }

    /// Large-file preview (#68): EditorTextView's tiled containers kept a 256 KiB tile for
    /// every region scrolled (+80 MB in the VM after one 2400 px scroll). The preview
    /// swaps them for plain layers; the layer tree must stay intact while scrolling.
    @MainActor func test_largePreview_hasNoTiledLayers_andKeepsItsLayerTree() throws {
        let text = String(repeating: "Filler paragraph so the document is over the TextKit 2 threshold.\n\n", count: 1700)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 650, height: 900), styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = EditorTextView.previewScrollView()
        window.contentView = scroll
        window.orderFrontRegardless()  // AppKit prepares content only for an on-screen view
        defer { window.orderOut(nil) }
        let view = try XCTUnwrap(scroll.documentView as? EditorTextView)
        view.isEditable = false
        view.loadAttributedContent(NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 14)]))
        for y in [0, 1200, 2400] {
            scroll.contentView.scroll(to: NSPoint(x: 0, y: y)); scroll.reflectScrolledClipView(scroll.contentView)
            window.displayIfNeeded()
        }
        var tiled = 0, unlinked = 0
        var classes = Set<String>()
        func walk(_ v: NSView) {
            for sub in v.subviews {
                classes.insert(String(describing: type(of: sub)))
                if sub.layer is CATiledLayer { tiled += 1 }
                if sub.layer?.superlayer !== v.layer { unlinked += 1 }
                walk(sub)
            }
        }
        walk(view)
        XCTAssertEqual(tiled, 0, "no tiled layer left")
        XCTAssertEqual(unlinked, 0, "every subview's layer is in its superview's layer")
        // NSTextView draws laid-out text through its own rendering surfaces,
        // not one view per fragment: check the layout at the scrolled position.
        let lm = view.textKit2LayoutManager
        var laidOut = 0
        let clipTop = scroll.contentView.bounds.minY
        lm.enumerateTextLayoutFragments(from: lm.textViewportLayoutController.viewportRange?.location ?? lm.documentRange.location,
                                        options: []) { (fragment: NSTextLayoutFragment) -> Bool in
            if fragment.layoutFragmentFrame.maxY > clipTop { laidOut += 1 }
            return laidOut < 50
        }
        XCTAssertGreaterThan(laidOut, 5, "text is laid out and shown at the scrolled position (subviews: \(classes.sorted()))")
    }

    /// A re-decode at a new width reads the same as the render shown, and the
    /// preview dedupes on the text: images stayed at the first (narrow) decode,
    /// blurred, in the VM. A marked republish must replace them, once, on both
    /// preview paths; an unmarked same-text push is still skipped.
    @MainActor func test_preview_showsImageRedecode_despiteSameText() throws {
        func decoded(pixelWidth: Int) throws -> DecodedImage {
            let ctx = try XCTUnwrap(CGContext(data: nil, width: pixelWidth, height: pixelWidth * 3 / 5, bitsPerComponent: 8, bytesPerRow: pixelWidth * 4,
                                              space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            return DecodedImage(strips: try XCTUnwrap(StripImage.make(from: try XCTUnwrap(ctx.makeImage()))),
                                pointSize: CGSize(width: 1000, height: 600), naturalPixelWidth: 1000)
        }
        let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 14)]
        func render(_ image: DecodedImage, large: Bool) -> NSAttributedString {
            let content = NSMutableAttributedString(string: "# Title\n\n", attributes: font)
            content.append(InlineImageAttachment.string(for: image, attributes: font, split: large))
            content.append(NSAttributedString(string: "\n\n" + String(repeating: "Filler paragraph over the threshold.\n\n", count: large ? 3000 : 3), attributes: font))
            return content
        }
        for large in [false, true] {
            let preview = PreviewViewController()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 700), styleMask: [.titled], backing: .buffered, defer: false)
            window.contentViewController = preview
            window.orderFrontRegardless()
            defer { window.orderOut(nil) }
            preview.view.layoutSubtreeIfNeeded()
            func shownWidth() -> Int? {
                let storage = large ? (preview.largePreviewTextView?.textContentManager as? NSTextContentStorage)?.textStorage : preview.textView.textStorage
                guard let storage else { return nil }
                var width: Int?
                storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length)) { value, _, stop in
                    if let attachment = value as? InlineImageAttachment { width = attachment.decoded?.strips.width; stop.pointee = true }
                }
                return width
            }
            preview.displayContent(render(try decoded(pixelWidth: 250), large: large))
            XCTAssertEqual(shownWidth(), 250, "large=\(large)")
            preview.displayContent(render(try decoded(pixelWidth: 900), large: large))
            XCTAssertEqual(shownWidth(), 250, "unmarked same-text push stays deduped (large=\(large))")
            let scroll = try XCTUnwrap(large ? preview.largePreviewScrollView : preview.textView.enclosingScrollView)
            scroll.layoutSubtreeIfNeeded()
            scroll.contentView.scroll(to: NSPoint(x: 0, y: 1500)); scroll.reflectScrolledClipView(scroll.contentView)
            let before = scroll.contentView.bounds.origin.y
            let redecoded = render(try decoded(pixelWidth: 900), large: large)
            InlineImages.markRepublished(redecoded)
            preview.displayContent(redecoded)
            window.displayIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
            XCTAssertEqual(shownWidth(), 900, "the re-decoded image is shown (large=\(large))")
            XCTAssertGreaterThan(before, 1000, "scrolled into the document (large=\(large))")
            XCTAssertEqual(scroll.contentView.bounds.origin.y, before, accuracy: 2, "the reader keeps their place (large=\(large))")
            preview.displayContent(redecoded)
            XCTAssertFalse(InlineImages.takeRepublished(redecoded), "the mark is consumed by the first display")
        }
    }
}
