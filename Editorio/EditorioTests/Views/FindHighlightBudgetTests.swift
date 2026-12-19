//
//  FindHighlightBudgetTests.swift
//  EditorioTests
//
//  D-043 — bounded find highlighting.
//
//  --------------------------------------------------------------------
//  The invariant these tests exist to defend
//  --------------------------------------------------------------------
//  Capping the number of painted highlights is a rendering optimisation.
//  It must never become a search optimisation. `25bb9c6` (UX-01) fixed
//  find on the memory-mapped tier from reporting "1 of 6" on a file with
//  64 matches — a confidently wrong count — and the perf report verified
//  the corrected behaviour against ground truth (`carol` → 48,384
//  matches, identical to `grep -o -i Carol`).
//
//  So the contract is: `FindHighlightBudget` selects a SUBSET to paint
//  and reports nothing about how many matches exist. Every test here
//  either checks the subset is bounded, or checks the full match count is
//  untouched by the bounding.
//

import XCTest
@testable import Editorio

final class FindHighlightBudgetTests: XCTestCase {

    /// Evenly spaced matches, `stride` apart, starting at 0.
    private func matches(count: Int, stride: Int, length: Int = 5) -> [NSRange] {
        (0..<count).map { NSRange(location: $0 * stride, length: length) }
    }

    // MARK: - Bounding

    /// The measured pathology: 300,637 matches at 15 MB became 300,637
    /// rendering-attribute runs for a viewport showing ~50 lines, and the next
    /// keystroke spent 29.5 s collapsing that run array.
    func test_pathologicalMatchCount_isCappedForPainting() {
        let all = matches(count: 300_637, stride: 50)
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 7_000_000, length: 2_000),
            currentMatch: nil
        )
        XCTAssertLessThanOrEqual(painted.count, FindHighlightBudget.maxPaintedRanges,
                                 "Painting must be bounded regardless of match count")
        XCTAssertFalse(painted.isEmpty,
                       "Bounded must not mean empty — matches near the viewport are still painted")
    }

    /// The band is what makes painting proportional to the viewport rather than
    /// to the document. A match 40 MB away from the caret must not be painted.
    func test_matchesFarFromViewport_areNotPainted() {
        let near = NSRange(location: 1_000_050, length: 5)
        let far = NSRange(location: 40_000_000, length: 5)
        let painted = FindHighlightBudget.paintableRanges(
            from: [near, far],
            anchor: NSRange(location: 1_000_000, length: 2_000),
            currentMatch: nil
        )
        XCTAssertTrue(painted.contains { NSEqualRanges($0, near) },
                      "A match inside the viewport band must be painted")
        XCTAssertFalse(painted.contains { NSEqualRanges($0, far) },
                       "A match 40 MB away has no glyphs on screen — painting it is pure waste")
    }

    /// Overscan exists so ordinary scrolling stays highlighted without a scroll
    /// hook: matches just off-screen must already be painted.
    func test_matchesJustOffScreen_arePaintedViaOverscan() {
        let anchor = NSRange(location: 1_000_000, length: 2_000)
        let justAbove = NSRange(location: 1_000_000 - 5_000, length: 5)
        let justBelow = NSRange(location: 1_002_000 + 5_000, length: 5)
        let painted = FindHighlightBudget.paintableRanges(
            from: [justAbove, justBelow].sorted { $0.location < $1.location },
            anchor: anchor,
            currentMatch: nil
        )
        XCTAssertEqual(painted.count, 2,
                       "Matches within the overscan band must be painted so scrolling stays lit")
    }

    // MARK: - The current match is never lost

    /// Bounding must not be able to hide the match the user is standing on —
    /// that would read as "find jumped somewhere and highlighted nothing".
    func test_currentMatch_isAlwaysPainted_evenWhenOutsideTheBand() {
        let current = NSRange(location: 55_000_000, length: 5)
        let all = (matches(count: 100, stride: 50) + [current]).sorted { $0.location < $1.location }
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 0, length: 2_000),
            currentMatch: current
        )
        XCTAssertTrue(painted.contains { NSEqualRanges($0, current) },
                      "The selected match must always be painted, band or no band")
    }

    /// …and must not be painted twice when it is already inside the band, or
    /// the clear-set bookkeeping would double-count.
    func test_currentMatch_isNotDuplicated_whenAlreadyInsideTheBand() {
        let all = matches(count: 10, stride: 100)
        let current = all[3]
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 0, length: 2_000),
            currentMatch: current
        )
        let occurrences = painted.filter { NSEqualRanges($0, current) }.count
        XCTAssertEqual(occurrences, 1, "The current match must appear exactly once in the painted set")
    }

    /// A zero-length anchor is the normal state before TextKit 2's first layout
    /// pass and permanent in headless tests. It must centre the band, not
    /// collapse to painting nothing.
    func test_zeroLengthAnchor_stillPaintsNearbyMatches() {
        let all = matches(count: 50, stride: 100)          // 0…4,900
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 2_000, length: 0),
            currentMatch: nil
        )
        XCTAssertEqual(painted.count, all.count,
                       "With no layout yet, a point anchor must still paint the matches around it")
    }

    func test_emptyMatchArray_paintsNothing() {
        XCTAssertTrue(FindHighlightBudget.paintableRanges(from: [],
                                                          anchor: NSRange(location: 0, length: 100),
                                                          currentMatch: nil).isEmpty)
    }

    /// Painted ranges must stay ascending: the adapters iterate them to add and
    /// later remove attributes, and out-of-order ranges make that harder to
    /// reason about for no benefit.
    func test_paintedRanges_areAscending() {
        let all = matches(count: 2_000, stride: 60)
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 30_000, length: 2_000),
            currentMatch: all[0]
        )
        // The current match is appended last by contract; the band itself must
        // be ordered.
        let band = painted.filter { !NSEqualRanges($0, all[0]) }
        XCTAssertEqual(band, band.sorted { $0.location < $1.location },
                       "The painted band must be in ascending document order")
    }
}

