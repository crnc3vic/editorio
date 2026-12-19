//
//  BracketPairing.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic auto-pairing for brackets and quotes.
//

import Foundation

/// Result of evaluating an `insertText` event for auto-pairing.
enum BracketPairingAction: Equatable {
    /// Replace the current selection with the typed character followed by its
    /// closing pair, then place the caret between them.
    case pair(open: String, close: String)
    /// The typed character is itself a closer that already exists at the
    /// caret position; consume the input and just advance the caret over it.
    case overwriteClose
    /// No change — let the text view insert the character normally.
    case passthrough
}

enum BracketPairing {

    /// Map of open → close pairs. Quotes pair to themselves.
    ///
    /// **2026-05-26 — backtick removed.** Markdown frequently uses
    /// triple-backtick code fences (```), so auto-pairing the first
    /// backtick into `` makes the fence flow awkward — every typed
    /// backtick had to be followed by a delete-forward to remove the
    /// auto-inserted closer before the next backtick could land. User
    /// reported the auto-pair as counterintuitive; we drop it for the
    /// backtick character only. Other quote / bracket pairs are
    /// preserved.
    static let pairs: [(open: String, close: String)] = [
        ("(", ")"),
        ("[", "]"),
        ("{", "}"),
        ("\"", "\""),
        ("'", "'"),
    ]

    /// Decide what to do for a single-character insertion at `selection` in `text`.
    /// Returns `.pair(open:close:)`, `.overwriteClose`, or `.passthrough`.
    static func evaluate(insertion: String, in text: String, selection: NSRange) -> BracketPairingAction {
        guard insertion.count == 1 else { return .passthrough }
        let nsText = text as NSString
        let length = nsText.length
        let safeLocation = max(0, min(selection.location, length))

        // 1. Closer-overwrite: if the next character at the caret equals the
        //    typed closer, just step over it instead of inserting another.
        if let closer = pairs.first(where: { $0.close == insertion }), insertion == closer.close {
            if selection.length == 0,
               safeLocation < length,
               nsText.substring(with: NSRange(location: safeLocation, length: 1)) == insertion {
                return .overwriteClose
            }
        }

        // 2. Auto-pair: typed char is an opener.
        if let pair = pairs.first(where: { $0.open == insertion }) {
            // For quotes (open==close), avoid pairing immediately after a word
            // character (so users can still type contractions like don't).
            if pair.open == pair.close, safeLocation > 0 {
                let prev = nsText.character(at: safeLocation - 1)
                if WordSelector.isWordChar(prev) {
                    return .passthrough
                }
            }
            return .pair(open: pair.open, close: pair.close)
        }

        return .passthrough
    }

    /// Decide whether a Backspace at `selection` (length=0) should also delete
    /// the matching closing bracket immediately after the caret.
    /// Returns the additional NSRange to delete (the closing char) or `nil`.
    static func backspacePair(in text: String, selection: NSRange) -> NSRange? {
        guard selection.length == 0 else { return nil }
        let nsText = text as NSString
        let length = nsText.length
        let loc = selection.location
        guard loc > 0, loc < length else { return nil }

        let prev = nsText.substring(with: NSRange(location: loc - 1, length: 1))
        let next = nsText.substring(with: NSRange(location: loc, length: 1))
        for pair in pairs where pair.open == prev && pair.close == next {
            return NSRange(location: loc, length: 1)
        }
        return nil
    }
}
