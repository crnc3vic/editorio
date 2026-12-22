//
//  HTMLExportTests.swift
//  EditorioTests
//

@testable import Editorio
import XCTest

final class HTMLExportTests: XCTestCase {
    override func tearDown() {
        MarkdownParser.resetRustParserFlagForTesting()
        MarkdownParser.clearCache()
        super.tearDown()
    }

    /// The same HTML from both parsers.
    private func assertHTML(_ markdown: String, _ expected: String, line: UInt = #line) {
        for isRust in [true, false] {
            MarkdownParser.setRustParserEnabledForTesting(isRust)
            MarkdownParser.clearCache()
            XCTAssertEqual(HTMLPage.fragment(for: markdown).trimmingCharacters(in: .newlines), expected, isRust ? "Rust" : "cmark", line: line)
        }
    }

    func test_text() {
        assertHTML("Hello **bold** *it* ~~no~~ `a<b`", "<p>Hello <strong>bold</strong> <em>it</em> <del>no</del> <code>a&lt;b</code></p>")
        assertHTML("one\ntwo  \nthree", "<p>one\ntwo<br>\nthree</p>")
        assertHTML("5 < 6 & 7 > 2", "<p>5 &lt; 6 &amp; 7 &gt; 2</p>")
        assertHTML("", "")
        assertHTML("---", "<hr>")
        assertHTML("> quoted", "<blockquote>\n<p>quoted</p>\n</blockquote>")
    }

    func test_headings_getTheNamesOfGitHub() {
        assertHTML("# Get Started!\n\n## Usage\n\n## Usage", "<h1 id=\"get-started\">Get Started!</h1>\n<h2 id=\"usage\">Usage</h2>\n<h2 id=\"usage-1\">Usage</h2>")
    }

    func test_lists() {
        assertHTML("- a\n- b\n  - c", "<ul>\n<li>a</li>\n<li>b\n<ul>\n<li>c</li>\n</ul>\n</li>\n</ul>")
        assertHTML("3. a\n4. b", "<ol start=\"3\">\n<li>a</li>\n<li>b</li>\n</ol>")
        assertHTML("- [ ] a\n- [x] b", "<ul>\n<li class=\"task\"><input type=\"checkbox\" disabled> a</li>\n<li class=\"task\"><input type=\"checkbox\" disabled checked> b</li>\n</ul>")
    }

    func test_table_withAShortRow() {
        assertHTML("| a | b |\n| - | - |\n| 1 | **2** |\n| 3 |",
                   "<table>\n<thead>\n<tr><th>a</th><th>b</th></tr>\n</thead>\n<tbody>\n<tr><td>1</td><td><strong>2</strong></td></tr>\n<tr><td>3</td><td></td></tr>\n</tbody>\n</table>")
    }

    func test_alertAndCode() {
        assertHTML("> [!WARNING]\n> Stop", "<div class=\"alert warning\">\n<p class=\"alert-title\">Warning</p>\n<p>Stop</p>\n</div>")
        assertHTML("```c++ {1}\na<b\n```", "<pre><code class=\"language-c++\">a&lt;b\n</code></pre>")
        assertHTML("    plain", "<pre><code>plain\n</code></pre>")
    }

    func test_linksAndImages() {
        assertHTML("[a](https://x.y/?a=1&b=2 \"The \\\"t\\\"\")", "<p><a href=\"https://x.y/?a=1&amp;b=2\" title=\"The &quot;t&quot;\">a</a></p>")
        assertHTML("![alt *x*](p.png)", "<p><img src=\"p.png\" alt=\"alt x\"></p>")
    }

