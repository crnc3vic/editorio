//
//  ThemeDescriptor.swift
//  Editorio
//
//  Created on 2026-02-09.
//

import Cocoa

/// The target system appearance for a theme.
enum ThemeAppearance: String, Codable {
    case light
    case dark
}

/// Lightweight metadata for a theme, parsed from CSS header comments.
/// Used to populate the theme picker grid without loading the full theme.
struct ThemeDescriptor: Identifiable {
    
    /// Unique identifier derived from filename (e.g., "monokai-dark").
    /// For bundled themes: filename stem.
    /// For user themes: filename stem (must be unique within user dir).
    let id: String
    
    /// Human-readable display name (from `/* Editorio Theme: ... */`).
    let name: String
    
    /// Author name (from `/* Author: ... */`). Defaults to "Unknown".
    let author: String
    
    /// Semantic version string (from `/* Version: ... */`). Defaults to "1.0".
    let version: String
    
    /// Target appearance: `.light` or `.dark` (from `/* Appearance: ... */`).
    let appearance: ThemeAppearance
    
    /// 6 preview colors for the swatch bar, extracted from CSS.
    /// Order: [background, text, heading, link, codeBg, blockquote].
    let previewColors: [NSColor]
    
    /// URL of the CSS source file.
    let cssFileURL: URL
    
    /// Whether this theme is bundled (read-only) or user-installed.
    let isBundled: Bool
    
    /// Filename stem of the paired light/dark variant (from `/* Pair: ... */`).
    /// nil if no pair exists.
    let pairedThemeID: String?
}

// MARK: - Hashable (based on id only, since NSColor isn't Hashable)

extension ThemeDescriptor: Hashable {
    
    static func == (lhs: ThemeDescriptor, rhs: ThemeDescriptor) -> Bool {
        lhs.id == rhs.id
    }
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
