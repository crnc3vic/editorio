//
//  VelvetThemeTests.swift
//  EditorioTests
//

import XCTest
@testable import Editorio

/// The Velvet pair: in the list, readable (with the default pair), and following the system's light and dark.
final class VelvetThemeTests: XCTestCase {
    private let ids = ["velvet-dark", "velvet-light"]

    func test_bothAreInTheList_asAPair() throws {
        ThemeManager.shared.discoverThemes()
        let listed = ThemeManager.shared.orderedDescriptors
        let dark = try XCTUnwrap(listed.first { $0.id == ids[0] })
        let light = try XCTUnwrap(listed.first { $0.id == ids[1] })
        XCTAssertEqual([dark.name, light.name], ["Velvet Dark", "Velvet Light"])
        XCTAssertEqual([dark.appearance, light.appearance], [.dark, .light])
        XCTAssertEqual([dark.pairedThemeID, light.pairedThemeID], [ids[1], ids[0]])
        XCTAssertTrue(dark.isBundled && light.isBundled)
    }

    func test_everyTextColour_isReadable() throws {
        for id in ids + ["heather-dark", "heather-light"] {
            let theme = try XCTUnwrap(ThemeManager.shared.loadTheme(for: id))
            let syntax = theme.syntaxColors
            for color in [theme.textColor, theme.headingColor, theme.linkColor, theme.codeTextColor, theme.blockquoteColor,
                          syntax.keyword, syntax.string, syntax.comment, syntax.function, syntax.type, syntax.number] {
                for background in [theme.backgroundColor, theme.codeBackgroundColor] {
                    XCTAssertGreaterThanOrEqual(contrast(color, background), 4.45, "\(id): \(color)")
                }
            }
        }
    }

    /// A segment that comes after the theme was applied used to be black, also on a dark theme.
    func test_statusBarSegments_haveTheColourOfTheTheme() {
        let manager = ThemeManager.shared
        let before = PreferencesManager.shared.selectedThemeID
        let follow = PreferencesManager.shared.followSystemAppearance
        defer {
            PreferencesManager.shared.followSystemAppearance = follow
            manager.applyTheme(descriptorID: before ?? "default-dark")
            PreferencesManager.shared.selectedThemeID = before
        }
        PreferencesManager.shared.followSystemAppearance = false
        manager.applyTheme(descriptorID: ids[0])
        let bar = StatusBarView()
        bar.updateDocumentType("Markdown")
        bar.updatePluginStatus(["42 words"])
        func labels(in view: NSView) -> [NSTextField] { view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? labels(in: $0) } }
        for id in ids {
            manager.applyTheme(descriptorID: id)
            let wanted = manager.currentTheme.textColor.withAlphaComponent(0.7)
            let shown = labels(in: bar)
            XCTAssertTrue(shown.contains { $0.stringValue == "Markdown" })
            for label in shown { XCTAssertEqual(label.textColor, wanted, "\(id) \(label.stringValue)") }
        }
    }

    private func contrast(_ a: NSColor, _ b: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            let color = color.usingColorSpace(.sRGB)!
            func channel(_ x: CGFloat) -> CGFloat { x <= 0.03928 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
            return 0.2126 * channel(color.redComponent) + 0.7152 * channel(color.greenComponent) + 0.0722 * channel(color.blueComponent)
        }
        let values = [luminance(a), luminance(b)].sorted()
        return (values[1] + 0.05) / (values[0] + 0.05)
    }
}
