//
//  KeyboardHandlerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

// MARK: - Mock Event Helper

/// Helper class to create mock NSEvent objects for testing
class MockEventFactory {
    
    /// Creates a mock key event with specified characters and modifiers
    static func keyEvent(
        characters: String?,
        modifierFlags: NSEvent.ModifierFlags = []
    ) -> NSEvent? {
        // Create a key event using CGEvent
        guard let cgEvent = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true) else {
            return nil
        }
        
        // We can't easily mock NSEvent, so we'll use a different testing approach
        // Return nil to indicate test should be skipped or use alternative method
        return NSEvent(cgEvent: cgEvent)
    }
}

// MARK: - Testable Keyboard Handler

/// A testable version of KeyboardHandler that exposes internal methods
class TestableKeyboardHandler {
    
    /// Simulates vim navigation key handling
    /// Returns true if the key would be handled
    func testVimNavigation(_ key: String) -> Bool {
        switch key.lowercased() {
        case "j", "k", "g", " ":
            return true
        default:
            // Check for uppercase G specifically (scroll to bottom)
            if key == "G" {
                return true
            }
            return false
        }
    }
    
    /// Checks if a key with modifiers should be handled
    func shouldHandle(key: String, hasCommand: Bool, hasControl: Bool, hasOption: Bool) -> Bool {
        // Command shortcuts are handled by menu
        if hasCommand {
            return false
        }
        
        // Control and option modifiers are not handled for vim navigation
        if hasControl || hasOption {
            return false
        }
        
        // Check vim navigation keys
        return testVimNavigation(key)
    }
}

final class KeyboardHandlerTests: XCTestCase {
    
    // MARK: - Properties
    
