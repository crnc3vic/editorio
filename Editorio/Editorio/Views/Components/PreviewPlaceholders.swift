//
//  PreviewPlaceholders.swift
//  Editorio
//
//  Extracted from `ContentContainerViewController` on 2026-08-24 (UX-05 §6
//  ratchet). The "preview paused" attributed string was duplicated verbatim in
//  two places — `applyDocument` and `performViewSwitch` — so a copy-edit to the
//  copy the author happened to be looking at would silently disagree with the
//  other. One definition, two call sites.
//

import Cocoa

/// Attributed strings shown in the preview pane when a real render is not
/// available. These are user-facing copy, so they live together and are
/// referenced rather than re-typed.
enum PreviewPlaceholders {

    /// Shown when the document is past `previewParseCeiling` (250 MB), where
    /// parsing would risk an OOM. Names the threshold and the way out, because
    /// an empty pane with no explanation reads as a failure.
    static func beyondParseCeiling() -> NSAttributedString {
        return NSAttributedString(
            string: "Preview paused for files above 250 MB.\nUse Source mode (⌘⇧S) to view content.",
            attributes: [
                .font: NSFont.systemFont(ofSize: 14),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]
        )
    }
}
