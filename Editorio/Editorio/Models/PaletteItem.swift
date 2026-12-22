//
//  PaletteItem.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Generic item type for fuzzy palettes (command palette + quick open).
//

import Foundation

/// One row in a fuzzy-search palette.
struct PaletteItem: Equatable {
    let id: String
    let title: String
    let subtitle: String?
    /// Optional action invoked when the user selects this row.
    /// The part of the title that is what the person searched for.
    var highlight: NSRange?
    let action: (() -> Void)?

    /// Custom equality that ignores `action` (closures are not Equatable).
    static func == (lhs: PaletteItem, rhs: PaletteItem) -> Bool {
        return lhs.id == rhs.id && lhs.title == rhs.title && lhs.subtitle == rhs.subtitle
    }
}
