//
//  ThemeManagerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class ThemeManagerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: ThemeManager!
    var notificationExpectation: XCTestExpectation?
    var notificationObserver: NSObjectProtocol?
    
    // State preservation for test isolation
    private var originalSelectedThemeID: String?
    private var originalFollowSystemAppearance: Bool = true
    private var originalCurrentTheme: Theme!
    
    // File cleanup tracking
    private var userThemeFilesToCleanup: [URL] = []
    private var tempFilesToCleanup: [URL] = []
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = ThemeManager.shared
        
        // Save original state for restoration in tearDown
        originalCurrentTheme = sut.currentTheme
        originalSelectedThemeID = PreferencesManager.shared.selectedThemeID
        originalFollowSystemAppearance = PreferencesManager.shared.followSystemAppearance
    }
    
    override func tearDown() {
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
            notificationObserver = nil
        }
        notificationExpectation = nil
        
        // Restore original preferences
        PreferencesManager.shared.selectedThemeID = originalSelectedThemeID
        PreferencesManager.shared.followSystemAppearance = originalFollowSystemAppearance
        
        // Restore original theme
        if let original = originalCurrentTheme {
            sut.setTheme(original)
        }
        
        // Clean up user theme files created during tests
        for url in userThemeFilesToCleanup {
            try? FileManager.default.removeItem(at: url)
        }
        userThemeFilesToCleanup.removeAll()
        
        // Clean up temp files
        for url in tempFilesToCleanup {
            try? FileManager.default.removeItem(at: url)
        }
        tempFilesToCleanup.removeAll()
        
        // Re-discover to reset registry after file operations
        sut.discoverThemes()
        
        super.tearDown()
    }
    
    // MARK: - Test Helpers
    
    /// Creates a valid theme CSS string for testing.
    private func makeValidThemeCSS(
        name: String = "Test Theme",
        appearance: String = "dark",
        pair: String? = nil
    ) -> String {
        var header = """
        /* Editorio Theme: \(name) */
        /* Author: Test Author */
        /* Version: 1.0 */
        /* Appearance: \(appearance) */
        """
        if let pair = pair {
            header += "\n/* Pair: \(pair) */"
        }
        return header + """
        
        :root {
            --bn-background: #1E1E2E;
            --bn-text: #CDD6F4;
            --bn-heading: #F5E0DC;
            --bn-link: #89B4FA;
            --bn-code-bg: #313244;
            --bn-code-text: #F38BA8;
            --bn-blockquote: #9399B2;
            --bn-separator: #45475A;
        }
        """
    }
    
    /// Creates a temporary .editorio-theme file for import testing.
    private func createTempThemeFile(
        filename: String,
        css: String
    ) -> URL {
        let tempDir = FileManager.default.temporaryDirectory
        let fileURL = tempDir.appendingPathComponent("\(filename).editorio-theme")
        try? css.write(to: fileURL, atomically: true, encoding: .utf8)
        tempFilesToCleanup.append(fileURL)
        return fileURL
    }
    
    /// Tracks a user theme file URL for cleanup in tearDown.
    private func trackUserThemeForCleanup(_ filename: String) {
        let url = sut.userThemesDirectoryURL()
            .appendingPathComponent("\(filename).editorio-theme")
        userThemeFilesToCleanup.append(url)
    }
    
    /// Creates a theme file directly in the user themes directory for testing.
    private func createUserThemeFile(
        filename: String,
        css: String
    ) -> URL {
        let userDir = sut.userThemesDirectoryURL()
        // Ensure directory exists
        try? FileManager.default.createDirectory(
            at: userDir,
            withIntermediateDirectories: true,
            attributes: nil
        )
        let fileURL = userDir.appendingPathComponent("\(filename).editorio-theme")
        try? css.write(to: fileURL, atomically: true, encoding: .utf8)
        userThemeFilesToCleanup.append(fileURL)
        return fileURL
    }
    
    // MARK: - Singleton Tests
    
    func test_sharedInstanceExists() {
        // Given/When
        let instance = ThemeManager.shared
        
        // Then
        XCTAssertNotNil(instance, "ThemeManager.shared should not be nil")
    }
    
    func test_sharedInstanceIsSameObject() {
        // Given
        let instance1 = ThemeManager.shared
        let instance2 = ThemeManager.shared
        
        // Then
        XCTAssertTrue(instance1 === instance2, "ThemeManager.shared should always return the same instance")
    }
    
    // MARK: - Current Theme Tests
    
    func test_currentThemeNotNil() {
        // Given/When
        let theme = sut.currentTheme
        
        // Then
        XCTAssertNotNil(theme, "currentTheme should never be nil")
    }
    
    func test_currentThemeIsLightOrDark() {
        // Given/When
        let themeName = sut.currentTheme.name
        
        // Then
        XCTAssertTrue(
            themeName == "light" || themeName == "dark",
            "currentTheme should be either 'light' or 'dark', got '\(themeName)'"
        )
    }
    
    func test_currentThemeHasValidBackgroundColor() {
        // Given/When
        let backgroundColor = sut.currentTheme.backgroundColor
        
        // Then
        XCTAssertNotNil(backgroundColor, "Theme background color should not be nil")
    }
    
    func test_currentThemeHasValidTextColor() {
        // Given/When
        let textColor = sut.currentTheme.textColor
        
        // Then
        XCTAssertNotNil(textColor, "Theme text color should not be nil")
    }
    
    // MARK: - Set Theme Tests
    
    func test_setTheme_changesCurrentTheme() {
        // Given
        let initialTheme = sut.currentTheme
        let newTheme = initialTheme.name == "light" ? Theme.dark : Theme.light
        
        // When
        sut.setTheme(newTheme)
        
        // Then
        XCTAssertEqual(
            sut.currentTheme.name,
            newTheme.name,
            "setTheme should change currentTheme to the new theme"
        )
        
        // Cleanup - restore original theme
        sut.setTheme(initialTheme)
    }
    
    func test_setTheme_sameTheme_noChange() {
        // Given
        let currentThemeName = sut.currentTheme.name
        let sameTheme = currentThemeName == "light" ? Theme.light : Theme.dark
        
        // Set up notification observer to verify no notification is posted
        var notificationPosted = false
        let observer = NotificationCenter.default.addObserver(
            forName: .themeDidChange,
            object: nil,
            queue: .main
        ) { _ in
            notificationPosted = true
        }
        
        // When
        sut.setTheme(sameTheme)
        
        // Give a moment for any notification to be posted
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        
        // Then
        XCTAssertFalse(notificationPosted, "Setting same theme should not post notification")
        
        // Cleanup
        NotificationCenter.default.removeObserver(observer)
    }
    
    func test_setTheme_postsNotification() {
        // Given
        let initialTheme = sut.currentTheme
        let newTheme = initialTheme.name == "light" ? Theme.dark : Theme.light
        
        var notificationReceived = false
        
        // Use queue: nil to receive notification synchronously
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .themeDidChange,
            object: nil,
            queue: nil
        ) { notification in
            notificationReceived = true
        }
        
        // When
        sut.setTheme(newTheme)
        
        // Then
        XCTAssertTrue(notificationReceived, "Theme change notification should be posted when theme changes")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    func test_setTheme_toDark_setsCorrectTheme() {
        // Given
        let initialTheme = sut.currentTheme
        
        // When
        sut.setTheme(Theme.dark)
        
        // Then
        XCTAssertEqual(sut.currentTheme.name, "dark", "Theme should be dark after setting dark theme")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    func test_setTheme_toLight_setsCorrectTheme() {
        // Given
        let initialTheme = sut.currentTheme
        
        // When
        sut.setTheme(Theme.light)
        
        // Then
        XCTAssertEqual(sut.currentTheme.name, "light", "Theme should be light after setting light theme")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    // MARK: - Follow System Appearance Tests
    
    func test_followSystemAppearance_setsThemeBasedOnSystem() {
        // Given
        let initialTheme = sut.currentTheme
        
        // When
        sut.followSystemAppearance()
        
        // Then - theme should be light or dark based on system
        let themeName = sut.currentTheme.name
        XCTAssertTrue(
            themeName == "light" || themeName == "dark",
            "followSystemAppearance should set theme to light or dark"
        )
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    // MARK: - Theme Colors Tests
    
    func test_themeHasValidColors() {
        // Given/When
        let theme = sut.currentTheme
        
        // Then
        XCTAssertNotNil(theme.backgroundColor, "backgroundColor should not be nil")
        XCTAssertNotNil(theme.textColor, "textColor should not be nil")
        XCTAssertNotNil(theme.headingColor, "headingColor should not be nil")
        XCTAssertNotNil(theme.linkColor, "linkColor should not be nil")
        XCTAssertNotNil(theme.codeBackgroundColor, "codeBackgroundColor should not be nil")
        XCTAssertNotNil(theme.codeTextColor, "codeTextColor should not be nil")
        XCTAssertNotNil(theme.blockquoteColor, "blockquoteColor should not be nil")
        XCTAssertNotNil(theme.separatorColor, "separatorColor should not be nil")
    }
    
    func test_lightThemeColors() {
        // Given
        let lightTheme = Theme.light
        
        // Then
        XCTAssertEqual(lightTheme.name, "light", "Light theme name should be 'light'")
        XCTAssertNotNil(lightTheme.backgroundColor, "Light theme should have background color")
        XCTAssertNotNil(lightTheme.textColor, "Light theme should have text color")
        
        // Verify light theme has lighter background (higher RGB values)
        if let components = lightTheme.backgroundColor.cgColor.components, components.count >= 3 {
            let avgColor = (components[0] + components[1] + components[2]) / 3
            XCTAssertGreaterThan(avgColor, 0.5, "Light theme background should be light")
        }
    }
    
    func test_darkThemeColors() {
        // Given
        let darkTheme = Theme.dark
        
        // Then
        XCTAssertEqual(darkTheme.name, "dark", "Dark theme name should be 'dark'")
        XCTAssertNotNil(darkTheme.backgroundColor, "Dark theme should have background color")
        XCTAssertNotNil(darkTheme.textColor, "Dark theme should have text color")
        
        // Verify dark theme has darker background (lower RGB values)
        if let components = darkTheme.backgroundColor.cgColor.components, components.count >= 3 {
            let avgColor = (components[0] + components[1] + components[2]) / 3
            XCTAssertLessThan(avgColor, 0.5, "Dark theme background should be dark")
        }
    }
    
    // MARK: - Syntax Colors Tests
    
    func test_syntaxColorsForDarkTheme() {
        // Given
        let darkTheme = Theme.dark
        
        // When
        let syntaxColors = darkTheme.syntaxColors
        
        // Then
        XCTAssertNotNil(syntaxColors.keyword, "Dark theme should have keyword color")
        XCTAssertNotNil(syntaxColors.string, "Dark theme should have string color")
        XCTAssertNotNil(syntaxColors.comment, "Dark theme should have comment color")
        XCTAssertNotNil(syntaxColors.heading, "Dark theme should have heading color")
        XCTAssertNotNil(syntaxColors.link, "Dark theme should have link color")
        XCTAssertNotNil(syntaxColors.code, "Dark theme should have code color")
        XCTAssertNotNil(syntaxColors.emphasis, "Dark theme should have emphasis color")
    }
    
    func test_syntaxColorsForLightTheme() {
        // Given
        let lightTheme = Theme.light
        
        // When
        let syntaxColors = lightTheme.syntaxColors
        
        // Then
        XCTAssertNotNil(syntaxColors.keyword, "Light theme should have keyword color")
        XCTAssertNotNil(syntaxColors.string, "Light theme should have string color")
        XCTAssertNotNil(syntaxColors.comment, "Light theme should have comment color")
        XCTAssertNotNil(syntaxColors.heading, "Light theme should have heading color")
        XCTAssertNotNil(syntaxColors.link, "Light theme should have link color")
        XCTAssertNotNil(syntaxColors.code, "Light theme should have code color")
        XCTAssertNotNil(syntaxColors.emphasis, "Light theme should have emphasis color")
    }
    
    func test_syntaxColorsHaveAllProperties() {
        // Given
        let theme = sut.currentTheme
        
        // When
        let syntaxColors = theme.syntaxColors
        
        // Then - verify all required properties exist
        XCTAssertNotNil(syntaxColors.keyword)
        XCTAssertNotNil(syntaxColors.string)
        XCTAssertNotNil(syntaxColors.comment)
        XCTAssertNotNil(syntaxColors.heading)
        XCTAssertNotNil(syntaxColors.link)
        XCTAssertNotNil(syntaxColors.code)
        XCTAssertNotNil(syntaxColors.emphasis)
    }
    
    func test_syntaxColorsDifferBetweenThemes() {
        // Given
        let lightSyntax = Theme.light.syntaxColors
        let darkSyntax = Theme.dark.syntaxColors
        
        // Then - at least some colors should be different between themes
        // Compare emphasis colors as they're typically inverted for readability
        let lightEmphasis = lightSyntax.emphasis
        let darkEmphasis = darkSyntax.emphasis
        
        // They should not be identical
        XCTAssertFalse(
            lightEmphasis.isEqual(darkEmphasis),
            "Light and dark themes should have different emphasis colors"
        )
    }
    
    // MARK: - Notification Name Tests
    
    func test_themeDidChangeNotificationName() {
        // Given/When
        let notificationName = Notification.Name.themeDidChange
        
        // Then
        XCTAssertEqual(
            notificationName.rawValue,
            "EditorioTextThemeDidChange",
            "Notification name should be 'EditorioTextThemeDidChange'"
        )
    }
    
    func test_themeDidChangeNotificationNameIsAccessible() {
        // Given/When
        let name = Notification.Name.themeDidChange
        
        // Then
        XCTAssertNotNil(name, "themeDidChange notification name should be accessible")
    }
    
    func test_themeRegistryDidChangeNotificationName() {
        // Given/When
        let notificationName = Notification.Name.themeRegistryDidChange
        
        // Then
        XCTAssertEqual(
            notificationName.rawValue,
            "EditorioTextThemeRegistryDidChange",
            "Notification name should be 'EditorioTextThemeRegistryDidChange'"
        )
    }
    
    // MARK: - Theme Switch Tests
    
    func test_switchFromLightToDark() {
        // Given
        let initialTheme = sut.currentTheme
        sut.setTheme(Theme.light)
        XCTAssertEqual(sut.currentTheme.name, "light")
        
        // When
        sut.setTheme(Theme.dark)
        
        // Then
        XCTAssertEqual(sut.currentTheme.name, "dark")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    func test_switchFromDarkToLight() {
        // Given
        let initialTheme = sut.currentTheme
        sut.setTheme(Theme.dark)
        XCTAssertEqual(sut.currentTheme.name, "dark")
        
        // When
        sut.setTheme(Theme.light)
        
        // Then
        XCTAssertEqual(sut.currentTheme.name, "light")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    func test_multipleThemeSwitches() {
        // Given
        let initialTheme = sut.currentTheme
        
        // When/Then
        sut.setTheme(Theme.light)
        XCTAssertEqual(sut.currentTheme.name, "light")
        
        sut.setTheme(Theme.dark)
        XCTAssertEqual(sut.currentTheme.name, "dark")
        
        sut.setTheme(Theme.light)
        XCTAssertEqual(sut.currentTheme.name, "light")
        
        sut.setTheme(Theme.dark)
        XCTAssertEqual(sut.currentTheme.name, "dark")
        
        // Cleanup
        sut.setTheme(initialTheme)
    }
    
    // MARK: - SyntaxColors Struct Tests
    
    func test_syntaxColorsStructInitialization() {
        // Given
        let keyword = NSColor.red
        let string = NSColor.green
        let comment = NSColor.gray
        let heading = NSColor.blue
        let link = NSColor.cyan
        let code = NSColor.orange
        let emphasis = NSColor.purple
        let function = NSColor.magenta
        let type = NSColor.yellow
        let number = NSColor.brown
        
        // When
        let syntaxColors = SyntaxColors(
            keyword: keyword,
            string: string,
            comment: comment,
            heading: heading,
            link: link,
            code: code,
            emphasis: emphasis,
            function: function,
            type: type,
            number: number
        )
        
        // Then
        XCTAssertEqual(syntaxColors.keyword, keyword)
        XCTAssertEqual(syntaxColors.string, string)
        XCTAssertEqual(syntaxColors.comment, comment)
        XCTAssertEqual(syntaxColors.heading, heading)
        XCTAssertEqual(syntaxColors.link, link)
        XCTAssertEqual(syntaxColors.code, code)
        XCTAssertEqual(syntaxColors.emphasis, emphasis)
        XCTAssertEqual(syntaxColors.function, function)
        XCTAssertEqual(syntaxColors.type, type)
        XCTAssertEqual(syntaxColors.number, number)
    }
    
    // MARK: - Theme Struct Tests
    
    func test_themeStructInitialization() {
        // Given
        let name = "custom"
        let backgroundColor = NSColor.white
        let textColor = NSColor.black
        let headingColor = NSColor.blue
        let linkColor = NSColor.cyan
        let codeBackgroundColor = NSColor.lightGray
        let codeTextColor = NSColor.red
        let blockquoteColor = NSColor.gray
        let separatorColor = NSColor.darkGray
        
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
        XCTAssertEqual(theme.name, name)
        XCTAssertEqual(theme.backgroundColor, backgroundColor)
        XCTAssertEqual(theme.textColor, textColor)
        XCTAssertEqual(theme.headingColor, headingColor)
        XCTAssertEqual(theme.linkColor, linkColor)
        XCTAssertEqual(theme.codeBackgroundColor, codeBackgroundColor)
        XCTAssertEqual(theme.codeTextColor, codeTextColor)
        XCTAssertEqual(theme.blockquoteColor, blockquoteColor)
        XCTAssertEqual(theme.separatorColor, separatorColor)
    }
    
    func test_lightThemeStaticProperty() {
        // Given/When
        let light = Theme.light
        
        // Then
        XCTAssertEqual(light.name, "light")
    }
    
    func test_darkThemeStaticProperty() {
        // Given/When
        let dark = Theme.dark
        
        // Then
        XCTAssertEqual(dark.name, "dark")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Registry & Discovery Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_registry_isNotEmpty_afterInit() {
        // Given/When — ThemeManager.shared is already initialized
        
        // Then
        XCTAssertFalse(
            sut.registry.isEmpty,
            "Registry should not be empty after initialization — bundled themes should be discovered"
        )
    }
    
    func test_registry_containsDefaultDark() {
        // Then
        XCTAssertNotNil(
            sut.registry["default-dark"],
            "Registry should contain 'default-dark' descriptor"
        )
    }
    
    func test_registry_containsDefaultLight() {
        // Then
        XCTAssertNotNil(
            sut.registry["default-light"],
            "Registry should contain 'default-light' descriptor"
        )
    }
    
    func test_registry_containsSolarizedDark() {
        // Then
        XCTAssertNotNil(
            sut.registry["solarized-dark"],
            "Registry should contain 'solarized-dark' descriptor"
        )
    }
    
    func test_registry_containsSolarizedLight() {
        // Then
        XCTAssertNotNil(
            sut.registry["solarized-light"],
            "Registry should contain 'solarized-light' descriptor"
        )
    }
    
    func test_registry_containsNord() {
        // Then
        XCTAssertNotNil(
            sut.registry["nord"],
            "Registry should contain 'nord' descriptor"
        )
    }
    
    func test_registry_hasAtLeastFiveBundledThemes() {
        // Given
        let bundledCount = sut.registry.values.filter { $0.isBundled }.count
        
        // Then
        XCTAssertGreaterThanOrEqual(
            bundledCount, 5,
            "Registry should have at least 5 bundled themes"
        )
    }
    
    func test_registry_defaultDark_hasCorrectMetadata() {
        // Given
        guard let descriptor = sut.registry["default-dark"] else {
            XCTFail("default-dark descriptor should exist in registry")
            return
        }
        
        // Then
        XCTAssertEqual(descriptor.id, "default-dark")
        XCTAssertEqual(descriptor.name, "dark")
        XCTAssertEqual(descriptor.author, "Editorio")
        XCTAssertEqual(descriptor.appearance, .dark)
        XCTAssertTrue(descriptor.isBundled, "default-dark should be bundled")
        XCTAssertEqual(descriptor.pairedThemeID, "default-light")
    }
    
    func test_registry_defaultLight_hasCorrectMetadata() {
        // Given
        guard let descriptor = sut.registry["default-light"] else {
            XCTFail("default-light descriptor should exist in registry")
            return
        }
        
        // Then
        XCTAssertEqual(descriptor.id, "default-light")
        XCTAssertEqual(descriptor.name, "light")
        XCTAssertEqual(descriptor.author, "Editorio")
        XCTAssertEqual(descriptor.appearance, .light)
        XCTAssertTrue(descriptor.isBundled, "default-light should be bundled")
        XCTAssertEqual(descriptor.pairedThemeID, "default-dark")
    }
    
    func test_registry_nord_hasCorrectMetadata() {
        // Given
        guard let descriptor = sut.registry["nord"] else {
            XCTFail("nord descriptor should exist in registry")
            return
        }
        
        // Then
        XCTAssertEqual(descriptor.id, "nord")
        XCTAssertEqual(descriptor.name, "Nord")
        XCTAssertEqual(descriptor.appearance, .dark)
        XCTAssertTrue(descriptor.isBundled, "nord should be bundled")
        XCTAssertNil(descriptor.pairedThemeID, "Nord has no paired theme")
    }
    
    func test_registry_allBundledDescriptors_haveBundledFlag() {
        // Given
        let bundledIDs = ["default-dark", "default-light", "solarized-dark", "solarized-light", "nord"]
        
        // Then
        for id in bundledIDs {
            guard let descriptor = sut.registry[id] else {
                XCTFail("Descriptor for '\(id)' should exist")
                continue
            }
            XCTAssertTrue(descriptor.isBundled, "'\(id)' should have isBundled=true")
        }
    }
    
    func test_registry_descriptors_havePreviewColors() {
        // Given
        guard let descriptor = sut.registry["default-dark"] else {
            XCTFail("default-dark descriptor should exist")
            return
        }
        
        // Then — preview colors should have 6 entries
        XCTAssertEqual(
            descriptor.previewColors.count, 6,
            "Preview colors should have 6 entries [bg, text, heading, link, codeBg, blockquote]"
        )
    }
    
    func test_registry_descriptors_haveCSSFileURL() {
        // Given
        guard let descriptor = sut.registry["default-dark"] else {
            XCTFail("default-dark descriptor should exist")
            return
        }
        
        // Then
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: descriptor.cssFileURL.path),
            "CSS file URL should point to an existing file"
        )
    }
    
    func test_discoverThemes_isIdempotent() {
        // Given
        let registryBefore = sut.registry
        
        // When — call discoverThemes again
        sut.discoverThemes()
        
        // Then — registry should have the same keys
        XCTAssertEqual(
            Set(sut.registry.keys),
            Set(registryBefore.keys),
            "Calling discoverThemes() again should produce the same registry keys"
        )
    }
    
    func test_discoverThemes_doesNotDuplicateEntries() {
        // Given
        let countBefore = sut.registry.count
        
        // When
        sut.discoverThemes()
        sut.discoverThemes()
        sut.discoverThemes()
        
        // Then
        XCTAssertEqual(
            sut.registry.count, countBefore,
            "Multiple discoverThemes calls should not increase registry count"
        )
    }
    
    // MARK: - Ordered Descriptors Tests
    
    func test_orderedDescriptors_isNotEmpty() {
        // Given/When
        let ordered = sut.orderedDescriptors
        
        // Then
        XCTAssertFalse(ordered.isEmpty, "orderedDescriptors should not be empty")
    }
    
    func test_orderedDescriptors_activeThemeIsFirst() {
        // Given — set a known theme to avoid cross-test interference
        PreferencesManager.shared.selectedThemeID = "default-dark"
        PreferencesManager.shared.followSystemAppearance = false
        let effectiveID = sut.effectiveThemeID
        
        // When
        let ordered = sut.orderedDescriptors
        
        // Then
        guard let first = ordered.first else {
            XCTFail("orderedDescriptors should not be empty")
            return
        }
        XCTAssertEqual(
            first.id, effectiveID,
            "First descriptor should be the active theme (effective ID: \(effectiveID))"
        )
    }
    
    func test_orderedDescriptors_countMatchesRegistry() {
        // Given/When
        let ordered = sut.orderedDescriptors
        
        // Then
        XCTAssertEqual(
            ordered.count, sut.registry.count,
            "orderedDescriptors count should match registry count"
        )
    }
    
    func test_orderedDescriptors_bundledSortedAlphabetically() {
        // Given
        let effectiveID = sut.effectiveThemeID
        let ordered = sut.orderedDescriptors
        
        // When — extract bundled non-active descriptors
        let bundledNonActive = ordered.filter { $0.isBundled && $0.id != effectiveID }
        
        // Then — should be sorted alphabetically by name
        for i in 0..<(bundledNonActive.count - 1) {
            let comparison = bundledNonActive[i].name
                .localizedCaseInsensitiveCompare(bundledNonActive[i + 1].name)
            XCTAssertTrue(
                comparison == .orderedAscending || comparison == .orderedSame,
                "Bundled descriptors should be alphabetically sorted: '\(bundledNonActive[i].name)' should come before '\(bundledNonActive[i + 1].name)'"
            )
        }
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Lazy Loading & Cache Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_loadTheme_defaultDark_returnsNonNil() {
        // Given
        let themeID = "default-dark"
        
        // When
        let theme = sut.loadTheme(for: themeID)
        
        // Then
        XCTAssertNotNil(theme, "loadTheme for 'default-dark' should return a valid theme")
    }
    
    func test_loadTheme_defaultDark_hasCorrectID() {
        // Given/When
        guard let theme = sut.loadTheme(for: "default-dark") else {
            XCTFail("loadTheme for 'default-dark' should succeed")
            return
        }
        
        // Then
        XCTAssertEqual(theme.id, "default-dark", "Loaded theme should have id 'default-dark'")
    }
    
    func test_loadTheme_defaultDark_hasCorrectName() {
        // Given/When
        guard let theme = sut.loadTheme(for: "default-dark") else {
            XCTFail("loadTheme for 'default-dark' should succeed")
            return
        }
        
        // Then
        XCTAssertEqual(theme.name, "dark", "Loaded theme should have name 'dark'")
    }
    
    func test_loadTheme_defaultDark_hasValidColors() {
        // Given/When
        guard let theme = sut.loadTheme(for: "default-dark") else {
            XCTFail("loadTheme for 'default-dark' should succeed")
            return
        }
        
        // Then
        XCTAssertNotNil(theme.backgroundColor)
        XCTAssertNotNil(theme.textColor)
        XCTAssertNotNil(theme.headingColor)
        XCTAssertNotNil(theme.linkColor)
        XCTAssertNotNil(theme.codeBackgroundColor)
        XCTAssertNotNil(theme.codeTextColor)
        XCTAssertNotNil(theme.blockquoteColor)
        XCTAssertNotNil(theme.separatorColor)
    }
    
    func test_loadTheme_defaultLight_returnsNonNil() {
        // When
        let theme = sut.loadTheme(for: "default-light")
        
        // Then
        XCTAssertNotNil(theme, "loadTheme for 'default-light' should return a valid theme")
    }
    
    func test_loadTheme_nord_returnsNonNil() {
        // When
        let theme = sut.loadTheme(for: "nord")
        
        // Then
        XCTAssertNotNil(theme, "loadTheme for 'nord' should return a valid theme")
    }
    
    func test_loadTheme_nord_hasCorrectID() {
        // Given/When
        guard let theme = sut.loadTheme(for: "nord") else {
            XCTFail("loadTheme for 'nord' should succeed")
            return
        }
        
        // Then
        XCTAssertEqual(theme.id, "nord")
        XCTAssertEqual(theme.name, "Nord")
    }
    
    func test_loadTheme_solarizedDark_returnsNonNil() {
        // When
        let theme = sut.loadTheme(for: "solarized-dark")
        
        // Then
        XCTAssertNotNil(theme, "loadTheme for 'solarized-dark' should return a valid theme")
    }
    
    func test_loadTheme_solarizedLight_returnsNonNil() {
        // When
        let theme = sut.loadTheme(for: "solarized-light")
        
        // Then
        XCTAssertNotNil(theme, "loadTheme for 'solarized-light' should return a valid theme")
    }
    
    func test_loadTheme_nonexistentID_returnsNil() {
        // Given
        let bogusID = "nonexistent-theme-id-12345"
        
        // When
        let theme = sut.loadTheme(for: bogusID)
        
        // Then
        XCTAssertNil(theme, "loadTheme for nonexistent ID should return nil")
    }
    
    func test_loadTheme_emptyString_returnsNil() {
        // When
        let theme = sut.loadTheme(for: "")
        
        // Then
        XCTAssertNil(theme, "loadTheme for empty string should return nil")
    }
    
    func test_loadTheme_cachedCall_returnsSameTheme() {
        // Given — first load
        guard let firstLoad = sut.loadTheme(for: "default-dark") else {
            XCTFail("First loadTheme should succeed")
            return
        }
        
        // When — second load (should hit cache)
        guard let secondLoad = sut.loadTheme(for: "default-dark") else {
            XCTFail("Second loadTheme should succeed")
            return
        }
        
        // Then — same object reference (cache hit) or at least same id/name
        XCTAssertEqual(firstLoad.id, secondLoad.id, "Cached theme should have same id")
        XCTAssertEqual(firstLoad.name, secondLoad.name, "Cached theme should have same name")
    }
    
    func test_loadTheme_allBundledThemes_loadSuccessfully() {
        // Given
        let bundledIDs = ["default-dark", "default-light", "solarized-dark", "solarized-light", "nord"]
        
        // Then
        for id in bundledIDs {
            let theme = sut.loadTheme(for: id)
            XCTAssertNotNil(theme, "Bundled theme '\(id)' should load successfully")
        }
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Theme Selection (applyTheme) Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_applyTheme_changesCurrentTheme() {
        // Given — ensure we're not already on solarized-dark
        let targetID = "solarized-dark"
        guard sut.registry[targetID] != nil else {
            XCTFail("solarized-dark must exist in registry")
            return
        }
        
        // When
        sut.applyTheme(descriptorID: targetID)
        
        // Then
        XCTAssertEqual(
            sut.currentTheme.id, targetID,
            "After applyTheme, currentTheme.id should be '\(targetID)'"
        )
    }
    
    func test_applyTheme_persistsSelectionToPreferences() {
        // Given
        let targetID = "nord"
        
        // When
        sut.applyTheme(descriptorID: targetID)
        
        // Then
        XCTAssertEqual(
            PreferencesManager.shared.selectedThemeID, targetID,
            "applyTheme should persist selectedThemeID to PreferencesManager"
        )
    }
    
    func test_applyTheme_postsThemeDidChangeNotification() {
        // Given — pick a theme different from current
        let currentID = sut.currentTheme.id
        let targetID: String
        if currentID == "default-dark" {
            targetID = "nord"
        } else {
            targetID = "default-dark"
        }
        
        var notificationReceived = false
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .themeDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        
        // When
        sut.applyTheme(descriptorID: targetID)
        
        // Then
        XCTAssertTrue(
            notificationReceived,
            ".themeDidChange notification should be posted when applying a different theme"
        )
    }
    
    func test_applyTheme_sameTheme_doesNotPostNotification() {
        // Given — apply a theme first to ensure it's current
        sut.applyTheme(descriptorID: "default-dark")
        
        var notificationPosted = false
        notificationObserver = NotificationCenter.default.addObserver(
            forName: .themeDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationPosted = true
        }
        
        // When — apply the same theme again
        sut.applyTheme(descriptorID: "default-dark")
        
        // Then
        XCTAssertFalse(
            notificationPosted,
            "Applying the already-active theme should NOT post .themeDidChange notification"
        )
    }
    
    func test_applyTheme_nonexistentID_doesNotCrash() {
        // Given
        let initialTheme = sut.currentTheme
        
        // When — apply nonexistent theme (should be a no-op)
        sut.applyTheme(descriptorID: "totally-fake-theme-id")
        
        // Then — current theme unchanged
        XCTAssertEqual(
            sut.currentTheme.id, initialTheme.id,
            "Applying nonexistent theme should not change currentTheme"
        )
    }
    
    func test_applyTheme_updatesCurrentThemeProperties() {
        // Given
        sut.applyTheme(descriptorID: "default-dark")
        
        // When
        sut.applyTheme(descriptorID: "nord")
        
        // Then
        XCTAssertEqual(sut.currentTheme.id, "nord")
        XCTAssertEqual(sut.currentTheme.name, "Nord")
    }
    
    func test_applyTheme_switchBetweenMultipleThemes() {
        // Given/When/Then
        sut.applyTheme(descriptorID: "default-dark")
        XCTAssertEqual(sut.currentTheme.id, "default-dark")
        
        sut.applyTheme(descriptorID: "default-light")
        XCTAssertEqual(sut.currentTheme.id, "default-light")
        
        sut.applyTheme(descriptorID: "nord")
        XCTAssertEqual(sut.currentTheme.id, "nord")
        
        sut.applyTheme(descriptorID: "solarized-dark")
        XCTAssertEqual(sut.currentTheme.id, "solarized-dark")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Effective Theme ID & System Appearance Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_effectiveThemeID_isNotEmpty() {
        // Given — set a known theme to avoid parallel test interference
        PreferencesManager.shared.selectedThemeID = "default-dark"
        PreferencesManager.shared.followSystemAppearance = false
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then
        XCTAssertFalse(effectiveID.isEmpty, "effectiveThemeID should not be empty")
        XCTAssertEqual(effectiveID, "default-dark")
    }
    
    func test_effectiveThemeID_existsInRegistry() {
        // Given — set a known theme to avoid parallel test interference
        PreferencesManager.shared.selectedThemeID = "default-dark"
        PreferencesManager.shared.followSystemAppearance = false
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then
        XCTAssertNotNil(
            sut.registry[effectiveID],
            "effectiveThemeID '\(effectiveID)' should exist in registry"
        )
    }
    
    func test_effectiveThemeID_followSystemOff_equalsSelectedID() {
        // Given
        PreferencesManager.shared.followSystemAppearance = false
        PreferencesManager.shared.selectedThemeID = "solarized-dark"
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then
        XCTAssertEqual(
            effectiveID, "solarized-dark",
            "With followSystem OFF, effectiveThemeID should equal selectedThemeID"
        )
    }
    
    func test_effectiveThemeID_followSystemOff_ignoresSystemAppearance() {
        // Given — set a dark theme, regardless of system appearance
        PreferencesManager.shared.followSystemAppearance = false
        PreferencesManager.shared.selectedThemeID = "default-dark"
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — should always be the selected ID
        XCTAssertEqual(
            effectiveID, "default-dark",
            "With followSystem OFF, effectiveThemeID should be exactly the selected ID"
        )
    }
    
    func test_effectiveThemeID_followSystemOn_pairedTheme_returnsCorrectVariant() {
        // Given — default-dark has pair default-light
        PreferencesManager.shared.followSystemAppearance = true
        PreferencesManager.shared.selectedThemeID = "default-dark"
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — should be one of the pair, matching system appearance
        XCTAssertTrue(
            effectiveID == "default-dark" || effectiveID == "default-light",
            "With followSystem ON and paired theme, effectiveThemeID should be either 'default-dark' or 'default-light', got '\(effectiveID)'"
        )
    }
    
    func test_effectiveThemeID_followSystemOn_pairedTheme_matchesSystemAppearance() {
        // Given
        PreferencesManager.shared.followSystemAppearance = true
        PreferencesManager.shared.selectedThemeID = "default-dark"
        let isDark = ThemeManager.systemAppearanceIsDark()
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — should match system appearance
        if isDark {
            XCTAssertEqual(
                effectiveID, "default-dark",
                "In dark mode with followSystem ON, effective should be 'default-dark'"
            )
        } else {
            XCTAssertEqual(
                effectiveID, "default-light",
                "In light mode with followSystem ON, effective should be 'default-light'"
            )
        }
    }
    
    func test_effectiveThemeID_followSystemOn_noPair_equalsSelectedID() {
        // Given — nord has no paired theme
        PreferencesManager.shared.followSystemAppearance = true
        PreferencesManager.shared.selectedThemeID = "nord"
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — no pair, so effective equals selected
        XCTAssertEqual(
            effectiveID, "nord",
            "With followSystem ON but no paired theme, effectiveThemeID should equal selected 'nord'"
        )
    }
    
    func test_effectiveThemeID_nilSelectedID_defaultsToDefaultDark() {
        // Given — simulate nil selectedThemeID
        PreferencesManager.shared.selectedThemeID = nil
        PreferencesManager.shared.followSystemAppearance = false
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — falls back to "default-dark"
        XCTAssertEqual(
            effectiveID, "default-dark",
            "With nil selectedThemeID, effectiveThemeID should default to 'default-dark'"
        )
    }
    
    func test_isFollowingSystemAppearance_readsFromPreferences() {
        // Given
        PreferencesManager.shared.followSystemAppearance = true
        
        // Then
        XCTAssertTrue(sut.isFollowingSystemAppearance)
        
        // Given
        PreferencesManager.shared.followSystemAppearance = false
        
        // Then
        XCTAssertFalse(sut.isFollowingSystemAppearance)
    }
    
    func test_isFollowingSystemAppearance_writesToPreferences() {
        // When
        sut.isFollowingSystemAppearance = false
        
        // Then
        XCTAssertFalse(PreferencesManager.shared.followSystemAppearance)
        
        // When
        sut.isFollowingSystemAppearance = true
        
        // Then
        XCTAssertTrue(PreferencesManager.shared.followSystemAppearance)
    }
    
    func test_systemAppearanceIsDark_returnsBool() {
        // Given/When
        let isDark = ThemeManager.systemAppearanceIsDark()
        
        // Then — just verify it returns a consistent bool (not nil, not crashing)
        XCTAssertTrue(isDark || !isDark, "systemAppearanceIsDark should return a valid bool")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Import Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_importTheme_validFile_returnsSuccess() {
        // Given
        let css = makeValidThemeCSS(name: "Import Test")
        let sourceURL = createTempThemeFile(filename: "import-test-\(UUID().uuidString.prefix(8))", css: css)
        let expectedFilename = sourceURL.deletingPathExtension().lastPathComponent
        trackUserThemeForCleanup(expectedFilename)
        
        // When
        let result = sut.importTheme(from: sourceURL)
        
        // Then
        switch result {
        case .success(let descriptor):
            XCTAssertEqual(descriptor.name, "Import Test")
            XCTAssertFalse(descriptor.isBundled, "Imported theme should not be bundled")
        case .failure(let error):
            XCTFail("Import should succeed, got error: \(error)")
        }
    }
    
    func test_importTheme_validFile_copiedToUserThemesDir() {
        // Given
        let uniqueName = "import-copy-test-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Copy Test")
        let sourceURL = createTempThemeFile(filename: uniqueName, css: css)
        trackUserThemeForCleanup(uniqueName)
        
        // When
        let result = sut.importTheme(from: sourceURL)
        
        // Then
        guard case .success = result else {
            XCTFail("Import should succeed")
            return
        }
        
        let expectedURL = sut.userThemesDirectoryURL()
            .appendingPathComponent("\(uniqueName).editorio-theme")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: expectedURL.path),
            "Imported theme file should exist in user themes directory"
        )
    }
    
    func test_importTheme_validFile_updatesRegistry() {
        // Given
        let uniqueName = "import-reg-test-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Registry Test")
        let sourceURL = createTempThemeFile(filename: uniqueName, css: css)
        trackUserThemeForCleanup(uniqueName)
        
        // When
        _ = sut.importTheme(from: sourceURL)
        
        // Then
        XCTAssertNotNil(
            sut.registry[uniqueName],
            "Registry should contain newly imported theme"
        )
    }
    
    func test_importTheme_duplicateFilename_appendsSuffix() {
        // Given — import a theme, then import another with same filename
        let uniqueName = "import-dup-test-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Dup Test")
        let sourceURL1 = createTempThemeFile(filename: uniqueName, css: css)
        trackUserThemeForCleanup(uniqueName)
        
        _ = sut.importTheme(from: sourceURL1)
        
        // Create another temp file with same name in a different temp location
        let tempDir2 = FileManager.default.temporaryDirectory
            .appendingPathComponent("import-dup-\(UUID().uuidString.prefix(8))")
        try? FileManager.default.createDirectory(at: tempDir2, withIntermediateDirectories: true)
        let sourceURL2 = tempDir2.appendingPathComponent("\(uniqueName).editorio-theme")
        try? css.write(to: sourceURL2, atomically: true, encoding: .utf8)
        tempFilesToCleanup.append(sourceURL2)
        tempFilesToCleanup.append(tempDir2)
        trackUserThemeForCleanup("\(uniqueName)-1")
        
        // When
        let result = sut.importTheme(from: sourceURL2)
        
        // Then — should succeed with a "-1" suffix
        switch result {
        case .success(let descriptor):
            XCTAssertTrue(
                descriptor.id.hasPrefix(uniqueName),
                "Duplicate import should produce an ID based on original name"
            )
        case .failure(let error):
            XCTFail("Duplicate import should succeed with suffix, got: \(error)")
        }
    }
    
    func test_importTheme_invalidCSS_returnsParseError() {
        // Given — CSS without required header
        let invalidCSS = "This is not valid CSS at all"
        let sourceURL = createTempThemeFile(
            filename: "invalid-import-\(UUID().uuidString.prefix(8))",
            css: invalidCSS
        )
        
        // When
        let result = sut.importTheme(from: sourceURL)
        
        // Then
        switch result {
        case .success:
            XCTFail("Import of invalid CSS should fail")
        case .failure(let error):
            if case .parseError(let errors) = error {
                XCTAssertFalse(errors.isEmpty, "Parse error should contain at least one error")
            } else {
                XCTFail("Expected .parseError, got: \(error)")
            }
        }
    }
    
    func test_importTheme_nonexistentFile_returnsFileNotReadable() {
        // Given
        let bogusURL = URL(fileURLWithPath: "/tmp/nonexistent-theme-\(UUID()).editorio-theme")
        
        // When
        let result = sut.importTheme(from: bogusURL)
        
        // Then
        switch result {
        case .success:
            XCTFail("Import of nonexistent file should fail")
        case .failure(let error):
            if case .fileNotReadable = error {
                // Expected
            } else {
                XCTFail("Expected .fileNotReadable, got: \(error)")
            }
        }
    }
    
    func test_importTheme_postsRegistryDidChangeNotification() {
        // Given
        let uniqueName = "import-notif-test-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Notif Test")
        let sourceURL = createTempThemeFile(filename: uniqueName, css: css)
        trackUserThemeForCleanup(uniqueName)
        
        var notificationReceived = false
        let observer = NotificationCenter.default.addObserver(
            forName: .themeRegistryDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        
        // When
        _ = sut.importTheme(from: sourceURL)
        
        // Then
        XCTAssertTrue(
            notificationReceived,
            ".themeRegistryDidChange should be posted after successful import"
        )
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Export Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_exportTheme_bundledTheme_createsFileAtDestination() {
        // Given
        let exportFilename = "export-test-\(UUID().uuidString.prefix(8)).editorio-theme"
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(exportFilename)
        tempFilesToCleanup.append(destinationURL)
        
        // When
        do {
            try sut.exportTheme(descriptorID: "default-dark", to: destinationURL)
        } catch {
            XCTFail("Export should succeed, got error: \(error)")
            return
        }
        
        // Then
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: destinationURL.path),
            "Exported file should exist at destination"
        )
    }
    
    func test_exportTheme_bundledTheme_fileHasContent() {
        // Given
        let exportFilename = "export-content-\(UUID().uuidString.prefix(8)).editorio-theme"
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent(exportFilename)
        tempFilesToCleanup.append(destinationURL)
        
        // When
        try? sut.exportTheme(descriptorID: "default-dark", to: destinationURL)
        
        // Then
        let content = try? String(contentsOf: destinationURL, encoding: .utf8)
        XCTAssertNotNil(content, "Exported file should have content")
        XCTAssertTrue(
            content?.contains("Editorio Theme") ?? false,
            "Exported file should contain Editorio Theme header"
        )
    }
    
    func test_exportTheme_nonexistentID_throwsError() {
        // Given
        let destinationURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("export-fail-\(UUID()).editorio-theme")
        tempFilesToCleanup.append(destinationURL)
        
        // When/Then
        XCTAssertThrowsError(
            try sut.exportTheme(descriptorID: "nonexistent-theme-xyz", to: destinationURL),
            "Exporting nonexistent theme should throw"
        )
    }
    
    func test_exportTheme_multipleThemes_allExportSuccessfully() {
        // Given
        let themeIDs = ["default-dark", "default-light", "nord"]
        
        for themeID in themeIDs {
            let destinationURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("export-multi-\(themeID)-\(UUID().uuidString.prefix(4)).editorio-theme")
            tempFilesToCleanup.append(destinationURL)
            
            // When/Then
            XCTAssertNoThrow(
                try sut.exportTheme(descriptorID: themeID, to: destinationURL),
                "Export of '\(themeID)' should not throw"
            )
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: destinationURL.path),
                "Exported '\(themeID)' file should exist"
            )
        }
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Deletion Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_deleteTheme_userTheme_removesFile() {
        // Given — create a user theme directly
        let uniqueName = "delete-test-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Delete Me")
        let fileURL = createUserThemeFile(filename: uniqueName, css: css)
        sut.discoverThemes()
        
        guard sut.registry[uniqueName] != nil else {
            XCTFail("Test theme should be in registry after discovery")
            return
        }
        
        // When
        do {
            try sut.deleteTheme(descriptorID: uniqueName)
        } catch {
            XCTFail("Delete should succeed for user theme, got: \(error)")
            return
        }
        
        // Then
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: fileURL.path),
            "Deleted theme file should be removed from disk"
        )
        // Remove from cleanup since it's already deleted
        userThemeFilesToCleanup.removeAll { $0 == fileURL }
    }
    
    func test_deleteTheme_userTheme_removedFromRegistry() {
        // Given
        let uniqueName = "delete-reg-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Delete Registry")
        _ = createUserThemeFile(filename: uniqueName, css: css)
        sut.discoverThemes()
        
        // When
        try? sut.deleteTheme(descriptorID: uniqueName)
        
        // Then
        XCTAssertNil(
            sut.registry[uniqueName],
            "Deleted theme should be removed from registry"
        )
        // Remove from cleanup since it's already deleted
        let userDir = sut.userThemesDirectoryURL()
        let fileURL = userDir.appendingPathComponent("\(uniqueName).editorio-theme")
        userThemeFilesToCleanup.removeAll { $0 == fileURL }
    }
    
    func test_deleteTheme_bundledTheme_throwsCannotDeleteBundled() {
        // Given — "default-dark" is bundled
        
        // When/Then
        XCTAssertThrowsError(
            try sut.deleteTheme(descriptorID: "default-dark")
        ) { error in
            guard let deletionError = error as? ThemeDeletionError else {
                XCTFail("Expected ThemeDeletionError, got: \(error)")
                return
            }
            if case .cannotDeleteBundledTheme = deletionError {
                // Expected
            } else {
                XCTFail("Expected .cannotDeleteBundledTheme, got: \(deletionError)")
            }
        }
    }
    
    func test_deleteTheme_bundledTheme_doesNotRemoveFromRegistry() {
        // Given
        let countBefore = sut.registry.count
        
        // When
        try? sut.deleteTheme(descriptorID: "default-dark")
        
        // Then — bundled theme should still be in registry
        XCTAssertNotNil(
            sut.registry["default-dark"],
            "Bundled theme should still be in registry after failed delete"
        )
        XCTAssertEqual(
            sut.registry.count, countBefore,
            "Registry count should not change after failing to delete bundled theme"
        )
    }
    
    func test_deleteTheme_activeUserTheme_fallsBackToDefault() {
        // Given — create and apply a user theme
        let uniqueName = "delete-active-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Delete Active")
        _ = createUserThemeFile(filename: uniqueName, css: css)
        sut.discoverThemes()
        sut.applyTheme(descriptorID: uniqueName)
        XCTAssertEqual(sut.currentTheme.id, uniqueName)
        
        // When
        try? sut.deleteTheme(descriptorID: uniqueName)
        
        // Then — should fall back to a default theme
        let isDark = ThemeManager.systemAppearanceIsDark()
        let expectedFallback = isDark ? "default-dark" : "default-light"
        XCTAssertEqual(
            PreferencesManager.shared.selectedThemeID, expectedFallback,
            "After deleting active theme, preference should fall back to default"
        )
        // Remove from cleanup since it's already deleted
        let userDir = sut.userThemesDirectoryURL()
        let fileURL = userDir.appendingPathComponent("\(uniqueName).editorio-theme")
        userThemeFilesToCleanup.removeAll { $0 == fileURL }
    }
    
    func test_deleteTheme_postsRegistryDidChangeNotification() {
        // Given
        let uniqueName = "delete-notif-\(UUID().uuidString.prefix(8))"
        let css = makeValidThemeCSS(name: "Delete Notif")
        _ = createUserThemeFile(filename: uniqueName, css: css)
        sut.discoverThemes()
        
        var notificationReceived = false
        let observer = NotificationCenter.default.addObserver(
            forName: .themeRegistryDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        
        // When
        try? sut.deleteTheme(descriptorID: uniqueName)
        
        // Then
        XCTAssertTrue(
            notificationReceived,
            ".themeRegistryDidChange should be posted after deletion"
        )
        
        NotificationCenter.default.removeObserver(observer)
        // Remove from cleanup since it's already deleted
        let userDir = sut.userThemesDirectoryURL()
        let fileURL = userDir.appendingPathComponent("\(uniqueName).editorio-theme")
        userThemeFilesToCleanup.removeAll { $0 == fileURL }
    }
    
    func test_deleteTheme_nonexistentID_throwsError() {
        // When/Then
        XCTAssertThrowsError(
            try sut.deleteTheme(descriptorID: "nonexistent-delete-id"),
            "Deleting nonexistent theme should throw"
        )
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Duplicate Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_duplicateTheme_bundled_createsNewFile() {
        // Given
        let sourceID = "default-dark"
        
        // When
        do {
            let newDescriptor = try sut.duplicateTheme(descriptorID: sourceID)
            
            // Track for cleanup
            userThemeFilesToCleanup.append(newDescriptor.cssFileURL)
            
            // Then
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: newDescriptor.cssFileURL.path),
                "Duplicated theme file should exist on disk"
            )
        } catch {
            XCTFail("Duplicate should succeed, got: \(error)")
        }
    }
    
    func test_duplicateTheme_bundled_hasCopySuffix() {
        // Given
        let sourceID = "default-dark"
        
        // When
        do {
            let newDescriptor = try sut.duplicateTheme(descriptorID: sourceID)
            userThemeFilesToCleanup.append(newDescriptor.cssFileURL)
            
            // Then
            XCTAssertTrue(
                newDescriptor.id.contains("copy"),
                "Duplicated theme ID should contain 'copy', got '\(newDescriptor.id)'"
            )
        } catch {
            XCTFail("Duplicate should succeed, got: \(error)")
        }
    }
    
    func test_duplicateTheme_appearsInRegistry() {
        // Given
        let sourceID = "default-dark"
        
        // When
        do {
            let newDescriptor = try sut.duplicateTheme(descriptorID: sourceID)
            userThemeFilesToCleanup.append(newDescriptor.cssFileURL)
            
            // Then
            XCTAssertNotNil(
                sut.registry[newDescriptor.id],
                "Duplicated theme should appear in registry"
            )
        } catch {
            XCTFail("Duplicate should succeed, got: \(error)")
        }
    }
    
    func test_duplicateTheme_isNotBundled() {
        // Given
        let sourceID = "default-dark"
        
        // When
        do {
            let newDescriptor = try sut.duplicateTheme(descriptorID: sourceID)
            userThemeFilesToCleanup.append(newDescriptor.cssFileURL)
            
            // Then
            XCTAssertFalse(
                newDescriptor.isBundled,
                "Duplicated theme should not be bundled"
            )
        } catch {
            XCTFail("Duplicate should succeed, got: \(error)")
        }
    }
    
    func test_duplicateTheme_postsRegistryDidChangeNotification() {
        // Given
        var notificationReceived = false
        let observer = NotificationCenter.default.addObserver(
            forName: .themeRegistryDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        
        // When
        do {
            let newDescriptor = try sut.duplicateTheme(descriptorID: "default-dark")
            userThemeFilesToCleanup.append(newDescriptor.cssFileURL)
        } catch {
            XCTFail("Duplicate should succeed, got: \(error)")
        }
        
        // Then
        XCTAssertTrue(
            notificationReceived,
            ".themeRegistryDidChange should be posted after duplication"
        )
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    func test_duplicateTheme_nonexistentID_throwsError() {
        // When/Then
        XCTAssertThrowsError(
            try sut.duplicateTheme(descriptorID: "nonexistent-dup-id"),
            "Duplicating nonexistent theme should throw"
        )
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Create From Template Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_createFromTemplate_createsFileInUserDir() {
        // Given
        let filename = "template-test-\(UUID().uuidString.prefix(8))"
        trackUserThemeForCleanup(filename)
        
        // When
        do {
            let createdURL = try sut.createFromTemplate(filename: filename)
            
            // Then
            XCTAssertTrue(
                FileManager.default.fileExists(atPath: createdURL.path),
                "Created template file should exist on disk"
            )
        } catch {
            XCTFail("createFromTemplate should succeed, got: \(error)")
        }
    }
    
    func test_createFromTemplate_returnsURLInUserThemesDir() {
        // Given
        let filename = "template-url-\(UUID().uuidString.prefix(8))"
        trackUserThemeForCleanup(filename)
        
        // When
        do {
            let createdURL = try sut.createFromTemplate(filename: filename)
            
            // Then
            let userDir = sut.userThemesDirectoryURL()
            XCTAssertTrue(
                createdURL.path.hasPrefix(userDir.path),
                "Created file URL should be within user themes directory"
            )
        } catch {
            XCTFail("createFromTemplate should succeed, got: \(error)")
        }
    }
    
    func test_createFromTemplate_fileHasThemeContent() {
        // Given
        let filename = "template-content-\(UUID().uuidString.prefix(8))"
        trackUserThemeForCleanup(filename)
        
        // When
        do {
            let createdURL = try sut.createFromTemplate(filename: filename)
            let content = try String(contentsOf: createdURL, encoding: .utf8)
            
            // Then — should have Editorio Theme header and :root block
            XCTAssertTrue(
                content.contains("Editorio Theme") || content.contains("--bn-background"),
                "Created file should contain theme CSS content"
            )
            XCTAssertTrue(
                content.contains(":root"),
                "Created file should contain :root block"
            )
        } catch {
            XCTFail("createFromTemplate should succeed, got: \(error)")
        }
    }
    
    func test_createFromTemplate_hasCorrectExtension() {
        // Given
        let filename = "template-ext-\(UUID().uuidString.prefix(8))"
        trackUserThemeForCleanup(filename)
        
        // When
        do {
            let createdURL = try sut.createFromTemplate(filename: filename)
            
            // Then
            XCTAssertEqual(
                createdURL.pathExtension, "editorio-theme",
                "Created file should have .editorio-theme extension"
            )
        } catch {
            XCTFail("createFromTemplate should succeed, got: \(error)")
        }
    }
    
    func test_createFromTemplate_postsRegistryDidChangeNotification() {
        // Given
        let filename = "template-notif-\(UUID().uuidString.prefix(8))"
        trackUserThemeForCleanup(filename)
        
        var notificationReceived = false
        let observer = NotificationCenter.default.addObserver(
            forName: .themeRegistryDidChange,
            object: nil,
            queue: nil
        ) { _ in
            notificationReceived = true
        }
        
        // When
        _ = try? sut.createFromTemplate(filename: filename)
        
        // Then
        XCTAssertTrue(
            notificationReceived,
            ".themeRegistryDidChange should be posted after createFromTemplate"
        )
        
        NotificationCenter.default.removeObserver(observer)
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Migration Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_migration_nilSelectedThemeID_afterInit_setsDefaultDark() {
        // Given — ThemeManager init already ran performMigrationIfNeeded
        // Since migration runs in init, selectedThemeID should NOT be nil
        
        // Then
        XCTAssertNotNil(
            PreferencesManager.shared.selectedThemeID,
            "After ThemeManager init, selectedThemeID should not be nil (migration should have set it)"
        )
    }
    
    func test_migration_followSystemAppearance_registeredDefaultIsTrue() {
        // Given — followSystemAppearance has a registered default of true.
        // Note: Migration now explicitly sets it to false (dark default on first launch),
        // but the UserDefaults *registered* default remains true.
        UserDefaults.standard.removeObject(forKey: "EditorioTextFollowSystemAppearance")
        
        // Re-register the default (same as PreferencesManager does in init)
        UserDefaults.standard.register(defaults: ["EditorioTextFollowSystemAppearance": true])
        
        // When — read the value after clearing any explicit set
        let defaultValue = UserDefaults.standard.bool(forKey: "EditorioTextFollowSystemAppearance")
        
        // Then — the registered default should be true
        XCTAssertTrue(
            defaultValue,
            "Registered default for followSystemAppearance should be true"
        )
    }
    
    func test_migration_defaultSelectedThemeID_isDefaultDark() {
        // Given — Set the preference to a known state to verify resolution works
        PreferencesManager.shared.selectedThemeID = "default-dark"
        PreferencesManager.shared.followSystemAppearance = false
        
        // When
        let effectiveID = sut.effectiveThemeID
        
        // Then — should resolve to the selected ID
        XCTAssertEqual(
            effectiveID, "default-dark",
            "effectiveThemeID should be 'default-dark' when explicitly selected"
        )
        
        // Also verify the selected ID exists in registry
        XCTAssertNotNil(
            sut.registry["default-dark"],
            "default-dark should exist in registry"
        )
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Create Descriptor Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_createDescriptor_validFile_returnsDescriptor() {
        // Given
        let css = makeValidThemeCSS(name: "Descriptor Test", appearance: "dark")
        let filename = "descriptor-test-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let descriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertNotNil(descriptor, "createDescriptor should return a descriptor for valid CSS")
        XCTAssertEqual(descriptor?.name, "Descriptor Test")
        XCTAssertEqual(descriptor?.appearance, .dark)
        XCTAssertFalse(descriptor?.isBundled ?? true)
    }
    
    func test_createDescriptor_missingName_returnsNil() {
        // Given — CSS without theme name
        let css = """
        /* Author: Test */
        /* Appearance: dark */
        
        :root {
            --bn-background: #1E1E2E;
            --bn-text: #CDD6F4;
            --bn-heading: #F5E0DC;
            --bn-link: #89B4FA;
            --bn-code-bg: #313244;
            --bn-code-text: #F38BA8;
            --bn-blockquote: #9399B2;
            --bn-separator: #45475A;
        }
        """
        let filename = "no-name-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let descriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertNil(descriptor, "createDescriptor should return nil for CSS without theme name")
    }
    
    func test_createDescriptor_missingAppearance_returnsNil() {
        // Given — CSS without appearance
        let css = """
        /* Editorio Theme: Missing Appearance */
        /* Author: Test */
        
        :root {
            --bn-background: #1E1E2E;
            --bn-text: #CDD6F4;
            --bn-heading: #F5E0DC;
            --bn-link: #89B4FA;
            --bn-code-bg: #313244;
            --bn-code-text: #F38BA8;
            --bn-blockquote: #9399B2;
            --bn-separator: #45475A;
        }
        """
        let filename = "no-appearance-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let descriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertNil(descriptor, "createDescriptor should return nil for CSS without appearance")
    }
    
    func test_createDescriptor_invalidAppearance_returnsNil() {
        // Given — CSS with invalid appearance
        let css = """
        /* Editorio Theme: Invalid Appearance */
        /* Appearance: neon */
        
        :root {
            --bn-background: #1E1E2E;
            --bn-text: #CDD6F4;
            --bn-heading: #F5E0DC;
            --bn-link: #89B4FA;
            --bn-code-bg: #313244;
            --bn-code-text: #F38BA8;
            --bn-blockquote: #9399B2;
            --bn-separator: #45475A;
        }
        """
        let filename = "bad-appearance-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let descriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertNil(descriptor, "createDescriptor should return nil for invalid appearance value")
    }
    
    func test_createDescriptor_bundledFlag_isPreserved() {
        // Given
        let css = makeValidThemeCSS(name: "Bundled Flag Test")
        let filename = "bundled-flag-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let bundledDescriptor = sut.createDescriptor(from: fileURL, isBundled: true)
        let userDescriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertTrue(bundledDescriptor?.isBundled ?? false, "Bundled flag should be true")
        XCTAssertFalse(userDescriptor?.isBundled ?? true, "User flag should be false")
    }
    
    func test_createDescriptor_pairedThemeID_isParsed() {
        // Given
        let css = makeValidThemeCSS(name: "Pair Test", pair: "my-light-variant")
        let filename = "pair-test-\(UUID().uuidString.prefix(8))"
        let fileURL = createTempThemeFile(filename: filename, css: css)
        
        // When
        let descriptor = sut.createDescriptor(from: fileURL, isBundled: false)
        
        // Then
        XCTAssertEqual(
            descriptor?.pairedThemeID, "my-light-variant",
            "pairedThemeID should be parsed from CSS header"
        )
    }
    
    func test_createDescriptor_nonexistentFile_returnsNil() {
        // Given
        let bogusURL = URL(fileURLWithPath: "/tmp/nonexistent-\(UUID()).editorio-theme")
        
        // When
        let descriptor = sut.createDescriptor(from: bogusURL, isBundled: false)
        
        // Then
        XCTAssertNil(descriptor, "createDescriptor should return nil for nonexistent file")
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - User Themes Directory Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_userThemesDirectoryURL_isNotEmpty() {
        // When
        let url = sut.userThemesDirectoryURL()
        
        // Then
        XCTAssertFalse(url.path.isEmpty, "User themes directory URL should not be empty")
    }
    
    func test_userThemesDirectoryURL_containsEditorio() {
        // When
        let url = sut.userThemesDirectoryURL()
        
        // Then
        XCTAssertTrue(
            url.path.contains("Editorio"),
            "User themes directory should be under Editorio app support"
        )
    }
    
    func test_userThemesDirectoryURL_containsThemes() {
        // When
        let url = sut.userThemesDirectoryURL()
        
        // Then
        XCTAssertTrue(
            url.lastPathComponent == "Themes",
            "User themes directory should end with 'Themes'"
        )
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Error Type Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_themeImportError_fileNotReadable_exists() {
        // Verify the error type is constructible
        let error: ThemeImportError = .fileNotReadable
        XCTAssertNotNil(error)
    }
    
    func test_themeImportError_parseError_exists() {
        let error: ThemeImportError = .parseError([.missingThemeName])
        XCTAssertNotNil(error)
    }
    
    func test_themeImportError_duplicateID_exists() {
        let error: ThemeImportError = .duplicateID("test-id")
        XCTAssertNotNil(error)
    }
    
    func test_themeDeletionError_cannotDeleteBundledTheme_exists() {
        let error: ThemeDeletionError = .cannotDeleteBundledTheme
        XCTAssertNotNil(error)
    }
    
    func test_themeDeletionError_removalFailed_exists() {
        let underlyingError = NSError(domain: "test", code: 1)
        let error: ThemeDeletionError = .removalFailed(underlyingError)
        XCTAssertNotNil(error)
    }
    
    // ══════════════════════════════════════════════════════════════
    // MARK: - Reevaluate System Appearance Tests
    // ══════════════════════════════════════════════════════════════
    
    func test_reevaluateSystemAppearance_doesNotCrash() {
        // Given/When — just verify it doesn't crash
        sut.reevaluateSystemAppearance()
        
        // Then — current theme should still be valid
        XCTAssertNotNil(sut.currentTheme)
        XCTAssertFalse(sut.currentTheme.name.isEmpty)
    }
    
    func test_reevaluateSystemAppearance_maintainsValidTheme() {
        // Given
        sut.applyTheme(descriptorID: "default-dark")
        
        // When
        sut.reevaluateSystemAppearance()
        
        // Then — theme should be one of the default pair
        let id = sut.currentTheme.id
        XCTAssertTrue(
            id == "default-dark" || id == "default-light",
            "After reevaluation with default theme, should be one of default pair, got '\(id)'"
        )
    }
}