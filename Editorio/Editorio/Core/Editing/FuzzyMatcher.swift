//
//  FuzzyMatcher.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Lightweight fuzzy subsequence matcher for command palette / quick open.
//

import Foundation

struct FuzzyMatch: Comparable {
    let score: Int
    /// Indices (UTF-16) in the candidate that matched, in order.
    let matchedIndices: [Int]

    static func < (lhs: FuzzyMatch, rhs: FuzzyMatch) -> Bool {
        return lhs.score < rhs.score
    }
}

enum FuzzyMatcher {

    /// Returns a `FuzzyMatch` for `query` against `candidate`, or `nil` if
    /// the query is not a subsequence of the candidate (case-insensitive).
    ///
    /// Scoring favours:
    /// - Continuous runs (consecutive matched characters)
    /// - Word-boundary starts (after `_`, `-`, `.`, `/`, ` `, or transition
    ///   from lowercase to uppercase)
    /// - Earlier occurrences in the string
    static func score(query: String, candidate: String) -> FuzzyMatch? {
        let q = Array(query.lowercased())
        let c = Array(candidate.lowercased())
        guard !q.isEmpty else {
            return FuzzyMatch(score: 0, matchedIndices: [])
        }
        guard q.count <= c.count else { return nil }

        var qi = 0
        var indices: [Int] = []
        var score = 0
        var prev: Int = -2  // last matched index; -2 to avoid run bonus on first
        var totalRun = 0

        for (ci, char) in c.enumerated() {
            if qi < q.count && char == q[qi] {
                indices.append(ci)
                // Run bonus.
                if ci == prev + 1 {
                    totalRun += 1
                    score += 5 + totalRun
                } else {
                    totalRun = 0
                    score += 1
                }
                // Word-boundary bonus.
                if ci == 0 {
                    score += 8
                } else {
                    let pc = c[ci - 1]
                    if pc == "_" || pc == "-" || pc == "." || pc == "/" || pc == " " {
                        score += 8
                    } else if isUppercase(candidate, ci) && !isUppercase(candidate, ci - 1) {
                        // CamelCase boundary
                        score += 6
                    }
                }
                prev = ci
                qi += 1
            }
        }

        guard qi == q.count else { return nil }
        // Penalty for length difference (prefer shorter candidates).
        score -= max(0, c.count - q.count) / 8
        return FuzzyMatch(score: score, matchedIndices: indices)
    }

    /// Filter and sort candidates by their score against `query`.
    /// Empty `query` returns the original list with score 0.
    static func search<T>(_ query: String, in candidates: [T], key: (T) -> String) -> [(item: T, match: FuzzyMatch)] {
        if query.isEmpty {
            return candidates.map { ($0, FuzzyMatch(score: 0, matchedIndices: [])) }
        }
        var hits: [(T, FuzzyMatch)] = []
        for c in candidates {
            if let m = score(query: query, candidate: key(c)) {
                hits.append((c, m))
            }
        }
        hits.sort { $0.1.score > $1.1.score }
        return hits
    }

    private static func isUppercase(_ s: String, _ utf16Index: Int) -> Bool {
        let ns = s as NSString
        guard utf16Index < ns.length else { return false }
        let ch = ns.character(at: utf16Index)
        return ch >= 0x41 && ch <= 0x5A
    }
}