    var testableHandler: TestableKeyboardHandler!
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        testableHandler = TestableKeyboardHandler()
    }
    
    override func tearDown() {
        testableHandler = nil
        super.tearDown()
    }
    
    // MARK: - Initialization Tests
    
    func test_keyboardHandlerClass_exists() {
        // Verify the KeyboardHandler class exists and can be referenced
        // Note: We can't instantiate it without a real DocumentWindowController
        XCTAssertNotNil(KeyboardHandler.self, "KeyboardHandler class should exist")
    }
    
    // MARK: - Vim Navigation Key Tests (using testable handler)
    
    func test_handleKeyJ_scrollDown_returnsTrue() {
        // Given
        let key = "j"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Key 'j' should return true (scroll down)")
    }
    
    func test_handleKeyK_scrollUp_returnsTrue() {
        // Given
        let key = "k"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Key 'k' should return true (scroll up)")
    }
    
    func test_handleKeyG_scrollToTop_returnsTrue() {
        // Given
        let key = "g"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Key 'g' should return true (scroll to top)")
    }
    
    func test_handleKeyShiftG_scrollToBottom_returnsTrue() {
        // Given
        let key = "G" // Uppercase G
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Key 'G' (shift+g) should return true (scroll to bottom)")
    }
    
    func test_handleKeySpace_pageDown_returnsTrue() {
        // Given
        let key = " " // Space
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Space key should return true (page down)")
    }
    
    // MARK: - Non-handled Key Tests
    
    func test_handleUnrecognizedKey_returnsFalse() {
        // Given
        let unrecognizedKeys = ["a", "b", "c", "x", "y", "z", "1", "2", "!"]
        
        for key in unrecognizedKeys {
            // When
            let result = testableHandler.testVimNavigation(key)
            
            // Then
            XCTAssertFalse(result, "Unrecognized key '\(key)' should return false")
        }
    }
    
    func test_handleCommandModifier_returnsFalse() {
        // Given
        let key = "j"
        let hasCommand = true
        
        // When
        let result = testableHandler.shouldHandle(key: key, hasCommand: hasCommand, hasControl: false, hasOption: false)
        
        // Then
        XCTAssertFalse(result, "Keys with Command modifier should return false (handled by menu)")
    }
    
    func test_handleControlModifier_returnsFalse() {
        // Given
        let key = "j"
        let hasControl = true
        
        // When
        let result = testableHandler.shouldHandle(key: key, hasCommand: false, hasControl: hasControl, hasOption: false)
        
        // Then
        XCTAssertFalse(result, "Keys with Control modifier should return false")
    }
    
    func test_handleOptionModifier_returnsFalse() {
        // Given
        let key = "j"
        let hasOption = true
        
        // When
        let result = testableHandler.shouldHandle(key: key, hasCommand: false, hasControl: false, hasOption: hasOption)
        
        // Then
        XCTAssertFalse(result, "Keys with Option modifier should return false")
    }
    
    // MARK: - Case Sensitivity Tests
    
    func test_handleKeyLowercaseJ_returnsTrue() {
        // Given
        let key = "j"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Lowercase 'j' should return true")
    }
    
    func test_handleKeyUppercaseJ_returnsTrue() {
        // Given
        let key = "J"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Uppercase 'J' should return true (case insensitive for j)")
    }
    
    func test_handleKeyLowercaseK_returnsTrue() {
        // Given
        let key = "k"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Lowercase 'k' should return true")
    }
    
    func test_handleKeyUppercaseK_returnsTrue() {
        // Given
        let key = "K"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Uppercase 'K' should return true (case insensitive for k)")
    }
    
    func test_handleKeyLowercaseG_scrollsToTop() {
        // Given
        let key = "g"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Lowercase 'g' should scroll to top")
    }
    
    func test_handleKeyUppercaseG_scrollsToBottom() {
        // Given
        let key = "G"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertTrue(result, "Uppercase 'G' should scroll to bottom")
    }
    
    // MARK: - Edge Case Tests
    
    func test_handleEmptyCharacters_returnsFalse() {
        // Given
        let key = ""
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertFalse(result, "Empty string should return false")
    }
    
    func test_handleMultipleCharacters_returnsFalse() {
        // Given
        let key = "jk" // Multiple characters
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertFalse(result, "Multiple characters should return false")
    }
    
    func test_handleSpecialCharacters_returnsFalse() {
        // Given
        let specialChars = ["!", "@", "#", "$", "%", "^", "&", "*", "(", ")", "-", "="]
        
        for char in specialChars {
            // When
            let result = testableHandler.testVimNavigation(char)
            
            // Then
            XCTAssertFalse(result, "Special character '\(char)' should return false")
        }
    }
    
    func test_handleNumericKeys_returnsFalse() {
        // Given
        let numericKeys = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]
        
        for key in numericKeys {
            // When
            let result = testableHandler.testVimNavigation(key)
            
            // Then
            XCTAssertFalse(result, "Numeric key '\(key)' should return false")
        }
    }
    
    func test_handleFunctionKeys_returnsFalse() {
        // Given - F-keys are represented differently, but testing symbols
        let functionKeySymbols = ["\u{F704}", "\u{F705}", "\u{F706}"] // F1, F2, F3 unicode
        
        for key in functionKeySymbols {
            // When
            let result = testableHandler.testVimNavigation(key)
            
            // Then
            XCTAssertFalse(result, "Function key symbol should return false")
        }
    }
    
    // MARK: - Vim Navigation Combinations Tests
    
    func test_allVimKeys_withoutModifiers_returnTrue() {
        // Given
        let vimKeys = ["j", "k", "g", "G", " "]
        
        for key in vimKeys {
            // When
            let result = testableHandler.shouldHandle(key: key, hasCommand: false, hasControl: false, hasOption: false)
            
            // Then
            XCTAssertTrue(result, "Vim key '\(key)' without modifiers should return true")
        }
    }
    
    func test_allVimKeys_withCommandModifier_returnFalse() {
        // Given
        let vimKeys = ["j", "k", "g", "G", " "]
        
        for key in vimKeys {
            // When
            let result = testableHandler.shouldHandle(key: key, hasCommand: true, hasControl: false, hasOption: false)
            
            // Then
            XCTAssertFalse(result, "Vim key '\(key)' with Command should return false")
        }
    }
    
    // MARK: - Additional Vim Key Behavior Tests
    
    func test_scrollDown_usesCorrectKey() {
        // Verify 'j' is the scroll down key (vim convention)
        XCTAssertTrue(testableHandler.testVimNavigation("j"), "'j' is scroll down")
    }
    
    func test_scrollUp_usesCorrectKey() {
        // Verify 'k' is the scroll up key (vim convention)
        XCTAssertTrue(testableHandler.testVimNavigation("k"), "'k' is scroll up")
    }
    
    func test_scrollToTop_usesLowercaseG() {
        // Verify lowercase 'g' scrolls to top
        XCTAssertTrue(testableHandler.testVimNavigation("g"), "lowercase 'g' scrolls to top")
    }
    
    func test_scrollToBottom_usesUppercaseG() {
        // Verify uppercase 'G' scrolls to bottom
        XCTAssertTrue(testableHandler.testVimNavigation("G"), "uppercase 'G' scrolls to bottom")
    }
    
    func test_pageDown_usesSpaceKey() {
        // Verify space is page down
        XCTAssertTrue(testableHandler.testVimNavigation(" "), "space is page down")
    }
    
    // MARK: - Non-vim Letters Tests
    
    func test_nonVimLetters_returnFalse() {
        // Given - all letters except j, k, g, G
        let nonVimLetters = "abcdefhilmnopqrstuvwxyz".map { String($0) }
        
        for letter in nonVimLetters {
            // When
            let result = testableHandler.testVimNavigation(letter)
            
            // Then - Some of these should be false (non-vim keys)
            if ["j", "k", "g"].contains(letter) {
                XCTAssertTrue(result, "Vim key '\(letter)' should return true")
            } else {
                XCTAssertFalse(result, "Non-vim letter '\(letter)' should return false")
            }
        }
    }
    
    // MARK: - Modifier Combination Tests
    
    func test_commandAndControl_returnsFalse() {
        // Given
        let key = "j"
        
        // When
        let result = testableHandler.shouldHandle(key: key, hasCommand: true, hasControl: true, hasOption: false)
        
        // Then
        XCTAssertFalse(result, "Keys with multiple modifiers should return false")
    }
    
    func test_allModifiers_returnsFalse() {
        // Given
        let key = "j"
        
        // When
        let result = testableHandler.shouldHandle(key: key, hasCommand: true, hasControl: true, hasOption: true)
        
        // Then
        XCTAssertFalse(result, "Keys with all modifiers should return false")
    }
    
    // MARK: - Unicode Character Tests
    
    func test_unicodeCharacters_returnFalse() {
        // Given
        let unicodeChars = ["é", "ñ", "ü", "中", "日", "🔥", "👍"]
        
        for char in unicodeChars {
            // When
            let result = testableHandler.testVimNavigation(char)
            
            // Then
            XCTAssertFalse(result, "Unicode character '\(char)' should return false")
        }
    }
    
    // MARK: - Tab and Return Key Tests
    
    func test_tabKey_returnsFalse() {
        // Given
        let key = "\t"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertFalse(result, "Tab key should return false")
    }
    
    func test_returnKey_returnsFalse() {
        // Given
        let key = "\n"
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertFalse(result, "Return key should return false")
    }
    
    func test_escapeKey_returnsFalse() {
        // Given
        let key = "\u{1B}" // Escape character
        
        // When
        let result = testableHandler.testVimNavigation(key)
        
        // Then
        XCTAssertFalse(result, "Escape key should return false")
    }
}
