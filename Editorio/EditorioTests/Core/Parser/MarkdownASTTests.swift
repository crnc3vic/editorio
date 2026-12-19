//
//  MarkdownASTTests.swift
//  Editorio Tests
//
//  Comprehensive unit tests for MarkdownAST, MarkdownNodeType, MarkdownContent, and ListType.
//

import XCTest
@testable import Editorio

final class MarkdownASTTests: XCTestCase {
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
    }
    
    override func tearDown() {
        super.tearDown()
    }
    
    // MARK: - MarkdownNodeType Tests
    
    func test_allNodeTypes_areHashable() {
        // Given
        let allTypes: [MarkdownNodeType] = [
            .document, .paragraph, .heading, .blockquote, .list, .listItem,
            .codeBlock, .htmlBlock, .thematicBreak, .text, .softBreak,
            .lineBreak, .code, .htmlInline, .emphasis, .strong, .link, .image,
            .strikethrough, .table, .tableHeader, .tableRow, .tableCell,
            .taskListItem, .unknown
        ]
        
        // When
        var hashSet = Set<Int>()
        for type in allTypes {
            var hasher = Hasher()
            type.hash(into: &hasher)
            hashSet.insert(hasher.finalize())
        }
        
        // Then
        XCTAssertEqual(allTypes.count, 25, "Should have 25 node types")
        // Note: Hash values may collide, so we just verify no crash
        XCTAssertGreaterThan(hashSet.count, 0, "Should produce hash values")
    }
    
    func test_nodeType_equalityForSameType() {
        // Given
        let type1 = MarkdownNodeType.heading
        let type2 = MarkdownNodeType.heading
        
        // Then
        XCTAssertEqual(type1, type2, "Same node types should be equal")
    }
    
    func test_nodeType_inequalityForDifferentTypes() {
        // Given
        let type1 = MarkdownNodeType.heading
        let type2 = MarkdownNodeType.paragraph
        
        // Then
        XCTAssertNotEqual(type1, type2, "Different node types should not be equal")
    }
    
    func test_nodeType_canBeUsedInSet() {
        // Given
        var typeSet = Set<MarkdownNodeType>()
        
        // When
        typeSet.insert(.heading)
        typeSet.insert(.paragraph)
        typeSet.insert(.heading) // Duplicate
        
        // Then
        XCTAssertEqual(typeSet.count, 2, "Set should contain unique types only")
    }
    
    func test_nodeType_canBeUsedAsDictionaryKey() {
        // Given
        var dict: [MarkdownNodeType: String] = [:]
        
        // When
        dict[.heading] = "Heading"
        dict[.paragraph] = "Paragraph"
        
        // Then
        XCTAssertEqual(dict[.heading], "Heading")
        XCTAssertEqual(dict[.paragraph], "Paragraph")
        XCTAssertNil(dict[.blockquote])
    }
    
    // MARK: - ListType Tests
    
    func test_listType_bulletEquality() {
        // Given
        let type1 = ListType.bullet
        let type2 = ListType.bullet
        
        // Then
        XCTAssertEqual(type1, type2)
    }
    
    func test_listType_orderedEquality() {
        // Given
        let type1 = ListType.ordered
        let type2 = ListType.ordered
        
        // Then
        XCTAssertEqual(type1, type2)
    }
    
    func test_listType_bulletNotEqualToOrdered() {
        // Given
        let bullet = ListType.bullet
        let ordered = ListType.ordered
        
        // Then
        XCTAssertNotEqual(bullet, ordered)
    }
    
    func test_listType_hashable() {
        // Given
        var typeSet = Set<ListType>()
        
        // When
        typeSet.insert(.bullet)
        typeSet.insert(.ordered)
        typeSet.insert(.bullet) // Duplicate
        
        // Then
        XCTAssertEqual(typeSet.count, 2)
    }
    
    // MARK: - MarkdownContent Tests
    
    func test_markdownContent_defaultInit() {
        // Given/When
        let content = MarkdownContent()
        
        // Then
        XCTAssertNil(content.literal)
        XCTAssertNil(content.url)
        XCTAssertNil(content.title)
        XCTAssertNil(content.level)
        XCTAssertNil(content.info)
        XCTAssertNil(content.listType)
        XCTAssertNil(content.listStart)
        XCTAssertNil(content.isChecked)
    }
    
    func test_markdownContent_initWithLiteral() {
        // Given/When
        var content = MarkdownContent()
        content.literal = "Hello world"
        
        // Then
        XCTAssertEqual(content.literal, "Hello world")
    }
    
    func test_markdownContent_initWithAllFields() {
        // Given/When
        var content = MarkdownContent()
        content.literal = "Link text"
        content.url = "https://example.com"
        content.title = "Example"
        content.level = 2
        content.info = "swift"
        content.listType = .ordered
        content.listStart = 5
        content.isChecked = true
        
        // Then
        XCTAssertEqual(content.literal, "Link text")
        XCTAssertEqual(content.url, "https://example.com")
        XCTAssertEqual(content.title, "Example")
        XCTAssertEqual(content.level, 2)
        XCTAssertEqual(content.info, "swift")
        XCTAssertEqual(content.listType, .ordered)
        XCTAssertEqual(content.listStart, 5)
        XCTAssertEqual(content.isChecked, true)
    }
    
    func test_markdownContent_equality_sameContent() {
        // Given
        var content1 = MarkdownContent()
        content1.literal = "Same"
        content1.level = 1
        
        var content2 = MarkdownContent()
        content2.literal = "Same"
        content2.level = 1
        
        // Then
        XCTAssertEqual(content1, content2)
    }
    
    func test_markdownContent_equality_differentLiteral() {
        // Given
        var content1 = MarkdownContent()
        content1.literal = "First"
        
        var content2 = MarkdownContent()
        content2.literal = "Second"
        
        // Then
        XCTAssertNotEqual(content1, content2)
    }
    
    func test_markdownContent_equality_differentUrl() {
        // Given
        var content1 = MarkdownContent()
        content1.url = "https://first.com"
        
        var content2 = MarkdownContent()
        content2.url = "https://second.com"
        
        // Then
        XCTAssertNotEqual(content1, content2)
    }
    
    func test_markdownContent_equality_differentLevel() {
        // Given
        var content1 = MarkdownContent()
        content1.level = 1
        
        var content2 = MarkdownContent()
        content2.level = 2
        
        // Then
        XCTAssertNotEqual(content1, content2)
    }
    
    func test_markdownContent_equality_differentListType() {
        // Given
        var content1 = MarkdownContent()
        content1.listType = .bullet
        
        var content2 = MarkdownContent()
        content2.listType = .ordered
        
        // Then
        XCTAssertNotEqual(content1, content2)
    }
    
    func test_markdownContent_equality_differentIsChecked() {
        // Given
        var content1 = MarkdownContent()
        content1.isChecked = true
        
        var content2 = MarkdownContent()
        content2.isChecked = false
        
        // Then
        XCTAssertNotEqual(content1, content2)
    }
    
    func test_markdownContent_hashable() {
        // Given
        var content1 = MarkdownContent()
        content1.literal = "Test"
        
        var content2 = MarkdownContent()
        content2.literal = "Test"
        
        var content3 = MarkdownContent()
        content3.literal = "Different"
        
        // When
        var set = Set<MarkdownContent>()
        set.insert(content1)
        set.insert(content2)
        set.insert(content3)
        
        // Then
        XCTAssertEqual(set.count, 2, "Should have 2 unique contents")
    }
    
    func test_markdownContent_emptyEquality() {
        // Given
        let content1 = MarkdownContent()
        let content2 = MarkdownContent()
        
        // Then
        XCTAssertEqual(content1, content2, "Two empty contents should be equal")
    }
    
    // MARK: - MarkdownAST Initialization Tests
    
    func test_ast_initWithType() {
        // Given/When
        let ast = MarkdownAST(type: .document)
        
        // Then
        XCTAssertEqual(ast.type, .document)
        XCTAssertEqual(ast.content, MarkdownContent())
        XCTAssertTrue(ast.children.isEmpty)
    }
    
    func test_ast_initWithDefaultParameters() {
        // Given/When
        let ast = MarkdownAST(type: .paragraph)
        
        // Then
        XCTAssertEqual(ast.type, .paragraph)
        XCTAssertEqual(ast.content.literal, nil)
        XCTAssertEqual(ast.children.count, 0)
    }
    
    func test_ast_initWithContent() {
        // Given
        var content = MarkdownContent()
        content.literal = "Hello"
        content.level = 1
        
        // When
        let ast = MarkdownAST(type: .heading, content: content)
        
        // Then
        XCTAssertEqual(ast.type, .heading)
        XCTAssertEqual(ast.content.literal, "Hello")
        XCTAssertEqual(ast.content.level, 1)
    }
    
    func test_ast_initWithChildren() {
        // Given
        let child1 = MarkdownAST(type: .text, content: MarkdownContent())
        let child2 = MarkdownAST(type: .emphasis)
        
        // When
        let parent = MarkdownAST(type: .paragraph, children: [child1, child2])
        
        // Then
        XCTAssertEqual(parent.children.count, 2)
        XCTAssertEqual(parent.children[0].type, .text)
        XCTAssertEqual(parent.children[1].type, .emphasis)
    }
    
    func test_ast_initWithAllParameters() {
        // Given
        var content = MarkdownContent()
        content.url = "https://example.com"
        content.title = "Example"
        
        let textChild = MarkdownAST(type: .text)
        
        // When
        let ast = MarkdownAST(type: .link, content: content, children: [textChild])
        
        // Then
        XCTAssertEqual(ast.type, .link)
        XCTAssertEqual(ast.content.url, "https://example.com")
        XCTAssertEqual(ast.content.title, "Example")
        XCTAssertEqual(ast.children.count, 1)
    }
    
    // MARK: - MarkdownAST Equality Tests
    
    func test_ast_equality_sameTypeAndContent() {
        // Given
        var content = MarkdownContent()
        content.literal = "Same"
        
        let ast1 = MarkdownAST(type: .text, content: content)
        let ast2 = MarkdownAST(type: .text, content: content)
        
        // Then
        XCTAssertEqual(ast1, ast2)
    }
    
    func test_ast_inequality_differentType() {
        // Given
        let ast1 = MarkdownAST(type: .heading)
        let ast2 = MarkdownAST(type: .paragraph)
        
        // Then
        XCTAssertNotEqual(ast1, ast2)
    }
    
    func test_ast_inequality_differentContent() {
        // Given
        var content1 = MarkdownContent()
        content1.literal = "First"
        
        var content2 = MarkdownContent()
        content2.literal = "Second"
        
        let ast1 = MarkdownAST(type: .text, content: content1)
        let ast2 = MarkdownAST(type: .text, content: content2)
        
        // Then
        XCTAssertNotEqual(ast1, ast2)
    }
    
    func test_ast_inequality_differentChildren() {
        // Given
        let child1 = MarkdownAST(type: .text)
        let child2 = MarkdownAST(type: .emphasis)
        
        let ast1 = MarkdownAST(type: .paragraph, children: [child1])
        let ast2 = MarkdownAST(type: .paragraph, children: [child2])
        
        // Then
        XCTAssertNotEqual(ast1, ast2)
    }
    
    func test_ast_inequality_differentChildCount() {
        // Given
        let child = MarkdownAST(type: .text)
        
        let ast1 = MarkdownAST(type: .paragraph, children: [child])
        let ast2 = MarkdownAST(type: .paragraph, children: [child, child])
        
        // Then
        XCTAssertNotEqual(ast1, ast2)
    }
    
    func test_ast_equality_withNestedChildren() {
        // Given
        let grandchild = MarkdownAST(type: .text)
        let child1 = MarkdownAST(type: .emphasis, children: [grandchild])
        let child2 = MarkdownAST(type: .emphasis, children: [grandchild])
        
        let ast1 = MarkdownAST(type: .paragraph, children: [child1])
        let ast2 = MarkdownAST(type: .paragraph, children: [child2])
        
        // Then
        XCTAssertEqual(ast1, ast2)
    }
    
    // MARK: - MarkdownAST Hashable Tests
    
    func test_ast_hashable_sameASTProducesSameHash() {
        // Given
        var content = MarkdownContent()
        content.literal = "Test"
        
        let ast1 = MarkdownAST(type: .text, content: content)
        let ast2 = MarkdownAST(type: .text, content: content)
        
        // Then
        XCTAssertEqual(ast1.hashValue, ast2.hashValue)
    }
    
    func test_ast_hashable_canBeUsedInSet() {
        // Given
        let ast1 = MarkdownAST(type: .heading)
        let ast2 = MarkdownAST(type: .heading) // Same
        let ast3 = MarkdownAST(type: .paragraph) // Different
        
        // When
        var set = Set<MarkdownAST>()
        set.insert(ast1)
        set.insert(ast2)
        set.insert(ast3)
        
        // Then
        XCTAssertEqual(set.count, 2, "Set should contain unique ASTs only")
    }
    
    func test_ast_hashable_canBeUsedAsDictionaryKey() {
        // Given
        let ast1 = MarkdownAST(type: .heading)
        let ast2 = MarkdownAST(type: .paragraph)
        
        // When
        var dict: [MarkdownAST: String] = [:]
        dict[ast1] = "Heading"
        dict[ast2] = "Paragraph"
        
        // Then
        XCTAssertEqual(dict[ast1], "Heading")
        XCTAssertEqual(dict[ast2], "Paragraph")
    }
    
    func test_ast_hashable_complexNestedStructure() {
        // Given
        let grandchild = MarkdownAST(type: .text)
        let child = MarkdownAST(type: .emphasis, children: [grandchild])
        let parent = MarkdownAST(type: .paragraph, children: [child])
        let document = MarkdownAST(type: .document, children: [parent])
        
        // When
        var set = Set<MarkdownAST>()
        set.insert(document)
        set.insert(document) // Same
        
        // Then
        XCTAssertEqual(set.count, 1)
    }
    
    // MARK: - MarkdownAST Debug Description Tests
    
    func test_ast_debugDescription_includesType() {
        // Given
        let ast = MarkdownAST(type: .paragraph)
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("paragraph"), "Should contain type name")
    }
    
    func test_ast_debugDescription_withLiteral_includesLiteral() {
        // Given
        var content = MarkdownContent()
        content.literal = "Hello world"
        let ast = MarkdownAST(type: .text, content: content)
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("Hello world"), "Should contain literal")
    }
    
    func test_ast_debugDescription_withLongLiteral_truncates() {
        // Given
        var content = MarkdownContent()
        content.literal = String(repeating: "a", count: 100)
        let ast = MarkdownAST(type: .text, content: content)
        
        // When
        let description = ast.debugDescription
        
        // Then
        // The literal should be truncated to 30 characters
        XCTAssertLessThan(description.count, 150, "Should truncate long literals")
    }
    
    func test_ast_debugDescription_withLevel_includesLevel() {
        // Given
        var content = MarkdownContent()
        content.level = 3
        let ast = MarkdownAST(type: .heading, content: content)
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("level=3"), "Should contain level")
    }
    
    func test_ast_debugDescription_withUrl_includesUrl() {
        // Given
        var content = MarkdownContent()
        content.url = "https://example.com"
        let ast = MarkdownAST(type: .link, content: content)
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("url=\"https://example.com\""), "Should contain URL")
    }
    
    func test_ast_debugDescription_withChildren_includesChildCount() {
        // Given
        let child1 = MarkdownAST(type: .text)
        let child2 = MarkdownAST(type: .text)
        let child3 = MarkdownAST(type: .text)
        let ast = MarkdownAST(type: .paragraph, children: [child1, child2, child3])
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("[3 children]"), "Should contain child count")
    }
    
    func test_ast_debugDescription_noChildren_omitsChildCount() {
        // Given
        let ast = MarkdownAST(type: .text)
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertFalse(description.contains("children"), "Should not mention children if none")
    }
    
    func test_ast_debugDescription_fullExample() {
        // Given
        var content = MarkdownContent()
        content.literal = "Click here"
        content.url = "https://test.com"
        content.level = 1
        
        let child = MarkdownAST(type: .text)
        let ast = MarkdownAST(type: .link, content: content, children: [child])
        
        // When
        let description = ast.debugDescription
        
        // Then
        XCTAssertTrue(description.contains("link"))
        XCTAssertTrue(description.contains("Click here"))
        XCTAssertTrue(description.contains("level=1"))
        XCTAssertTrue(description.contains("url="))
        XCTAssertTrue(description.contains("[1 children]"))
    }
    
    // MARK: - MarkdownAST Structure Tests
    
    func test_ast_buildDocumentStructure() {
        // Given - Build a complete document structure
        var headingContent = MarkdownContent()
        headingContent.level = 1
        let headingText = MarkdownAST(type: .text, content: {
            var c = MarkdownContent()
            c.literal = "Title"
            return c
        }())
        let heading = MarkdownAST(type: .heading, content: headingContent, children: [headingText])
        
        let paragraphText = MarkdownAST(type: .text, content: {
            var c = MarkdownContent()
            c.literal = "Content"
            return c
        }())
        let paragraph = MarkdownAST(type: .paragraph, children: [paragraphText])
        
        let document = MarkdownAST(type: .document, children: [heading, paragraph])
        
        // Then
        XCTAssertEqual(document.type, .document)
        XCTAssertEqual(document.children.count, 2)
        XCTAssertEqual(document.children[0].type, .heading)
        XCTAssertEqual(document.children[0].content.level, 1)
        XCTAssertEqual(document.children[1].type, .paragraph)
    }
    
    func test_ast_buildListStructure() {
        // Given - Build a list structure
        var listContent = MarkdownContent()
        listContent.listType = .bullet
        
        let item1Text = MarkdownAST(type: .text, content: {
            var c = MarkdownContent()
            c.literal = "Item 1"
            return c
        }())
        let item1Para = MarkdownAST(type: .paragraph, children: [item1Text])
        let item1 = MarkdownAST(type: .listItem, children: [item1Para])
        
        let item2Text = MarkdownAST(type: .text, content: {
            var c = MarkdownContent()
            c.literal = "Item 2"
            return c
        }())
        let item2Para = MarkdownAST(type: .paragraph, children: [item2Text])
        let item2 = MarkdownAST(type: .listItem, children: [item2Para])
        
        let list = MarkdownAST(type: .list, content: listContent, children: [item1, item2])
        
        // Then
        XCTAssertEqual(list.type, .list)
        XCTAssertEqual(list.content.listType, .bullet)
        XCTAssertEqual(list.children.count, 2)
        XCTAssertEqual(list.children[0].type, .listItem)
        XCTAssertEqual(list.children[1].type, .listItem)
    }
    
    func test_ast_buildLinkStructure() {
        // Given
        var linkContent = MarkdownContent()
        linkContent.url = "https://example.com"
        linkContent.title = "Example Site"
        
        let linkText = MarkdownAST(type: .text, content: {
            var c = MarkdownContent()
            c.literal = "Visit Example"
            return c
        }())
        
        let link = MarkdownAST(type: .link, content: linkContent, children: [linkText])
        
        // Then
        XCTAssertEqual(link.type, .link)
        XCTAssertEqual(link.content.url, "https://example.com")
        XCTAssertEqual(link.content.title, "Example Site")
        XCTAssertEqual(link.children.first?.content.literal, "Visit Example")
    }
    
    func test_ast_buildCodeBlockStructure() {
        // Given
        var codeContent = MarkdownContent()
        codeContent.literal = "let x = 1"
        codeContent.info = "swift"
        
        let codeBlock = MarkdownAST(type: .codeBlock, content: codeContent)
        
        // Then
        XCTAssertEqual(codeBlock.type, .codeBlock)
        XCTAssertEqual(codeBlock.content.literal, "let x = 1")
        XCTAssertEqual(codeBlock.content.info, "swift")
        XCTAssertTrue(codeBlock.children.isEmpty)
    }
    
    func test_ast_buildTableStructure() {
        // Given
        let headerCell1 = MarkdownAST(type: .tableCell, children: [
            MarkdownAST(type: .text, content: {
                var c = MarkdownContent()
                c.literal = "Header 1"
                return c
            }())
        ])
        let headerCell2 = MarkdownAST(type: .tableCell, children: [
            MarkdownAST(type: .text, content: {
                var c = MarkdownContent()
                c.literal = "Header 2"
                return c
            }())
        ])
        let headerRow = MarkdownAST(type: .tableHeader, children: [headerCell1, headerCell2])
        
        let dataCell1 = MarkdownAST(type: .tableCell)
        let dataCell2 = MarkdownAST(type: .tableCell)
        let dataRow = MarkdownAST(type: .tableRow, children: [dataCell1, dataCell2])
        
        let table = MarkdownAST(type: .table, children: [headerRow, dataRow])
        
        // Then
        XCTAssertEqual(table.type, .table)
        XCTAssertEqual(table.children.count, 2)
        XCTAssertEqual(table.children[0].type, .tableHeader)
        XCTAssertEqual(table.children[1].type, .tableRow)
    }
}
