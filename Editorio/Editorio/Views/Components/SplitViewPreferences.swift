//
//  SplitViewPreferences.swift
//  Editorio
//
//  Created on 2026-08-23.
//
//  Persistence for side-by-side split view state
//  (`docs/design/split-view.md` §"How it should look" — "split
//  state + divider position persist across launches").
//
//  Why this is a separate type rather than inline in
//  `ContentContainerViewController`: the container is a grandfathered
//  monolith that may not grow (CONTRIBUTING.md, "File size limits"), and read/clamp/write of
//  two settings fields is pure logic that is far easier to unit-test
//  without a view hierarchy.
//
//  **App-level, never per document.** The spec chose one global boolean
//  plus one global fraction. Per-URL view state is the exact mechanism
//  behind an earlier chain of regressions and is
//  guarded by `HiddenStateBannedAPITests`. Nothing here keys on a URL,
//  and nothing here consults or mutates `defaultDisplayMode` /
//  `EffectiveModeResolver` — split is orthogonal to the source/preview
//  mode contract.
//

import Foundation

/// Reads and writes the two split-view settings fields.
enum SplitViewPreferences {

    /// Default source-pane share of the content width — a 50/50 split.
    static let defaultFraction: CGFloat = 0.5

    /// Legal range for the divider position, matching
    /// `ContentContainerViewController.setSplitFraction(_:)`.
    static let minFraction: CGFloat = 0.1
    static let maxFraction: CGFloat = 0.9

    /// Clamp a raw fraction into the legal range. Non-finite input
    /// (a corrupted settings.json carrying NaN) falls back to the
    /// default rather than propagating NaN into a layout constraint,
    /// which would throw an AppKit exception.
    static func clamp(_ fraction: CGFloat) -> CGFloat {
        guard fraction.isFinite else { return defaultFraction }
        return min(max(fraction, minFraction), maxFraction)
    }

    /// Persisted divider position, clamped. Returns the 0.5 default when
    /// absent or unusable.
    static func storedFraction(
        in settings: EditorioSettings = SettingsStore.shared.current
    ) -> CGFloat {
        guard let raw = settings.sideBySideFraction else { return defaultFraction }
        return clamp(CGFloat(raw))
    }

    /// Whether split view should be restored on launch. Absent == off.
    static func storedEnabled(
        in settings: EditorioSettings = SettingsStore.shared.current
    ) -> Bool {
        return settings.sideBySideEnabled ?? false
    }

    /// Persist whether split view is active.
    static func saveEnabled(_ enabled: Bool) {
        try? SettingsStore.shared.update { $0.sideBySideEnabled = enabled }
    }

    /// Persist the divider position. Callers must only invoke this when a
    /// drag *ends* — a write per drag delta would hammer settings.json
    /// dozens of times per gesture.
    static func saveFraction(_ fraction: CGFloat) {
        let clamped = clamp(fraction)
        try? SettingsStore.shared.update { $0.sideBySideFraction = Double(clamped) }
    }
}
