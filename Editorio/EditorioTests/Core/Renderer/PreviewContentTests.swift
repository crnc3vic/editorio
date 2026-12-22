//
//  PreviewContentTests.swift
//  EditorioTests
//
//  HTML, alerts, front matter and quotes: what a reader sees, with both parsers.
//

@testable import Editorio
import XCTest

final class PreviewContentTests: XCTestCase {
    override func tearDown() { MarkdownParser.resetRustParserFlagForTesting() }

    private func render(_ markdown: String) -> NSAttributedString {
        MarkdownRenderer.render(MarkdownParser.parse(markdown)!)
    }

    /// The visible text of `markdown`, the same from both parsers.
    private func text(_ markdown: String, line: UInt = #line) -> String {
        var results: [String] = []
        for isRust in [true, false] {
            MarkdownParser.setRustParserEnabledForTesting(isRust)
            MarkdownParser.clearCache()
            results.append(render(markdown).string.trimmingCharacters(in: .newlines))
        }
        XCTAssertEqual(results[0], results[1], "the parsers differ", line: line)
        return results[0]
    }

    private func attribute<T>(_ key: NSAttributedString.Key, of part: String, in markdown: String) -> T? {
        let result = render(markdown)
        let range = (result.string as NSString).range(of: part)
        guard range.location != NSNotFound else { return nil }
        return result.attribute(key, at: range.location, effectiveRange: nil) as? T
    }

    // MARK: HTML

    func test_htmlBlocks_showTheirContent() {
        XCTAssertEqual(text("<div>Injected <b>HTML</b> content</div>"), "Injected HTML content")
        XCTAssertEqual(text("<h1 align=\"center\">Editorio</h1>\n\ntext"), "Editorio\n\ntext")
        XCTAssertEqual(text("<p>one\n  two</p>"), "one two")
        XCTAssertEqual(text("<p>one<p>two"), "one\n\ntwo")
        XCTAssertEqual(text("<ul><li>a<li>b</ul>"), "•  a\n•  b")
        XCTAssertEqual(text("<ol start=3><li>a</li></ol>"), "3. a")
        XCTAssertEqual(text("<pre><code class=\"language-swift\">let a = 1 &lt; 2\n  b</code></pre>").trimmingCharacters(in: .whitespacesAndNewlines), "let a = 1 < 2\n  b")
        XCTAssertEqual(text("<blockquote><p>quoted</p></blockquote>"), "quoted")
        XCTAssertEqual(text("<dl><dt>Term</dt><dd>Meaning</dd></dl>"), "Term\n\nMeaning")
    }

    func test_details_showsSummaryAndMarkdownInside() {
        let shown = text("<details>\n<summary>More <i>info</i></summary>\n\nSome **bold** text\n\n</details>\n\nafter")
        XCTAssertEqual(shown, "More info\n\nSome bold text\n\nafter")
    }

    func test_htmlTable() {
        let shown = text("<table><tr><th>A</th><th>B</th></tr><tr><td>1</td><td><p>2</p><p>3</p></td></tr></table>")
        XCTAssertEqual(shown, "A\nB\n1\n2\n3")
        XCTAssertEqual(text("<table><caption>Name</caption><tr><td colspan=2>x</td></tr></table>"), "Name\n\nx")
        XCTAssertEqual(text("<table></table>\n\nx"), "x")
    }

    func test_inlineHTML() {
        XCTAssertEqual(text("a <b>bold</b> <kbd>⌘</kbd>K<br>next"), "a bold  ⌘ K\nnext")
        XCTAssertEqual(text("H<sub>2</sub>O and x<sup>2</sup>, 1<sup>st</sup>"), "H₂O and x², 1st")
        XCTAssertEqual(text("never <b>closed *it*"), "never closed it")
        XCTAssertEqual(text("stray</b> end"), "stray end")
        XCTAssertEqual(text("a <!-- hidden --> b"), "a  b")
        let font: NSFont? = attribute(.font, of: "bold", in: "a <strong>bold</strong>")
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
        let link: String? = attribute(.editorioLinkURL, of: "here", in: "<a href=\"https://a.b?x=1&amp;y=2\">here</a> ok")
        XCTAssertEqual(link, "https://a.b?x=1&y=2")
    }

    func test_placeholdersThatLookLikeTags_stayReadable() {
        XCTAssertEqual(text("clone <your-name> and Vec<T> here"), "clone <your-name> and Vec<T> here")
    }

    func test_whatIsNoText_neverShows() {
        for source in ["<script>alert('x')</script>", "<style>p { color: red }</style>", "<!-- note\n\nmore -->",
                       "<svg><text>drawing</text></svg>", "<iframe src=\"https://a.b\">frame</iframe>"] {
            XCTAssertEqual(text(source + "\n\nafter"), "after", source)
        }
        XCTAssertEqual(text("<img src=x onerror=\"alert('xss')\">").contains("onerror"), false)
        XCTAssertEqual(text("a <script>evil()</script> b"), "a  b")
    }

