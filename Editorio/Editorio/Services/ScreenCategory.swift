//
//  ScreenCategory.swift
//  Editorio
//
//  Classifies screens by horizontal size so the editor can
//  remember a different zoom level on each user device.
//

import Cocoa

/// Categorises a screen by its main display width. Keys persisted in
/// `settings.json` (raw values).
enum ScreenCategory: String, Codable, CaseIterable {
    case compact      // ≤ 1366 px (e.g. 13" MacBook Air)
    case standard     // 1367 … 1599 px (15" MacBook Pro)
    case wide         // 1600 … 1919 px (16" MacBook Pro)
    case ultrawide    // ≥ 1920 px

    /// Returns the category for the given pixel width.
    static func category(for width: CGFloat) -> ScreenCategory {
        let intWidth = Int(width.rounded())
        switch intWidth {
        case ..<1367:                  return .compact
        case 1367...1599:              return .standard
        case 1600...1919:              return .wide
        default:                       return .ultrawide
        }
    }

    /// Returns the category for the given screen, or for the main screen if nil.
    static func category(for screen: NSScreen?) -> ScreenCategory {
        let target = screen ?? NSScreen.main
        let width = target?.frame.width ?? 1440 // sensible standard fallback
        return category(for: width)
    }

    /// Returns the category for the screen the given window currently occupies.
    static func category(forWindow window: NSWindow?) -> ScreenCategory {
        return category(for: window?.screen)
    }
}
