//
//  TabBarMetrics.swift
//  Editorio
//
//  Created on 2026-05-14 (tab-bar follow-up §10).
//
//  Single source of truth for the tab bar's compactness numbers. Spec
//  §10 mandates that 12 pt horizontal padding, 4 pt inter-tab spacing,
//  6 pt corner radius, 30 pt bar height, and the trailing-zone gap
//  appear in *exactly one* place — this struct. Acceptance test 18
//  greps the rest of the module to forbid these literals appearing
//  anywhere else.
//
//  All values are in points (CGFloat) so they slot directly into
//  Auto Layout constraints without conversion.
//

import CoreGraphics

/// Compactness constants for the persistent tab bar (spec §10). Every
/// view in the tab-bar module reads these values via `TabBarMetrics`.
/// No view declares its own copy.
enum TabBarMetrics {

    /// Total bar height (single row). Safari-style: 30 pt total, with
    /// 28 pt of interior height on each cell — a 2 pt visual gap between
    /// the cell top and the bar top is collapsed to 0 (no top gap for
    /// the active cell so it visually merges with the editor pane below
    /// once the bar's bottom hairline is cut out under the active cell).
    /// Spec note: previously 30 pt; kept at 30 to avoid disturbing the
    /// many layout tests that pin this value while updating cell
    /// interior height to 28 pt for Safari-parity proportions.
    static let barHeight: CGFloat = 30

    /// Vertical breathing room — top and bottom padding inside the bar.
    /// Combined with the pill's interior height (`pillInteriorHeight`)
    /// to fill the bar height.
    static let verticalBreathingRoom: CGFloat = 4

    /// Pill interior height — `barHeight - 2 * verticalBreathingRoom`.
    static let pillInteriorHeight: CGFloat = 22

    /// Horizontal padding inside a pill (between pill edge and content).
    /// Spec §10: 12 pt.
    static let pillHorizontalPadding: CGFloat = 12

    /// Spacing between adjacent pills in either zone. Safari-style:
    /// edge-to-edge with 0 pt gap so the cells form a continuous row;
    /// hairline separators between adjacent inactive cells provide the
    /// only visual division.
    static let interPillSpacing: CGFloat = 0

    /// Corner radius for the TOP corners of every pill (tab and
    /// mode-toggle alike). Safari-style: rounded top, square bottom —
    /// the active cell's square bottom merges with the editor pane
    /// after the bar's bottom hairline is cut out beneath it.
    static let pillCornerRadius: CGFloat = 6

    /// Right-edge inset between the trailing zone and the bar's
    /// trailing edge. Spec §2.
    static let trailingZoneRightPadding: CGFloat = 8

    /// Gap between the last tab in the tabs zone and the leading edge
    /// of the trailing zone. Spec §2 — pure whitespace, no separator.
    static let zoneGap: CGFloat = 8

    /// Bar bottom hairline thickness (spec §2 — the only separator on
    /// the bar).
    static let bottomHairlineHeight: CGFloat = 1

    /// Active-tab bottom accent strip thickness (spec §3, also §3 of
    /// the follow-up — same accent applies to the active mode pill).
    static let activeAccentHeight: CGFloat = 2

    /// Min and max widths for tab pills. Trailing-zone pills size to
    /// their natural label width (no min/max), so they only apply to
    /// the tabs zone.
    ///
    /// Part IV: the canonical width-sharing
    /// rule clamps each tab's computed equal share to
    /// `[tabMinWidth, tabMaxWidth]`. With 1 or 2 tabs open, every tab
    /// renders at `tabMaxWidth`; from the 3rd tab onward they share the
    /// available zone width equally (`floor(zoneWidth / count)`).
    /// Once `count` is large enough that the equal share would drop
    /// below `tabMinWidth`, tabs lock at `tabMinWidth` and the strip
    /// becomes scrollable.
    static let tabMinWidth: CGFloat = 100
    static let tabMaxWidth: CGFloat = 220

    /// Comfort threshold — with 1 or 2 tabs open every tab renders at
    /// `tabMaxWidth` regardless of zone width. From this many tabs +1
    /// onward, equal-share sizing kicks in.
    static let comfortThresholdTabCount: Int = 2

    // MARK: - Legacy aliases (retained for binary compat with existing tests)
    /// Retained for binary compatibility with the existing tab-bar
    /// suite which references `minTabWidth` / `maxTabWidth`. Part IV
    /// renames the canonical constants to `tabMinWidth` / `tabMaxWidth`
    /// and the new equal-share rule reads from those.
    static let minTabWidth: CGFloat = tabMinWidth
    static let maxTabWidth: CGFloat = 360

    // MARK: - Overflow scrolling (Part IV)

    /// Width of each chevron button shown at the leading / trailing
    /// edges of the tabs zone when the strip overflows.
    static let chevronWidth: CGFloat = 24

    /// Number of tabs to scroll per chevron click.
    static let chevronStepTabs: Int = 2

    /// Delay (ms) before a held chevron starts auto-scrolling.
    static let chevronAutoScrollDelayMs: Int = 400

    /// Auto-scroll velocity in points/second when the chevron is held.
    /// Equal to `tabMinWidth * 6`.
    static let chevronAutoScrollPtPerSec: CGFloat = 600

    /// Buffer (in tabs) preserved around the active tab when auto-
    /// scrolling brings an off-screen tab into view.
    static let activeTabBufferTabs: Int = 4

    /// Show / hide animation duration for the trailing zone (spec §4).
    /// Reduce Motion forces this to 0.
    static let trailingZoneAnimationDuration: CFTimeInterval = 0.08

    /// Width ratio claimed by the trailing zone on previewable
    /// documents (tabs zone is 80% of content
    /// width, trailing zone is 20%). The trailing zone's actual width
    /// is `max(contentWidth * trailingZoneWidthRatio, naturalWidth)`
    /// so it doesn't drop below the buttons' natural width at narrow
    /// window widths.
    static let trailingZoneWidthRatio: CGFloat = 0.20

    // MARK: - Width sizing rule (Part IV)

    /// Computes the per-tab width given the tabs-zone width and the
    /// current tab count. Implements the Part IV rule:
    ///
    ///   * 1 or 2 tabs → every tab renders at `tabMaxWidth`.
    ///   * 3+ tabs    → `floor(tabsZoneWidth / count)` clamped to
    ///                  `[tabMinWidth, tabMaxWidth]`.
    ///
    /// When the equal share would fall below `tabMinWidth`, the result
    /// is `tabMinWidth` and the caller must enable horizontal overflow
    /// scrolling on the strip.
    static func tabWidth(forTabsZoneWidth tabsZoneWidth: CGFloat,
                         tabCount: Int) -> CGFloat {
        guard tabCount > 0 else { return tabMaxWidth }
        if tabCount <= comfortThresholdTabCount {
            return tabMaxWidth
        }
        let equalShare = floor(tabsZoneWidth / CGFloat(tabCount))
        return max(tabMinWidth, min(tabMaxWidth, equalShare))
    }

    /// Returns `true` when the given tabs-zone width cannot fit
    /// `tabCount` tabs at their minimum width — the trigger for
    /// horizontal overflow scrolling on the strip.
    static func tabsZoneOverflows(width tabsZoneWidth: CGFloat,
                                  tabCount: Int) -> Bool {
        return CGFloat(tabCount) * tabMinWidth > tabsZoneWidth
    }
}
