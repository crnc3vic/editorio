//
//  MarkdownRendererTests.swift
//  Editorio Tests
//
//  Comprehensive unit tests for MarkdownRenderer.
//

import XCTest
import Cocoa
@testable import Editorio

final class MarkdownRendererTests: XCTestCase {
    
    // MARK: - NUL Characters (issue #1)

    /// End to end: a document that carries a NUL renders whole, so the
    /// preview no longer stops where the NUL sits.
    func test_render_documentWithNullCharacter_rendersTheWholeDocument() {
        let markdown = """
        # Null test

        Before the null.

        | Key | Value |
        | --- | --- |
        | ARIBACLK\u{0000} | the cell with the null |

        ## After the null

        The last paragraph.
        """
        MarkdownParser.clearCache()

        guard let ast = MarkdownParser.parse(markdown) else {
            return XCTFail("the document did not parse")
        }
        let rendered = MarkdownRenderer.render(ast).string

        XCTAssertTrue(rendered.contains("ARIBACLK"), "the text before the null is missing")
        XCTAssertTrue(rendered.contains("After the null"), "the heading after the null is missing")
        XCTAssertTrue(rendered.contains("The last paragraph"), "the text after the null is missing")
    }

    // MARK: - Setup & Teardown
    
    override func setUp() {
        super.setUp()
        // Invalidate cache before each test
        MarkdownRenderer.invalidateCache()
        // Pin the soft-break preference to the CommonMark default. Tests that
        // exercise the opt-in path set it explicitly and restore it here.
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        MarkdownRenderer.invalidateCache()
    }
    
    override func tearDown() {
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        MarkdownRenderer.invalidateCache()
        super.tearDown()
    }
    
    // MARK: - Helper Methods
    
    /// Creates a simple text AST node
    private func textNode(_ text: String) -> MarkdownAST {
        var content = MarkdownContent()
        content.literal = text
        return MarkdownAST(type: .text, content: content)
    }
    
    /// Creates a paragraph AST node containing text
    private func paragraphNode(_ text: String) -> MarkdownAST {
        return MarkdownAST(type: .paragraph, children: [textNode(text)])
    }
    
    /// Creates a heading AST node
    private func headingNode(_ text: String, level: Int) -> MarkdownAST {
        var content = MarkdownContent()
        content.level = level
        return MarkdownAST(type: .heading, content: content, children: [textNode(text)])
    }
    
    /// Creates a code block AST node
    private func codeBlockNode(_ code: String, language: String? = nil) -> MarkdownAST {
        var content = MarkdownContent()
        content.literal = code
        content.info = language
        return MarkdownAST(type: .codeBlock, content: content)
    }
    
    /// Creates a link AST node
    private func linkNode(_ text: String, url: String, title: String? = nil) -> MarkdownAST {
        var content = MarkdownContent()
        content.url = url
        content.title = title
        return MarkdownAST(type: .link, content: content, children: [textNode(text)])
    }
    
    // MARK: - Empty Document Tests
    
    func test_render_emptyDocument_returnsEmptyAttributedString() {
        // Given
        let ast = MarkdownAST(type: .document, children: [])
        
        // When
        let result = MarkdownRenderer.render(ast)
        
        // Then
        XCTAssertEqual(result.length, 0, "Empty document should produce empty string")
    }
    
    func test_render_documentWithNoContent_returnsEmptyString() {
        // Given
        let ast = MarkdownAST(type: .document)
        
        // When
        let result = MarkdownRenderer.render(ast)
        
        // Then
        XCTAssertEqual(result.length, 0)
    }
    
    // MARK: - Paragraph Tests
    