// MARK: - Count correctness under bounded painting

/// Guards `25bb9c6`: the match COUNT is ground truth and must be unaffected by
/// anything the painter does. These drive `FindMatcher` (which produces the
/// count) and `FindHighlightBudget` (which reduces the painting) together, so a
/// future change that "optimises" by truncating the match array fails here.
final class FindCountCorrectnessTests: XCTestCase {

    /// Scaled-down analogue of the report's canonical check: `carol` → 48,384
    /// matches on the 58 MB fixture, equal to `grep -o -i Carol`. The exact
    /// count is asserted against a known construction, and separately shown to
    /// survive painting.
    func test_matchCount_isExact_andUnaffectedByHighlightBudget() {
        let occurrences = 48_384
        // Interleave a decoy that shares a prefix, so a sloppy matcher that
        // stopped early or double-counted would show up.
        let unit = "Carol went to the shop. caroline stayed home.\n"
        let haystack = String(repeating: unit, count: occurrences) as NSString

        guard let all = FindMatcher.matches(for: "carol", in: haystack,
                                            caseSensitive: false,
                                            wholeWord: false,
                                            regex: false) else {
            return XCTFail("Literal search must not return nil")
        }
        // Two per unit: "Carol" and the "carol" inside "caroline".
        XCTAssertEqual(all.count, occurrences * 2,
                       "Case-insensitive find must locate every occurrence, including substrings")

        // Whole-word narrows it to the standalone name — still exact.
        guard let words = FindMatcher.matches(for: "carol", in: haystack,
                                              caseSensitive: false,
                                              wholeWord: true,
                                              regex: false) else {
            return XCTFail("Whole-word search must not return nil")
        }
        XCTAssertEqual(words.count, occurrences,
                       "Whole-word find must count exactly the standalone occurrences")

        // The painter sees the full array and paints a fraction of it. The array
        // itself must be untouched — this is the invariant.
        let countBefore = all.count
        let painted = FindHighlightBudget.paintableRanges(
            from: all,
            anchor: NSRange(location: 0, length: 2_000),
            currentMatch: all.first
        )
        XCTAssertEqual(all.count, countBefore,
                       "The highlight budget must not mutate the match array")
        XCTAssertLessThan(painted.count, all.count,
                          "Precondition: this fixture must actually exercise capping")
        XCTAssertLessThanOrEqual(painted.count, FindHighlightBudget.maxPaintedRanges + 1,
                                 "Painted set must respect the cap (+1 for the forced current match)")
    }

    /// Case sensitivity must still discriminate — a "just lowercase everything"
    /// shortcut in the NSString entry point would pass the test above and fail
    /// this one.
    func test_caseSensitiveCount_differsFromInsensitive() {
        let haystack = "Carol carol CAROL carol" as NSString
        let sensitive = FindMatcher.matches(for: "carol", in: haystack,
                                            caseSensitive: true, wholeWord: false, regex: false)
        let insensitive = FindMatcher.matches(for: "carol", in: haystack,
                                              caseSensitive: false, wholeWord: false, regex: false)
        XCTAssertEqual(sensitive?.count, 2)
        XCTAssertEqual(insensitive?.count, 4)
    }

    /// The NSString entry point added for the async path must agree with the
    /// String one on every option combination — they are one implementation and
    /// this proves the overload did not fork behaviour.
    func test_nsStringAndStringEntryPoints_agree() {
        let text = "Carol caroline CAROL car\ncarol\n"
        for caseSensitive in [true, false] {
            for wholeWord in [true, false] {
                let viaString = FindMatcher.matches(for: "carol", in: text,
                                                    caseSensitive: caseSensitive,
                                                    wholeWord: wholeWord, regex: false)
                let viaNSString = FindMatcher.matches(for: "carol", in: text as NSString,
                                                      caseSensitive: caseSensitive,
                                                      wholeWord: wholeWord, regex: false)
                XCTAssertEqual(viaString, viaNSString,
                               "Entry points must agree (caseSensitive: \(caseSensitive), wholeWord: \(wholeWord))")
            }
        }
    }

    /// Regex mode goes through a different branch (and a deliberate bridge);
    /// `nil` for an uncompilable pattern must survive on the NSString path too,
    /// since that distinction is what lets a half-typed regex be reported
    /// differently from "no matches".
    func test_regexInvalidPattern_returnsNil_onNSStringPath() {
        XCTAssertNil(FindMatcher.matches(for: "carol(", in: "carol" as NSString,
                                         caseSensitive: false, wholeWord: false, regex: true),
                     "An uncompilable pattern must return nil, not []")
        XCTAssertEqual(FindMatcher.matches(for: "car.l", in: "carol carel" as NSString,
                                           caseSensitive: false, wholeWord: false, regex: true)?.count,
                       2)
    }
}
