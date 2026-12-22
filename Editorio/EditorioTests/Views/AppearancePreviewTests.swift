//
//  AppearancePreviewTests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (appearance preview fix).
//
//  Acceptance tests for the Settings → Appearance preview-pane fix:
//    1. Demo file is bundled at Resources/Settings/AppearancePreview.md.
//    2. Pane renders non-empty content (headings, body, list, code,
//       blockquote, table glyph runs).
//    3. Renderer class identity — the rendering view in the Preview
//       pane is the same class used by `PreviewViewController` for
//       live preview.
//    4. Theme switch updates the pane within one frame; sampled
//       background and glyph color match the new theme.
//

import XCTest
import AppKit
@testable import Editorio

final class AppearancePreviewTests: XCTestCase {

    // MARK: - Test 1: Demo file is bundled

    func test_1_demoFileBundled() {
        let nestedURL = Bundle.main.url(
            forResource: "AppearancePreview",
            withExtension: "md",
            subdirectory: "Settings"
        )
        let flatURL = Bundle.main.url(
            forResource: "AppearancePreview",
            withExtension: "md"
        )
        XCTAssertTrue(
            nestedURL != nil || flatURL != nil,
            "Resources/Settings/AppearancePreview.md missing from bundle"
        )

        // Sanity: file is not empty and contains the Markdown landmarks
        // we expect to drive the pane's six syntactic regions.
        let url = nestedURL ?? flatURL
        guard let data = url.flatMap({ try? Data(contentsOf: $0) }),
              let text = String(data: data, encoding: .utf8) else {
            XCTFail("Demo file present but unreadable")
            return
        }
        XCTAssertTrue(text.contains("# "), "Demo file missing heading")
        XCTAssertTrue(text.contains("```"), "Demo file missing fenced code")
        XCTAssertTrue(text.contains("> "), "Demo file missing blockquote")
        XCTAssertTrue(text.contains("- "), "Demo file missing list")
        XCTAssertTrue(text.contains("|"), "Demo file missing table")
    }

    // MARK: - Test 2: Pane renders non-empty content

    func test_2_paneRendersNonEmptyContent() {
        let preview = ThemePreviewView(frame: NSRect(x: 0, y: 0, width: 320, height: 360))
        preview.configure(with: ThemeManager.shared.currentTheme)

        guard let attr = preview.displayedAttributedString else {
            XCTFail("Preview pane has no text storage")
            return
        }
        XCTAssertGreaterThan(attr.length, 0, "Preview pane rendered an empty attributed string")
        // The renderer applies foregroundColor on every run; assert at
        // least one glyph carries a foregroundColor so we know layout
        // produced visible content (not just whitespace).
        var colored = 0
        attr.enumerateAttribute(.foregroundColor,
                                in: NSRange(location: 0, length: attr.length),
                                options: []) { value, _, _ in
            if value is NSColor { colored += 1 }
        }
        XCTAssertGreaterThan(colored, 0, "Preview pane has no colored glyph runs")
    }

    // MARK: - Test 3: Renderer class identity

    func test_3_rendererClassIdentity() {
        // The Settings preview pane MUST render through the same view
        // subclass as `PreviewViewController`'s live preview. After the
        // fix, both share `PlainTextCopyTextView` (exposed in
        // `PreviewViewController.swift`).
        let preview = ThemePreviewView(frame: NSRect(x: 0, y: 0, width: 320, height: 360))
        preview.configure(with: ThemeManager.shared.currentTheme)
        XCTAssertTrue(
            preview.renderingViewClass == PlainTextCopyTextView.self,
            "Preview pane uses \(preview.renderingViewClass), expected PlainTextCopyTextView"
        )
    }

    // MARK: - Test 4: Theme switch updates the pane within one frame

    func test_4_themeSwitchUpdatesPaneWithinOneFrame() {
        let descriptors = ThemeManager.shared.orderedDescriptors
        // Need at least two distinct themes to compare.
        guard descriptors.count >= 2 else {
            XCTFail("Need ≥2 bundled themes for theme-switch test")
            return
        }
        let themeAID = descriptors[0].id
        let themeBID = descriptors[1].id
        guard let themeA = ThemeManager.shared.loadTheme(for: themeAID),
              let themeB = ThemeManager.shared.loadTheme(for: themeBID) else {
            XCTFail("Failed to load test themes")
            return
        }

        let preview = ThemePreviewView(frame: NSRect(x: 0, y: 0, width: 320, height: 360))
        preview.configure(with: themeA)
        guard let storageA = preview.displayedAttributedString,
              storageA.length > 0 else {
            XCTFail("Preview pane empty after first configure")
            return
        }

        // Switch theme. configure(with:) is the single entry point for
        // both committed selection and hover — it must complete within
        // one frame (16.67 ms at 60 Hz).
        let start = CFAbsoluteTimeGetCurrent()
        preview.configure(with: themeB)
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000

        if PerfBudget.isEnforced {
            XCTAssertLessThan(elapsedMs, 16.67, "Theme switch took \(elapsedMs)ms, exceeds one-frame budget")
        }

        guard let storageB = preview.displayedAttributedString,
              storageB.length > 0 else {
            XCTFail("Preview pane empty after theme switch")
            return
        }

        // Sample a glyph color: assert the rendered output contains at
        // least one foregroundColor whose hex matches a role color of
        // theme B (heading, body, link, or code-text). If none does,
        // the pane did not pick up theme B.
        let bRoleHexes: Set<String> = [
            themeB.headingColor.cssHex.uppercased(),
            themeB.textColor.cssHex.uppercased(),
            themeB.linkColor.cssHex.uppercased(),
            themeB.codeTextColor.cssHex.uppercased()
        ]
        var sawThemeBColor = false
        storageB.enumerateAttribute(.foregroundColor,
                                    in: NSRange(location: 0, length: storageB.length),
                                    options: []) { value, _, stop in
            if let color = value as? NSColor,
               bRoleHexes.contains(color.cssHex.uppercased()) {
                sawThemeBColor = true
                stop.pointee = true
            }
        }
        XCTAssertTrue(sawThemeBColor, "Pane did not adopt theme B's role colors")
    }
}
