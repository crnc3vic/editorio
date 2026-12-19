//
//  SafariTabPaletteTests.swift
//  EditorioTests
//
//  Created on 2026-05-15.
//
//  Spec acceptance test I — `tab.barBottomHairline`, `tab.cellSeparator`,
//  `tab.hoverBackground`, plus the luminance contract:
//    bar.background  < editor.background   (12% toward black)
//    inactive        < bar.background      (22% toward black)
//    active          == editor.background  (lifted)
//

import XCTest
import Cocoa
@testable import Editorio

final class SafariTabPaletteTests: XCTestCase {

    // MARK: - Field presence

    func testPalette_exposesNewSafariFields() {
        let palette = Theme.dark.tabBarPalette
        // The new fields must exist and produce non-nil sRGB values.
        XCTAssertNotNil(palette.barBottomHairline.usingColorSpace(.sRGB))
        XCTAssertNotNil(palette.cellSeparator.usingColorSpace(.sRGB))
        XCTAssertNotNil(palette.hoverBackground.usingColorSpace(.sRGB))
    }

    func testHairlineAndSeparator_useEditorForegroundAt8PercentAlpha() {
        for theme in [Theme.light, .dark, .solarizedLight, .solarizedDark, .dracula, .nord] {
            let palette = theme.tabBarPalette
            let fg = theme.textColor
            // Both are derived from `editor.foreground @ 8% alpha`.
            XCTAssertEqual(palette.barBottomHairline.alphaComponent, 0.08, accuracy: 0.001,
                           "\(theme.name) barBottomHairline alpha")
            XCTAssertEqual(palette.cellSeparator.alphaComponent, 0.08, accuracy: 0.001,
                           "\(theme.name) cellSeparator alpha")
            // RGB matches `fg` (alpha aside).
            if let palSRGB = palette.barBottomHairline.usingColorSpace(.sRGB),
               let fgSRGB = fg.usingColorSpace(.sRGB) {
                XCTAssertEqual(palSRGB.redComponent, fgSRGB.redComponent, accuracy: 0.001)
                XCTAssertEqual(palSRGB.greenComponent, fgSRGB.greenComponent, accuracy: 0.001)
                XCTAssertEqual(palSRGB.blueComponent, fgSRGB.blueComponent, accuracy: 0.001)
            }
        }
    }

    // MARK: - Luminance contract (Acceptance Test I)

    func testLuminanceContract_perTheme_barLessThanEditorAndInactiveLessThanBar() {
        for theme in Theme.builtInThemes {
            let palette = theme.tabBarPalette
            let editorL = relativeLuminance(theme.backgroundColor)
            let barL = relativeLuminance(palette.background)
            let inactiveL = relativeLuminance(palette.inactiveBackground)
            let activeL = relativeLuminance(palette.activeBackground)

            // bar.background < editor.background (chrome darker than body).
            XCTAssertLessThanOrEqual(barL, editorL + 0.001,
                                      "\(theme.name): bar bg should be <= editor bg, got bar=\(barL), editor=\(editorL)")
            // inactive < bar.background.
            XCTAssertLessThanOrEqual(inactiveL, barL + 0.001,
                                      "\(theme.name): inactive should be <= bar, got inactive=\(inactiveL), bar=\(barL)")
            // active == editor.background.
            XCTAssertEqual(activeL, editorL, accuracy: 0.001,
                           "\(theme.name): active should equal editor.background, got active=\(activeL), editor=\(editorL)")
        }
    }

    // MARK: - Hover midpoint

    func testHoverBackground_isBetweenInactiveAndActive() {
        for theme in [Theme.light, .dark] {
            let palette = theme.tabBarPalette
            let hoverL = relativeLuminance(palette.hoverBackground)
            let inactiveL = relativeLuminance(palette.inactiveBackground)
            let activeL = relativeLuminance(palette.activeBackground)
            // Hover should sit strictly between inactive and active —
            // the exact midpoint depends on whether the blend is in
            // sRGB space (linear RGB) vs luminance space, which differ
            // for non-grey themes. Asserting "between" captures the
            // visual intent without tying the test to a specific blend
            // model.
            let lo = min(inactiveL, activeL)
            let hi = max(inactiveL, activeL)
            XCTAssertGreaterThanOrEqual(hoverL, lo - 0.001,
                                         "\(theme.name): hover \(hoverL) below inactive/active range [\(lo), \(hi)]")
            XCTAssertLessThanOrEqual(hoverL, hi + 0.001,
                                      "\(theme.name): hover \(hoverL) above inactive/active range [\(lo), \(hi)]")
        }
    }

    // MARK: - Helpers

    /// Relative luminance per WCAG 2.1.
    private func relativeLuminance(_ color: NSColor) -> CGFloat {
        guard let rgb = color.usingColorSpace(.sRGB) else { return 0 }
        func channel(_ c: CGFloat) -> CGFloat {
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(rgb.redComponent)
             + 0.7152 * channel(rgb.greenComponent)
             + 0.0722 * channel(rgb.blueComponent)
    }
}
