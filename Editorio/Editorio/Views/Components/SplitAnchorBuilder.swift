//
//  SplitAnchorBuilder.swift
//  Editorio
//
//  Created on 2026-08-25.
//
//  Builds the heading anchor table for content-anchored split-view scroll
//  sync, off the main thread, and hands the result to a sync controller.
//
//  --------------------------------------------------------------------
//  Why this is its own object
//  --------------------------------------------------------------------
//  Two constraints meet here. The build needs the raw markdown AND the
//  rendered attributed string, which only the document/container layer
//  has; and the scan must not run on the main thread, because CONTRIBUTING.md
//  §4.1 is unambiguous about it and a 5 MB linear scan on the open path
//  is exactly the kind of work that froze the app on open before.
//
//  The natural homes for that logic — `MarkdownDocument` (824 code lines),
//  `ContentContainerViewController` (1191) and `PreviewViewController`
//  (692) — are all over the §6 Never cap and may not grow. So the work
//  lives here and the call sites are one line each.
//
//  --------------------------------------------------------------------
//  Thread safety
//  --------------------------------------------------------------------
//  `build(...)` takes an `NSString` snapshot and an `NSAttributedString`,
//  both of which the caller must already own detached from live editor
//  storage — see `FindTarget.contentSnapshot` (D-043) for why scanning a
//  live `NSTextStorage.string` off-main is a data race and why
//  `NSString.copy()` is the cheap correct answer (measured 0.0 ms at
//  7.5 M chars). The rendered string is inherently safe: it is produced
//  by `MarkdownRenderer.render` and never mutated afterwards.
//

import Cocoa

/// Assembles a `SplitAnchorMap` from a document's raw text and its
/// rendered output, then installs it.
enum SplitAnchorBuilder {

    /// Documents below this UTF-16 length are scanned synchronously.
    ///
    /// Mirrors the parse-path threshold (`SplitPreviewPriming.syncParseCharLimit`)
    /// so anchoring never introduces a synchronous cost on a document size
    /// where the parse itself already refused to be synchronous. Below it,
    /// the scan is sub-millisecond and a hop would delay the FIRST sync of
    /// a freshly-opened small document past the reader's first gesture.
    static let syncScanCharLimit = 100_000

    /// Build the anchor table and hand it to `deliver` on the main thread.
    ///
    /// Always calls back (with `nil` on failure), so a consumer's anchor
    /// state is never left describing a previous document — a stale table is
    /// the one outcome worse than no table, because it maps confidently to
    /// the wrong place.
    ///
    /// - Parameters:
    ///   - rawMarkdown: detached snapshot of the source text.
    ///   - rendered: the rendered preview string, carrying
    ///     `.editorioHeadingAnchor` markers.
    ///   - deliver: receives the table on the main thread (split sync and the
    ///     ⌘U toggle carry both consume it).
    static func install(rawMarkdown: NSString,
                        rendered: NSAttributedString,
                        deliver: @escaping (SplitAnchorMap?) -> Void) {
        // The preview side is a run-array walk over an immutable string —
        // cheap and main-thread-safe — but the source side is a linear
        // character scan, so the size gate governs the whole build.
        if rawMarkdown.length <= syncScanCharLimit {
            deliver(build(rawMarkdown: rawMarkdown, rendered: rendered))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let map = build(rawMarkdown: rawMarkdown, rendered: rendered)
            DispatchQueue.main.async { deliver(map) }
        }
    }

    /// The pure build. `nil` means "no usable anchoring for this document"
    /// — the caller falls back to proportional sync.
    ///
    /// Separated from `install` so the pairing and its safety valve are
    /// testable without a controller, a queue, or a view.
    static func build(rawMarkdown: NSString,
                      rendered: NSAttributedString) -> SplitAnchorMap? {
        let sourceCandidates = MarkdownHeadingScan.headings(in: rawMarkdown)
        let previewCandidates = SplitAnchorReader.headings(in: rendered)
        return SplitAnchorMap.paired(source: sourceCandidates,
                                     preview: previewCandidates,
                                     sourceLength: rawMarkdown.length,
                                     previewLength: rendered.length)
    }
}