    /// Nothing from a document runs in the reader's browser.
    func test_noCodeFromTheDocument() {
        for source in [
            "<script>alert(1)</script>", "a <script>alert(1)</script> b", "<img src=x onerror=alert(1)>", "<b onclick=\"alert(1)\">x</b>",
            "[a](javascript:alert(1))", "[a](JaVaScRiPt:alert(1))", "[a](<java\tscript:alert(1)>)", "[a](&#106;avascript:alert(1))", "[a](vbscript:x)",
            "[a](data:text/html,<script>alert(1)</script>)", "<a href=\" javascript:alert(1)\">a</a>", "<iframe src=\"https://x.y\"></iframe>",
            "![a](javascript:alert(1))", "<style>body{display:none}</style>", "<svg onload=alert(1)>", "```\"><script>alert(1)</script>\nx\n```",
            "[a](https://x.y/\"onmouseover=\"alert(1))", "# <img src=x onerror=alert(1)>", "<details ontoggle=alert(1) open>x</details>",
        ] {
            for isRust in [true, false] {
                MarkdownParser.setRustParserEnabledForTesting(isRust)
                MarkdownParser.clearCache()
                let html = HTMLPage.fragment(for: source)
                // Parsed again, the page has only elements and attributes that this app writes.
                func check(_ nodes: [HTMLNode]) {
                    for case .element(let name, let attributes, let children) in nodes {
                        XCTAssertFalse(HTMLNames.hidden.contains(name), "\(source) → \(html)")
                        XCTAssertTrue(Set(attributes.keys).isSubset(of: ["href", "src", "alt", "title", "id", "class", "start", "type", "disabled", "checked"]), "\(source) → \(html)")
                        for address in [attributes["href"], attributes["src"]].compactMap({ $0 }) {
                            let plain = address.filter { !$0.isWhitespace }.lowercased()
                            XCTAssertFalse(plain.hasPrefix("javascript:") || plain.hasPrefix("vbscript:") || plain.hasPrefix("data:text"), "\(source) → \(html)")
                        }
                        check(children)
                    }
                }
                check(HTMLNode.tree(from: html))
                XCTAssertFalse(html.lowercased().contains("<script"), html)
            }
        }
    }

    func test_page_isWhole_andHoldsItsPictures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("editorio-html-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder.appendingPathComponent("my pics"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let picture = Data([0x89, 0x50, 0x4E, 0x47])
        try picture.write(to: folder.appendingPathComponent("my pics/a.png"))
        try Data("secret".utf8).write(to: folder.appendingPathComponent("key.txt"))
        let markdown = "---\ntitle: x\n---\n\n# A & B\n\n![one](my%20pics/a.png)\n![web](https://x.y/z.png)\n![none](gone.png)\n![text](key.txt)\n\n```swift\nlet a = \"é<\"\n```\n"
        let page = HTMLPage.page(for: markdown, name: "file", folder: folder)
        XCTAssertTrue(page.hasPrefix("<!DOCTYPE html>"))
        XCTAssertTrue(page.contains("<title>A &amp; B</title>"))
        XCTAssertTrue(page.contains("src=\"data:image/png;base64,\(picture.base64EncodedString())\""))
        XCTAssertTrue(page.contains("src=\"https://x.y/z.png\"") && page.contains("src=\"gone.png\"") && page.contains("src=\"key.txt\""))
        XCTAssertFalse(page.contains(Data("secret".utf8).base64EncodedString()), "only pictures go into the page")
        XCTAssertTrue(page.contains("<span class=\"k\">let</span>"), page)
        XCTAssertTrue(page.contains("é&lt;"))
        XCTAssertTrue(HTMLPage.page(for: "text", name: "my <file>", folder: nil).contains("<title>my &lt;file&gt;</title>"))
    }

    func test_longText_ends() {
        let long = String(repeating: "- item **b** `c`\n", count: 60_000)
        let start = Date()
        let html = HTMLPage.fragment(for: long)
        XCTAssertLessThan(Date().timeIntervalSince(start), 20)
        XCTAssertTrue(html.hasSuffix("<li>item <strong>b</strong> <code>c</code></li>\n</ul>\n"))
    }

    func test_write_makesTheFile_andReportsAFailure() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).html")
        defer { try? FileManager.default.removeItem(at: url) }
        let document = MarkdownDocument()
        try document.read(from: Data("# Title".utf8), ofType: MarkdownDocument.markdownTypeName)
        for (target, isGood) in [(url, true), (URL(fileURLWithPath: "/nowhere/x.html"), false)] {
            let done = expectation(description: target.path)
            HTMLExport.shared.write(document, to: target) { error in
                XCTAssertEqual(error == nil, isGood)
                done.fulfill()
            }
            wait(for: [done], timeout: 10)
        }
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains("<h1 id=\"title\">Title</h1>"))
    }
}
