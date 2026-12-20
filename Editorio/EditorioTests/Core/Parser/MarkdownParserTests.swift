//
//  MarkdownParserTests.swift
//  Editorio Tests
//
//  Comprehensive unit tests for MarkdownParser.
//

import XCTest
@testable import Editorio

final class MarkdownParserTests: XCTestCase {
    
    // MARK: - Setup & Teardown
    
    override func setUp() {
        super.setUp()
        // Clear cache before each test to ensure isolation
        MarkdownParser.clearCache()
    }
    
    override func tearDown() {
        MarkdownParser.clearCache()
        super.tearDown()
    }
    
    // MARK: - NUL Characters (issue #1)

    /// A NUL in the source used to end the parse where it stood, so the
    /// preview rendered only the text before it. Every heading after a NUL
    /// must be in the AST, on both backends.
    func test_parse_nullCharacter_keepsTheTextAfterIt() {
        let markdown = "# First\n\nARIBACLK\u{0000}CODE\n\n# Second\n\nLast paragraph.\n"

        for rust in [true, false] {
            MarkdownParser.setRustParserEnabledForTesting(rust)
            MarkdownParser.clearCache()
            defer { MarkdownParser.resetRustParserFlagForTesting() }

            let backend = rust ? "Rust" : "cmark-gfm"
            guard let ast = MarkdownParser.parse(markdown) else {
                return XCTFail("\(backend): a document with a NUL did not parse")
            }
            let headings = Self.texts(in: ast, ofType: .heading)
            XCTAssertTrue(headings.contains { $0.contains("Second") },
                          "\(backend): the heading after the NUL is missing (headings: \(headings))")
            XCTAssertTrue(Self.allText(in: ast).contains("Last paragraph"),
                          "\(backend): the text after the NUL is missing")
            XCTAssertTrue(Self.allText(in: ast).contains("ARIBACLK"),
                          "\(backend): the text before the NUL is missing")
        }
    }

    /// The replacement keeps the byte count, so every offset the parse
    /// reports still points at the same place in the editor's own text.
    func test_nullsAsSpaces_keepsTheByteCount() {
        let markdown = "a\u{0000}b\u{0000}\u{0000}c"
        let clean = MarkdownParser.nullsAsSpaces(markdown)

        XCTAssertEqual(clean, "a b  c")
        XCTAssertEqual(clean.utf8.count, markdown.utf8.count)
        XCTAssertEqual(clean.count, markdown.count)
        XCTAssertFalse(clean.utf8.contains(0))
    }

    /// Every text run of `ast` and its children, flattened.
    private static func allText(in ast: MarkdownAST) -> String {
        (ast.content.literal ?? "") + ast.children.map { allText(in: $0) }.joined(separator: " ")
    }

    private static func texts(in ast: MarkdownAST, ofType type: MarkdownNodeType) -> [String] {
        (ast.type == type ? [allText(in: ast)] : []) + ast.children.flatMap { texts(in: $0, ofType: type) }
    }

    // MARK: - Basic Document Tests
    
