//
//  HeadingSlug.swift
//  Editorio
//
//  `#installation-guide`: the name GitHub gives a heading, for links inside a document.
//

import Foundation

enum HeadingSlug {
    /// Lower case, spaces as hyphens, punctuation left out.
    static func slug(for title: String) -> String {
        var result = ""
        for scalar in title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().unicodeScalars {
            if scalar == " " || scalar == "-" {
                result.append("-")
            } else if scalar == "_" || scalar.properties.isAlphabetic || scalar.properties.numericType != nil
                        || scalar.properties.generalCategory == .nonspacingMark {
                result.unicodeScalars.append(scalar)
            }
        }
        return result
    }

    /// The index of the heading that `anchor` names. A second "Usage" is `usage-1`, as on GitHub.
    static func index(of anchor: String, in titles: [String]) -> Int? {
        let wanted = (anchor.removingPercentEncoding ?? anchor).lowercased()
        guard !wanted.isEmpty else { return nil }
        var seen: [String: Int] = [:]
        for (index, title) in titles.enumerated() {
            let base = slug(for: title)
            let count = seen[base, default: 0]
            seen[base] = count + 1
            if (count == 0 ? base : "\(base)-\(count)") == wanted { return index }
        }
        // Other tools name headings a little differently (`#getting_started`, `#--usage`).
        let loose = slug(for: wanted.replacingOccurrences(of: "_", with: "-")).filter { $0 != "-" }
        return loose.isEmpty ? nil : titles.firstIndex { slug(for: $0).filter { $0 != "-" && $0 != "_" } == loose }
    }
}
