//
//  AttributedRuns.swift
//  Editorio
//
//  Attribute overrides in linear time.
//

import AppKit

enum AttributedRuns {
    /// `text` with `attributes` set on every run, built by appending each run.
    ///
    /// `NSMutableAttributedString.addAttribute` over a range whose runs then
    /// become equal merges them one by one, each merge moving the rest of the
    /// run array: quadratic (measured: 60 000 runs 0.5 s, 120 000 runs 2.2 s).
    /// Appending merges at the end only, so this stays linear.
    static func overlay(_ attributes: [NSAttributedString.Key: Any],
                        on text: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString()
        let string = text.string as NSString
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { runAttributes, range, _ in
            let merged = runAttributes.merging(attributes) { _, override in override }
            result.append(NSAttributedString(string: string.substring(with: range), attributes: merged))
        }
        return result
    }
}
