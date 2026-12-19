//
//  AttributeStore.swift
//  Editorio
//
//  Part of the piece-tree storage layer.
//
//  A range-tree of `[NSAttributedString.Key: Any]` attribute
//  dictionaries, keyed by document UTF-16 ranges. Decoupled from the
//  text content so a mutation in one does not force the other to
//  reallocate.
//
//  Per the editor's architectural rule, syntax highlighting **does not write
//  attributes to the storage** — colors are resolved at render time
//  by the content-storage delegate. The attribute store therefore
//  carries only:
//   - default font / paragraph style applied on full-document set;
//   - search-result highlights (transient, narrow ranges);
//   - any AppKit-system-driven attributes (rare).
//
//  The current version ships a sorted-array variant — the same tradeoff as the
//  piece tree's piece array. For the typical workload (a handful of
//  attribute spans, plus a few transient search highlights) this is
//  sub-microsecond. Tree upgrade is local to this file.
//

import Foundation
import AppKit

/// Stores attribute spans over a [0, length) UTF-16 range space and
/// answers AppKit's `attributes(at:effectiveRange:)` queries.
///
/// Internal model: a sorted, **non-overlapping**, **gap-tolerant**
/// list of spans. A span is `(range, attributes)` where `range` is
/// non-empty. Gaps between spans implicitly carry the empty
/// attribute dictionary.
///
/// All ranges and offsets are UTF-16 (NSString units).
final class AttributeStore {

    /// One attribute span.
    private struct Span {
        var range: NSRange
        var attributes: [NSAttributedString.Key: Any]
    }

    /// Document length in UTF-16 code units. AppKit's contract
    /// requires the attribute store to know the document's length
    /// so it can return the unattributed tail's effective range.
    private(set) var length: Int

    /// Sorted by `range.location`, non-overlapping.
    private var spans: [Span]

    init(length: Int = 0) {
        self.length = length
        self.spans = []
    }

    // MARK: - Length

    /// Update the document length (used by `PieceTreeTextStorage`
    /// after a content edit; the attribute store's
    /// `replaceAttributes(in:newLength:)` does the splice).
    func setLength(_ newLength: Int) {
        precondition(newLength >= 0)
        length = newLength
        // Trim spans whose ranges now extend past EOF.
        for i in 0..<spans.count {
            let r = spans[i].range
            if r.location >= newLength {
                spans[i].range = NSRange(location: newLength, length: 0)
            } else if r.location + r.length > newLength {
                spans[i].range = NSRange(location: r.location, length: newLength - r.location)
            }
        }
        spans.removeAll { $0.range.length == 0 }
    }

    // MARK: - Reads

    /// Attributes at `location`, with the maximum effective range
    /// over which the same attributes hold. Mirrors AppKit's
    /// `NSAttributedString.attributes(at:effectiveRange:)` semantics.
    /// O(log S) on span count.
    func attributes(
        at location: Int,
        effectiveRange: NSRangePointer?
    ) -> [NSAttributedString.Key: Any] {
        precondition(location >= 0 && location < max(length, 1),
                     "AttributeStore.attributes(at:): location \(location) outside [0, \(length))")
        let i = upperBound(location: location)
        // upperBound returns first span with range.location > location.
        // Candidate span containing `location` is `i - 1` (if exists and contains).
        if i > 0 {
            let s = spans[i - 1]
            if s.range.location + s.range.length > location {
                effectiveRange?.pointee = s.range
                return s.attributes
            }
        }
        // Gap — empty attributes; effective range = gap itself.
        let gapStart = (i > 0) ? (spans[i - 1].range.location + spans[i - 1].range.length) : 0
        let gapEnd = (i < spans.count) ? spans[i].range.location : length
        effectiveRange?.pointee = NSRange(location: gapStart, length: max(0, gapEnd - gapStart))
        return [:]
    }

