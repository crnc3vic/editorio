//
//  MinimapLineRuns.swift
//  Editorio
//
//  Word-pill extraction for `MinimapView`, moved out of that over-budget file
//  (size ratchet, CONTRIBUTING.md, "File size limits"). Pure data extraction; runs on any thread.
//

import Cocoa

/// Represents a single renderable "word block" in the minimap.
/// Extracted from the attributed string during content processing.
struct MinimapLineRun {
    let x: CGFloat        // Horizontal offset in minimap pixels
    let width: CGFloat    // Width in minimap pixels
    let lineIndex: Int    // Which line this belongs to (for Y calculation)
    let color: NSColor    // Foreground color from attributed string
}

enum MinimapLineRuns {
    /// Walks the attributed string line-by-line, extracting word runs with positions and colors.
    /// Pure data extraction — no drawing. Can run on any thread.
    /// - Parameters:
    ///   - attributedString: Source attributed string with .foregroundColor attributes
    ///   - documentWidth: Document width (unused currently but reserved for future proportional scaling)
    /// - Returns: Array of MinimapLineRun representing word blocks
    static func extract(from attributedString: NSAttributedString, documentWidth: CGFloat,
                        charWidth: CGFloat, fallbackColor: NSColor) -> [MinimapLineRun] {
        guard attributedString.length > 0 else { return [] }

        let string = attributedString.string
        let nsString = string as NSString

        var runs: [MinimapLineRun] = []
        var lineIndex = 0

        // Split via LineBreakScanner so `\r`, `\r\n`, `\n` all count as
        // one break each — matches the canonical line-counting rule used
        // by the gutter and document. Forbidden API rule: no
        // `String.components(separatedBy: "\n")` outside LineBreakScanner.
        let lineRanges = LineBreakScanner.logicalLineRanges(in: nsString)

        for lineRange in lineRanges {
            let line = nsString.substring(with: lineRange)
            let lineLength = line.count
            let absoluteOffset = lineRange.location

            if lineLength > 0 {
                var charPos = 0
                let chars = Array(line)

                while charPos < lineLength {
                    // Skip whitespace (preserves indentation as gaps)
                    while charPos < lineLength && chars[charPos].isWhitespace {
                        charPos += 1
                    }

                    guard charPos < lineLength else { break }

                    // Start of a word run
                    let wordStart = charPos

                    // Consume non-whitespace characters
                    while charPos < lineLength && !chars[charPos].isWhitespace {
                        charPos += 1
                    }

                    let wordLength = charPos - wordStart

                    // Get foreground color from attributed string at this position
                    let attrIndex = min(absoluteOffset + wordStart, attributedString.length - 1)
                    let color: NSColor
                    if attrIndex >= 0 && attrIndex < attributedString.length {
                        color = attributedString.attribute(
                            .foregroundColor, at: attrIndex, effectiveRange: nil
                        ) as? NSColor ?? fallbackColor
                    } else {
                        color = fallbackColor
                    }

                    runs.append(MinimapLineRun(
                        x: CGFloat(wordStart) * charWidth,
                        width: CGFloat(wordLength) * charWidth,
                        lineIndex: lineIndex,
                        color: color
                    ))
                }
            }

            lineIndex += 1
        }

        return runs
    }
}
