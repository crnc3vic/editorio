//
//  MarkdownDocument+InlineImages.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Preview images (board #68). Renders never decode: they use images that
//  are already decoded (`InlineImages.apply(…, decode: false)`), which marks
//  a render that still has undecoded images. Only the preview that SHOWS
//  such a render asks for a decode (`refreshInlineImages`), after its real
//  pixel width is known — so hidden tabs never decode, nothing decodes
//  twice, and decodes never overlap a launch's renders (VM: decoding every
//  opened document at once, then again at the real width, peaked 139 MB).
//

import Cocoa

extension MarkdownDocument {
    /// Folder that relative image paths resolve against.
    var imageBaseURL: URL? { fileURL?.deletingLastPathComponent() }

    /// Main-thread render (⌘U toggle, small-file open): decoded images only.
    func renderWithCachedImages(_ ast: MarkdownAST) -> NSAttributedString {
        InlineImages.apply(to: MarkdownRenderer.render(ast), baseURL: imageBaseURL, decode: false).content
    }

    /// Decodes the shown render's images at the preview's current width and
    /// re-publishes. Called by the preview that shows this document, and by
    /// the width tracker (`widthChanged`); one decode pass at a time per
    /// document. A pass publishes only if it filled more images than are
    /// shown, or for a new width: images that cannot decode (sandbox-blocked)
    /// would otherwise re-trigger it on every display.
    func refreshInlineImages(widthChanged: Bool = false) {
        guard InlineImageDecoder.targetPixelWidth != nil, let ast, let shown = renderedContent else { return }
        let key = ObjectIdentifier(self)
        guard Self.decoding[key] == nil else { Self.decoding[key] = (Self.decoding[key] ?? false) || widthChanged; return }
        Self.decoding[key] = false
        let base = imageBaseURL, shownMissed = InlineImages.pendingCount(shown)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let placeholders = MarkdownRenderer.render(ast)
            let redecoded = InlineImages.apply(to: placeholders, baseURL: base, decode: true)
            DispatchQueue.main.async {
                let again = Self.decoding.removeValue(forKey: key) ?? false
                guard let self else { return }
                if redecoded.content !== placeholders, widthChanged || redecoded.missed < shownMissed {
                    self.publishImages(redecoded.content, replacing: shown)
                }
                if again { self.refreshInlineImages(widthChanged: true) }  // width changed meanwhile
            }
        }
    }

    /// Documents with a decode pass in flight → "asked again for a new width" (main thread).
    private static var decoding: [ObjectIdentifier: Bool] = [:]

    /// Swaps in a render that differs from `shown` only by its images, if
    /// `shown` is still current, through the notifications `rerender()` uses.
    @discardableResult
    private func publishImages(_ content: NSAttributedString, replacing shown: NSAttributedString) -> Bool {
        InlineImages.markRepublished(content)  // same text as `shown`: the preview must not dedupe it
        guard replaceRenderedContent(content, ifStill: shown) else { return false }
        notifyContentChanged()
        NotificationCenter.default.post(name: .documentContentDidChange, object: self, userInfo: ["content": markdownContent])
        return true
    }

    /// Runs `action` (print / export PDF) once every image the render can show
    /// is decoded. The decode runs off the main thread; `printOperation` then
    /// only reads already-decoded images.
    func withInlineImagesReady(_ action: @escaping (MarkdownDocument) -> Void) {
        if renderedContent == nil, documentKind.isMarkdown { flushPendingParseSync() }
        if InlineImageDecoder.targetPixelWidth == nil { InlineImageDecoder.targetPixelWidth = 1400 }  // never shown
        guard let ast, let shown = renderedContent,
              (shown.string as NSString).range(of: InlineImages.placeholderPrefix, options: .literal).location != NSNotFound else {
            return action(self)
        }
        let base = imageBaseURL
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // From placeholders, so the per-render budget counts every image, shown ones included.
            let decoded = InlineImages.apply(to: MarkdownRenderer.render(ast), baseURL: base, decode: true)
            DispatchQueue.main.async {
                guard let self else { return }
                if decoded.content !== shown { self.publishImages(decoded.content, replacing: shown) }
                action(self)
            }
        }
    }
}