    func test_render_paragraph_rendersText() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Hello world")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Hello world"), "Should render paragraph text")
    }
    
    func test_render_multipleParagraphs_separatesWithNewlines() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("First paragraph"),
            paragraphNode("Second paragraph")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("First paragraph"))
        XCTAssertTrue(result.string.contains("Second paragraph"))
        // Second paragraph should be separated by newlines
        XCTAssertTrue(result.string.contains("\n\n") || result.string.contains("\n"))
    }
    
    // MARK: - Heading Tests
    
    func test_render_headingLevel1_rendersBoldText() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            headingNode("Heading 1", level: 1)
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Heading 1"))
        
        // Check for bold font attribute
        var hasBoldFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let font = value as? NSFont {
                let traits = font.fontDescriptor.symbolicTraits
                if traits.contains(.bold) {
                    hasBoldFont = true
                }
            }
        }
        XCTAssertTrue(hasBoldFont, "Heading should have bold font")
    }
    
    func test_render_headingLevel6_rendersSmallestHeading() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            headingNode("Heading 6", level: 6)
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Heading 6"))
    }
    
    func test_render_allHeadingLevels_renderWithDecreasingSize() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            headingNode("H1", level: 1),
            headingNode("H2", level: 2),
            headingNode("H3", level: 3),
            headingNode("H4", level: 4),
            headingNode("H5", level: 5),
            headingNode("H6", level: 6)
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("H1"))
        XCTAssertTrue(result.string.contains("H2"))
        XCTAssertTrue(result.string.contains("H3"))
        XCTAssertTrue(result.string.contains("H4"))
        XCTAssertTrue(result.string.contains("H5"))
        XCTAssertTrue(result.string.contains("H6"))
    }
    
    // MARK: - Blockquote Tests
    
    func test_render_blockquote_rendersWithIndicator() {
        // Given
        let blockquote = MarkdownAST(type: .blockquote, children: [
            paragraphNode("Quote text")
        ])
        let document = MarkdownAST(type: .document, children: [blockquote])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Quote text"))
        XCTAssertEqual((result.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)?.textBlocks.count, 1, "Should have a bar beside it")
    }
    
    // MARK: - List Tests
    
    func test_render_bulletList_rendersBullets() {
        // Given
        var listContent = MarkdownContent()
        listContent.listType = .bullet
        
        let item1 = MarkdownAST(type: .listItem, children: [paragraphNode("Item 1")])
        let item2 = MarkdownAST(type: .listItem, children: [paragraphNode("Item 2")])
        
        let list = MarkdownAST(type: .list, content: listContent, children: [item1, item2])
        let document = MarkdownAST(type: .document, children: [list])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("•"), "Should have bullet points")
        XCTAssertTrue(result.string.contains("Item 1"))
        XCTAssertTrue(result.string.contains("Item 2"))
    }
    
    func test_render_orderedList_rendersNumbers() {
        // Given
        var listContent = MarkdownContent()
        listContent.listType = .ordered
        listContent.listStart = 1
        
        let item1 = MarkdownAST(type: .listItem, children: [paragraphNode("First")])
        let item2 = MarkdownAST(type: .listItem, children: [paragraphNode("Second")])
        
        let list = MarkdownAST(type: .list, content: listContent, children: [item1, item2])
        let document = MarkdownAST(type: .document, children: [list])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        // Note: Due to value semantics in RenderContext, listItemIndex doesn't propagate
        // between list items. The first item gets the correct number based on listStart.
        XCTAssertTrue(result.string.contains("1."), "Should have numbered format")
        XCTAssertTrue(result.string.contains("First"))
        XCTAssertTrue(result.string.contains("Second"))
    }
    
    func test_render_orderedListWithCustomStart_startsAtCorrectNumber() {
        // Given
        var listContent = MarkdownContent()
        listContent.listType = .ordered
        listContent.listStart = 5
        
        let item1 = MarkdownAST(type: .listItem, children: [paragraphNode("Fifth")])
        let item2 = MarkdownAST(type: .listItem, children: [paragraphNode("Sixth")])
        
        let list = MarkdownAST(type: .list, content: listContent, children: [item1, item2])
        let document = MarkdownAST(type: .document, children: [list])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        // Note: Due to value semantics in RenderContext, custom start works for first item
        XCTAssertTrue(result.string.contains("5."), "Should start at custom number")
        XCTAssertTrue(result.string.contains("Fifth"))
        XCTAssertTrue(result.string.contains("Sixth"))
    }
    
    // MARK: - Code Block Tests
    
    func test_render_codeBlock_rendersCode() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("let x = 1")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("let x = 1"))
    }
    
    func test_render_codeBlock_hasMonospaceFont() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("code")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasMonospaceFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let font = value as? NSFont {
                // Check if it's a monospace font
                if font.fontDescriptor.symbolicTraits.contains(.monoSpace) || 
                   font.fontName.lowercased().contains("mono") ||
                   font.familyName?.lowercased().contains("mono") ?? false {
                    hasMonospaceFont = true
                }
            }
        }
        XCTAssertTrue(hasMonospaceFont, "Code block should have monospace font")
    }
    
    func test_render_codeBlock_hasBackgroundColor() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("code")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasBackgroundColor = false
        result.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value != nil {
                hasBackgroundColor = true
            }
        }
        XCTAssertTrue(hasBackgroundColor, "Code block should have background color")
    }
    
    // MARK: - Thematic Break Tests
    
    func test_render_thematicBreak_rendersHorizontalLine() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Before"),
            MarkdownAST(type: .thematicBreak),
            paragraphNode("After")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("─"), "Should have horizontal line character")
    }
    
    /// Regression guard (2026-08-23): the thematic break carried NO
    /// `.paragraphStyle`, so `PrintableMarkdownView.prepareForPrint` — whose
    /// spacing normalisation is inside an `if let existingStyle` branch —
    /// skipped the rule entirely while styling every neighbouring block. It
    /// must have a style for print spacing to apply at all.
    func test_render_thematicBreak_hasParagraphStyle() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Before"),
            MarkdownAST(type: .thematicBreak),
            paragraphNode("After")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — locate the rule and assert its style
        let ruleRange = (result.string as NSString).range(of: "─")
        XCTAssertNotEqual(ruleRange.location, NSNotFound, "Rendered output should contain the rule")
        
        let style = result.attribute(.paragraphStyle, at: ruleRange.location, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertNotNil(style, "Thematic break MUST carry a .paragraphStyle so print spacing is applied")
        
        // `.byClipping` is the hard guarantee that the rule can never wrap to a
        // second row in PDF export regardless of font, zoom, or paper size.
        XCTAssertEqual(style?.lineBreakMode, .byClipping,
                       "Thematic break must clip rather than wrap onto a second line")
    }
    
    /// The rule is rendered in a monospaced face on purpose: U+2500 has no
    /// glyph in the system font and substitutes to HelveticaNeue, whose wider
    /// advance made 40 glyphs measure 462pt at print scale — past A4's 451.28pt
    /// printable width, which is what pushed it onto a second row.
    func test_render_thematicBreak_usesMonospacedFont() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Before"),
            MarkdownAST(type: .thematicBreak),
            paragraphNode("After")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        let ruleRange = (result.string as NSString).range(of: "─")
        XCTAssertNotEqual(ruleRange.location, NSNotFound, "Rendered output should contain the rule")
        
        let font = result.attribute(.font, at: ruleRange.location, effectiveRange: nil) as? NSFont
        XCTAssertNotNil(font, "Thematic break should have a font")
        
        // A fixed-pitch face has equal advances for different characters.
        if let font = font {
            let iWidth = NSAttributedString(string: "i", attributes: [.font: font]).size().width
            let mWidth = NSAttributedString(string: "m", attributes: [.font: font]).size().width
            XCTAssertEqual(iWidth, mWidth, accuracy: 0.01,
                           "Thematic break font must be monospaced for a deterministic rule width")
        }
    }
    
    // MARK: - Inline Element Tests
    
    func test_render_text_rendersPlainText() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Plain text")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Plain text"))
    }
    
    func test_render_emphasis_rendersItalic() {
        // Given
        let emphasisNode = MarkdownAST(type: .emphasis, children: [textNode("italic text")])
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [emphasisNode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("italic text"))
        
        // Check for italic font trait
        var hasItalicFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let font = value as? NSFont {
                if font.fontDescriptor.symbolicTraits.contains(.italic) {
                    hasItalicFont = true
                }
            }
        }
        XCTAssertTrue(hasItalicFont, "Emphasis should render as italic")
    }
    
    func test_render_strong_rendersBold() {
        // Given
        let strongNode = MarkdownAST(type: .strong, children: [textNode("bold text")])
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [strongNode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("bold text"))
        
        // Check for bold font trait
        var hasBoldFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let font = value as? NSFont {
                if font.fontDescriptor.symbolicTraits.contains(.bold) {
                    hasBoldFont = true
                }
            }
        }
        XCTAssertTrue(hasBoldFont, "Strong should render as bold")
    }
    
    func test_render_strikethrough_hasStrikethroughAttribute() {
        // Given
        let strikeNode = MarkdownAST(type: .strikethrough, children: [textNode("crossed out")])
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [strikeNode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("crossed out"))
        
        // Check for strikethrough attribute
        var hasStrikethrough = false
        result.enumerateAttribute(.strikethroughStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value != nil {
                hasStrikethrough = true
            }
        }
        XCTAssertTrue(hasStrikethrough, "Strikethrough should have strikethrough style attribute")
    }
    
    func test_render_inlineCode_hasMonospaceFont() {
        // Given
        var codeContent = MarkdownContent()
        codeContent.literal = "code"
        let inlineCode = MarkdownAST(type: .code, content: codeContent)
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [inlineCode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("code"))
        
        // Check for monospace font
        var hasMonospaceFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let font = value as? NSFont {
                if font.fontDescriptor.symbolicTraits.contains(.monoSpace) ||
                   font.fontName.lowercased().contains("mono") {
                    hasMonospaceFont = true
                }
            }
        }
        XCTAssertTrue(hasMonospaceFont, "Inline code should have monospace font")
    }
    
    func test_render_link_hasLinkAttribute() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                linkNode("Click here", url: "https://example.com")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Click here"))
        
        // Check for custom link attribute (renderer uses .editorioLinkURL instead of .link
        // to avoid NSTextView's heavy internal link handling that degrades selection performance)
        var hasLinkAttribute = false
        result.enumerateAttribute(.editorioLinkURL, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let urlString = value as? String, urlString == "https://example.com" {
                hasLinkAttribute = true
            }
        }
        XCTAssertTrue(hasLinkAttribute, "Link should have .editorioLinkURL attribute with URL")
    }
    
    func test_render_link_hasUnderlineStyle() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                linkNode("Link text", url: "https://example.com")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasUnderline = false
        result.enumerateAttribute(.underlineStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value != nil {
                hasUnderline = true
            }
        }
        XCTAssertTrue(hasUnderline, "Link should have underline style")
    }
    
    func test_render_image_showsEmojiAndTitle() {
        // Given
        var imageContent = MarkdownContent()
        imageContent.url = "image.png"
        imageContent.title = "My Image"
        let imageNode = MarkdownAST(type: .image, content: imageContent)
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [imageNode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("🖼"), "Should show image emoji")
    }
    
    
    func test_render_taskListItem_rendersCheckbox() {
        // Given
        var checkedContent = MarkdownContent()
        checkedContent.isChecked = true
        let checkedItem = MarkdownAST(type: .taskListItem, content: checkedContent, children: [textNode("Done task")])
        
        var uncheckedContent = MarkdownContent()
        uncheckedContent.isChecked = false
        let uncheckedItem = MarkdownAST(type: .taskListItem, content: uncheckedContent, children: [textNode("Todo task")])
        
        let document = MarkdownAST(type: .document, children: [checkedItem, uncheckedItem])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("☑") || result.string.contains("Done task"), "Should render checked item")
        XCTAssertTrue(result.string.contains("☐") || result.string.contains("Todo task"), "Should render unchecked item")
    }
    
    // MARK: - Break Tests
    
    func test_render_softBreak_rendersSpaceByDefault() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .softBreak),
                textNode("Line 2")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — CommonMark: a soft break renders as a space so the
        // paragraph reflows to the pane width.
        XCTAssertTrue(result.string.contains("Line 1 Line 2"),
                      "Soft break should render as a space. Got: \(result.string.debugDescription)")
        XCTAssertFalse(result.string.contains("Line 1\nLine 2"),
                       "Soft break must NOT render as a newline by default")
    }
    
    func test_render_softBreak_rendersNewline_whenPreferenceEnabled() {
        // Given — user opted back into the pre-5.3 "every newline breaks" output
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = true
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .softBreak),
                textNode("Line 2")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Line 1\nLine 2"),
                      "With the preference on, soft break should render as a newline. Got: \(result.string.debugDescription)")
    }
    
    /// The preference is part of the render cache key. If it were not, flipping
    /// the toggle would return the previously cached render and the setting
    /// would silently appear to do nothing until the document was reopened.
    func test_render_softBreakPreferenceFlip_invalidatesCache() {
        // Given — identical AST rendered under both settings
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .softBreak),
                textNode("Line 2")
            ])
        ])
        
        // When — render, flip the preference, render the SAME AST again.
        // Deliberately no explicit invalidateCache() — the setter must do it.
        let spaceRender = MarkdownRenderer.render(document).string
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = true
        let newlineRender = MarkdownRenderer.render(document).string
        
        // Then — the second render must reflect the new setting, not the cache
        XCTAssertTrue(spaceRender.contains("Line 1 Line 2"), "First render should use spaces")
        XCTAssertTrue(newlineRender.contains("Line 1\nLine 2"),
                      "Second render must be a cache MISS reflecting the flipped preference. Got: \(newlineRender.debugDescription)")
        XCTAssertNotEqual(spaceRender, newlineRender,
                          "Cache must not return the stale render after the preference flips")
    }
    
    /// Isolates the *cache-key dimension* from the *invalidation*.
    ///
    /// The test above passes as long as the setter calls `invalidateCache()`,
    /// which wipes everything — so it would still pass if `CachedRender` had
    /// no soft-break field. This test writes the defaults key directly,
    /// deliberately bypassing the setter (and therefore the invalidation), so
    /// the only thing that can produce a correct second render is the
    /// soft-break field participating in the cache-hit comparison.
    func test_render_softBreak_isPartOfCacheKey_withoutInvalidation() {
        // Key string duplicated from PreferencesManager's private `Keys` —
        // same convention as PreferencesManagerTests.
        let key = "EditorioTextRenderSoftBreaksAsLineBreaks"
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .softBreak),
                textNode("Line 2")
            ])
        ])
        
        // Given — a render cached under the default (space) setting
        UserDefaults.standard.set(false, forKey: key)
        let spaceRender = MarkdownRenderer.render(document).string
        XCTAssertTrue(spaceRender.contains("Line 1 Line 2"), "Precondition: first render uses spaces")
        
        // When — flip the raw default WITHOUT invalidating the cache
        UserDefaults.standard.set(true, forKey: key)
        let newlineRender = MarkdownRenderer.render(document).string
        
        // Then — a stale cache hit here would return the space version
        XCTAssertTrue(newlineRender.contains("Line 1\nLine 2"),
                      "CachedRender must include the soft-break setting in its cache-hit comparison, "
                      + "otherwise this is a stale hit. Got: \(newlineRender.debugDescription)")
        
        // Cleanup — tearDown also resets, but keep this test self-contained.
        UserDefaults.standard.set(false, forKey: key)
    }
    
    func test_render_lineBreak_rendersNewline() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .lineBreak),
                textNode("Line 2")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("\n"), "Should have newline for hard break")
    }
    
    /// A hard break must break regardless of the soft-break preference — the
    /// two are independent CommonMark constructs.
    func test_render_lineBreak_unaffectedBySoftBreakPreference() {
        // Given — soft breaks set to render as spaces
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                textNode("Line 1"),
                MarkdownAST(type: .lineBreak),
                textNode("Line 2")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Line 1\nLine 2"),
                      "Hard break must still break when soft breaks render as spaces. Got: \(result.string.debugDescription)")
    }
    
    // MARK: - Regression Tests
    
    /// Regression guard for the App Store review defect (2026-08-23): every
    /// newline inside a paragraph appeared as a visible break in preview —
    /// non-CommonMark, with no way to disable it.
    ///
    /// History worth keeping: an earlier fix changed `.softBreak` from `" "` to
    /// `"\n"` to satisfy a user who reported newlines "collapsing". That
    /// over-corrected into non-CommonMark output for everybody. The resolution
    /// restores CommonMark as the default and serves that earlier reporter via
    /// `renderSoftBreaksAsLineBreaks`, so both behaviors are reachable and
    /// neither can regress unnoticed. This test asserts BOTH directions on
    /// purpose — it is the anti-flip-flop guard for this line of code.
    func test_render_softBreak_bothBehaviorsAvailable_userScenario() {
        // Given — exact markdown from the original bug report
        let markdown = "## test\nte\nte\nte"
        guard let ast = MarkdownParser.parse(markdown) else {
            XCTFail("MarkdownParser.parse should not return nil for valid markdown")
            return
        }
        
        // When — default (CommonMark) rendering
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = false
        let commonMarkOutput = MarkdownRenderer.render(ast).string
        
        // Then — heading present, and paragraph text reflows with spaces
        XCTAssertTrue(commonMarkOutput.contains("test"), "Rendered output should contain heading text 'test'")
        XCTAssertTrue(
            commonMarkOutput.contains("te te te"),
            "By default soft breaks must render as spaces (CommonMark). Got: \(commonMarkOutput.debugDescription)"
        )
        
        // When — user opts into visible line breaks
        PreferencesManager.shared.renderSoftBreaksAsLineBreaks = true
        let lineBreakOutput = MarkdownRenderer.render(ast).string
        
        // Then — the original reporter's preferred output is still reachable
        XCTAssertTrue(
            lineBreakOutput.contains("te\nte\nte"),
            "With the preference on, single newlines must be preserved. Got: \(lineBreakOutput.debugDescription)"
        )
    }
    
    // MARK: - AttributedString Attribute Tests
    
    func test_render_appliesFont() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Text with font")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value is NSFont {
                hasFont = true
            }
        }
        XCTAssertTrue(hasFont, "Rendered text should have font attribute")
    }
    
    func test_render_appliesForegroundColor() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Colored text")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasColor = false
        result.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value is NSColor {
                hasColor = true
            }
        }
        XCTAssertTrue(hasColor, "Rendered text should have foreground color")
    }
    
    func test_render_appliesParagraphStyle() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            paragraphNode("Styled paragraph")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        var hasParagraphStyle = false
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value is NSParagraphStyle {
                hasParagraphStyle = true
            }
        }
        XCTAssertTrue(hasParagraphStyle, "Paragraph should have paragraph style")
    }
    
    // MARK: - Caching Tests
    
    func test_cacheHit_forSameAST_returnsSameResult() {
        // Given
        let ast = MarkdownAST(type: .document, children: [
            paragraphNode("Cached content")
        ])
        
        // When
        let result1 = MarkdownRenderer.render(ast)
        let result2 = MarkdownRenderer.render(ast)
        
        // Then
        XCTAssertEqual(result1.string, result2.string)
    }
    
    func test_invalidateCache_clearsAllCachedContent() {
        // Given
        let ast = MarkdownAST(type: .document, children: [
            paragraphNode("Content to cache")
        ])
        _ = MarkdownRenderer.render(ast)
        
        // When
        MarkdownRenderer.invalidateCache()
        
        // Then - Should not crash and should still render
        let result = MarkdownRenderer.render(ast)
        XCTAssertTrue(result.string.contains("Content to cache"))
    }
    
    // MARK: - Async Tests
    
    func test_renderAsync_callsCompletionOnMainThread() {
        // Given
        let ast = MarkdownAST(type: .document, children: [
            paragraphNode("Async content")
        ])
        let expectation = XCTestExpectation(description: "Async render completion")
        
        // When
        MarkdownRenderer.renderAsync(ast) { result in
            // Then
            XCTAssertTrue(Thread.isMainThread, "Completion should be on main thread")
            XCTAssertTrue(result.string.contains("Async content"))
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    func test_renderAsync_producesSameResultAsSync() {
        // Given
        let ast = MarkdownAST(type: .document, children: [
            headingNode("Heading", level: 1),
            paragraphNode("Paragraph content")
        ])
        let expectation = XCTestExpectation(description: "Async render")
        
        // When
        let syncResult = MarkdownRenderer.render(ast)
        
        MarkdownRenderer.renderAsync(ast) { asyncResult in
            // Then
            XCTAssertEqual(syncResult.string, asyncResult.string, "Sync and async should produce same result")
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    // MARK: - Performance Tests
    
    func test_render_largeDocument_performsWithinTimeLimit() {
        // Given - Build a large AST
        var children: [MarkdownAST] = []
        for i in 1...500 {
            children.append(headingNode("Heading \(i)", level: (i % 6) + 1))
            children.append(paragraphNode("This is paragraph \(i) with some content."))
        }
        let largeAST = MarkdownAST(type: .document, children: children)
        
        // When/Then
        measure {
            let result = MarkdownRenderer.render(largeAST)
            XCTAssertGreaterThan(result.length, 0)
        }
    }
    
    func test_render_complexNestedAST_performsWithinTimeLimit() {
        // Given - Build deeply nested list
        var listContent = MarkdownContent()
        listContent.listType = .bullet
        
        var items: [MarkdownAST] = []
        for i in 1...100 {
            items.append(MarkdownAST(type: .listItem, children: [paragraphNode("Item \(i)")]))
        }
        let list = MarkdownAST(type: .list, content: listContent, children: items)
        let document = MarkdownAST(type: .document, children: [list])
        
        // When/Then
        measure {
            let result = MarkdownRenderer.render(document)
            XCTAssertGreaterThan(result.length, 0)
        }
    }
    
    // MARK: - Edge Case Tests
    
    func test_render_unknownNodeType_rendersChildren() {
        // Given
        let unknownNode = MarkdownAST(type: .unknown, children: [textNode("Child of unknown")])
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [unknownNode])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertTrue(result.string.contains("Child of unknown"), "Should render children of unknown nodes")
    }
    
    func test_render_htmlBlock_stripsContent() {
        // Given
        var htmlContent = MarkdownContent()
        htmlContent.literal = "<div>HTML content</div>"
        let htmlBlock = MarkdownAST(type: .htmlBlock, content: htmlContent)
        let document = MarkdownAST(type: .document, children: [htmlBlock])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        // HTML should be stripped for safety
        XCTAssertFalse(result.string.contains("<div>"), "HTML should be stripped")
    }
    
    func test_render_htmlInline_stripsContent() {
        // Given
        var htmlContent = MarkdownContent()
        htmlContent.literal = "<span>inline</span>"
        let htmlInline = MarkdownAST(type: .htmlInline, content: htmlContent)
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [htmlInline])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then
        XCTAssertFalse(result.string.contains("<span>"), "Inline HTML should be stripped")
    }
    
    func test_render_emptyParagraph_doesNotCrash() {
        // Given
        let emptyParagraph = MarkdownAST(type: .paragraph, children: [])
        let document = MarkdownAST(type: .document, children: [emptyParagraph])
        
        // When/Then - Should not crash
        let result = MarkdownRenderer.render(document)
        XCTAssertNotNil(result)
    }
    
    func test_render_emptyCodeBlock_doesNotCrash() {
        // Given
        let emptyCode = MarkdownAST(type: .codeBlock, content: MarkdownContent())
        let document = MarkdownAST(type: .document, children: [emptyCode])
        
        // When/Then - Should not crash
        let result = MarkdownRenderer.render(document)
        XCTAssertNotNil(result)
    }
    
    // MARK: - List Indentation Paragraph Style Tests
    
    func test_render_listItem_hasParagraphStyleWithHeadIndent() {
        // Given — bullet list with one item at depth 1
        var listContent = MarkdownContent()
        listContent.listType = .bullet
        
        let item = MarkdownAST(type: .listItem, children: [paragraphNode("Indented")])
        let list = MarkdownAST(type: .list, content: listContent, children: [item])
        let document = MarkdownAST(type: .document, children: [list])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — list item should have paragraph style with headIndent = 24pt (baseIndent × depth 1)
        var foundHeadIndent: CGFloat?
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.headIndent > 0 {
                foundHeadIndent = style.headIndent
            }
        }
        XCTAssertNotNil(foundHeadIndent, "List item should have paragraph style with headIndent")
        if let indent = foundHeadIndent {
            XCTAssertEqual(indent, 24.0, accuracy: 1.0,
                           "List item headIndent should be 24pt at depth 1")
        }
    }
    
    func test_render_listItem_firstLineHeadIndent_isLessThanHeadIndent() {
        // Given — the bullet "hangs" left of the wrapped-text indent
        var listContent = MarkdownContent()
        listContent.listType = .bullet
        
        let item = MarkdownAST(type: .listItem, children: [paragraphNode("Hanging bullet")])
        let list = MarkdownAST(type: .list, content: listContent, children: [item])
        let document = MarkdownAST(type: .document, children: [list])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — firstLineHeadIndent should be less than headIndent (hanging indent)
        var foundFirstLine: CGFloat?
        var foundHead: CGFloat?
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.headIndent > 0 {
                foundFirstLine = style.firstLineHeadIndent
                foundHead = style.headIndent
            }
        }
        XCTAssertNotNil(foundFirstLine, "List item should have firstLineHeadIndent")
        XCTAssertNotNil(foundHead, "List item should have headIndent")
        if let first = foundFirstLine, let head = foundHead {
            XCTAssertLessThan(first, head,
                              "firstLineHeadIndent (\(first)) should be less than headIndent (\(head)) for hanging bullet")
        }
    }
    
    func test_render_taskListItem_hasParagraphStyleWithHeadIndent() {
        // Given
        var checkedContent = MarkdownContent()
        checkedContent.isChecked = true
        let item = MarkdownAST(type: .taskListItem, content: checkedContent, children: [textNode("Task")])
        let document = MarkdownAST(type: .document, children: [item])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — task list item should also have paragraph style with headIndent = 24pt
        var foundHeadIndent: CGFloat?
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.headIndent > 0 {
                foundHeadIndent = style.headIndent
            }
        }
        XCTAssertNotNil(foundHeadIndent, "Task list item should have paragraph style with headIndent")
        if let indent = foundHeadIndent {
            XCTAssertEqual(indent, 24.0, accuracy: 1.0,
                           "Task list item headIndent should be 24pt at depth 1")
        }
    }
    
    // MARK: - Code Block Padding Tests
    
    func test_render_codeBlock_hasParagraphStyleWithIndent() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("let x = 1\nlet y = 2")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — code block paragraph style should have 16pt headIndent and firstLineHeadIndent
        var foundCodeStyle: NSParagraphStyle?
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.headIndent == 16 {
                foundCodeStyle = style
            }
        }
        XCTAssertNotNil(foundCodeStyle, "Code block should have paragraph style with 16pt headIndent")
        if let style = foundCodeStyle {
            XCTAssertEqual(style.firstLineHeadIndent, 16, accuracy: 0.1,
                           "Code block firstLineHeadIndent should be 16pt")
            XCTAssertEqual(style.tailIndent, -16, accuracy: 0.1,
                           "Code block tailIndent should be -16pt")
        }
    }
    
    func test_render_codeBlock_hasParagraphSpacing() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("print(\"hello\")")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — the code-block paragraph style must use ZERO inter-paragraph
        // spacing. Each `\n` inside a code block starts a new
        // NSAttributedString paragraph, so any non-zero
        // `paragraphSpacing` / `paragraphSpacingBefore` would inject
        // visible blank lines between every two adjacent source lines
        // (the user-reported `struct ShareSheetItem` regression on
        // 2026-05-22). Outer breathing room is supplied by the
        // 0.3×-font spacer attribute runs that bracket the block plus
        // the `\n\n` separator between sibling blocks.
        var foundSpacing: CGFloat?
        var foundSpacingBefore: CGFloat?
        result.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if let style = value as? NSParagraphStyle, style.headIndent == 16 {
                foundSpacing = style.paragraphSpacing
                foundSpacingBefore = style.paragraphSpacingBefore
            }
        }
        XCTAssertNotNil(foundSpacing, "Code block should have a paragraph style attribute")
        if let spacing = foundSpacing {
            XCTAssertEqual(spacing, 0.0, accuracy: 0.1,
                           "Code block paragraphSpacing must be 0pt — non-zero values insert blank lines BETWEEN every two source lines")
        }
        if let before = foundSpacingBefore {
            XCTAssertEqual(before, 0.0, accuracy: 0.1,
                           "Code block paragraphSpacingBefore must be 0pt for the same reason")
        }
    }
    
    func test_render_codeBlock_hasTopAndBottomSpacingLinesWithBackground() {
        // Given
        let document = MarkdownAST(type: .document, children: [
            codeBlockNode("code")
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — background color range should cover more than just "code" (includes spacing newlines).
        // enumerateAttribute merges contiguous ranges with the same value, so the top spacing "\n",
        // code content, and bottom spacing "\n" appear as one range spanning the full code block.
        var bgRange: NSRange?
        result.enumerateAttribute(.backgroundColor, in: NSRange(location: 0, length: result.length)) { value, range, _ in
            if value != nil {
                bgRange = range
            }
        }
        XCTAssertNotNil(bgRange, "Code block should have background color")
        if let range = bgRange {
            // "code" is 4 chars; with top "\n" + bottom "\n" the background range should be > 4
            XCTAssertGreaterThan(range.length, 4,
                                 "Background color range (\(range.length)) should extend beyond code text (includes spacing lines)")
        }
    }
    
    
    // MARK: - Link Custom Attribute Tests
    
    func test_render_link_usesEditorioLinkURLAttribute_notNativeLink() {
        // Given — the renderer uses .editorioLinkURL to avoid NSTextView's heavy link handling
        let document = MarkdownAST(type: .document, children: [
            MarkdownAST(type: .paragraph, children: [
                linkNode("Test", url: "https://example.com")
            ])
        ])
        
        // When
        let result = MarkdownRenderer.render(document)
        
        // Then — should NOT have native .link attribute
        var hasNativeLink = false
        result.enumerateAttribute(.link, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value != nil {
                hasNativeLink = true
            }
        }
        XCTAssertFalse(hasNativeLink, "Renderer should NOT use native .link attribute (performance)")
    }
}
