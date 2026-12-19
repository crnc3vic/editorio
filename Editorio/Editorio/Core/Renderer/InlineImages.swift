//
//  InlineImages.swift
//  Editorio
//
//  Created on 2026-10-21.
//
//  Local images in the preview (board #68). `MarkdownRenderer` stays
//  document-agnostic and emits a "🖼 title" placeholder tagged with
//  `.editorioImageSource`, so its AST-keyed render cache stays valid for
//  every folder. `apply(to:baseURL:)` then swaps each placeholder whose
//  file resolves and decodes for an image attachment. It runs on the
//  document's background render queue, never on the main thread; decoding
//  is `InlineImageDecoder`'s job. Unresolvable, remote or unreadable
//  images keep the placeholder link.
//

import Cocoa

extension Notification.Name {
    /// A render found images in `userInfo["folder"]` (a path) that the sandbox
    /// will not let the app read. Posted on main; `ImageFolderAccessBar` offers a grant.
    static let inlineImagesFolderBlocked = Notification.Name("EditorioInlineImagesFolderBlocked")
}

extension NSAttributedString.Key {
    /// Raw image destination from the Markdown source, on the placeholder run.
    static let editorioImageSource = NSAttributedString.Key("EditorioImageSource")
}

enum InlineImages {
    /// Placeholder prefix; also the cheap "does this render have images" probe.
    static let placeholderPrefix = "\u{1F5BC} "

    /// Compressed image bytes one render may hold in attachments. Images past
    /// this keep their placeholder, so a document with hundreds of large
    /// screenshots cannot blow the per-window memory budget (CONTRIBUTING.md §1).
    static let perRenderByteBudget = 24 * 1024 * 1024

    /// The renderer's `case .image` output.
    static func placeholder(url: String, title: String, font: NSFont, color: NSColor) -> NSAttributedString {
        NSAttributedString(string: placeholderPrefix + title, attributes: [
            .font: font, .foregroundColor: color, .editorioLinkURL: url, .editorioImageSource: url
        ])
    }

    /// Resolves a Markdown image destination to a local file URL.
    /// Relative paths resolve against `baseURL` (the document's folder);
    /// percent-encoded and non-ASCII paths are accepted. Remote and other
    /// schemes return nil.
    static func resolve(_ raw: String, baseURL: URL?) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let colon = trimmed.firstIndex(of: ":"), trimmed[..<colon].count > 1,
           trimmed[..<colon].allSatisfy({ $0.isLetter || $0.isNumber || "+-.".contains($0) }) {
            guard trimmed.lowercased().hasPrefix("file:"), let url = URL(string: trimmed), url.isFileURL else { return nil }
            return url.standardizedFileURL
        }
        let path = trimmed.removingPercentEncoding ?? trimmed
        if path.hasPrefix("/") { return URL(fileURLWithPath: path).standardizedFileURL }
        guard let base = baseURL else { return nil }
        return base.appendingPathComponent(path).standardizedFileURL  // base may lack a trailing slash
    }

    /// `content` is `rendered` with every available local image placeholder
    /// replaced by an attachment (or `rendered` itself when none is);
    /// `missed` counts placeholders that a decode could still fill.
    struct Output {
        let content: NSAttributedString
        let missed: Int
    }

    /// `decode: false` uses only already-decoded images (a `stat` each), so
    /// the main-thread sync render path stays within the toggle budget; the
    /// caller decodes the rest in the background and re-publishes.
    static func apply(to rendered: NSAttributedString, baseURL: URL?, decode: Bool) -> Output {
        guard (rendered.string as NSString).range(of: placeholderPrefix, options: .literal).location != NSNotFound else {
            return Output(content: rendered, missed: 0)
        }
        var targets: [(range: NSRange, url: URL)] = []
        rendered.enumerateAttribute(.editorioImageSource, in: NSRange(location: 0, length: rendered.length)) { value, range, _ in
            if let raw = value as? String, let url = resolve(raw, baseURL: baseURL) { targets.append((range, url)) }
        }
        var images = InlineImageDecoder.images(for: targets.map(\.url), decode: decode)
        // Pending = could still decode (file there, or sandbox-blocked until a grant). Missing
        // files and budget drops are final, so they never re-trigger a background pass.
        let missed = images.indices.filter { images[$0] == nil && InlineImageDecoder.mayDecode(targets[$0].url.path) }.count
        var spent = 0
        for index in images.indices {  // budget in document order: the first images win
            guard let image = images[index] else { continue }
            spent += image.byteCost
            if spent > perRenderByteBudget { images[index] = nil }
        }
        if decode, missed > 0, let folder = baseURL?.standardizedFileURL.path { reportBlocked(targets.map(\.url), images, in: folder) }
        guard images.contains(where: { $0 != nil }) else { return marked(Output(content: rendered, missed: missed)) }
        let result = NSMutableAttributedString(attributedString: rendered)
        let split = PreviewTextBackend.usesTextKit2(for: rendered)  // tall images become bands in EditorTextView
        for (index, target) in targets.enumerated().reversed() {  // back to front keeps ranges valid
            guard let image = images[index] else { continue }
            let attrs = rendered.attributes(at: target.range.location, effectiveRange: nil)
            result.replaceCharacters(in: target.range, with: InlineImageAttachment.string(for: image, attributes: attrs, split: split))
        }
        return marked(Output(content: result, missed: missed))
    }

    /// Renders that still have images a decode could fill, by identity (weak keys).
    private static let pending = NSMapTable<NSAttributedString, NSNumber>.weakToStrongObjects()
    private static let pendingLock = NSLock()

    private static func marked(_ output: Output) -> Output {
        pendingLock.lock(); defer { pendingLock.unlock() }
        if output.missed > 0 {
            pending.setObject(NSNumber(value: output.missed), forKey: output.content)
        } else {
            pending.removeObject(forKey: output.content)
        }
        return output
    }

    /// Renders published by an image refresh (a re-decode at a new width) read
    /// the same as the one shown, so the preview's same-text dedupe would keep
    /// the old images: it lets these through once (weak keys).
    private static let republished = NSHashTable<NSAttributedString>.weakObjects()

    static func markRepublished(_ content: NSAttributedString) {
        pendingLock.lock(); defer { pendingLock.unlock() }
        republished.add(content)
    }

    /// True once for a render marked by `markRepublished`.
    static func takeRepublished(_ content: NSAttributedString) -> Bool {
        pendingLock.lock(); defer { pendingLock.unlock() }
        guard republished.contains(content) else { return false }
        republished.remove(content)
        return true
    }

    /// O(1): whether `content` (as published) still has undecoded images.
    static func hasPendingImages(_ content: NSAttributedString) -> Bool { pendingCount(content) > 0 }

    /// O(1): how many of `content`'s images a decode could still fill.
    static func pendingCount(_ content: NSAttributedString) -> Int {
        pendingLock.lock(); defer { pendingLock.unlock() }
        return pending.object(forKey: content)?.intValue ?? 0
    }

    private static func reportBlocked(_ urls: [URL], _ images: [DecodedImage?], in folder: String) {
        let prefix = folder.hasSuffix("/") ? folder : folder + "/"
        let blocked = urls.indices.contains { images[$0] == nil && urls[$0].path.hasPrefix(prefix) && InlineImageDecoder.isBlocked(urls[$0].path) }
        guard blocked else { return }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .inlineImagesFolderBlocked, object: nil, userInfo: ["folder": folder])
        }
    }
}
