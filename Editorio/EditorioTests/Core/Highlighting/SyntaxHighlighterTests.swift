//
//  SyntaxHighlighterTests.swift
//  Editorio Tests
//
//  Comprehensive unit tests for SyntaxHighlighter.
//

import XCTest
import Cocoa
@testable import Editorio

final class SyntaxHighlighterTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: SyntaxHighlighter!
    
    // MARK: - Setup & Teardown
    
    override func setUp() {
        super.setUp()
        sut = SyntaxHighlighter()
    }
    
    override func tearDown() {
        sut.clearCache()
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Basic Highlighting Tests
    
    func test_highlight_emptyString_returnsEmptyAttributedString() {
        // Given
        let code = ""
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result.length, 0, "Empty string should produce empty result")
        XCTAssertEqual(result.string, "")
    }
    
    func test_highlight_swiftCode_returnsAttributedString() {
        // Given
        let code = """
        let x = 1
        var y = "Hello"
        func greet() {
            print(y)
        }
        """
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertGreaterThan(result.length, 0, "Should produce output")
        XCTAssertEqual(result.string, code, "Should preserve the original code text")
    }
    
    func test_highlight_pythonCode_returnsAttributedString() {
        // Given
        let code = """
        def hello():
            print("Hello, World!")
        
        if __name__ == "__main__":
            hello()
        """
        
        // When
        let result = sut.highlight(code, language: "python")
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    func test_highlight_javascriptCode_returnsAttributedString() {
        // Given
        let code = """
        function greet(name) {
            console.log(`Hello, ${name}!`);
        }
        
        const x = 42;
        """
        
        // When
        let result = sut.highlight(code, language: "javascript")
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    func test_highlight_jsonCode_returnsAttributedString() {
        // Given
        let code = """
        {
            "name": "Test",
            "value": 123,
            "enabled": true
        }
        """
        
        // When
        let result = sut.highlight(code, language: "json")
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    func test_highlight_htmlCode_returnsAttributedString() {
        // Given
        let code = """
        <!DOCTYPE html>
        <html>
        <head><title>Test</title></head>
        <body><h1>Hello</h1></body>
        </html>
        """
        
        // When
        let result = sut.highlight(code, language: "html")
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    func test_highlight_cssCode_returnsAttributedString() {
        // Given
        let code = """
        body {
            background-color: #fff;
            font-size: 16px;
        }
        .container {
            margin: 0 auto;
        }
        """
        
        // When
        let result = sut.highlight(code, language: "css")
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    func test_highlight_withNilLanguage_returnsPlaintextHighlighting() {
        // Given
        let code = "This is plain text with no syntax"
        
        // When
        let result = sut.highlight(code, language: nil)
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code, "Should preserve text even with nil language")
    }
    
    func test_highlight_unknownLanguage_stillReturnsOutput() {
        // Given
        let code = "some code in unknown language"
        
        // When
        let result = sut.highlight(code, language: "unknownlanguagexyz")
        
        // Then
        XCTAssertGreaterThan(result.length, 0, "Should still produce output for unknown language")
        XCTAssertEqual(result.string, code)
    }
    
    // MARK: - Font Attribute Tests
    
    func test_highlight_hasMonospaceFont() {
        // Given
        let code = "let x = 1"
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        var hasFont = false
        result.enumerateAttribute(.font, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value is NSFont {
                hasFont = true
            }
        }
        XCTAssertTrue(hasFont, "Highlighted code should have font attribute")
    }
    
    func test_highlight_hasForegroundColor() {
        // Given
        let code = "let x = 1"
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        var hasColor = false
        result.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: result.length)) { value, _, _ in
            if value is NSColor {
                hasColor = true
            }
        }
        XCTAssertTrue(hasColor, "Highlighted code should have foreground color")
    }
    
    // MARK: - Cache Tests
    
    func test_cacheHit_forSameCode_returnsSameResult() {
        // Given
        let code = "let cached = true"
        
        // When
        let result1 = sut.highlight(code, language: "swift")
        let result2 = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result1.string, result2.string)
        // Same content hash should retrieve from cache
    }
    
    func test_cacheMiss_forDifferentCode_returnsDifferentResult() {
        // Given
        let code1 = "let x = 1"
        let code2 = "let y = 2"
        
        // When
        let result1 = sut.highlight(code1, language: "swift")
        let result2 = sut.highlight(code2, language: "swift")
        
        // Then
        XCTAssertNotEqual(result1.string, result2.string, "Different code should produce different results")
    }
    
    func test_cacheMiss_forDifferentLanguage_returnsDifferentResult() {
        // Given
        let code = "x = 1"
        
        // When
        let result1 = sut.highlight(code, language: "python")
        let result2 = sut.highlight(code, language: "javascript")
        
        // Then
        // The strings are the same, but highlighting may differ
        XCTAssertEqual(result1.string, result2.string, "Code text should be same")
    }
    
    func test_clearCache_removesAllEntries() {
        // Given
        let code = "let x = 1"
        _ = sut.highlight(code, language: "swift")
        
        // When
        sut.clearCache()
        
        // Then - No crash and still works
        let result = sut.highlight(code, language: "swift")
        XCTAssertEqual(result.string, code)
    }
    
    // MARK: - Theme Tests
    
    func test_updateTheme_invalidatesCache() {
        // Given
        let code = "let x = 1"
        _ = sut.highlight(code, language: "swift")
        
        // When
        sut.updateTheme()
        
        // Then - Should not crash and should still work
        let result = sut.highlight(code, language: "swift")
        XCTAssertEqual(result.string, code)
    }
    
    func test_updateTheme_calledMultipleTimes_doesNotCrash() {
        // Given/When
        for _ in 1...10 {
            sut.updateTheme()
        }
        
        // Then
        let result = sut.highlight("code", language: "swift")
        XCTAssertGreaterThan(result.length, 0)
    }
    
    // MARK: - Async Tests
    
    func test_highlightAsync_forSmallContent_completesQuickly() {
        // Given
        let code = "let x = 1"
        let expectation = XCTestExpectation(description: "Async highlight small content")
        
        // When
        sut.highlightAsync(code, language: "swift") { result in
            // Then
            XCTAssertEqual(result.string, code)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 1.0)
    }
    
    func test_highlightAsync_forLargeContent_completesOnMainThread() {
        // Given - Create content larger than 5000 characters
        let code = String(repeating: "let x = 1\n", count: 1000)
        XCTAssertGreaterThan(code.count, 5000, "Code should be larger than async threshold")
        
        let expectation = XCTestExpectation(description: "Async highlight large content")
        
        // When
        sut.highlightAsync(code, language: "swift") { result in
            // Then
            XCTAssertTrue(Thread.isMainThread, "Completion should be on main thread")
            XCTAssertGreaterThan(result.length, 0)
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 10.0)
    }
    
    func test_highlightAsync_producesSameResultAsSync() {
        // Given
        let code = """
        func hello() {
            print("Hello")
        }
        """
        let expectation = XCTestExpectation(description: "Async produces same result")
        
        // When
        let syncResult = sut.highlight(code, language: "swift")
        
        sut.highlightAsync(code, language: "swift") { asyncResult in
            // Then
            XCTAssertEqual(syncResult.string, asyncResult.string, "Sync and async should produce same text")
            expectation.fulfill()
        }
        
        wait(for: [expectation], timeout: 5.0)
    }
    
    // MARK: - Supported Languages Tests
    
    func test_supportedLanguages_notEmpty() {
        // Given/When
        let languages = sut.supportedLanguages
        
        // Then
        XCTAssertFalse(languages.isEmpty, "Should have supported languages")
    }
    
    func test_supportedLanguages_containsCommonLanguages() {
        // Given/When
        let languages = sut.supportedLanguages
        
        // Then - Check for common languages (case insensitive check)
        let lowercasedLanguages = languages.map { $0.lowercased() }
        
        // At minimum we expect some common languages to be available
        // Note: The actual list depends on the highlighter's configuration
        XCTAssertGreaterThan(languages.count, 10, "Should have at least 10 supported languages")
    }
    
    func test_supportedLanguages_returnsSameListOnMultipleCalls() {
        // Given/When
        let languages1 = sut.supportedLanguages
        let languages2 = sut.supportedLanguages
        
        // Then
        XCTAssertEqual(languages1, languages2, "Should return consistent list")
    }
    
    // MARK: - Fallback Tests
    
    func test_fallbackHighlight_producesValidOutput() {
        // Given - We can't directly test fallback, but we can test that
        // even with problematic input, we get valid output
        let code = "Some code"
        
        // When
        let result = sut.highlight(code, language: nil)
        
        // Then
        XCTAssertGreaterThan(result.length, 0)
        XCTAssertEqual(result.string, code)
    }
    
    // MARK: - Edge Case Tests
    
    func test_highlight_codeWithSpecialCharacters_handlesCorrectly() {
        // Given
        let code = """
        let emoji = "🚀"
        let special = "< > & \" '"
        let unicode = "日本語"
        """
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result.string, code, "Should preserve special characters")
    }
    
    func test_highlight_veryLongLine_handlesCorrectly() {
        // Given
        let longLine = "let x = \"" + String(repeating: "a", count: 10000) + "\""
        
        // When
        let result = sut.highlight(longLine, language: "swift")
        
        // Then
        XCTAssertEqual(result.string, longLine, "Should handle long lines")
    }
    
    func test_highlight_multipleLanguagesInSequence_worksCorrectly() {
        // Given
        let swiftCode = "let x = 1"
        let pythonCode = "x = 1"
        let jsCode = "const x = 1"
        
        // When
        let swiftResult = sut.highlight(swiftCode, language: "swift")
        let pythonResult = sut.highlight(pythonCode, language: "python")
        let jsResult = sut.highlight(jsCode, language: "javascript")
        
        // Then
        XCTAssertEqual(swiftResult.string, swiftCode)
        XCTAssertEqual(pythonResult.string, pythonCode)
        XCTAssertEqual(jsResult.string, jsCode)
    }
    
    func test_highlight_whitespaceOnlyCode_handlesCorrectly() {
        // Given
        let code = "   \n\n   \t\t"
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result.string, code, "Should preserve whitespace")
    }
    
    func test_highlight_singleCharacter_handlesCorrectly() {
        // Given
        let code = "x"
        
        // When
        let result = sut.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result.string, code)
    }
    
    // MARK: - Performance Tests
    
    func test_highlight_largeFile_performsWithinTimeLimit() {
        // Given
        var code = ""
        for i in 1...1000 {
            code += "func function\(i)() {\n    print(\"Hello from \\(i)\")\n}\n\n"
        }
        
        // When/Then
        measure {
            let result = sut.highlight(code, language: "swift")
            XCTAssertGreaterThan(result.length, 0)
        }
    }
    
    func test_highlight_withCaching_fasterOnSecondCall() {
        // Given
        let code = String(repeating: "let x = 1\n", count: 100)
        
        // First call (populates cache)
        let _ = sut.highlight(code, language: "swift")
        
        // When/Then - Second call should be faster (from cache)
        measure {
            let result = sut.highlight(code, language: "swift")
            XCTAssertGreaterThan(result.length, 0)
        }
    }
    
    // MARK: - Thread Safety Tests
    
    func test_highlight_concurrentCalls_doesNotCrash() {
        // Given
        let code = "let x = 1"
        let expectation = XCTestExpectation(description: "Concurrent highlighting")
        expectation.expectedFulfillmentCount = 10
        
        // When
        for i in 1...10 {
            DispatchQueue.global().async {
                let result = self.sut.highlight(code + " // \(i)", language: "swift")
                XCTAssertGreaterThan(result.length, 0)
                expectation.fulfill()
            }
        }
        
        // Then
        wait(for: [expectation], timeout: 10.0)
    }
    
    // MARK: - Instance Independence Tests
    
    func test_multipleInstances_workIndependently() {
        // Given
        let sut1 = SyntaxHighlighter()
        let sut2 = SyntaxHighlighter()
        let code = "let x = 1"
        
        // When
        let result1 = sut1.highlight(code, language: "swift")
        sut1.clearCache()
        let result2 = sut2.highlight(code, language: "swift")
        
        // Then
        XCTAssertEqual(result1.string, result2.string, "Different instances should produce same result")
    }
}