    /// Set attributes for a range (replacing any prior attributes
    /// in that range). O(log S + k) where k = spans touched — D1: the old
    /// whole-array rebuild + coalesce made every call O(S), and a keystroke
    /// in a 2,000-line list issued hundreds of them over 4,000 spans (19 s).
    func setAttributes(
        _ attrs: [NSAttributedString.Key: Any]?,
        range: NSRange
    ) {
        let r = clamp(range)
        if r.length == 0 { return }
        let rEnd = r.location + r.length
        let slice = affected(r)
        var replacement: [Span] = []
        if let first = slice.first, spans[first].range.location < r.location {
            replacement.append(Span(range: NSRange(location: spans[first].range.location,
                                                   length: r.location - spans[first].range.location),
                                    attributes: spans[first].attributes))
        }
        if let attrs = attrs, !attrs.isEmpty { replacement.append(Span(range: r, attributes: attrs)) }
        if let last = slice.last, NSMaxRange(spans[last].range) > rEnd {
            replacement.append(Span(range: NSRange(location: rEnd, length: NSMaxRange(spans[last].range) - rEnd),
                                    attributes: spans[last].attributes))
        }
        replace(slice, with: replacement)
    }

    /// Add (merge into) attributes for a range. AppKit's
    /// `addAttribute(_:value:range:)` shape. O(log S + k).
    func addAttributes(
        _ attrs: [NSAttributedString.Key: Any],
        range: NSRange
    ) {
        let r = clamp(range)
        if r.length == 0 || attrs.isEmpty { return }
        transform(r) { existing in
            var merged = existing
            for (k, v) in attrs { merged[k] = v }
            return merged
        }
    }

    /// Drop one attribute key over `range`, keeping everything else.
    /// One O(log S + k) pass (D1: `PieceTreeTextStorage.removeAttribute`
    /// used to call `setAttributes` once per span — O(S²), 1.1 s per call).
    func removeAttribute(_ key: NSAttributedString.Key, range: NSRange) {
        let r = clamp(range)
        if r.length == 0 { return }
        transform(r) { existing in
            var trimmed = existing
            trimmed.removeValue(forKey: key)
            return trimmed
        }
    }

    /// Remove all attributes in `range`.
    func removeAttributes(range: NSRange) {
        setAttributes(nil, range: range)
    }

    /// Splice the attribute space to reflect an underlying text edit:
    /// the range `editedRange` had length `oldLen` and is now
    /// `newLen`.  Spans entirely inside `editedRange` are dropped;
    /// spans straddling either side are trimmed.  Spans after the
    /// edit are shifted by `newLen - oldLen`.
    func handleEdit(
        editedRange: NSRange,
        oldLength: Int,
        newLength: Int,
        documentNewLength: Int
    ) {
        let delta = newLength - oldLength
        let editStart = editedRange.location
        let editEndOld = editStart + oldLength
        var result: [Span] = []
        for s in spans {
            let sStart = s.range.location
            let sEnd = sStart + s.range.length
            if sEnd <= editStart {
                // Strictly before edit.
                result.append(s)
            } else if sStart >= editEndOld {
                // Strictly after edit — shift.
                result.append(Span(range: NSRange(location: sStart + delta, length: s.range.length), attributes: s.attributes))
            } else {
                // Overlaps the edit — keep only the parts outside.
                if sStart < editStart {
                    let leftLen = editStart - sStart
                    if leftLen > 0 {
                        result.append(Span(range: NSRange(location: sStart, length: leftLen), attributes: s.attributes))
                    }
                }
                if sEnd > editEndOld {
                    let rightStart = editEndOld + delta
                    let rightLen = sEnd - editEndOld
                    if rightLen > 0 {
                        result.append(Span(range: NSRange(location: rightStart, length: rightLen), attributes: s.attributes))
                    }
                }
                // The portion *inside* the edit is dropped; the new text
                // starts with empty attributes (callers can `setAttributes`
                // on it afterwards).
            }
        }
        spans = result
        length = documentNewLength
    }

    /// Remove every span. O(1).
    func removeAll() {
        spans.removeAll(keepingCapacity: true)
    }

