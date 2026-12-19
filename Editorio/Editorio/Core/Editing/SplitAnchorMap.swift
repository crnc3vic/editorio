//
//  SplitAnchorMap.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  Content anchoring for split-view scroll sync: the offset↔offset
//  mapping that makes both panes show *the same text*, not merely the
//  same fraction of their own scrollable range.
//
//  --------------------------------------------------------------------
//  Why fractions were not enough
//  --------------------------------------------------------------------
//  The shipped rule mapped equal top-edge fractions
//  (`SplitScrollSyncController.targetOffset`). That is geometrically
//  aligned and semantically wrong: one source line of `# Heading` is
//  ~40 rendered points, a fenced code block shrinks, an image expands,
//  a table re-flows. So "50 % down the raw markdown" is not "50 % down
//  the rendered output", and the reader's report was exactly that — the
//  two minimap pills sat in the same place while the panes were
//  thousands of lines apart. No refinement of the fraction can fix it,
//  because the distortion is content-dependent, not affine.
//
//  --------------------------------------------------------------------
//  Why headings, and why piecewise-linear
//  --------------------------------------------------------------------
//  Headings are the one landmark that survives the whole pipeline
//  unambiguously: they exist in the raw text as `^#{1,6} `, they are a
//  distinct AST node, and the renderer already brackets each one. So we
//  learn the true mapping *exactly* at every heading and interpolate
//  linearly only *between* consecutive headings — the interval where
//  content is homogeneous prose and proportional genuinely is accurate.
//
//  Residual error therefore collapses from "wherever the fraction
//  happened to land" to "somewhere inside one section". Measured on the
//  5 MB fixture (`/tmp/editorio-try/medium-5mb.md`): 1112 headings over
//  41,492 lines, i.e. one anchor per ~37 lines.
//
//  --------------------------------------------------------------------
//  Why ordinal pairing is safe *here* (and what catches it when it is not)
//  --------------------------------------------------------------------
//  The two anchor lists are produced by two independent walks — a raw
//  text scan for the source side, the renderer's own block walk for the
//  preview side — so nothing structurally *guarantees* that the Nth
//  entry of each describes the same heading. Notably `MarkdownParser`
//  builds its AST from EITHER the Rust pulldown-cmark backend OR the
//  cmark-gfm fallback, and the two disagree on edge cases; a silent
//  ordinal skew would ship a mapping that looks plausible and is wrong,
//  which is strictly worse than the fraction sync it replaced.
//
//  So pairing is *gated*, not trusted (`paired(source:preview:…)`):
//  equal counts, strictly increasing offsets on both sides, and a
//  normalized-title spot-check at five sampled ordinals. Any failure
//  discards the whole table and the caller falls back to proportional
//  sync. A false rejection costs nothing the reader did not already
//  have; a false acceptance is the defect. The check is deliberately
//  strict for that asymmetry.
//
//  Offsets are UTF-16 (`NSString` units) on both sides, which is what
//  every consumer in this codebase speaks: `SymbolOutline.location`,
//  `NSRange`, `NSAttributedString` ranges, and the TextKit 1 / TextKit 2
//  offset conversions in `SplitAnchorScroll`.
//

import Foundation

/// A heading-anchored, parser-independent mapping between raw-markdown
/// character offsets and rendered-preview character offsets.
///
/// Pure value type: no views, no AppKit, safe to build on a background
/// queue and to unit-test without a view hierarchy.
struct SplitAnchorMap: Equatable {

    /// One heading, located in both coordinate spaces.
    struct Anchor: Equatable {
        /// UTF-16 offset of the heading in the raw markdown.
        let sourceOffset: Int
        /// UTF-16 offset of the heading in the rendered attributed string.
        let previewOffset: Int
    }

    /// Paired headings, strictly increasing in both coordinates.
    let anchors: [Anchor]

    /// Total UTF-16 length of each side. Used as the implicit final
    /// anchor so 100 % still coincides exactly — the property the
    /// fraction mapping got right for free and this one must not lose.
    let sourceLength: Int
    let previewLength: Int

