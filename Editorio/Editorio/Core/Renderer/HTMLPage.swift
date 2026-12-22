//
//  HTMLPage.swift
//  Editorio
//
//  A whole page in one file: the document, its pictures and its look, for light and dark.
//

import EditorioCoreFFI
import Foundation

enum HTMLPage {
    /// Pictures larger than this stay links, so the page can still be mailed and opened.
    static let maxEmbeddedBytes = 40 * 1024 * 1024

    /// - Parameters:
    ///   - name: the title when the document has no heading.
    ///   - folder: the document's folder, for pictures with a relative address.
    static func page(for markdown: String, name: String, folder: URL?) -> String {
        let document = MarkdownParser.parse(markdown) ?? MarkdownAST(type: .document)
        var writer = HTMLWriter()
        var room = maxEmbeddedBytes
        var embedded: [String: String] = [:]
        writer.image = { address in
            if let known = embedded[address] { return known }
            guard let data = picture(address, folder: folder, room: &room) else { return address }
            embedded[address] = data
            return data
        }
        writer.code = highlighted
        let body = writer.body(of: document)
        let title = firstHeading(in: document) ?? name
        return """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>\(HTMLWriter.escape(title))</title>
        <style>
        \(style)
        </style>
        </head>
        <body>
        <main>
        \(body)</main>
        </body>
        </html>

        """
    }

    /// Only the HTML of the text, for a web page or a mail program that brings its own look.
    static func fragment(for markdown: String) -> String {
        let writer = HTMLWriter()
        return writer.body(of: MarkdownParser.parse(markdown) ?? MarkdownAST(type: .document))
    }

    private static func firstHeading(in document: MarkdownAST) -> String? {
        let title = document.children.first { $0.type == .heading }?.plainText.trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }

    // MARK: Pictures

    private static let types = [
        "png": "image/png", "jpg": "image/jpeg", "jpeg": "image/jpeg", "gif": "image/gif", "webp": "image/webp",
        "svg": "image/svg+xml", "avif": "image/avif", "bmp": "image/bmp", "ico": "image/x-icon",
    ]

    /// The picture as a `data:` address, or nil when it is on the web, unreadable or too big.
    private static func picture(_ address: String, folder: URL?, room: inout Int) -> String? {
        let path = address.split(separator: "?").first.map(String.init) ?? address
        guard let url = [address, path].lazy.compactMap({ InlineImages.resolve($0, baseURL: folder) })
                .first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let type = types[url.pathExtension.lowercased()],
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              let size = values.fileSize, size <= room, let data = try? Data(contentsOf: url) else { return nil }
        room -= data.count
        return "data:\(type);base64,\(data.base64EncodedString())"
    }

    // MARK: Code

    /// Code longer than this stays one colour: each token would become an element of the page.
    private static let maxColouredBytes = 200_000

    private static func highlighted(_ code: String, _ language: String?) -> String {
        guard let language, code.utf8.count <= maxColouredBytes else { return HTMLWriter.escape(code) }
        let bytes = Array(code.utf8)
        var html = ""
        var end = 0
        func text(_ range: Range<Int>) -> String { HTMLWriter.escape(String(decoding: bytes[range], as: UTF8.self)) }
        let spans = RustSyntaxHighlighter().highlightSpans(in: code, language: language)
        for span in spans.sorted(by: { $0.byteRange.lowerBound < $1.byteRange.lowerBound }) {
            let range = Int(span.byteRange.lowerBound)..<Int(span.byteRange.upperBound)
            guard let name = className(span.kind), range.lowerBound >= end, range.upperBound <= bytes.count, !range.isEmpty else { continue }
            html += text(end..<range.lowerBound) + "<span class=\"\(name)\">" + text(range) + "</span>"
            end = range.upperBound
        }
        return html + text(end..<bytes.count)
    }

    private static func className(_ kind: HighlightKind) -> String? {
        switch kind {
        case .keyword, .operator, .tag: return "k"
        case .string: return "s"
        case .comment: return "c"
        case .number, .constant: return "n"
        case .function, .builtin: return "f"
        case .type, .attribute, .property: return "t"
        default: return nil
        }
    }

    // MARK: Look

    private static let style = """
    :root { --text: #1f2328; --soft: #59636e; --page: #fff; --box: #f6f8fa; --line: #d1d9e0; --link: #0969da;
      --note: #0969da; --tip: #1a7f37; --important: #8250df; --warning: #9a6700; --caution: #d1242f;
      --k: #cf222e; --s: #0a3069; --c: #59636e; --n: #0550ae; --f: #8250df; --t: #953800; }
    @media (prefers-color-scheme: dark) { :root { --text: #f0f6fc; --soft: #9198a1; --page: #0d1117; --box: #151b23; --line: #3d444d; --link: #4493f8;
      --note: #4493f8; --tip: #3fb950; --important: #ab7df8; --warning: #d29922; --caution: #f85149;
      --k: #ff7b72; --s: #a5d6ff; --c: #9198a1; --n: #79c0ff; --f: #d2a8ff; --t: #ffa657; } }
    * { box-sizing: border-box; }
    body { margin: 0; background: var(--page); color: var(--text); font: 16px/1.6 -apple-system, "Segoe UI", Helvetica, Arial, sans-serif; overflow-wrap: break-word; }
    main { max-width: 46em; margin: 0 auto; padding: 2.5em 1.25em; }
    h1, h2, h3, h4, h5, h6 { line-height: 1.25; margin: 1.6em 0 .6em; }
    h1 { font-size: 2em; } h2 { font-size: 1.5em; } h3 { font-size: 1.25em; }
    main > :first-child { margin-top: 0; }
    p, ul, ol, blockquote, pre, table, .alert { margin: 0 0 1em; }
    li > ul, li > ol { margin-bottom: 0; }
    a { color: var(--link); }
    img { max-width: 100%; height: auto; }
    hr { border: 0; border-top: 1px solid var(--line); margin: 2em 0; }
    code { font: .875em/1.45 ui-monospace, "SF Mono", Menlo, Consolas, monospace; background: var(--box); padding: .15em .35em; border-radius: 5px; }
    pre { background: var(--box); padding: 1em; border-radius: 8px; overflow-x: auto; }
    pre code { background: none; padding: 0; }
    blockquote { border-left: 4px solid var(--line); padding: 0 1em; color: var(--soft); }
    table { border-collapse: collapse; display: block; max-width: 100%; overflow-x: auto; }
    th, td { border: 1px solid var(--line); padding: .4em .8em; text-align: left; vertical-align: top; }
    th { background: var(--box); }
    li.task { list-style: none; } li.task > input { margin: 0 .3em 0 -1.4em; }
    .alert { border-left: 4px solid var(--kind); padding: 0 1em; }
    .alert-title { color: var(--kind); font-weight: 600; margin-bottom: .4em; }
    .alert > :last-child, blockquote > :last-child { margin-bottom: 0; }
    .note { --kind: var(--note); } .tip { --kind: var(--tip); } .important { --kind: var(--important); }
    .warning { --kind: var(--warning); } .caution { --kind: var(--caution); }
    .k { color: var(--k); } .s { color: var(--s); } .c { color: var(--c); } .n { color: var(--n); } .f { color: var(--f); } .t { color: var(--t); }
    @media print { main { max-width: none; padding: 0; } pre, table, img, .alert { break-inside: avoid; } }
    """
}
