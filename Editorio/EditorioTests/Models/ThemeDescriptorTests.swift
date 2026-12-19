//
//  ThemeDescriptorTests.swift
//  EditorioTests
//
//  Created on 2026-02-09.
//

import XCTest
@testable import Editorio

final class ThemeDescriptorTests: XCTestCase {
    
    // MARK: - Helpers
    
    /// Creates a ThemeDescriptor with sensible defaults.
    private func makeDescriptor(
        id: String = "test-theme",
        name: String = "Test Theme",
        author: String = "Test Author",
        version: String = "1.0",
        appearance: ThemeAppearance = .dark,
        previewColors: [NSColor] = [.black, .white, .yellow, .blue, .gray, .lightGray],
        cssFileURL: URL = URL(fileURLWithPath: "/tmp/test.css"),
        isBundled: Bool = true,
        pairedThemeID: String? = nil
    ) -> ThemeDescriptor {
        ThemeDescriptor(
            id: id,
            name: name,
            author: author,
            version: version,
            appearance: appearance,
            previewColors: previewColors,
            cssFileURL: cssFileURL,
            isBundled: isBundled,
            pairedThemeID: pairedThemeID
        )
    }
    
    // MARK: - Initialization Tests
    
    func test_init_allPropertiesSet() {
        // Given
        let url = URL(fileURLWithPath: "/themes/monokai.css")
        let colors: [NSColor] = [.black, .white, .yellow, .blue, .gray, .lightGray]
        
        // When
        let descriptor = ThemeDescriptor(
            id: "monokai-dark",
            name: "Monokai Dark",
            author: "Monokai",
            version: "3.0",
            appearance: .dark,
            previewColors: colors,
            cssFileURL: url,
            isBundled: true,
            pairedThemeID: "monokai-light"
        )
        
        // Then
        XCTAssertEqual(descriptor.id, "monokai-dark")
        XCTAssertEqual(descriptor.name, "Monokai Dark")
        XCTAssertEqual(descriptor.author, "Monokai")
        XCTAssertEqual(descriptor.version, "3.0")
        XCTAssertEqual(descriptor.appearance, .dark)
        XCTAssertEqual(descriptor.previewColors.count, 6)
        XCTAssertEqual(descriptor.cssFileURL, url)
        XCTAssertTrue(descriptor.isBundled)
        XCTAssertEqual(descriptor.pairedThemeID, "monokai-light")
    }
    
    func test_init_nilPairedThemeID() {
        // Given / When
        let descriptor = makeDescriptor(pairedThemeID: nil)
        
        // Then
        XCTAssertNil(descriptor.pairedThemeID)
    }
    
    func test_init_userTheme_notBundled() {
        // Given / When
        let descriptor = makeDescriptor(isBundled: false)
        
        // Then
        XCTAssertFalse(descriptor.isBundled)
    }
    
    // MARK: - Identifiable Conformance
    
    func test_identifiable_idIsTheIdentity() {
        // Given
        let descriptor = makeDescriptor(id: "unique-id-123")
        
        // Then — id property serves as the Identifiable identity
        XCTAssertEqual(descriptor.id, "unique-id-123")
    }
    
    func test_identifiable_differentIdsAreDifferentIdentities() {
        // Given
        let d1 = makeDescriptor(id: "theme-a")
        let d2 = makeDescriptor(id: "theme-b")
        
        // Then
        XCTAssertNotEqual(d1.id, d2.id)
    }
    
    // MARK: - Hashable Conformance (based on id only)
    
    func test_hashable_sameIdSameHash() {
        // Given
        let d1 = makeDescriptor(id: "monokai", name: "Monokai A")
        let d2 = makeDescriptor(id: "monokai", name: "Monokai B")
        
        // Then
        XCTAssertEqual(d1.hashValue, d2.hashValue,
                        "Descriptors with same id should have same hash")
    }
    
    func test_hashable_canBeUsedInSet() {
        // Given
        let d1 = makeDescriptor(id: "theme-1")
        let d2 = makeDescriptor(id: "theme-2")
        let d3 = makeDescriptor(id: "theme-1", name: "Different Name")
        
        // When
        let set: Set<ThemeDescriptor> = [d1, d2, d3]
        
        // Then — d1 and d3 have same id, so set should have 2 elements
        XCTAssertEqual(set.count, 2, "Set should deduplicate by id")
    }
    
    func test_hashable_canBeUsedAsDictionaryKey() {
        // Given
        let d1 = makeDescriptor(id: "key-theme")
        
        // When
        var dict: [ThemeDescriptor: String] = [:]
        dict[d1] = "value"
        
        // Then
        let lookup = makeDescriptor(id: "key-theme", name: "Other Name")
        XCTAssertEqual(dict[lookup], "value",
                        "Dictionary lookup should work using id-based hash")
    }
    
    // MARK: - Equatable Conformance (based on id only)
    
    func test_equatable_sameIdDifferentName_areEqual() {
        // Given
        let d1 = makeDescriptor(id: "same-id", name: "Name A")
        let d2 = makeDescriptor(id: "same-id", name: "Name B")
        
        // Then
        XCTAssertEqual(d1, d2, "Descriptors with same id but different names should be equal")
    }
    
    func test_equatable_sameIdDifferentAuthor_areEqual() {
        // Given
        let d1 = makeDescriptor(id: "same-id", author: "Author A")
        let d2 = makeDescriptor(id: "same-id", author: "Author B")
        
        // Then
        XCTAssertEqual(d1, d2, "Descriptors with same id but different authors should be equal")
    }
    
    func test_equatable_sameIdDifferentAppearance_areEqual() {
        // Given
        let d1 = makeDescriptor(id: "same-id", appearance: .light)
        let d2 = makeDescriptor(id: "same-id", appearance: .dark)
        
        // Then
        XCTAssertEqual(d1, d2, "Descriptors with same id but different appearances should be equal")
    }
    
    func test_equatable_differentIds_areNotEqual() {
        // Given
        let d1 = makeDescriptor(id: "id-a")
        let d2 = makeDescriptor(id: "id-b")
        
        // Then
        XCTAssertNotEqual(d1, d2, "Descriptors with different ids should not be equal")
    }
    
    // MARK: - ThemeAppearance Tests
    
    func test_themeAppearance_lightRawValue() {
        XCTAssertEqual(ThemeAppearance.light.rawValue, "light")
    }
    
    func test_themeAppearance_darkRawValue() {
        XCTAssertEqual(ThemeAppearance.dark.rawValue, "dark")
    }
    
    func test_themeAppearance_codable_roundTrip() throws {
        // Given
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()
        
        // When
        let lightData = try encoder.encode(ThemeAppearance.light)
        let darkData = try encoder.encode(ThemeAppearance.dark)
        
        let decodedLight = try decoder.decode(ThemeAppearance.self, from: lightData)
        let decodedDark = try decoder.decode(ThemeAppearance.self, from: darkData)
        
        // Then
        XCTAssertEqual(decodedLight, .light)
        XCTAssertEqual(decodedDark, .dark)
    }
    
    func test_themeAppearance_initFromRawValue() {
        XCTAssertEqual(ThemeAppearance(rawValue: "light"), .light)
        XCTAssertEqual(ThemeAppearance(rawValue: "dark"), .dark)
        XCTAssertNil(ThemeAppearance(rawValue: "neon"))
        XCTAssertNil(ThemeAppearance(rawValue: ""))
    }
}
