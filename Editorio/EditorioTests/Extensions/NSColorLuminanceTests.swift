//
//  NSColorLuminanceTests.swift
//  EditorioTests
//
//  Created on 2026-02-10.
//

import XCTest
@testable import Editorio

final class NSColorLuminanceTests: XCTestCase {
    
    // MARK: - Luminance: Pure Colors
    
    func test_luminance_pureBlack_returnsZero() {
        // Given
        let color = NSColor.black
        
        // When
        let luminance = color.luminance
        
        // Then
        XCTAssertEqual(luminance, 0.0, accuracy: 0.001,
                       "Pure black should have luminance ≈ 0.0")
    }
    
    func test_luminance_pureWhite_returnsOne() {
        // Given
        let color = NSColor.white
        
        // When
        let luminance = color.luminance
        
        // Then
        XCTAssertEqual(luminance, 1.0, accuracy: 0.001,
                       "Pure white should have luminance ≈ 1.0")
    }
    
    // MARK: - Luminance: Gray Shades
    
    func test_luminance_darkGray_returnsLow() {
        // Given — 25% gray
        let color = NSColor(srgbRed: 0.25, green: 0.25, blue: 0.25, alpha: 1.0)
        
        // When
        let luminance = color.luminance
        
        // Then — BT.709: 0.2126*0.25 + 0.7152*0.25 + 0.0722*0.25 = 0.25
        XCTAssertLessThan(luminance, 0.5,
                          "Dark gray (0.25, 0.25, 0.25) should have luminance < 0.5")
        XCTAssertGreaterThan(luminance, 0.0,
                             "Dark gray should have luminance > 0.0")
        XCTAssertEqual(luminance, 0.25, accuracy: 0.001,
                       "25% gray luminance should ≈ 0.25")
    }
    
    func test_luminance_lightGray_returnsHigh() {
        // Given — 75% gray
        let color = NSColor(srgbRed: 0.75, green: 0.75, blue: 0.75, alpha: 1.0)
        
        // When
        let luminance = color.luminance
        
        // Then — BT.709: 0.2126*0.75 + 0.7152*0.75 + 0.0722*0.75 = 0.75
        XCTAssertGreaterThan(luminance, 0.5,
                             "Light gray (0.75, 0.75, 0.75) should have luminance > 0.5")
        XCTAssertLessThan(luminance, 1.0,
                          "Light gray should have luminance < 1.0")
        XCTAssertEqual(luminance, 0.75, accuracy: 0.001,
                       "75% gray luminance should ≈ 0.75")
    }
    
    func test_luminance_midGray_returnsApproximatelyHalf() {
        // Given — 50% gray
        let color = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1.0)
        
        // When
        let luminance = color.luminance
        
        // Then — BT.709: 0.2126*0.5 + 0.7152*0.5 + 0.0722*0.5 = 0.5
        XCTAssertEqual(luminance, 0.5, accuracy: 0.001,
                       "50% gray should have luminance ≈ 0.5")
    }
    
    // MARK: - isDark
    
    func test_isDark_darkColor_returnsTrue() {
        // Given
        let color = NSColor.black
        
        // When
        let result = color.isDark
        
        // Then
        XCTAssertTrue(result, "Black (luminance ≈ 0.0) should be classified as dark")
    }
    
    func test_isDark_lightColor_returnsFalse() {
        // Given
        let color = NSColor.white
        
        // When
        let result = color.isDark
        
        // Then
        XCTAssertFalse(result, "White (luminance ≈ 1.0) should not be classified as dark")
    }
    
    func test_isDark_exactlyHalf_returnsFalse() {
        // Given — luminance exactly 0.5 should NOT be dark (isDark uses < 0.5, not <=)
        let color = NSColor(srgbRed: 0.5, green: 0.5, blue: 0.5, alpha: 1.0)
        
        // When
        let result = color.isDark
        
        // Then — 0.5 is NOT < 0.5, so isDark should be false
        XCTAssertFalse(result,
                       "Luminance of exactly 0.5 should not be classified as dark (< 0.5 required)")
    }
    
    // MARK: - Alpha Independence
    
    func test_luminance_withAlpha_ignoresAlpha() {
        // Given — same RGB, different alpha values
        let opaqueRed = NSColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let translucentRed = NSColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 0.1)
        let halfAlphaRed = NSColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 0.5)
        
        // When
        let opaqueLuminance = opaqueRed.luminance
        let translucentLuminance = translucentRed.luminance
        let halfAlphaLuminance = halfAlphaRed.luminance
        
        // Then — luminance depends only on RGB, not alpha
        XCTAssertEqual(opaqueLuminance, translucentLuminance, accuracy: 0.001,
                       "Luminance should be identical for alpha=1.0 and alpha=0.1")
        XCTAssertEqual(opaqueLuminance, halfAlphaLuminance, accuracy: 0.001,
                       "Luminance should be identical for alpha=1.0 and alpha=0.5")
    }
    
    // MARK: - System / Named Colors
    
    func test_luminance_namedColor_doesNotCrash() {
        // Given — system dynamic colors that may use various color spaces
        let systemColors: [NSColor] = [
            .controlBackgroundColor,
            .textColor,
            .labelColor,
            .windowBackgroundColor,
            .selectedTextBackgroundColor,
            .systemRed,
            .systemGreen,
            .systemBlue,
        ]
        
        // When/Then — should not crash and all values should be in valid [0, 1] range
        for color in systemColors {
            let luminance = color.luminance
            XCTAssertGreaterThanOrEqual(luminance, 0.0,
                                        "Luminance should be >= 0.0 for system color")
            XCTAssertLessThanOrEqual(luminance, 1.0,
                                     "Luminance should be <= 1.0 for system color")
        }
    }
    
    // MARK: - BT.709 Weights
    
    func test_luminance_redGreenBlue_correctWeights() {
        // Given — BT.709 weights: R=0.2126, G=0.7152, B=0.0722
        let pureRed = NSColor(srgbRed: 1.0, green: 0.0, blue: 0.0, alpha: 1.0)
        let pureGreen = NSColor(srgbRed: 0.0, green: 1.0, blue: 0.0, alpha: 1.0)
        let pureBlue = NSColor(srgbRed: 0.0, green: 0.0, blue: 1.0, alpha: 1.0)
        
        // When
        let redLuminance = pureRed.luminance
        let greenLuminance = pureGreen.luminance
        let blueLuminance = pureBlue.luminance
        
        // Then — verify exact BT.709 weight values
        XCTAssertEqual(redLuminance, 0.2126, accuracy: 0.001,
                       "Pure red luminance should ≈ 0.2126 (BT.709 red weight)")
        XCTAssertEqual(greenLuminance, 0.7152, accuracy: 0.001,
                       "Pure green luminance should ≈ 0.7152 (BT.709 green weight)")
        XCTAssertEqual(blueLuminance, 0.0722, accuracy: 0.001,
                       "Pure blue luminance should ≈ 0.0722 (BT.709 blue weight)")
        
        // Verify ordering: green > red > blue
        XCTAssertGreaterThan(greenLuminance, redLuminance,
                             "Green should contribute most to luminance")
        XCTAssertGreaterThan(redLuminance, blueLuminance,
                             "Red should contribute more than blue to luminance")
        
        // Verify sum of weights ≈ 1.0
        let weightSum: CGFloat = redLuminance + greenLuminance + blueLuminance
        XCTAssertEqual(weightSum, 1.0, accuracy: 0.001,
                       "Sum of BT.709 weights should ≈ 1.0")
    }
}