    /// A map is usable only when it has at least one interior anchor;
    /// with none, `(0,0) → (length,length)` degenerates to a plain
    /// proportional mapping in character space, which is *worse* than
    /// the existing point-space fraction sync (it ignores every
    /// rendering height difference while also being less well tested).
    /// The caller must treat `nil` / `!isUsable` as "use the fallback".
    var isUsable: Bool {
        !anchors.isEmpty && sourceLength > 0 && previewLength > 0
    }

    // MARK: - Mapping

    /// Rendered-preview offset that shows the same content as
    /// `sourceOffset` in the raw markdown.
    func previewOffset(forSourceOffset sourceOffset: Int) -> Int {
        Self.interpolate(sourceOffset,
                         keys: anchors.map(\.sourceOffset),
                         values: anchors.map(\.previewOffset),
                         keyEnd: sourceLength,
                         valueEnd: previewLength)
    }

    /// Raw-markdown offset that holds the same content as
    /// `previewOffset` in the rendered output. The exact inverse at
    /// every anchor; proportional within an interval, like the forward
    /// direction.
    func sourceOffset(forPreviewOffset previewOffset: Int) -> Int {
        Self.interpolate(previewOffset,
                         keys: anchors.map(\.previewOffset),
                         values: anchors.map(\.sourceOffset),
                         keyEnd: previewLength,
                         valueEnd: sourceLength)
    }