    func test_parse_emptyString_returnsEmptyDocumentAST() {
        // Given
        let markdown = ""
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result, "Parsing empty string should return an AST")
        XCTAssertEqual(result?.type, .document, "Empty string should produce a document node")
        XCTAssertTrue(result?.children.isEmpty ?? false, "Empty document should have no children")
    }
    
    func test_parse_whitespaceOnly_returnsAST() {
        // Given
        let markdown = "   \n\n   \t\t\n"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result, "Parsing whitespace should return an AST")
        XCTAssertEqual(result?.type, .document, "Whitespace should produce a document node")
    }
    
    // MARK: - Paragraph Tests
    
    func test_parse_simpleParagraph_returnsParagraphNode() {
        // Given
        let markdown = "This is a simple paragraph."
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        XCTAssertEqual(result?.type, .document)
        XCTAssertEqual(result?.children.count, 1, "Should have one paragraph child")
        XCTAssertEqual(result?.children.first?.type, .paragraph, "Child should be a paragraph")
    }
    
    func test_parse_multipleParagraphs_returnsMultipleParagraphNodes() {
        // Given
        let markdown = """
        First paragraph.
        
        Second paragraph.
        
        Third paragraph.
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let paragraphs = result?.children.filter { $0.type == .paragraph } ?? []
        XCTAssertEqual(paragraphs.count, 3, "Should have three paragraphs")
    }
    
    func test_parse_paragraphWithInlineContent_preservesTextNodes() {
        // Given
        let markdown = "Hello world"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let paragraph = result?.children.first
        XCTAssertEqual(paragraph?.type, .paragraph)
        
        let textNode = paragraph?.children.first
        XCTAssertEqual(textNode?.type, .text)
        XCTAssertEqual(textNode?.content.literal, "Hello world")
    }
    
    // MARK: - Heading Tests
    
    func test_parse_heading1_returnsHeadingWithLevel1() {
        // Given
        let markdown = "# Heading 1"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading, "Should be a heading")
        XCTAssertEqual(heading?.content.level, 1, "Should be level 1")
    }
    
    func test_parse_heading2_returnsHeadingWithLevel2() {
        // Given
        let markdown = "## Heading 2"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading)
        XCTAssertEqual(heading?.content.level, 2)
    }
    
    func test_parse_heading3_returnsHeadingWithLevel3() {
        // Given
        let markdown = "### Heading 3"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading)
        XCTAssertEqual(heading?.content.level, 3)
    }
    
    func test_parse_heading4_returnsHeadingWithLevel4() {
        // Given
        let markdown = "#### Heading 4"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading)
        XCTAssertEqual(heading?.content.level, 4)
    }
    
    func test_parse_heading5_returnsHeadingWithLevel5() {
        // Given
        let markdown = "##### Heading 5"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading)
        XCTAssertEqual(heading?.content.level, 5)
    }
    
    func test_parse_heading6_returnsHeadingWithLevel6() {
        // Given
        let markdown = "###### Heading 6"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let heading = result?.children.first
        XCTAssertEqual(heading?.type, .heading)
        XCTAssertEqual(heading?.content.level, 6)
    }
    
    func test_parse_allHeadingLevels_parsesCorrectly() {
        // Given
        let markdown = """
        # H1
        ## H2
        ### H3
        #### H4
        ##### H5
        ###### H6
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let headings = result?.children.filter { $0.type == .heading } ?? []
        XCTAssertEqual(headings.count, 6, "Should have 6 headings")
        
        for (index, heading) in headings.enumerated() {
            XCTAssertEqual(heading.content.level, index + 1, "Heading \(index + 1) should have level \(index + 1)")
        }
    }
    
    // MARK: - Blockquote Tests
    
    func test_parse_blockquote_returnsBlockquoteNode() {
        // Given
        let markdown = "> This is a blockquote"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let blockquote = result?.children.first
        XCTAssertEqual(blockquote?.type, .blockquote, "Should be a blockquote")
    }
    
    func test_parse_nestedBlockquote_parsesNestedStructure() {
        // Given
        let markdown = """
        > Level 1
        >> Level 2
        >>> Level 3
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let outerBlockquote = result?.children.first
        XCTAssertEqual(outerBlockquote?.type, .blockquote, "Outer should be blockquote")
    }
    
    func test_parse_multilineBlockquote_preservesContent() {
        // Given
        let markdown = """
        > First line
        > Second line
        > Third line
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let blockquote = result?.children.first
        XCTAssertEqual(blockquote?.type, .blockquote)
        XCTAssertFalse(blockquote?.children.isEmpty ?? true, "Blockquote should have content")
    }
    
    // MARK: - List Tests
    
    func test_parse_bulletList_returnsBulletListNode() {
        // Given
        let markdown = """
        - Item 1
        - Item 2
        - Item 3
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let list = result?.children.first
        XCTAssertEqual(list?.type, .list, "Should be a list")
        XCTAssertEqual(list?.content.listType, .bullet, "Should be a bullet list")
    }
    
    func test_parse_orderedList_returnsOrderedListNode() {
        // Given
        let markdown = """
        1. First
        2. Second
        3. Third
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let list = result?.children.first
        XCTAssertEqual(list?.type, .list, "Should be a list")
        XCTAssertEqual(list?.content.listType, .ordered, "Should be an ordered list")
    }
    
    func test_parse_bulletListItems_countCorrect() {
        // Given
        let markdown = """
        - Apple
        - Banana
        - Cherry
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let list = result?.children.first
        let items = list?.children.filter { $0.type == .listItem } ?? []
        XCTAssertEqual(items.count, 3, "Should have 3 list items")
    }
    
    func test_parse_orderedListWithStartNumber_preservesStart() {
        // Given
        let markdown = """
        5. Fifth item
        6. Sixth item
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let list = result?.children.first
        XCTAssertEqual(list?.content.listStart, 5, "Should start at 5")
    }
    
    func test_parse_nestedLists_parsesNestedStructure() {
        // Given
        let markdown = """
        - Level 1
          - Level 2
            - Level 3
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let outerList = result?.children.first
        XCTAssertEqual(outerList?.type, .list)
        
        // Check for nested structure
        let firstItem = outerList?.children.first
        XCTAssertEqual(firstItem?.type, .listItem)
    }
    
    func test_parse_mixedNestedLists_parsesCorrectly() {
        // Given
        let markdown = """
        - Bullet item
          1. Ordered sub-item
          2. Another ordered
        - Another bullet
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let outerList = result?.children.first
        XCTAssertEqual(outerList?.type, .list)
        XCTAssertEqual(outerList?.content.listType, .bullet)
    }
    
    // MARK: - Code Block Tests
    
    func test_parse_fencedCodeBlock_returnsCodeBlockNode() {
        // Given
        let markdown = """
        ```
        let x = 1
        ```
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let codeBlock = result?.children.first
        XCTAssertEqual(codeBlock?.type, .codeBlock, "Should be a code block")
    }
    
    func test_parse_fencedCodeBlockWithLanguage_capturesLanguageInfo() {
        // Given
        let markdown = """
        ```swift
        let x = 1
        ```
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let codeBlock = result?.children.first
        XCTAssertEqual(codeBlock?.type, .codeBlock)
        XCTAssertEqual(codeBlock?.content.info, "swift", "Should capture language info")
    }
    
    func test_parse_fencedCodeBlockContent_preservesLiteral() {
        // Given
        let code = "let x = 1\nlet y = 2"
        let markdown = """
        ```
        \(code)
        ```
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let codeBlock = result?.children.first
        XCTAssertNotNil(codeBlock?.content.literal, "Should have literal content")
        XCTAssertTrue(codeBlock?.content.literal?.contains("let x = 1") ?? false)
    }
    
    func test_parse_indentedCodeBlock_returnsCodeBlockNode() {
        // Given
        let markdown = """
        Paragraph before.
        
            let x = 1
            let y = 2
        
        Paragraph after.
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let codeBlocks = result?.children.filter { $0.type == .codeBlock } ?? []
        XCTAssertEqual(codeBlocks.count, 1, "Should have one code block")
    }
    
    // MARK: - Thematic Break Tests
    
    func test_parse_thematicBreakHyphen_returnsThematicBreakNode() {
        // Given
        let markdown = """
        Before
        
        ---
        
        After
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let thematicBreaks = result?.children.filter { $0.type == .thematicBreak } ?? []
        XCTAssertEqual(thematicBreaks.count, 1, "Should have one thematic break")
    }
    
    func test_parse_thematicBreakAsterisk_returnsThematicBreakNode() {
        // Given
        let markdown = """
        Before
        
        ***
        
        After
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let thematicBreaks = result?.children.filter { $0.type == .thematicBreak } ?? []
        XCTAssertEqual(thematicBreaks.count, 1)
    }
    
    func test_parse_thematicBreakUnderscore_returnsThematicBreakNode() {
        // Given
        let markdown = """
        Before
        
        ___
        
        After
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let thematicBreaks = result?.children.filter { $0.type == .thematicBreak } ?? []
        XCTAssertEqual(thematicBreaks.count, 1)
    }
    
    // MARK: - Inline Element Tests
    
    func test_parse_emphasis_returnsEmphasisNode() {
        // Given
        let markdown = "*italic text*"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let emphasis = paragraph?.children.first
        XCTAssertEqual(emphasis?.type, .emphasis, "Should be emphasis")
    }
    
    func test_parse_emphasisUnderscore_returnsEmphasisNode() {
        // Given
        let markdown = "_italic text_"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let emphasis = paragraph?.children.first
        XCTAssertEqual(emphasis?.type, .emphasis)
    }
    
    func test_parse_strong_returnsStrongNode() {
        // Given
        let markdown = "**bold text**"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let strong = paragraph?.children.first
        XCTAssertEqual(strong?.type, .strong, "Should be strong")
    }
    
    func test_parse_strongUnderscore_returnsStrongNode() {
        // Given
        let markdown = "__bold text__"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let strong = paragraph?.children.first
        XCTAssertEqual(strong?.type, .strong)
    }
    
    func test_parse_strikethrough_returnsStrikethroughNode() {
        // Given
        let markdown = "~~strikethrough~~"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let strikethrough = paragraph?.children.first
        XCTAssertEqual(strikethrough?.type, .strikethrough, "Should be strikethrough (GFM)")
    }
    
    func test_parse_inlineCode_returnsCodeNode() {
        // Given
        let markdown = "Use `let x = 1` syntax"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let codeNodes = paragraph?.children.filter { $0.type == .code } ?? []
        XCTAssertEqual(codeNodes.count, 1, "Should have one inline code node")
        XCTAssertEqual(codeNodes.first?.content.literal, "let x = 1")
    }
    
    func test_parse_inlineCodeWithBackticks_preservesContent() {
        // Given
        let markdown = "`` code with ` backtick ``"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let codeNodes = paragraph?.children.filter { $0.type == .code } ?? []
        XCTAssertEqual(codeNodes.count, 1)
    }
    
    // MARK: - Link Tests
    
    func test_parse_inlineLink_returnsLinkNode() {
        // Given
        let markdown = "[Link text](https://example.com)"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let link = paragraph?.children.first
        XCTAssertEqual(link?.type, .link, "Should be a link")
        XCTAssertEqual(link?.content.url, "https://example.com")
    }
    
    func test_parse_linkWithTitle_capturesTitle() {
        // Given
        let markdown = "[Link](https://example.com \"Example Title\")"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let link = paragraph?.children.first
        XCTAssertEqual(link?.type, .link)
        XCTAssertEqual(link?.content.url, "https://example.com")
        XCTAssertEqual(link?.content.title, "Example Title")
    }
    
    func test_parse_linkText_hasTextChild() {
        // Given
        let markdown = "[Click here](https://example.com)"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let link = paragraph?.children.first
        let textNode = link?.children.first
        XCTAssertEqual(textNode?.type, .text)
        XCTAssertEqual(textNode?.content.literal, "Click here")
    }
    
    func test_parse_autolink_returnsLinkNode() {
        // Given
        let markdown = "Visit https://example.com today"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let links = paragraph?.children.filter { $0.type == .link } ?? []
        XCTAssertGreaterThanOrEqual(links.count, 1, "Should have at least one autolink (GFM)")
    }
    
    // MARK: - Image Tests
    
    func test_parse_image_returnsImageNode() {
        // Given
        let markdown = "![Alt text](image.png)"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let image = paragraph?.children.first
        XCTAssertEqual(image?.type, .image, "Should be an image")
        XCTAssertEqual(image?.content.url, "image.png")
    }
    
    func test_parse_imageWithTitle_capturesTitle() {
        // Given
        let markdown = "![Alt](image.png \"Image Title\")"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let image = paragraph?.children.first
        XCTAssertEqual(image?.type, .image)
        XCTAssertEqual(image?.content.title, "Image Title")
    }
    
    // MARK: - Break Tests
    
    func test_parse_softBreak_returnsSoftBreakNode() {
        // Given
        let markdown = "Line one\nLine two"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let softBreaks = paragraph?.children.filter { $0.type == .softBreak } ?? []
        XCTAssertGreaterThanOrEqual(softBreaks.count, 1, "Should have at least one soft break")
    }
    
    func test_parse_hardLineBreak_returnsLineBreakNode() {
        // Given
        let markdown = "Line one  \nLine two"  // Two trailing spaces
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let paragraph = result?.children.first
        let lineBreaks = paragraph?.children.filter { $0.type == .lineBreak } ?? []
        XCTAssertGreaterThanOrEqual(lineBreaks.count, 1, "Should have at least one hard line break")
    }
    
    // MARK: - GFM Extension Tests: Tables
    
    func test_parse_table_returnsTableNode() {
        // Given
        let markdown = """
        | Header 1 | Header 2 |
        | -------- | -------- |
        | Cell 1   | Cell 2   |
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let tables = result?.children.filter { $0.type == .table } ?? []
        XCTAssertEqual(tables.count, 1, "Should have one table (GFM)")
    }
    
    func test_parse_tableWithMultipleRows_parsesAllRows() {
        // Given
        let markdown = """
        | A | B |
        |---|---|
        | 1 | 2 |
        | 3 | 4 |
        | 5 | 6 |
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        let table = result?.children.first { $0.type == .table }
        XCTAssertNotNil(table, "Should have a table")
        XCTAssertFalse(table?.children.isEmpty ?? true, "Table should have children")
    }
    
    // MARK: - GFM Extension Tests: Task Lists
    
    func test_parse_taskListUnchecked_parsesTaskList() {
        // Given
        let markdown = "- [ ] Unchecked task"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        // Task lists appear as regular lists with special item markers in cmark-gfm
    }
    
    func test_parse_taskListChecked_parsesTaskList() {
        // Given
        let markdown = "- [x] Checked task"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        // Task lists appear as regular lists with special item markers
    }
    
    func test_parse_mixedTaskList_parsesAllItems() {
        // Given
        let markdown = """
        - [x] Done
        - [ ] Not done
        - [x] Also done
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let list = result?.children.first
        XCTAssertEqual(list?.type, .list)
    }
    
    // MARK: - Edge Case Tests
    
    func test_parse_deeplyNestedStructures_parsesSuccessfully() {
        // Given
        let markdown = """
        > > > > > Deeply nested blockquote
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result, "Should handle deep nesting")
        let outerBlockquote = result?.children.first
        XCTAssertEqual(outerBlockquote?.type, .blockquote)
    }
    
    func test_parse_mixedContent_parsesAllElements() {
        // Given
        let markdown = """
        # Heading
        
        Paragraph with **bold** and *italic*.
        
        - List item 1
        - List item 2
        
        > Blockquote
        
        ```swift
        let code = true
        ```
        
        | Table | Header |
        |-------|--------|
        | Cell  | Data   |
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        let childTypes = result?.children.map { $0.type } ?? []
        
        XCTAssertTrue(childTypes.contains(.heading), "Should have heading")
        XCTAssertTrue(childTypes.contains(.paragraph), "Should have paragraph")
        XCTAssertTrue(childTypes.contains(.list), "Should have list")
        XCTAssertTrue(childTypes.contains(.blockquote), "Should have blockquote")
        XCTAssertTrue(childTypes.contains(.codeBlock), "Should have code block")
        XCTAssertTrue(childTypes.contains(.table), "Should have table")
    }
    
    func test_parse_malformedMarkdown_unclosedEmphasis_stillParses() {
        // Given
        let markdown = "This is *unclosed emphasis"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result, "Should still parse malformed markdown")
        XCTAssertEqual(result?.type, .document)
    }
    
    func test_parse_malformedMarkdown_unclosedCodeBlock_stillParses() {
        // Given
        let markdown = """
        ```swift
        let x = 1
        // No closing fence
        """
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result, "Should still parse unclosed code block")
    }
    
    func test_parse_unicodeContent_parsesCorrectly() {
        // Given
        let markdown = "# 你好世界 🌍\n\nこんにちは 🎌\n\nПривет мир 🇷🇺"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
        XCTAssertFalse(result?.children.isEmpty ?? true)
    }
    
    func test_parse_specialCharacters_parsesCorrectly() {
        // Given
        let markdown = "Special chars: < > & \" ' \\ / @"
        
        // When
        let result = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result)
    }
    
    // MARK: - Caching Tests
    
    func test_cacheHit_forSameContent_returnsSameAST() {
        // Given
        let markdown = "# Cached Content"
        
        // When
        let result1 = MarkdownParser.parse(markdown)
        let result2 = MarkdownParser.parse(markdown)
        
        // Then
        XCTAssertNotNil(result1)
        XCTAssertNotNil(result2)
        // Same hash means same content was retrieved (cache hit)
        XCTAssertEqual(result1?.hashValue, result2?.hashValue)
    }
    
    func test_cacheMiss_forDifferentContent_returnsDifferentAST() {
        // Given
        let markdown1 = "# First Content"
        let markdown2 = "# Second Content"
        
        // When
        let result1 = MarkdownParser.parse(markdown1)
        let result2 = MarkdownParser.parse(markdown2)
        
        // Then
        XCTAssertNotNil(result1)
        XCTAssertNotNil(result2)
        XCTAssertNotEqual(result1, result2, "Different content should produce different AST")
    }
    
    func test_clearCache_removesAllEntries() {
        // Given
        let markdown = "# Content to cache"
        _ = MarkdownParser.parse(markdown)
        
        // When
        MarkdownParser.clearCache()
        
        // Then - no crash, and subsequent parse should work
        let result = MarkdownParser.parse(markdown)
        XCTAssertNotNil(result)
    }
    
    // MARK: - Async Tests
    
    func test_parseAsync_callsCompletionOnMainThread() {
        // Given
        let markdown = "# Async Test"
        let expectation = XCTestExpectation(description: "Async parse completion")
        
        // When
        MarkdownParser.parseAsync(markdown) { result in
            // Then
            XCTAssertTrue(Thread.isMainThread, "Completion should be on main thread")
            XCTAssertNotNil(result)
            XCTAssertEqual(result?.type, .document)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    func test_parseAsync_producesSameResultAsSync() {
        // Given
        let markdown = """
        # Heading
        
        Paragraph with **bold**.
        
        - List item
        """
        let expectation = XCTestExpectation(description: "Async parse")
        
        // When
        let syncResult = MarkdownParser.parse(markdown)
        
        MarkdownParser.parseAsync(markdown) { asyncResult in
            // Then
            XCTAssertEqual(syncResult, asyncResult, "Sync and async should produce same result")
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    // MARK: - Performance Tests
    
    func test_parse_largeDocument_performsWithinTimeLimit() {
        // Given - Generate a large markdown document
        var markdown = ""
        for i in 1...1000 {
            markdown += """
            # Heading \(i)
            
            This is paragraph \(i) with **bold** and *italic* text.
            
            - List item \(i).1
            - List item \(i).2
            
            """
        }
        
        // When/Then
        measure {
            let result = MarkdownParser.parse(markdown)
            XCTAssertNotNil(result)
        }
    }
    
    func test_parse_complexNesting_performsWithinTimeLimit() {
        // Given - Deeply nested structure
        var markdown = ""
        for i in 1...100 {
            let indent = String(repeating: "  ", count: min(i % 5, 4))
            markdown += "\(indent)- Nested item \(i)\n"
        }
        
        // When/Then
        measure {
            let result = MarkdownParser.parse(markdown)
            XCTAssertNotNil(result)
        }
    }
}
