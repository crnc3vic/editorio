//
//  InlineImagesTests.swift
//  EditorioTests
//
//  Board #68: local images in the preview.
//

@testable import Editorio
import XCTest

final class InlineImagesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("InlineImagesTests-\(UUID().uuidString)/图片 dir", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        InlineImageDecoder.removeAll()
        InlineImageDecoder.targetPixelWidth = 1000
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder.deletingLastPathComponent())
    }

    private func writePNG(_ name: String, width: Int, height: Int) throws -> URL {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let url = folder.appendingPathComponent(name)
        try rep.representation(using: .png, properties: [:])!.write(to: url)
        return url
    }

    private func render(_ markdown: String) -> NSAttributedString {
        MarkdownRenderer.render(MarkdownParser.parse(markdown)!)
    }

    private func attachments(in s: NSAttributedString) -> [InlineImageAttachment] {
        var found: [InlineImageAttachment] = []
        s.enumerateAttribute(.attachment, in: NSRange(location: 0, length: s.length)) { v, _, _ in
            if let a = v as? InlineImageAttachment { found.append(a) }
        }
        return found
    }

    // MARK: - Resolution

    func test_resolve_relativePercentEncodedAndNonASCII() {
        let base = URL(fileURLWithPath: "/Users/x/文档", isDirectory: true)
        XCTAssertEqual(InlineImages.resolve("./syn-timewait-fishbone.png", baseURL: base)?.path,
                       "/Users/x/文档/syn-timewait-fishbone.png")
        XCTAssertEqual(InlineImages.resolve("img/my%20pic.png", baseURL: base)?.path, "/Users/x/文档/img/my pic.png")
        XCTAssertEqual(InlineImages.resolve("../鱼骨图.png", baseURL: base)?.path, "/Users/x/鱼骨图.png")
        XCTAssertEqual(InlineImages.resolve("/abs/a.png", baseURL: nil)?.path, "/abs/a.png")
        XCTAssertEqual(InlineImages.resolve("a.png", baseURL: URL(fileURLWithPath: "/no/slash"))?.path, "/no/slash/a.png")
        XCTAssertEqual(InlineImages.resolve("file:///abs/b%20c.png", baseURL: base)?.path, "/abs/b c.png")
    }

    func test_resolve_remoteAndUnsavedReturnNil() {
        let base = URL(fileURLWithPath: "/tmp", isDirectory: true)
        XCTAssertNil(InlineImages.resolve("https://example.com/a.png", baseURL: base))
        XCTAssertNil(InlineImages.resolve("data:image/png;base64,AAAA", baseURL: base))
        XCTAssertNil(InlineImages.resolve("a.png", baseURL: nil), "untitled document has no folder")
        XCTAssertNil(InlineImages.resolve("  ", baseURL: base))
    }

    // MARK: - Apply

    func test_apply_replacesLocalImageWithAttachment_keepsMissingAsPlaceholder() throws {
        _ = try writePNG("鱼骨 图.png", width: 40, height: 20)
        let rendered = render("![BEGIN 偶发 1s 的根因鱼骨图](./鱼骨%20图.png)\n\n![gone](./missing.png)")
        let out = InlineImages.apply(to: rendered, baseURL: folder, decode: true)
        let found = attachments(in: out.content)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(out.missed, 0, "a missing file is final, not pending")
        XCTAssertTrue(out.content.string.contains("\u{1F5BC} "), "missing image keeps its placeholder link")
        XCTAssertEqual(found.first?.fittedBounds(lineWidth: 1000).size, CGSize(width: 40, height: 20))
    }

    func test_apply_cachedOnlyDoesNotDecode_thenUsesCacheAfterDecode() throws {
        _ = try writePNG("a.png", width: 10, height: 10)
        let rendered = render("![a](a.png)")
        XCTAssertEqual(InlineImages.apply(to: rendered, baseURL: folder, decode: false).missed, 1)
        let shown = InlineImages.apply(to: rendered, baseURL: folder, decode: true)  // keeps the image alive
        XCTAssertEqual(shown.missed, 0)
        let cached = InlineImages.apply(to: rendered, baseURL: folder, decode: false)
        XCTAssertEqual(cached.missed, 0)
        XCTAssertEqual(attachments(in: cached.content).count, 1)
        withExtendedLifetime(shown) {}
    }

    func test_hiddenRender_keepsOnlyCompressedStrips_andTabSwitchDoesNotRedecode() throws {
        _ = try writePNG("h.png", width: 64, height: 64)
        let rendered = render("![h](h.png)")
        autoreleasepool { _ = InlineImages.apply(to: rendered, baseURL: folder, decode: true) }
        let back = InlineImages.apply(to: rendered, baseURL: folder, decode: false)  // the main-thread, no-decode path
        XCTAssertEqual(back.missed, 0, "a tab shown again finds its images without decoding")
        var found: InlineImageAttachment?
        back.content.enumerateAttribute(.attachment, in: NSRange(location: 0, length: back.content.length)) { v, _, _ in
            found = v as? InlineImageAttachment
        }
        let decoded = try XCTUnwrap(found?.decoded)
        XCTAssertLessThan(decoded.byteCost, 64 * 64 * 4, "what is kept is the compressed strips, not a bitmap")
    }

    func test_apply_noImages_returnsSameObject() {
        let rendered = render("plain *text*")
        XCTAssertTrue(InlineImages.apply(to: rendered, baseURL: folder, decode: true).content === rendered)
    }

    func test_decode_downscalesWideImage_andAttachmentFitsLineWidth() throws {
        _ = try writePNG("wide.png", width: 4000, height: 1000)
        let out = InlineImages.apply(to: render("![w](wide.png)"), baseURL: folder, decode: true)
        let attachment = try XCTUnwrap(attachments(in: out.content).first)
        let image = try XCTUnwrap(InlineImageDecoder.image(atPath: folder.appendingPathComponent("wide.png").path, decode: false))
        XCTAssertEqual(image.pixelWidth, 1000, "decoded at the preview's pixel width, not the source's")
        XCTAssertEqual(image.pointSize.width, 4000, accuracy: 1)
        let fitted = attachment.fittedBounds(lineWidth: 800)
        XCTAssertEqual(fitted.width, 800)
        XCTAssertEqual(fitted.height, 200)
        InlineImageDecoder.targetPixelWidth = 2000
        XCTAssertNil(InlineImageDecoder.image(atPath: folder.appendingPathComponent("wide.png").path, decode: false),
                     "a wider preview needs a sharper decode")
        withExtendedLifetime(out) {}
    }

    func test_apply_changedFileOnDisk_isRedecoded() throws {
        _ = try writePNG("c.png", width: 10, height: 10)
        let rendered = render("![c](c.png)")
        _ = InlineImages.apply(to: rendered, baseURL: folder, decode: true)
        _ = try writePNG("c.png", width: 30, height: 10)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)],
                                              ofItemAtPath: folder.appendingPathComponent("c.png").path)
        XCTAssertEqual(InlineImages.apply(to: rendered, baseURL: folder, decode: false).missed, 1, "stale cache entry is not reused")
    }

    func test_apply_unreadableImage_keepsPlaceholder_withoutFolderBar() throws {
        let url = try writePNG("locked.png", width: 10, height: 10)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        XCTAssertFalse(InlineImageDecoder.isBlocked(url.path), "chmod 000 is EACCES: a folder grant would not help")
        XCTAssertFalse(InlineImageDecoder.isBlocked(folder.appendingPathComponent("absent.png").path), "missing is not blocked")
        let bar = expectation(forNotification: .inlineImagesFolderBlocked, object: nil)
        bar.isInverted = true
        let out = InlineImages.apply(to: render("![l](locked.png)"), baseURL: folder, decode: true)
        XCTAssertTrue(out.content.string.contains("\u{1F5BC} "), "unreadable image keeps its placeholder link")
        wait(for: [bar], timeout: 0.5)
    }

    func test_apply_imageInsideLink_keepsOuterLink() throws {
        _ = try writePNG("badge.png", width: 8, height: 8)
        let out = InlineImages.apply(to: render("[![b](badge.png)](https://example.com)"), baseURL: folder, decode: true)
        let index = (out.content.string as NSString).range(of: "\u{FFFC}").location
        XCTAssertNotEqual(index, NSNotFound)
        XCTAssertEqual(out.content.attribute(.editorioLinkURL, at: index, effectiveRange: nil) as? String, "https://example.com")
        XCTAssertNil(out.content.attribute(.editorioImageSource, at: index, effectiveRange: nil))
    }

    func test_missed_countsOnlyDecodablePlaceholders() throws {
        _ = try writePNG("here.png", width: 8, height: 8)
        let rendered = render("![a](here.png) ![b](gone.png) ![c](https://x.test/c.png)")
        XCTAssertEqual(InlineImages.apply(to: rendered, baseURL: folder, decode: false).missed, 1,
                       "only the undecoded file that exists is pending; missing and remote are final")
        let shown = InlineImages.apply(to: rendered, baseURL: folder, decode: true)
        XCTAssertEqual(shown.missed, 0, "nothing left a background pass could fill")
        XCTAssertTrue(InlineImageDecoder.mayDecode(folder.appendingPathComponent("here.png").path))
        XCTAssertFalse(InlineImageDecoder.mayDecode(folder.appendingPathComponent("gone.png").path))
        XCTAssertFalse(InlineImageDecoder.mayDecode(folder.path), "a directory is not an image")
    }

    /// Renders never decode; a render with undecoded images is marked so the
    /// preview showing it asks for a decode, and the decoded render is not.
    func test_pendingMark_followsUndecodedImages() throws {
        _ = try writePNG("p.png", width: 12, height: 12)
        let rendered = render("![p](p.png) ![q](missing.png)")
        let shown = InlineImages.apply(to: rendered, baseURL: folder, decode: false).content
        XCTAssertTrue(InlineImages.hasPendingImages(shown))
        XCTAssertEqual(InlineImages.pendingCount(shown), 1, "the missing file is not pending")
        let decoded = InlineImages.apply(to: rendered, baseURL: folder, decode: true).content
        XCTAssertFalse(InlineImages.hasPendingImages(decoded))
        let saved = InlineImageDecoder.targetPixelWidth
        InlineImageDecoder.targetPixelWidth = nil
        defer { InlineImageDecoder.targetPixelWidth = saved }
        InlineImageDecoder.removeAll()
        XCTAssertEqual(InlineImages.apply(to: rendered, baseURL: folder, decode: true).missed, 1,
                       "no preview width reported yet: nothing decodes")
    }

    /// Review B1: print/export decoded against the SHOWN render, whose images were
    /// not counted, so the budget let the dropped images in on top (~48 MB). It must
    /// hold the same per-render budget as any render, however often it runs.
    /// Export and Print ask for the folder of images seen blocked this session
    /// (they were silently left out of the PDF); other folders go straight on.
    @MainActor func test_blockedFolder_gatesExportOnlyForThatFolder() {
        let container = NSView()
        let bar = ImageFolderAccessBar.install(in: container)
        let folder = "/tmp/blocked-\(UUID().uuidString)"
        NotificationCenter.default.post(name: .inlineImagesFolderBlocked, object: nil, userInfo: ["folder": folder])
        let blocked = MarkdownDocument()
        blocked.fileURL = URL(fileURLWithPath: folder + "/notes.md")
        let elsewhere = MarkdownDocument()
        elsewhere.fileURL = URL(fileURLWithPath: "/tmp/other-\(UUID().uuidString)/notes.md")
        XCTAssertEqual(ImageFolderAccessBar.blockedFolder(for: blocked), folder)
        XCTAssertNil(ImageFolderAccessBar.blockedFolder(for: elsewhere))
        XCTAssertNil(ImageFolderAccessBar.blockedFolder(for: MarkdownDocument()), "an unsaved document has no folder")
        _ = bar
    }

    @MainActor func test_printReadyRender_keepsThePerRenderBudget() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("budget-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        var rng = SystemRandomNumberGenerator()
        for name in ["a", "b", "c"] {  // noise: ~16 MB of strips each at 2000 px, LZ4 cannot shrink it
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2000, pixelsHigh: 2000, bitsPerSample: 8, samplesPerPixel: 4,
                                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            let bytes = try XCTUnwrap(rep.bitmapData)
            for k in 0..<(rep.bytesPerRow * 2000) { bytes[k] = UInt8.random(in: 0...255, using: &rng) | (k % 4 == 3 ? 0xFF : 0) }
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: folder.appendingPathComponent("\(name).png"))
        }
        let file = folder.appendingPathComponent("doc.md")
        let markdown = "# Big\n\n![a](a.png)\n\n![b](b.png)\n\n![c](c.png)\n"
        try markdown.write(to: file, atomically: true, encoding: .utf8)
        let doc = MarkdownDocument()
        doc.fileURL = file
        doc.setDocumentKind(.markdown)
        try doc.read(from: Data(markdown.utf8), ofType: "net.daringfireball.markdown")
        InlineImageDecoder.targetPixelWidth = 2000
        func shownCost() -> Int {
            var cost = 0
            doc.renderedContent?.enumerateAttribute(.attachment, in: NSRange(location: 0, length: doc.renderedContent?.length ?? 0)) { value, _, _ in
                cost += (value as? InlineImageAttachment)?.decoded?.byteCost ?? 0
            }
            return cost
        }
        for pass in 1...2 {  // the second pass starts from a render that already shows images
            let done = expectation(description: "ready \(pass)")
            doc.withInlineImagesReady { _ in done.fulfill() }
            wait(for: [done], timeout: 60)
            XCTAssertGreaterThan(shownCost(), 0, "pass \(pass) shows images")
            XCTAssertLessThanOrEqual(shownCost(), InlineImages.perRenderByteBudget, "pass \(pass) stays within the per-render budget")
        }
    }
}