    func test_images_showTheirAltText() {
        XCTAssertEqual(text("<p align=\"center\"><img src=\"https://a.b/logo.png\" alt=\"The logo\"></p>"), "🖼 The logo")
        XCTAssertEqual(text("![Build](https://a.b/badge.svg)"), "🖼 Build")
        XCTAssertEqual(text("![](https://a.b/badge.svg)"), "🖼 https://a.b/badge.svg")
        let source: String? = attribute(.editorioImageSource, of: "🖼", in: "<img src=\"a/b.png\">")
        XCTAssertEqual(source, "a/b.png")
    }

    func test_brokenHTML_neverStops() {
        for source in ["<", "<a", "<a href=", "<a href=\"", "<div", "</", "</>", "<!--", "<!", "<?", "<b><i></b></i>", "&#xFFFFFFFF;", "<p>&#0;&bogus;&", "<td>x", "<li>x", "<a b=c/>"] {
            _ = render(source)
            _ = HTMLNode.tree(from: source)
        }
        _ = render(String(repeating: "<div>", count: 5000) + "deep")
        _ = render("x " + String(repeating: "<b>", count: 5000) + "deep")
        XCTAssertTrue(text("<div>\n" + String(repeating: "<div>", count: 300) + "deep").contains("deep"))
    }

    func test_brokenHTML_isFast() {
        for piece in ["<a ", "<a =\"", "<a =\">", "<a ='><b ", "<!--", "<!", "<", "</", "</b>", "<b>", "<li>", "<b></i>", "<td>", "<script>", "&", "&amp", "<a b=c ", "<p><li>"] {
            for end in ["", "\"", "'>", ">"] {
                /// Processor time, so other work on the machine does not count.
                func time(_ length: Int) -> Double {
                    let source = "<div>\n" + String(repeating: piece, count: length / piece.utf8.count) + end
                    let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
                    _ = HTMLNode.tree(from: source)
                    return Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e9
                }
                let (short, long) = (time(20_000), time(80_000))
                XCTAssertLessThan(long, max(0.5, short * 8), "\(piece) … \(end): \(short) s and \(long) s")
            }
        }
    }

    func test_aTagWithAnOpenQuote_takesNoTextAway() {
        XCTAssertEqual(text("<div>\n<a href=\"x>one</a> <b>two</b>\n</div>"), "one two")
        XCTAssertEqual(text("<div>\na < b and <b>c</b> <i"), "a < b and c <i")
    }

    func test_htmlHeading_keepsScrollSyncAnchorsInStep() {
        let source = "<h1>Logo</h1>\n\n# One\n\n## Two"
        var anchors = 0
        let result = render(source)
        result.enumerateAttribute(.editorioHeadingAnchor, in: NSRange(location: 0, length: result.length)) { value, _, _ in if value != nil { anchors += 1 } }
        XCTAssertEqual(anchors, MarkdownHeadingScan.headings(in: source as NSString).count)
    }

    // MARK: Alerts and quotes

    func test_alerts() {
        XCTAssertEqual(text("> [!NOTE]\n> Useful."), "ⓘ Note\nUseful.")
        XCTAssertEqual(text("> [!WARNING]\n>\n> one\n>\n> two"), "⚠\u{FE0E} Warning\none\n\ntwo")
        XCTAssertEqual(text("> [!tip]- My *own* title\n> - a\n> - b"), "✦ My own title\n•  a\n•  b")
        XCTAssertEqual(text("> [!CAUTION]"), "⊘ Caution")
        XCTAssertEqual(text("> [!NOPE]\n> x"), "[!NOPE] x")
        XCTAssertEqual(text("> plain [!NOTE]"), "plain [!NOTE]")
        let color: NSColor? = attribute(.foregroundColor, of: "Note", in: "> [!NOTE]\n> Useful.")
        XCTAssertEqual(color, Alert.note.color(onDark: ThemeManager.shared.currentTheme.backgroundColor.isDark))
    }

    /// App Store review: a fenced block or a link in a quote took the quote's colour.
    func test_quote_keepsTheColoursOfWhatIsInIt() {
        let source = "> text [link](https://a.b) `code`\n>\n> ```swift\n> let value = \"text\"\n> ```"
        let theme = ThemeManager.shared.currentTheme
        XCTAssertEqual(attribute(.foregroundColor, of: "text ", in: source), theme.blockquoteColor)
        XCTAssertEqual(attribute(.foregroundColor, of: "link", in: source), theme.linkColor)
        XCTAssertEqual(attribute(.foregroundColor, of: "code", in: source), theme.codeTextColor)
        let plain: NSColor? = attribute(.foregroundColor, of: "let value", in: "```swift\nlet value = \"text\"\n```")
        XCTAssertEqual(attribute(.foregroundColor, of: "let value", in: source), plain)
    }