    /// Piecewise-linear interpolation over `(keys[i], values[i])`, with
    /// `(0, 0)` and `(keyEnd, valueEnd)` as implicit endpoints so both
    /// document ends map to each other exactly.
    ///
    /// Monotonic by construction: the knots are strictly increasing on
    /// both axes (enforced by `paired`), and a linear ramp between two
    /// increasing knots cannot decrease.
    private static func interpolate(_ value: Int,
                                    keys: [Int],
                                    values: [Int],
                                    keyEnd: Int,
                                    valueEnd: Int) -> Int {
        guard !keys.isEmpty else {
            return proportional(value, fromRange: keyEnd, toRange: valueEnd)
        }
        let clamped = max(0, min(value, keyEnd))

        // Locate the last knot at or before `clamped` (binary search: this
        // runs once per settled scroll, but the table is ~1100 entries on
        // the 5 MB fixture and scales with document size).
        var low = 0
        var high = keys.count - 1
        var index = -1
        while low <= high {
            let mid = (low + high) / 2
            if keys[mid] <= clamped {
                index = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }

        // Before the first heading: ramp from document start.
        if index < 0 {
            return ramp(clamped,
                        keyLow: 0, keyHigh: keys[0],
                        valueLow: 0, valueHigh: values[0])
        }
        // After the last heading: ramp to document end.
        if index == keys.count - 1 {
            return ramp(clamped,
                        keyLow: keys[index], keyHigh: keyEnd,
                        valueLow: values[index], valueHigh: valueEnd)
        }
        return ramp(clamped,
                    keyLow: keys[index], keyHigh: keys[index + 1],
                    valueLow: values[index], valueHigh: values[index + 1])
    }

    /// Linear ramp between two knots. A degenerate interval (both knots
    /// at the same key) returns the low value rather than dividing by
    /// zero — reachable at the tail when the last heading sits at the
    /// very end of the document.
    private static func ramp(_ value: Int,
                             keyLow: Int, keyHigh: Int,
                             valueLow: Int, valueHigh: Int) -> Int {
        let span = keyHigh - keyLow
        guard span > 0 else { return valueLow }
        let t = Double(value - keyLow) / Double(span)
        let clampedT = max(0, min(1, t))
        return valueLow + Int((Double(valueHigh - valueLow) * clampedT).rounded())
    }

    /// Straight proportional fallback used only when there are no
    /// anchors at all. Kept so the pure math is total.
    private static func proportional(_ value: Int, fromRange: Int, toRange: Int) -> Int {
        guard fromRange > 0 else { return 0 }
        let t = max(0, min(1, Double(value) / Double(fromRange)))
        return Int((Double(toRange) * t).rounded())
    }

    // MARK: - Pairing (the safety valve)

    /// One side's anchors before pairing: an offset plus the title text
    /// used for the cross-check.
    struct Candidate: Equatable {
        let offset: Int
        let title: String
    }

    /// Pair `source` and `preview` candidates by ordinal, or return
    /// `nil` when the two lists cannot be trusted to describe the same
    /// headings in the same order.
    ///
    /// Rejection reasons, all of which mean "fall back to proportional":
    ///  * either side is empty (nothing to anchor on — plain text, code
    ///    file, or a document with no headings);
    ///  * the counts differ (a parser disagreement, an unclosed fence
    ///    the scanner and the AST read differently, or an HTML-only
    ///    heading);
    ///  * offsets are not strictly increasing on either side (would
    ///    break monotonicity, which is the one invariant the reader
    ///    feels directly);
    ///  * a sampled title pair does not correspond after normalization.
    static func paired(source: [Candidate],
                       preview: [Candidate],
                       sourceLength: Int,
                       previewLength: Int) -> SplitAnchorMap? {
        guard !source.isEmpty, source.count == preview.count,
              sourceLength > 0, previewLength > 0,
              isStrictlyIncreasing(source), isStrictlyIncreasing(preview),
              titlesCorrespond(source, preview) else { return nil }

        let anchors = zip(source, preview).map {
            Anchor(sourceOffset: $0.offset, previewOffset: $1.offset)
        }
        // A trailing anchor at or beyond the document end would make the
        // final interval degenerate; drop such entries rather than let
        // them shadow the endpoint.
        let inBounds = anchors.filter {
            $0.sourceOffset < sourceLength && $0.previewOffset < previewLength
        }
        guard !inBounds.isEmpty else { return nil }
        return SplitAnchorMap(anchors: inBounds,
                              sourceLength: sourceLength,
                              previewLength: previewLength)
    }

    private static func isStrictlyIncreasing(_ candidates: [Candidate]) -> Bool {
        guard candidates.first.map({ $0.offset >= 0 }) == true else { return false }
        for i in 1..<max(1, candidates.count) where candidates[i].offset <= candidates[i - 1].offset {
            return false
        }
        return true
    }

    /// Spot-check five sampled ordinals rather than all N.
    ///
    /// A systematic ordinal skew — the failure mode that matters, because
    /// it is the one that silently misaligns the whole document — shifts
    /// *every* pair, so it is caught by any sample. Checking all N would
    /// instead make the valve hypersensitive to a single odd heading
    /// (one containing only an image, say) and reject perfectly good
    /// tables, costing the reader the fix for no safety gain.
    private static func titlesCorrespond(_ source: [Candidate],
                                         _ preview: [Candidate]) -> Bool {
        let count = source.count
        let sampleIndices = Set([0, count / 4, count / 2, (count * 3) / 4, count - 1]
            .map { max(0, min(count - 1, $0)) })
        for i in sampleIndices where !titlesMatch(source[i].title, preview[i].title) {
            return false
        }
        return true
    }

    /// Compare one title pair.
    ///
    /// The two forms are genuinely different text: the source title is
    /// raw markdown (`**Bold** intro`, `` `code` name ``), while the
    /// rendered title has inline markup consumed and smart punctuation
    /// applied (`ENABLE_SMART_PUNCTUATION` is on, so `"` becomes `“` and
    /// `--` becomes an en dash). Normalizing to lowercase alphanumerics
    /// removes exactly those differences.
    ///
    /// Prefix containment covers the residual cases where the rendered
    /// form legitimately loses a tail (a footnote marker, a trailing
    /// link whose text the renderer emits separately). The ≥ 4-character
    /// floor keeps it from degenerating into "any two short titles
    /// match", which would defeat the valve on documents full of `## I`
    /// / `## II` chapter markers — precisely the 5 MB fixture's shape.
    private static func titlesMatch(_ sourceTitle: String, _ previewTitle: String) -> Bool {
        let a = normalized(sourceTitle)
        let b = normalized(previewTitle)
        if a == b { return true }
        guard min(a.count, b.count) >= 4 else { return false }
        return a.hasPrefix(b) || b.hasPrefix(a)
    }

    /// Lowercased, alphanumerics only. Deliberately drops whitespace too,
    /// so a rendered form that collapsed a soft break inside a heading
    /// still matches.
    static func normalized(_ title: String) -> String {
        var out = String.UnicodeScalarView()
        for scalar in title.lowercased().unicodeScalars
        where CharacterSet.alphanumerics.contains(scalar) {
            out.append(scalar)
        }
        return String(out)
    }
}