    /// Number of spans currently stored. Test/debug helper.
    var spanCount: Int { spans.count }

    // MARK: - Private

    /// First span with `range.location > location`.
    private func upperBound(location: Int) -> Int {
        var lo = 0, hi = spans.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if spans[mid].range.location <= location { lo = mid + 1 } else { hi = mid }
        }
        return lo
    }

    private func clamp(_ r: NSRange) -> NSRange {
        let loc = max(0, min(r.location, length))
        let len = max(0, min(r.length, length - loc))
        return NSRange(location: loc, length: len)
    }

    /// Indices of the spans intersecting `r` (spans are sorted and
    /// non-overlapping, so their ends are sorted too). O(log S).
    private func affected(_ r: NSRange) -> Range<Int> {
        let rEnd = r.location + r.length
        var lo = 0, hi = spans.count
        while lo < hi {  // first span ending after r.location
            let mid = (lo + hi) >> 1
            if NSMaxRange(spans[mid].range) <= r.location { lo = mid + 1 } else { hi = mid }
        }
        var end = lo
        hi = spans.count
        while end < hi {  // first span starting at or after rEnd
            let mid = (end + hi) >> 1
            if spans[mid].range.location < rEnd { end = mid + 1 } else { hi = mid }
        }
        return lo..<end
    }

    /// Rewrite `r` span by span: the parts of affected spans outside `r`
    /// keep their attributes, the parts inside (and gaps inside) get
    /// `change(existing)`; an empty result leaves a gap.
    private func transform(_ r: NSRange,
                           _ change: ([NSAttributedString.Key: Any]) -> [NSAttributedString.Key: Any]) {
        let rEnd = r.location + r.length
        let slice = affected(r)
        var replacement: [Span] = []
        var cursor = r.location
        func emit(_ range: NSRange, _ attrs: [NSAttributedString.Key: Any]) {
            if range.length > 0, !attrs.isEmpty { replacement.append(Span(range: range, attributes: attrs)) }
        }
        for i in slice {
            let s = spans[i]
            let sStart = s.range.location, sEnd = NSMaxRange(s.range)
            if sStart < r.location { emit(NSRange(location: sStart, length: r.location - sStart), s.attributes) }
            let inStart = max(sStart, r.location), inEnd = min(sEnd, rEnd)
            if inStart > cursor { emit(NSRange(location: cursor, length: inStart - cursor), change([:])) }
            emit(NSRange(location: inStart, length: inEnd - inStart), change(s.attributes))
            cursor = inEnd
            if sEnd > rEnd { emit(NSRange(location: rEnd, length: sEnd - rEnd), s.attributes) }
        }
        if cursor < rEnd { emit(NSRange(location: cursor, length: rEnd - cursor), change([:])) }
        replace(slice, with: replacement)
    }

    /// Splice `replacement` over `slice`, then merge equal neighbours only
    /// around the splice — the rest of the list is untouched.
    private func replace(_ slice: Range<Int>, with replacement: [Span]) {
        spans.replaceSubrange(slice, with: replacement)
        let from = max(0, slice.lowerBound - 1)
        var i = from
        var stop = min(spans.count - 1, slice.lowerBound + replacement.count)
        while i < stop {
            let a = spans[i], b = spans[i + 1]
            if NSMaxRange(a.range) == b.range.location, attributesEqual(a.attributes, b.attributes) {
                spans[i] = Span(range: NSRange(location: a.range.location, length: a.range.length + b.range.length),
                                attributes: a.attributes)
                spans.remove(at: i + 1)
                stop -= 1
            } else {
                i += 1
            }
        }
    }

    private func attributesEqual(_ a: [NSAttributedString.Key: Any], _ b: [NSAttributedString.Key: Any]) -> Bool {
        if a.count != b.count { return false }
        for (k, v) in a {
            guard let v2 = b[k] else { return false }
            if let n1 = v as? NSObject, let n2 = v2 as? NSObject {
                if n1 != n2 { return false }
            } else {
                return false
            }
        }
        return true
    }
}
