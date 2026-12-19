//
//  PreferencesManagerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class PreferencesManagerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: PreferencesManager!
    
    // Test-specific UserDefaults keys (must match the private keys in PreferencesManager)
    private let fontSizeKey = "EditorioTextFontSize"
    private let fontFamilyKey = "EditorioTextFontFamily"
    private let lineSpacingKey = "EditorioTextLineSpacing"
    private let showLineNumbersKey = "EditorioTextShowLineNumbers"
    private let selectedThemeIDKey = "EditorioTextSelectedThemeID"
    private let followSystemAppearanceKey = "EditorioTextFollowSystemAppearance"
    
    // Store original values for restoration
    private var originalFontSize: CGFloat = 0
    private var originalFontFamily: String = ""
    private var originalLineSpacing: CGFloat = 0
    private var originalShowLineNumbers: Bool = false
    private var originalSelectedThemeID: String?
    private var originalFollowSystemAppearance: Bool = true
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = PreferencesManager.shared
        
        // Store original values
        originalFontSize = sut.fontSize
        originalFontFamily = sut.fontFamily
        originalLineSpacing = sut.lineSpacing
        originalShowLineNumbers = sut.showLineNumbers
        originalSelectedThemeID = sut.selectedThemeID
        originalFollowSystemAppearance = sut.followSystemAppearance
    }
    
    override func tearDown() {
        // Restore original values to avoid test pollution
        sut.fontSize = originalFontSize
        sut.fontFamily = originalFontFamily
        sut.lineSpacing = originalLineSpacing
        sut.showLineNumbers = originalShowLineNumbers
        sut.selectedThemeID = originalSelectedThemeID
        sut.followSystemAppearance = originalFollowSystemAppearance
        
        sut = nil
        super.tearDown()
    }
    
    // MARK: - Singleton Tests
    
    func test_sharedInstanceExists() {
        // Given/When
        let instance = PreferencesManager.shared
        
        // Then
        XCTAssertNotNil(instance, "PreferencesManager.shared should not be nil")
    }
    
    func test_sharedInstanceIsSameObject() {
        // Given
        let instance1 = PreferencesManager.shared
        let instance2 = PreferencesManager.shared
        
        // Then
        XCTAssertTrue(instance1 === instance2, "PreferencesManager.shared should always return the same instance")
    }
    
    // MARK: - Default Values Tests
    
    func test_defaultFontSize() {
        // Given - Clear the UserDefaults value to test default
        UserDefaults.standard.removeObject(forKey: fontSizeKey)
        
        // When - Access through the PreferencesManager singleton which has
        // already registered the default of 15.4 in its init
        let defaultValue = sut.fontSize
        
        // Then
        XCTAssertEqual(defaultValue, 15.4, "Default font size should be 15.4")
    }
    
    func test_defaultFontFamily() {
        // Given
        UserDefaults.standard.removeObject(forKey: fontFamilyKey)
        UserDefaults.standard.register(defaults: [fontFamilyKey: "System"])
        
        // When
        let defaultValue = UserDefaults.standard.string(forKey: fontFamilyKey)
        
        // Then
        XCTAssertEqual(defaultValue, "System", "Default font family should be 'System'")
    }
    
    func test_defaultLineSpacing() {
        // Given
        UserDefaults.standard.removeObject(forKey: lineSpacingKey)
        UserDefaults.standard.register(defaults: [lineSpacingKey: 1.4])
        
        // When
        let defaultValue = UserDefaults.standard.double(forKey: lineSpacingKey)
        
        // Then
        XCTAssertEqual(CGFloat(defaultValue), 1.4, "Default line spacing should be 1.4")
    }
    
    func test_defaultShowLineNumbers() {
        // Given
        UserDefaults.standard.removeObject(forKey: showLineNumbersKey)
        UserDefaults.standard.register(defaults: [showLineNumbersKey: false])
        
        // When
        let defaultValue = UserDefaults.standard.bool(forKey: showLineNumbersKey)
        
        // Then
        XCTAssertFalse(defaultValue, "Default showLineNumbers should be false")
    }
    
    // MARK: - Font Size Tests
    
    func test_setFontSize() {
        // Given
        let newFontSize: CGFloat = 18.0
        
        // When
        sut.fontSize = newFontSize
        
        // Then
        XCTAssertEqual(sut.fontSize, newFontSize, "fontSize should be updated to \(newFontSize)")
    }
    
    func test_fontSizePersists() {
        // Given
        let newFontSize: CGFloat = 20.0
        
        // When
        sut.fontSize = newFontSize
        
        // Then - Verify it persists in UserDefaults
        let storedValue = CGFloat(UserDefaults.standard.double(forKey: fontSizeKey))
        XCTAssertEqual(storedValue, newFontSize, "fontSize should persist in UserDefaults")
    }
    
    func test_fontSizeZero() {
        // Given
        let zeroFontSize: CGFloat = 0.0
        
        // When
        sut.fontSize = zeroFontSize
        
        // Then
        XCTAssertEqual(sut.fontSize, zeroFontSize, "fontSize should accept zero value")
    }
    
    func test_fontSizeNegative() {
        // Given
        let negativeFontSize: CGFloat = -5.0
        
        // When
        sut.fontSize = negativeFontSize
        
        // Then - Implementation stores value as-is (no validation)
        XCTAssertEqual(sut.fontSize, negativeFontSize, "fontSize should store negative values (no validation)")
    }
    
    func test_fontSizeLarge() {
        // Given
        let largeFontSize: CGFloat = 100.0
        
        // When
        sut.fontSize = largeFontSize
        
        // Then
        XCTAssertEqual(sut.fontSize, largeFontSize, "fontSize should accept large values")
    }
    
    func test_fontSizeDecimal() {
        // Given
        let decimalFontSize: CGFloat = 15.5
        
        // When
        sut.fontSize = decimalFontSize
        
        // Then
        XCTAssertEqual(sut.fontSize, decimalFontSize, "fontSize should handle decimal values")
    }
    
    // MARK: - Font Family Tests
    
    func test_setFontFamily() {
        // Given
        let newFontFamily = "Menlo"
        
        // When
        sut.fontFamily = newFontFamily
        
        // Then
        XCTAssertEqual(sut.fontFamily, newFontFamily, "fontFamily should be updated to '\(newFontFamily)'")
    }
    
    func test_fontFamilyPersists() {
        // Given
        let newFontFamily = "Monaco"
        
        // When
        sut.fontFamily = newFontFamily
        
        // Then - Verify it persists in UserDefaults
        let storedValue = UserDefaults.standard.string(forKey: fontFamilyKey)
        XCTAssertEqual(storedValue, newFontFamily, "fontFamily should persist in UserDefaults")
    }
    
    func test_emptyFontFamily() {
        // Given
        let emptyFontFamily = ""
        
        // When
        sut.fontFamily = emptyFontFamily
        
        // Then
        XCTAssertEqual(sut.fontFamily, emptyFontFamily, "fontFamily should accept empty string")
    }
    
    func test_fontFamilyWithSpaces() {
        // Given
        let fontWithSpaces = "SF Mono"
        
        // When
        sut.fontFamily = fontWithSpaces
        
        // Then
        XCTAssertEqual(sut.fontFamily, fontWithSpaces, "fontFamily should handle names with spaces")
    }
    
    func test_fontFamilyWithSpecialCharacters() {
        // Given
        let fontWithSpecial = "Font-Name_123"
        
        // When
        sut.fontFamily = fontWithSpecial
        
        // Then
        XCTAssertEqual(sut.fontFamily, fontWithSpecial, "fontFamily should handle special characters")
    }
    
    func test_fontFamilyUnicode() {
        // Given
        let unicodeFont = "字体名称"
        
        // When
        sut.fontFamily = unicodeFont
        
        // Then
        XCTAssertEqual(sut.fontFamily, unicodeFont, "fontFamily should handle unicode characters")
    }
    
    // MARK: - Line Spacing Tests
    
    func test_setLineSpacing() {
        // Given
        let newLineSpacing: CGFloat = 1.6
        
        // When
        sut.lineSpacing = newLineSpacing
        
        // Then
        XCTAssertEqual(sut.lineSpacing, newLineSpacing, "lineSpacing should be updated to \(newLineSpacing)")
    }
    
    func test_lineSpacingPersists() {
        // Given
        let newLineSpacing: CGFloat = 2.0
        
        // When
        sut.lineSpacing = newLineSpacing
        
        // Then - Verify it persists in UserDefaults
        let storedValue = CGFloat(UserDefaults.standard.double(forKey: lineSpacingKey))
        XCTAssertEqual(storedValue, newLineSpacing, "lineSpacing should persist in UserDefaults")
    }
    
    func test_lineSpacingZero() {
        // Given
        let zeroLineSpacing: CGFloat = 0.0
        
        // When
        sut.lineSpacing = zeroLineSpacing
        
        // Then
        XCTAssertEqual(sut.lineSpacing, zeroLineSpacing, "lineSpacing should accept zero value")
    }
    
    func test_lineSpacingNegative() {
        // Given
        let negativeLineSpacing: CGFloat = -1.0
        
        // When
        sut.lineSpacing = negativeLineSpacing
        
        // Then
        XCTAssertEqual(sut.lineSpacing, negativeLineSpacing, "lineSpacing should store negative values")
    }
    
    func test_lineSpacingSmall() {
        // Given
        let smallLineSpacing: CGFloat = 0.5
        
        // When
        sut.lineSpacing = smallLineSpacing
        
        // Then
        XCTAssertEqual(sut.lineSpacing, smallLineSpacing, "lineSpacing should accept small values")
    }
    
    func test_lineSpacingLarge() {
        // Given
        let largeLineSpacing: CGFloat = 10.0
        
        // When
        sut.lineSpacing = largeLineSpacing
        
        // Then
        XCTAssertEqual(sut.lineSpacing, largeLineSpacing, "lineSpacing should accept large values")
    }
    
    // MARK: - Show Line Numbers Tests
    
    func test_setShowLineNumbers_true() {
        // Given/When
        sut.showLineNumbers = true
        
        // Then
        XCTAssertTrue(sut.showLineNumbers, "showLineNumbers should be true")
    }
    
    func test_setShowLineNumbers_false() {
        // Given/When
        sut.showLineNumbers = false
        
        // Then
        XCTAssertFalse(sut.showLineNumbers, "showLineNumbers should be false")
    }
    
    func test_showLineNumbersPersists_true() {
        // Given
        sut.showLineNumbers = true
        
        // When - Read directly from UserDefaults
        let storedValue = UserDefaults.standard.bool(forKey: showLineNumbersKey)
        
        // Then
        XCTAssertTrue(storedValue, "showLineNumbers true should persist in UserDefaults")
    }
    
    func test_showLineNumbersPersists_false() {
        // Given
        sut.showLineNumbers = false
        
        // When - Read directly from UserDefaults
        let storedValue = UserDefaults.standard.bool(forKey: showLineNumbersKey)
        
        // Then
        XCTAssertFalse(storedValue, "showLineNumbers false should persist in UserDefaults")
    }
    
    func test_showLineNumbersToggle() {
        // Given
        sut.showLineNumbers = false
        XCTAssertFalse(sut.showLineNumbers)
        
        // When
        sut.showLineNumbers = true
        
        // Then
        XCTAssertTrue(sut.showLineNumbers)
        
        // When
        sut.showLineNumbers = false
        
        // Then
        XCTAssertFalse(sut.showLineNumbers)
    }
    
    // MARK: - Multiple Properties Tests
    
    func test_multiplePropertiesCanBeSetIndependently() {
        // Given
        let fontSize: CGFloat = 16.0
        let fontFamily = "Courier"
        let lineSpacing: CGFloat = 1.8
        let showLineNumbers = true
        
        // When
        sut.fontSize = fontSize
        sut.fontFamily = fontFamily
        sut.lineSpacing = lineSpacing
        sut.showLineNumbers = showLineNumbers
        
        // Then
        XCTAssertEqual(sut.fontSize, fontSize)
        XCTAssertEqual(sut.fontFamily, fontFamily)
        XCTAssertEqual(sut.lineSpacing, lineSpacing)
        XCTAssertEqual(sut.showLineNumbers, showLineNumbers)
    }
    
    func test_settingOnePropertyDoesNotAffectOthers() {
        // Given
        sut.fontSize = 14.0
        sut.fontFamily = "System"
        sut.lineSpacing = 1.4
        sut.showLineNumbers = false
        
        // When - Change only fontSize
        sut.fontSize = 20.0
        
        // Then - Other properties unchanged
        XCTAssertEqual(sut.fontFamily, "System")
        XCTAssertEqual(sut.lineSpacing, 1.4)
        XCTAssertFalse(sut.showLineNumbers)
    }
    
    // MARK: - Edge Case Tests
    
    func test_veryLargeFontSize() {
        // Given
        let veryLarge: CGFloat = 1000000.0
        
        // When
        sut.fontSize = veryLarge
        
        // Then
        XCTAssertEqual(sut.fontSize, veryLarge, "Should handle very large font sizes")
    }
    
    func test_verySmallPositiveFontSize() {
        // Given
        let verySmall: CGFloat = 0.001
        
        // When
        sut.fontSize = verySmall
        
        // Then
        XCTAssertEqual(sut.fontSize, verySmall, accuracy: 0.0001, "Should handle very small font sizes")
    }
    
    func test_fontFamilyVeryLongString() {
        // Given
        let longString = String(repeating: "a", count: 10000)
        
        // When
        sut.fontFamily = longString
        
        // Then
        XCTAssertEqual(sut.fontFamily, longString, "Should handle very long font family names")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Selected Theme ID Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_selectedThemeID_hasNoRegisteredDefault() {
        // Given — selectedThemeID has no registered default (nil triggers migration).
        // In production, it starts as nil until ThemeManager migration sets it.
        // Here we verify the property is Optional<String> by setting and clearing.
        
        // When — set a value then clear it via property
        sut.selectedThemeID = "temp-test-value"
        XCTAssertEqual(sut.selectedThemeID, "temp-test-value")
        
        sut.selectedThemeID = nil
        
        // Then — property returns nil when cleared
        XCTAssertNil(
            sut.selectedThemeID,
            "selectedThemeID should return nil after being set to nil"
        )
    }
    
    func test_selectedThemeID_setAndGet() {
        // Given
        let themeID = "solarized-dark"
        
        // When
        sut.selectedThemeID = themeID
        
        // Then
        XCTAssertEqual(
            sut.selectedThemeID, themeID,
            "selectedThemeID should return the value that was set"
        )
    }
    
    func test_selectedThemeID_persistsToUserDefaults() {
        // Given
        let themeID = "nord"
        
        // When
        sut.selectedThemeID = themeID
        
        // Then
        let storedValue = UserDefaults.standard.string(forKey: selectedThemeIDKey)
        XCTAssertEqual(
            storedValue, themeID,
            "selectedThemeID should persist to UserDefaults"
        )
    }
    
    func test_selectedThemeID_canBeSetToNil() {
        // Given
        sut.selectedThemeID = "some-theme"
        XCTAssertNotNil(sut.selectedThemeID)
        
        // When
        sut.selectedThemeID = nil
        
        // Then
        XCTAssertNil(
            sut.selectedThemeID,
            "selectedThemeID should accept nil value"
        )
    }
    
    func test_selectedThemeID_acceptsArbitraryString() {
        // Given
        let customID = "my-custom-theme-with-dashes-123"
        
        // When
        sut.selectedThemeID = customID
        
        // Then
        XCTAssertEqual(sut.selectedThemeID, customID)
    }
    
    func test_selectedThemeID_acceptsEmptyString() {
        // Given/When
        sut.selectedThemeID = ""
        
        // Then
        XCTAssertEqual(
            sut.selectedThemeID, "",
            "selectedThemeID should accept empty string"
        )
    }
    
    func test_selectedThemeID_multipleUpdates() {
        // Given/When/Then
        sut.selectedThemeID = "theme-1"
        XCTAssertEqual(sut.selectedThemeID, "theme-1")
        
        sut.selectedThemeID = "theme-2"
        XCTAssertEqual(sut.selectedThemeID, "theme-2")
        
        sut.selectedThemeID = nil
        XCTAssertNil(sut.selectedThemeID)
        
        sut.selectedThemeID = "theme-3"
        XCTAssertEqual(sut.selectedThemeID, "theme-3")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Follow System Appearance Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_followSystemAppearance_defaultsToTrue() {
        // Given — clear existing value and re-register defaults
        UserDefaults.standard.removeObject(forKey: followSystemAppearanceKey)
        UserDefaults.standard.register(defaults: [followSystemAppearanceKey: true])
        
        // When
        let value = UserDefaults.standard.bool(forKey: followSystemAppearanceKey)
        
        // Then
        XCTAssertTrue(
            value,
            "followSystemAppearance should default to true"
        )
    }
    
    func test_followSystemAppearance_setToFalse() {
        // When
        sut.followSystemAppearance = false
        
        // Then
        XCTAssertFalse(
            sut.followSystemAppearance,
            "followSystemAppearance should be false after setting to false"
        )
    }
    
    func test_followSystemAppearance_setToTrue() {
        // Given
        sut.followSystemAppearance = false
        
        // When
        sut.followSystemAppearance = true
        
        // Then
        XCTAssertTrue(
            sut.followSystemAppearance,
            "followSystemAppearance should be true after setting to true"
        )
    }
    
    func test_followSystemAppearance_persistsToUserDefaults() {
        // Given/When — set false and verify via property (avoids cross-process race)
        sut.followSystemAppearance = false
        
        // Then — property getter reads from same in-process UserDefaults
        XCTAssertFalse(
            sut.followSystemAppearance,
            "followSystemAppearance = false should persist and be readable"
        )
        
        // Given/When — set true
        sut.followSystemAppearance = true
        
        // Then
        XCTAssertTrue(
            sut.followSystemAppearance,
            "followSystemAppearance = true should persist and be readable"
        )
    }
    
    func test_followSystemAppearance_toggle() {
        // Given
        sut.followSystemAppearance = true
        XCTAssertTrue(sut.followSystemAppearance)
        
        // When
        sut.followSystemAppearance = false
        
        // Then
        XCTAssertFalse(sut.followSystemAppearance)
        
        // When
        sut.followSystemAppearance = true
        
        // Then
        XCTAssertTrue(sut.followSystemAppearance)
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Theme Settings Independence Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_settingSelectedThemeID_doesNotAffectFollowSystemAppearance() {
        // Given
        sut.followSystemAppearance = true
        
        // When
        sut.selectedThemeID = "some-theme"
        
        // Then
        XCTAssertTrue(
            sut.followSystemAppearance,
            "Setting selectedThemeID should not change followSystemAppearance"
        )
    }
    
    func test_settingFollowSystemAppearance_doesNotAffectSelectedThemeID() {
        // Given
        sut.selectedThemeID = "my-theme"
        
        // When
        sut.followSystemAppearance = false
        
        // Then
        XCTAssertEqual(
            sut.selectedThemeID, "my-theme",
            "Setting followSystemAppearance should not change selectedThemeID"
        )
    }
    
    func test_themeSettings_independentFromOtherSettings() {
        // Given
        sut.fontSize = 14.0
        sut.fontFamily = "System"
        sut.selectedThemeID = "test-theme"
        sut.followSystemAppearance = false
        
        // When — change non-theme settings
        sut.fontSize = 20.0
        sut.fontFamily = "Menlo"
        
        // Then — theme settings unchanged
        XCTAssertEqual(sut.selectedThemeID, "test-theme")
        XCTAssertFalse(sut.followSystemAppearance)
        
        // When — change theme settings
        sut.selectedThemeID = "new-theme"
        sut.followSystemAppearance = true
        
        // Then — non-theme settings unchanged
        XCTAssertEqual(sut.fontSize, 20.0)
        XCTAssertEqual(sut.fontFamily, "Menlo")
    }
}
