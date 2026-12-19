//
//  LineSelector.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic line selection for `Cmd+L`.
//

import Foundation

/// Computes "select line" behaviour identical to Sublime Text:
/// - Empty selection → select the entire line containing the caret (incl.
///   trailing newline if present).
/// - Non-empty selection → expand to cover all lines containing the selection.
/// - Re-invocation when the selection is already aligned to whole lines
///   extends the selection by one additional line below.
enum LineSelector {

    /// Returns the new selection after a "select line" command.
    static func selectLine(in text: String, selection: NSRange) -> NSRange {
        let nsText = text as NSString
        let length = nsText.length
        guard length > 0 else { return NSRange(location: 0, length: 0) }

        let safeLocation = max(0, min(selection.location, length))
        let safeLength = max(0, min(selection.length, length - safeLocation))
        let safeSelection = NSRange(location: safeLocation, length: safeLength)

        let lineRange = nsText.lineRange(for: safeSelection)

        // Detect "already covers whole-line range" → extend by one more line.
        if safeSelection == lineRange, lineRange.upperBound < length {
            let nextStart = lineRange.upperBound
            let nextLineRange = nsText.lineRange(for: NSRange(location: nextStart, length: 0))
            return NSRange(
                location: lineRange.location,
                length: nextLineRange.upperBound - lineRange.location
            )
        }
        return lineRange
    }
}