    func test_nestedQuote_hasTwoBars_andTablesInAQuoteWork() {
        let nested: NSParagraphStyle? = attribute(.paragraphStyle, of: "inner", in: "> outer\n>\n> > inner")
        XCTAssertEqual(nested?.textBlocks.count, 2)
        let cell: NSParagraphStyle? = attribute(.paragraphStyle, of: "one", in: "> | a |\n> | --- |\n> | one |")
        XCTAssertEqual(cell?.textBlocks.count, 2)
        XCTAssertTrue(cell?.textBlocks.last is NSTextTableBlock)
    }

    /// Lays the text out as the preview does and gives the lines and the widest place reached.
    private func layout(_ markdown: String, width: CGFloat) -> (lines: Int, right: CGFloat) {
        let storage = NSTextStorage(attributedString: render(markdown))
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        var lines = 0
        var right: CGFloat = 0
        manager.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: manager.numberOfGlyphs)) { _, used, _, _, _ in
            lines += 1
            right = max(right, used.maxX)
        }
        return (lines, right)
    }

    func test_quotesAndAlerts_useTheWholeWidth_andStayInside() {
        XCTAssertEqual(layout("> A quote with a few words in it.", width: 400).lines, 1)
        XCTAssertEqual(layout("> [!TIP]\n> An alert with a few words.", width: 400).lines, 2)
        XCTAssertEqual(layout("> > > Three levels of quotes.", width: 400).lines, 1)
        let long = String(repeating: "word ", count: 100)
        for source in ["> \(long)", "> > \(long)", "> [!NOTE]\n> \(long)", "> - \(long)", "> ```\n> \(long)\n> ```"] {
            let result = layout(source, width: 300)
            XCTAssertLessThanOrEqual(result.right, 300.5, source)
            XCTAssertLessThan(result.lines, 25, source)
        }
    }

    func test_largeDocument_drawsBarsAsCharacters() {
        let filler = String(repeating: "word ", count: 25_000)
        let result = render(filler + "\n\n> quoted\n>\n> | a |\n> | --- |\n> | cell |\n\n> [!NOTE]\n> alert")
        XCTAssertTrue(result.string.contains("│ quoted"))
        XCTAssertTrue(result.string.contains("│ alert"))
        XCTAssertTrue(result.string.contains("cell"))
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            XCTAssertTrue((value as? NSParagraphStyle)?.textBlocks.isEmpty ?? true)
        }
    }

    // MARK: Front matter

    private func fields(_ text: String) -> [String]? {
        FrontMatter(in: text)?.fields.map { "\($0.name)=\($0.value)" }
    }

    func test_frontMatter_isATable() {
        XCTAssertEqual(text("---\ntitle: \"My page\"\ntags: [a, 'b']\n---\n# Heading"), "title\nMy page\ntags\na, b\n\n\nHeading")
        XCTAssertEqual(fields("---\r\ntitle: x\r\n---\r\nbody"), ["title=x"])
        XCTAssertEqual(fields("\u{FEFF}---\ntitle: x\n...\n"), ["title=x"])
        XCTAssertEqual(fields("+++\ntitle = \"x\"\n[params]\na = 1\n+++"), ["title=x", "a=1"])
        XCTAssertEqual(fields("---\ntags:\n  - one\n  - two\ntext: >\n  long\n  text\n# comment\nurl: https://a.b\n---"),
                       ["tags=one, two", "text=long text", "url=https://a.b"])
        XCTAssertEqual(fields("---\nempty:\n---"), ["empty="])
    }

    func test_whatIsNoFrontMatter() {
        for source in ["---\n\ntext\n\n---", "---\n---\n", "---\njust text\n---", "---\ntitle: x", "----\na: b\n----", " ---\na: b\n---",
                       "# T\n---\na: b\n---", "---\nhttps://a.b\n---", "---\n- item\n---", "", "---"] {
            XCTAssertNil(fields(source), source)
        }
        XCTAssertEqual(text("---\na: 1\n---\n---\nb: 2\n---").contains("b: 2"), true, "only the first block is settings")
    }

    func test_frontMatter_commentsAreNoHeadings() {
        let source = "---\n# comment\ntitle: ä😀\n---\n# Real"
        let headings = MarkdownHeadingScan.headings(in: source as NSString)
        XCTAssertEqual(headings.map(\.title), ["Real"])
        XCTAssertEqual(headings.first?.offset, (source as NSString).range(of: "# Real").location)
    }

    // MARK: Marks for the preview

    func test_tasksAreNumbered_andCodeCarriesItsSource() {
        let result = render("- [ ] a\n  - [x] b\n\n> - [ ] c\n\n```\ncode\n```\n\n```\ncode\n```")
        var tasks: [Int] = []
        var blocks: [String] = []
        let all = NSRange(location: 0, length: result.length)
        result.enumerateAttribute(.editorioTask, in: all) { value, _, _ in if let value = value as? Int { tasks.append(value) } }
        result.enumerateAttribute(.editorioCode, in: all) { value, _, _ in if let value = value as? CodeSource { blocks.append(value.text) } }
        XCTAssertEqual(tasks, [0, 1, 2])
        XCTAssertEqual(blocks, ["code\n", "code\n"])
    }
}
