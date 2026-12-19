//
//  ThemeTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class ThemeTests: XCTestCase {
    
    // MARK: - Theme Struct Tests
    
    func test_themeStructInit_shouldCreateTheme() {
        // Given
        let name = "TestTheme"
        let backgroundColor = NSColor.white
        let textColor = NSColor.black
        let headingColor = NSColor.darkGray
        let linkColor = NSColor.blue
        let codeBackgroundColor = NSColor.lightGray
        let codeTextColor = NSColor.red
        let blockquoteColor = NSColor.gray
        let separatorColor = NSColor.separatorColor
        
        // When
        let theme = Theme(
            name: name,
            backgroundColor: backgroundColor,
            textColor: textColor,
            headingColor: headingColor,
            linkColor: linkColor,
            codeBackgroundColor: codeBackgroundColor,
            codeTextColor: codeTextColor,
            blockquoteColor: blockquoteColor,
            separatorColor: separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.name, name, "Theme name should be set correctly")
        XCTAssertEqual(theme.backgroundColor, backgroundColor, "Background color should be set correctly")
        XCTAssertEqual(theme.textColor, textColor, "Text color should be set correctly")
        XCTAssertEqual(theme.headingColor, headingColor, "Heading color should be set correctly")
        XCTAssertEqual(theme.linkColor, linkColor, "Link color should be set correctly")
        XCTAssertEqual(theme.codeBackgroundColor, codeBackgroundColor, "Code background color should be set correctly")
        XCTAssertEqual(theme.codeTextColor, codeTextColor, "Code text color should be set correctly")
        XCTAssertEqual(theme.blockquoteColor, blockquoteColor, "Blockquote color should be set correctly")
        XCTAssertEqual(theme.separatorColor, separatorColor, "Separator color should be set correctly")
    }
    
    func test_themeHasAllProperties_shouldBeAccessible() {
        // Given
        let theme = Theme.light
        
        // When/Then - all properties should be accessible
        XCTAssertNotNil(theme.name, "Name should be accessible")
        XCTAssertNotNil(theme.backgroundColor, "Background color should be accessible")
        XCTAssertNotNil(theme.textColor, "Text color should be accessible")
        XCTAssertNotNil(theme.headingColor, "Heading color should be accessible")
        XCTAssertNotNil(theme.linkColor, "Link color should be accessible")
        XCTAssertNotNil(theme.codeBackgroundColor, "Code background color should be accessible")
        XCTAssertNotNil(theme.codeTextColor, "Code text color should be accessible")
        XCTAssertNotNil(theme.blockquoteColor, "Blockquote color should be accessible")
        XCTAssertNotNil(theme.separatorColor, "Separator color should be accessible")
    }
    
    // MARK: - Light Theme Tests
    
    func test_lightTheme_exists() {
        // Given/When
        let theme = Theme.light
        
        // Then
        XCTAssertNotNil(theme, "Light theme should exist")
    }
    
    func test_lightTheme_hasCorrectName() {
        // Given/When
        let theme = Theme.light
        
        // Then
        XCTAssertEqual(theme.name, "light", "Light theme should be named 'light'")
    }
    
    func test_lightTheme_backgroundColor_isLight() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.backgroundColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - light background should have high RGB values (close to 1.0)
        XCTAssertGreaterThan(red, 0.9, "Light theme background red component should be high")
        XCTAssertGreaterThan(green, 0.9, "Light theme background green component should be high")
        XCTAssertGreaterThan(blue, 0.9, "Light theme background blue component should be high")
    }
    
    func test_lightTheme_textColor_isDark() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.textColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - dark text should have low RGB values (close to 0.0)
        XCTAssertLessThan(red, 0.3, "Light theme text red component should be low")
        XCTAssertLessThan(green, 0.3, "Light theme text green component should be low")
        XCTAssertLessThan(blue, 0.3, "Light theme text blue component should be low")
    }
    
    func test_lightTheme_headingColor_isDark() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.headingColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then
        XCTAssertLessThan(red, 0.3, "Light theme heading red component should be low")
        XCTAssertLessThan(green, 0.3, "Light theme heading green component should be low")
        XCTAssertLessThan(blue, 0.3, "Light theme heading blue component should be low")
    }
    
    func test_lightTheme_linkColor_isBlue() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.linkColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - link color should be bluish (blue > red)
        XCTAssertGreaterThan(blue, red, "Light theme link blue component should be greater than red")
    }
    
    func test_lightTheme_codeBackgroundColor_isSlightlyDarkerThanBackground() {
        // Given
        let theme = Theme.light
        
        // When
        let bgColor = theme.backgroundColor
        let codeBgColor = theme.codeBackgroundColor
        
        var bgRed: CGFloat = 0, bgGreen: CGFloat = 0, bgBlue: CGFloat = 0, bgAlpha: CGFloat = 0
        bgColor.getRed(&bgRed, green: &bgGreen, blue: &bgBlue, alpha: &bgAlpha)
        
        var codeRed: CGFloat = 0, codeGreen: CGFloat = 0, codeBlue: CGFloat = 0, codeAlpha: CGFloat = 0
        codeBgColor.getRed(&codeRed, green: &codeGreen, blue: &codeBlue, alpha: &codeAlpha)
        
        // Then - code background should be slightly darker
        XCTAssertLessThanOrEqual(codeRed, bgRed, "Code background should be slightly darker or equal")
    }
    
    func test_lightTheme_codeTextColor_isDistinct() {
        // Given
        let theme = Theme.light
        
        // When
        let textColor = theme.textColor
        let codeTextColor = theme.codeTextColor
        
        // Then - code text should be different from regular text
        XCTAssertNotEqual(textColor, codeTextColor, "Code text color should differ from regular text color")
    }
    
    func test_lightTheme_blockquoteColor_isGrayish() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.blockquoteColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - gray colors have similar RGB values
        let maxDiff = max(abs(red - green), abs(green - blue), abs(red - blue))
        XCTAssertLessThan(maxDiff, 0.1, "Blockquote color should be grayish (similar RGB values)")
    }
    
    func test_lightTheme_separatorColor_isLight() {
        // Given
        let theme = Theme.light
        
        // When
        let color = theme.separatorColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - separator should be light (visible but subtle)
        XCTAssertGreaterThan(red, 0.5, "Light theme separator should be light")
    }
    
    // MARK: - Dark Theme Tests
    
    func test_darkTheme_exists() {
        // Given/When
        let theme = Theme.dark
        
        // Then
        XCTAssertNotNil(theme, "Dark theme should exist")
    }
    
    func test_darkTheme_hasCorrectName() {
        // Given/When
        let theme = Theme.dark
        
        // Then
        XCTAssertEqual(theme.name, "dark", "Dark theme should be named 'dark'")
    }
    
    func test_darkTheme_backgroundColor_isDark() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.backgroundColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - dark background should have low RGB values
        XCTAssertLessThan(red, 0.3, "Dark theme background red component should be low")
        XCTAssertLessThan(green, 0.3, "Dark theme background green component should be low")
        XCTAssertLessThan(blue, 0.3, "Dark theme background blue component should be low")
    }
    
    func test_darkTheme_textColor_isLight() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.textColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - light text should have high RGB values
        XCTAssertGreaterThan(red, 0.7, "Dark theme text red component should be high")
        XCTAssertGreaterThan(green, 0.7, "Dark theme text green component should be high")
        XCTAssertGreaterThan(blue, 0.7, "Dark theme text blue component should be high")
    }
    
    func test_darkTheme_headingColor_hasContrast() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.headingColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - heading should be bright enough to read on dark background
        let brightness = (red + green + blue) / 3.0
        XCTAssertGreaterThan(brightness, 0.5, "Dark theme heading should be bright enough to read")
    }
    
    func test_darkTheme_linkColor_isBlue() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.linkColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - link color should be bluish
        XCTAssertGreaterThan(blue, red, "Dark theme link blue component should be greater than red")
    }
    
    func test_darkTheme_codeBackgroundColor_hasContrastWithBackground() {
        // Given
        let theme = Theme.dark
        
        // When
        let bgColor = theme.backgroundColor
        let codeBgColor = theme.codeBackgroundColor
        
        var bgRed: CGFloat = 0, bgGreen: CGFloat = 0, bgBlue: CGFloat = 0, bgAlpha: CGFloat = 0
        bgColor.getRed(&bgRed, green: &bgGreen, blue: &bgBlue, alpha: &bgAlpha)
        
        var codeRed: CGFloat = 0, codeGreen: CGFloat = 0, codeBlue: CGFloat = 0, codeAlpha: CGFloat = 0
        codeBgColor.getRed(&codeRed, green: &codeGreen, blue: &codeBlue, alpha: &codeAlpha)
        
        // Then - code background should differ from document background for visual separation
        let diff = abs(codeRed - bgRed)
        XCTAssertGreaterThan(diff, 0.01, "Dark theme code background should have visible contrast with document background")
    }
    
    func test_darkTheme_codeTextColor_isReadable() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.codeTextColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - code text should be bright enough to read
        let brightness = (red + green + blue) / 3.0
        XCTAssertGreaterThan(brightness, 0.5, "Dark theme code text should be readable")
    }
    
    func test_darkTheme_blockquoteColor_isReadable() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.blockquoteColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - blockquote should be readable on dark background
        let brightness = (red + green + blue) / 3.0
        XCTAssertGreaterThan(brightness, 0.4, "Dark theme blockquote should be readable")
    }
    
    func test_darkTheme_separatorColor_isDark() {
        // Given
        let theme = Theme.dark
        
        // When
        let color = theme.separatorColor
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - separator should be relatively dark
        XCTAssertLessThan(red, 0.5, "Dark theme separator should be relatively dark")
    }
    
    // MARK: - Theme Differences Tests
    
    func test_lightAndDarkThemes_haveDifferentNames() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When/Then
        XCTAssertNotEqual(lightTheme.name, darkTheme.name, "Light and dark themes should have different names")
    }
    
    func test_lightAndDarkThemes_haveDifferentBackgrounds() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When/Then
        XCTAssertNotEqual(lightTheme.backgroundColor, darkTheme.backgroundColor, "Light and dark themes should have different backgrounds")
    }
    
    func test_lightAndDarkThemes_haveDifferentTextColors() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When/Then
        XCTAssertNotEqual(lightTheme.textColor, darkTheme.textColor, "Light and dark themes should have different text colors")
    }
    
    func test_lightAndDarkThemes_haveDifferentHeadingColors() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When/Then
        XCTAssertNotEqual(lightTheme.headingColor, darkTheme.headingColor, "Light and dark themes should have different heading colors")
    }
    
    func test_lightAndDarkThemes_haveDifferentCodeBackgrounds() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When/Then
        XCTAssertNotEqual(lightTheme.codeBackgroundColor, darkTheme.codeBackgroundColor, "Light and dark themes should have different code backgrounds")
    }
    
    func test_lightAndDarkThemes_haveSufficientContrast() {
        // Given
        let lightTheme = Theme.light
        let darkTheme = Theme.dark
        
        // When
        var lightBgRed: CGFloat = 0, lightBgGreen: CGFloat = 0, lightBgBlue: CGFloat = 0, lightBgAlpha: CGFloat = 0
        lightTheme.backgroundColor.getRed(&lightBgRed, green: &lightBgGreen, blue: &lightBgBlue, alpha: &lightBgAlpha)
        
        var darkBgRed: CGFloat = 0, darkBgGreen: CGFloat = 0, darkBgBlue: CGFloat = 0, darkBgAlpha: CGFloat = 0
        darkTheme.backgroundColor.getRed(&darkBgRed, green: &darkBgGreen, blue: &darkBgBlue, alpha: &darkBgAlpha)
        
        let lightBrightness = (lightBgRed + lightBgGreen + lightBgBlue) / 3.0
        let darkBrightness = (darkBgRed + darkBgGreen + darkBgBlue) / 3.0
        
        // Then
        let contrastDifference = abs(lightBrightness - darkBrightness)
        XCTAssertGreaterThan(contrastDifference, 0.5, "Light and dark themes should have significant contrast difference")
    }
    
    // MARK: - Color Validity Tests
    
    func test_allLightThemeColors_areOpaque() {
        // Given
        let theme = Theme.light
        let colors = [
            theme.backgroundColor,
            theme.textColor,
            theme.headingColor,
            theme.linkColor,
            theme.codeBackgroundColor,
            theme.codeTextColor,
            theme.blockquoteColor,
            theme.separatorColor
        ]
        
        // When/Then
        for (index, color) in colors.enumerated() {
            var alpha: CGFloat = 0
            color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
            XCTAssertEqual(alpha, 1.0, "Light theme color at index \(index) should be opaque")
        }
    }
    
    func test_allDarkThemeColors_areOpaque() {
        // Given
        let theme = Theme.dark
        let colors = [
            theme.backgroundColor,
            theme.textColor,
            theme.headingColor,
            theme.linkColor,
            theme.codeBackgroundColor,
            theme.codeTextColor,
            theme.blockquoteColor,
            theme.separatorColor
        ]
        
        // When/Then
        for (index, color) in colors.enumerated() {
            var alpha: CGFloat = 0
            color.getRed(nil, green: nil, blue: nil, alpha: &alpha)
            XCTAssertEqual(alpha, 1.0, "Dark theme color at index \(index) should be opaque")
        }
    }
    
    func test_colorsHaveValidComponents_lightTheme() {
        // Given
        let theme = Theme.light
        let colors = [
            ("backgroundColor", theme.backgroundColor),
            ("textColor", theme.textColor),
            ("headingColor", theme.headingColor),
            ("linkColor", theme.linkColor),
            ("codeBackgroundColor", theme.codeBackgroundColor),
            ("codeTextColor", theme.codeTextColor),
            ("blockquoteColor", theme.blockquoteColor),
            ("separatorColor", theme.separatorColor)
        ]
        
        // When/Then
        for (name, color) in colors {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            
            XCTAssertGreaterThanOrEqual(red, 0.0, "\(name) red should be >= 0")
            XCTAssertLessThanOrEqual(red, 1.0, "\(name) red should be <= 1")
            XCTAssertGreaterThanOrEqual(green, 0.0, "\(name) green should be >= 0")
            XCTAssertLessThanOrEqual(green, 1.0, "\(name) green should be <= 1")
            XCTAssertGreaterThanOrEqual(blue, 0.0, "\(name) blue should be >= 0")
            XCTAssertLessThanOrEqual(blue, 1.0, "\(name) blue should be <= 1")
            XCTAssertGreaterThanOrEqual(alpha, 0.0, "\(name) alpha should be >= 0")
            XCTAssertLessThanOrEqual(alpha, 1.0, "\(name) alpha should be <= 1")
        }
    }
    
    func test_colorsHaveValidComponents_darkTheme() {
        // Given
        let theme = Theme.dark
        let colors = [
            ("backgroundColor", theme.backgroundColor),
            ("textColor", theme.textColor),
            ("headingColor", theme.headingColor),
            ("linkColor", theme.linkColor),
            ("codeBackgroundColor", theme.codeBackgroundColor),
            ("codeTextColor", theme.codeTextColor),
            ("blockquoteColor", theme.blockquoteColor),
            ("separatorColor", theme.separatorColor)
        ]
        
        // When/Then
        for (name, color) in colors {
            var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
            color.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
            
            XCTAssertGreaterThanOrEqual(red, 0.0, "\(name) red should be >= 0")
            XCTAssertLessThanOrEqual(red, 1.0, "\(name) red should be <= 1")
            XCTAssertGreaterThanOrEqual(green, 0.0, "\(name) green should be >= 0")
            XCTAssertLessThanOrEqual(green, 1.0, "\(name) green should be <= 1")
            XCTAssertGreaterThanOrEqual(blue, 0.0, "\(name) blue should be >= 0")
            XCTAssertLessThanOrEqual(blue, 1.0, "\(name) blue should be <= 1")
            XCTAssertGreaterThanOrEqual(alpha, 0.0, "\(name) alpha should be >= 0")
            XCTAssertLessThanOrEqual(alpha, 1.0, "\(name) alpha should be <= 1")
        }
    }
    
    // MARK: - Custom Theme Creation Tests
    
    func test_customThemeCreation_shouldWork() {
        // Given
        let customName = "Custom"
        let customBg = NSColor.cyan
        
        // When
        let theme = Theme(
            name: customName,
            backgroundColor: customBg,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.name, customName, "Custom theme should have custom name")
        XCTAssertEqual(theme.backgroundColor, customBg, "Custom theme should have custom background")
    }
    
    func test_themeWithCustomColors_preservesAllColors() {
        // Given
        let colors: [NSColor] = [
            NSColor(red: 0.1, green: 0.2, blue: 0.3, alpha: 1.0),
            NSColor(red: 0.2, green: 0.3, blue: 0.4, alpha: 1.0),
            NSColor(red: 0.3, green: 0.4, blue: 0.5, alpha: 1.0),
            NSColor(red: 0.4, green: 0.5, blue: 0.6, alpha: 1.0),
            NSColor(red: 0.5, green: 0.6, blue: 0.7, alpha: 1.0),
            NSColor(red: 0.6, green: 0.7, blue: 0.8, alpha: 1.0),
            NSColor(red: 0.7, green: 0.8, blue: 0.9, alpha: 1.0),
            NSColor(red: 0.8, green: 0.9, blue: 1.0, alpha: 1.0)
        ]
        
        // When
        let theme = Theme(
            name: "TestColors",
            backgroundColor: colors[0],
            textColor: colors[1],
            headingColor: colors[2],
            linkColor: colors[3],
            codeBackgroundColor: colors[4],
            codeTextColor: colors[5],
            blockquoteColor: colors[6],
            separatorColor: colors[7]
        )
        
        // Then
        XCTAssertEqual(theme.backgroundColor, colors[0], "Background color should be preserved")
        XCTAssertEqual(theme.textColor, colors[1], "Text color should be preserved")
        XCTAssertEqual(theme.headingColor, colors[2], "Heading color should be preserved")
        XCTAssertEqual(theme.linkColor, colors[3], "Link color should be preserved")
        XCTAssertEqual(theme.codeBackgroundColor, colors[4], "Code background color should be preserved")
        XCTAssertEqual(theme.codeTextColor, colors[5], "Code text color should be preserved")
        XCTAssertEqual(theme.blockquoteColor, colors[6], "Blockquote color should be preserved")
        XCTAssertEqual(theme.separatorColor, colors[7], "Separator color should be preserved")
    }
    
    func test_themeWithEmptyName_shouldWork() {
        // Given/When
        let theme = Theme(
            name: "",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .black,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.name, "", "Theme should accept empty name")
    }
    
    func test_themeWithLongName_shouldWork() {
        // Given
        let longName = String(repeating: "A", count: 1000)
        
        // When
        let theme = Theme(
            name: longName,
            backgroundColor: .white,
            textColor: .black,
            headingColor: .black,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.name, longName, "Theme should accept long name")
    }
    
    // MARK: - Theme Readability Tests
    
    func test_lightTheme_textOnBackgroundHasSufficientContrast() {
        // Given
        let theme = Theme.light
        
        // When
        var bgRed: CGFloat = 0, bgGreen: CGFloat = 0, bgBlue: CGFloat = 0
        theme.backgroundColor.getRed(&bgRed, green: &bgGreen, blue: &bgBlue, alpha: nil)
        
        var textRed: CGFloat = 0, textGreen: CGFloat = 0, textBlue: CGFloat = 0
        theme.textColor.getRed(&textRed, green: &textGreen, blue: &textBlue, alpha: nil)
        
        let bgLuminance = 0.299 * bgRed + 0.587 * bgGreen + 0.114 * bgBlue
        let textLuminance = 0.299 * textRed + 0.587 * textGreen + 0.114 * textBlue
        
        let contrastRatio = abs(bgLuminance - textLuminance)
        
        // Then
        XCTAssertGreaterThan(contrastRatio, 0.5, "Light theme text should have sufficient contrast with background")
    }
    
    func test_darkTheme_textOnBackgroundHasSufficientContrast() {
        // Given
        let theme = Theme.dark
        
        // When
        var bgRed: CGFloat = 0, bgGreen: CGFloat = 0, bgBlue: CGFloat = 0
        theme.backgroundColor.getRed(&bgRed, green: &bgGreen, blue: &bgBlue, alpha: nil)
        
        var textRed: CGFloat = 0, textGreen: CGFloat = 0, textBlue: CGFloat = 0
        theme.textColor.getRed(&textRed, green: &textGreen, blue: &textBlue, alpha: nil)
        
        let bgLuminance = 0.299 * bgRed + 0.587 * bgGreen + 0.114 * bgBlue
        let textLuminance = 0.299 * textRed + 0.587 * textGreen + 0.114 * textBlue
        
        let contrastRatio = abs(bgLuminance - textLuminance)
        
        // Then
        XCTAssertGreaterThan(contrastRatio, 0.5, "Dark theme text should have sufficient contrast with background")
    }
    
    // MARK: - Specific Color Value Tests
    
    func test_lightTheme_backgroundColorValue() {
        // Given
        let theme = Theme.light
        
        // When
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        theme.backgroundColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - verify specific values from Theme.swift
        XCTAssertEqual(red, 0.98, accuracy: 0.01, "Light background red should be 0.98")
        XCTAssertEqual(green, 0.98, accuracy: 0.01, "Light background green should be 0.98")
        XCTAssertEqual(blue, 0.98, accuracy: 0.01, "Light background blue should be 0.98")
        XCTAssertEqual(alpha, 1.0, accuracy: 0.01, "Light background alpha should be 1.0")
    }
    
    func test_lightTheme_textColorValue() {
        // Given
        let theme = Theme.light
        
        // When
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        theme.textColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then
        XCTAssertEqual(red, 0.15, accuracy: 0.01, "Light text red should be 0.15")
        XCTAssertEqual(green, 0.15, accuracy: 0.01, "Light text green should be 0.15")
        XCTAssertEqual(blue, 0.15, accuracy: 0.01, "Light text blue should be 0.15")
    }
    
    func test_darkTheme_backgroundColorValue() {
        // Given
        let theme = Theme.dark
        
        // When
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        theme.backgroundColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then - verify specific values from Theme.swift
        XCTAssertEqual(red, 0.15, accuracy: 0.01, "Dark background red should be 0.15")
        XCTAssertEqual(green, 0.16, accuracy: 0.01, "Dark background green should be 0.16")
        XCTAssertEqual(blue, 0.17, accuracy: 0.01, "Dark background blue should be 0.17")
    }
    
    func test_darkTheme_textColorValue() {
        // Given
        let theme = Theme.dark
        
        // When
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        theme.textColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        
        // Then
        XCTAssertEqual(red, 0.90, accuracy: 0.01, "Dark text red should be 0.90")
        XCTAssertEqual(green, 0.90, accuracy: 0.01, "Dark text green should be 0.90")
        XCTAssertEqual(blue, 0.90, accuracy: 0.01, "Dark text blue should be 0.90")
    }
    
    // MARK: - Theme ID Tests
    
    func test_lightTheme_hasCorrectID() {
        XCTAssertEqual(Theme.light.id, "default-light", "Light theme id should be 'default-light'")
    }
    
    func test_darkTheme_hasCorrectID() {
        XCTAssertEqual(Theme.dark.id, "default-dark", "Dark theme id should be 'default-dark'")
    }
    
    func test_lightAndDarkThemes_haveDifferentIDs() {
        XCTAssertNotEqual(Theme.light.id, Theme.dark.id, "Light and dark themes should have different ids")
    }
    
    // MARK: - UI Chrome Color Tests (Light)
    
    func test_lightTheme_selectionBackgroundColor_exists() {
        let theme = Theme.light
        var alpha: CGFloat = 0
        theme.selectionBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.3, accuracy: 0.01, "Light selection bg alpha should be 0.3")
    }
    
    func test_lightTheme_toolbarBackgroundColor_matchesBackground() {
        let theme = Theme.light
        XCTAssertEqual(theme.toolbarBackgroundColor, theme.backgroundColor,
                        "Light toolbar bg should match background")
    }
    
    func test_lightTheme_sidebarBackgroundColor_exists() {
        let theme = Theme.light
        XCTAssertNotNil(theme.sidebarBackgroundColor)
    }
    
    func test_lightTheme_minimapBackgroundColor_matchesBackgroundAlpha() {
        let theme = Theme.light
        var alpha: CGFloat = 0
        theme.minimapBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 1.0, accuracy: 0.01, "Light minimap alpha should be 1.0 (matches editor background)")
    }
    
    func test_lightTheme_lineNumberColor_hasReducedAlpha() {
        let theme = Theme.light
        var alpha: CGFloat = 0
        theme.lineNumberColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.35, accuracy: 0.01, "Light line number alpha should be 0.35")
    }
    
    // MARK: - UI Chrome Color Tests (Dark)
    
    func test_darkTheme_selectionBackgroundColor_exists() {
        let theme = Theme.dark
        var alpha: CGFloat = 0
        theme.selectionBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.3, accuracy: 0.01, "Dark selection bg alpha should be 0.3")
    }
    
    func test_darkTheme_toolbarBackgroundColor_matchesBackground() {
        let theme = Theme.dark
        XCTAssertEqual(theme.toolbarBackgroundColor, theme.backgroundColor,
                        "Dark toolbar bg should match background")
    }
    
    func test_darkTheme_sidebarBackgroundColor_exists() {
        let theme = Theme.dark
        XCTAssertNotNil(theme.sidebarBackgroundColor)
    }
    
    func test_darkTheme_minimapBackgroundColor_matchesBackgroundAlpha() {
        let theme = Theme.dark
        var alpha: CGFloat = 0
        theme.minimapBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 1.0, accuracy: 0.01, "Dark minimap alpha should be 1.0 (matches editor background)")
    }
    
    func test_darkTheme_lineNumberColor_hasReducedAlpha() {
        let theme = Theme.dark
        var alpha: CGFloat = 0
        theme.lineNumberColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.35, accuracy: 0.01, "Dark line number alpha should be 0.35")
    }
    
    // MARK: - SyntaxColors Tests (New Properties)
    
    func test_lightTheme_syntaxColors_hasAllProperties() {
        let sc = Theme.light.syntaxColors
        XCTAssertNotNil(sc.keyword)
        XCTAssertNotNil(sc.string)
        XCTAssertNotNil(sc.comment)
        XCTAssertNotNil(sc.heading)
        XCTAssertNotNil(sc.link)
        XCTAssertNotNil(sc.code)
        XCTAssertNotNil(sc.emphasis)
        XCTAssertNotNil(sc.function, "function property should exist")
        XCTAssertNotNil(sc.type, "type property should exist")
        XCTAssertNotNil(sc.number, "number property should exist")
    }
    
    func test_darkTheme_syntaxColors_hasAllProperties() {
        let sc = Theme.dark.syntaxColors
        XCTAssertNotNil(sc.keyword)
        XCTAssertNotNil(sc.string)
        XCTAssertNotNil(sc.comment)
        XCTAssertNotNil(sc.heading)
        XCTAssertNotNil(sc.link)
        XCTAssertNotNil(sc.code)
        XCTAssertNotNil(sc.emphasis)
        XCTAssertNotNil(sc.function, "function property should exist")
        XCTAssertNotNil(sc.type, "type property should exist")
        XCTAssertNotNil(sc.number, "number property should exist")
    }
    
    func test_syntaxColors_function_isValidColor() {
        let sc = Theme.light.syntaxColors
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        sc.function.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertGreaterThanOrEqual(r, 0.0)
        XCTAssertLessThanOrEqual(r, 1.0)
        XCTAssertEqual(a, 1.0, accuracy: 0.01, "Function color should be opaque")
    }
    
    func test_syntaxColors_type_isValidColor() {
        let sc = Theme.dark.syntaxColors
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        sc.type.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertGreaterThanOrEqual(r, 0.0)
        XCTAssertLessThanOrEqual(r, 1.0)
        XCTAssertEqual(a, 1.0, accuracy: 0.01, "Type color should be opaque")
    }
    
    func test_syntaxColors_number_isValidColor() {
        let sc = Theme.light.syntaxColors
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        sc.number.getRed(&r, green: &g, blue: &b, alpha: &a)
        XCTAssertGreaterThanOrEqual(r, 0.0)
        XCTAssertLessThanOrEqual(r, 1.0)
        XCTAssertEqual(a, 1.0, accuracy: 0.01, "Number color should be opaque")
    }
    
    func test_syntaxColors_init_10Properties() {
        // Given / When
        let sc = SyntaxColors(
            keyword: .red,
            string: .green,
            comment: .gray,
            heading: .orange,
            link: .blue,
            code: .purple,
            emphasis: .black,
            function: .cyan,
            type: .yellow,
            number: .magenta
        )
        
        // Then
        XCTAssertEqual(sc.keyword, .red)
        XCTAssertEqual(sc.string, .green)
        XCTAssertEqual(sc.comment, .gray)
        XCTAssertEqual(sc.heading, .orange)
        XCTAssertEqual(sc.link, .blue)
        XCTAssertEqual(sc.code, .purple)
        XCTAssertEqual(sc.emphasis, .black)
        XCTAssertEqual(sc.function, .cyan)
        XCTAssertEqual(sc.type, .yellow)
        XCTAssertEqual(sc.number, .magenta)
    }
    
    // MARK: - Backward-Compatible Init (9-param) Tests
    
    func test_backwardCompatibleInit_setsIdToCustom() {
        // Given / When
        let theme = Theme(
            name: "compat",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.id, "custom", "Backward-compatible init should set id to 'custom'")
    }
    
    func test_backwardCompatibleInit_derivesSelectionBg() {
        // Given
        let linkColor = NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "compat",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: linkColor,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        var alpha: CGFloat = 0
        theme.selectionBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.3, accuracy: 0.01, "Selection alpha should be 0.3")
    }
    
    func test_backwardCompatibleInit_derivesToolbarBg() {
        // Given / When
        let bg = NSColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
        let theme = Theme(
            name: "compat",
            backgroundColor: bg,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.toolbarBackgroundColor, bg, "Toolbar bg should equal background")
    }
    
    func test_backwardCompatibleInit_derivesMinimapBg() {
        // Given — use explicit sRGB colors (catalog colors like .white fail with getRed)
        let bg = NSColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
        let text = NSColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "compat",
            backgroundColor: bg,
            textColor: text,
            headingColor: NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1.0),
            linkColor: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0),
            codeBackgroundColor: NSColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0),
            codeTextColor: NSColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1.0),
            blockquoteColor: NSColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0),
            separatorColor: NSColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1.0)
        )
        
        // Then — minimap bg should match background (opaque, no alpha reduction)
        var alpha: CGFloat = 0
        theme.minimapBackgroundColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 1.0, accuracy: 0.01, "Minimap alpha should be 1.0 (matches editor background)")
    }
    
    func test_backwardCompatibleInit_derivesLineNumberColor() {
        // Given — use explicit sRGB colors (catalog colors like .black fail with getRed)
        let bg = NSColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 1.0)
        let text = NSColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "compat",
            backgroundColor: bg,
            textColor: text,
            headingColor: NSColor(red: 0.2, green: 0.2, blue: 0.2, alpha: 1.0),
            linkColor: NSColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1.0),
            codeBackgroundColor: NSColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0),
            codeTextColor: NSColor(red: 0.8, green: 0.2, blue: 0.2, alpha: 1.0),
            blockquoteColor: NSColor(red: 0.5, green: 0.5, blue: 0.5, alpha: 1.0),
            separatorColor: NSColor(red: 0.8, green: 0.8, blue: 0.8, alpha: 1.0)
        )
        
        // Then
        var alpha: CGFloat = 0
        theme.lineNumberColor.getRed(nil, green: nil, blue: nil, alpha: &alpha)
        XCTAssertEqual(alpha, 0.35, accuracy: 0.01, "Line number alpha should be 0.35")
    }
    
    func test_backwardCompatibleInit_derivesSyntaxColors_light() {
        // Given / When
        let theme = Theme(
            name: "light",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then — should use light theme syntax color defaults
        XCTAssertNotNil(theme.syntaxColors.keyword)
        XCTAssertNotNil(theme.syntaxColors.function)
        XCTAssertNotNil(theme.syntaxColors.type)
        XCTAssertNotNil(theme.syntaxColors.number)
    }
    
    func test_backwardCompatibleInit_derivesSyntaxColors_dark() {
        // Given / When
        let theme = Theme(
            name: "dark",
            backgroundColor: NSColor(red: 0.15, green: 0.16, blue: 0.17, alpha: 1.0),
            textColor: NSColor(red: 0.9, green: 0.9, blue: 0.9, alpha: 1.0),
            headingColor: NSColor(red: 0.95, green: 0.77, blue: 0.36, alpha: 1.0),
            linkColor: NSColor(red: 0.4, green: 0.68, blue: 0.9, alpha: 1.0),
            codeBackgroundColor: NSColor(red: 0.2, green: 0.21, blue: 0.22, alpha: 1.0),
            codeTextColor: NSColor(red: 0.9, green: 0.6, blue: 0.5, alpha: 1.0),
            blockquoteColor: NSColor(red: 0.65, green: 0.65, blue: 0.65, alpha: 1.0),
            separatorColor: NSColor(red: 0.3, green: 0.3, blue: 0.3, alpha: 1.0)
        )
        
        // Then — should use dark theme syntax color defaults
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        theme.syntaxColors.keyword.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0.78, accuracy: 0.01, "Dark keyword red should be 0.78")
        XCTAssertEqual(g, 0.42, accuracy: 0.01, "Dark keyword green should be 0.42")
    }
    
    func test_backwardCompatibleInit_functionEqualsLinkColor() {
        // Given
        let linkColor = NSColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "test",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: linkColor,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.syntaxColors.function, linkColor,
                        "Backward-compat init: function should equal linkColor")
    }
    
    func test_backwardCompatibleInit_typeEqualsHeadingColor() {
        // Given
        let headingColor = NSColor(red: 0.8, green: 0.5, blue: 0.1, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "test",
            backgroundColor: .white,
            textColor: .black,
            headingColor: headingColor,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.syntaxColors.type, headingColor,
                        "Backward-compat init: type should equal headingColor")
    }
    
    func test_backwardCompatibleInit_numberEqualsLinkColor() {
        // Given
        let linkColor = NSColor(red: 0.3, green: 0.5, blue: 0.9, alpha: 1.0)
        
        // When
        let theme = Theme(
            name: "test",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: linkColor,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor
        )
        
        // Then
        XCTAssertEqual(theme.syntaxColors.number, linkColor,
                        "Backward-compat init: number should equal linkColor")
    }
    
    // MARK: - Full Init (16-param) Tests
    
    func test_fullInit_allPropertiesPreserved() {
        // Given
        let syntaxColors = SyntaxColors(
            keyword: .red, string: .green, comment: .gray,
            heading: .orange, link: .blue, code: .purple,
            emphasis: .black, function: .cyan, type: .yellow, number: .magenta
        )
        
        // When
        let theme = Theme(
            id: "custom-full",
            name: "Full Custom",
            backgroundColor: .white,
            textColor: .black,
            headingColor: .darkGray,
            linkColor: .blue,
            codeBackgroundColor: .lightGray,
            codeTextColor: .red,
            blockquoteColor: .gray,
            separatorColor: .separatorColor,
            selectionBackgroundColor: .yellow,
            toolbarBackgroundColor: .orange,
            sidebarBackgroundColor: .brown,
            minimapBackgroundColor: .cyan,
            lineNumberColor: .magenta,
            syntaxColors: syntaxColors
        )
        
        // Then
        XCTAssertEqual(theme.id, "custom-full")
        XCTAssertEqual(theme.name, "Full Custom")
        XCTAssertEqual(theme.selectionBackgroundColor, .yellow)
        XCTAssertEqual(theme.toolbarBackgroundColor, .orange)
        XCTAssertEqual(theme.sidebarBackgroundColor, .brown)
        XCTAssertEqual(theme.minimapBackgroundColor, .cyan)
        XCTAssertEqual(theme.lineNumberColor, .magenta)
        XCTAssertEqual(theme.syntaxColors.function, .cyan)
        XCTAssertEqual(theme.syntaxColors.type, .yellow)
        XCTAssertEqual(theme.syntaxColors.number, .magenta)
    }
    
    // MARK: - Built-in Theme Color Preservation
    
    func test_lightTheme_preservesOriginalCoreColors() {
        let theme = Theme.light
        
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        theme.backgroundColor.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0.98, accuracy: 0.01)
        XCTAssertEqual(g, 0.98, accuracy: 0.01)
        XCTAssertEqual(b, 0.98, accuracy: 0.01)
        
        theme.linkColor.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0.20, accuracy: 0.01)
        XCTAssertEqual(g, 0.45, accuracy: 0.01)
        XCTAssertEqual(b, 0.75, accuracy: 0.01)
    }
    
    func test_darkTheme_preservesOriginalCoreColors() {
        let theme = Theme.dark
        
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
        theme.backgroundColor.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0.15, accuracy: 0.01)
        XCTAssertEqual(g, 0.16, accuracy: 0.01)
        XCTAssertEqual(b, 0.17, accuracy: 0.01)
        
        theme.headingColor.getRed(&r, green: &g, blue: &b, alpha: nil)
        XCTAssertEqual(r, 0.95, accuracy: 0.01)
        XCTAssertEqual(g, 0.77, accuracy: 0.01)
        XCTAssertEqual(b, 0.36, accuracy: 0.01)
    }
}
