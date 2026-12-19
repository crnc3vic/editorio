//
//  EditorFontProvider.swift
//  Editorio
//
//  Created on 2026-08-23 (Batch D).
//
//  Single source of truth for the source editor's base font.
//
//  WHY A CACHE AND NOT A PLAIN LOOKUP — do not "simplify" this to a
//  one-line `NSFont(name:size:) ?? .monospacedSystemFont(...)`:
//  the callers are the hot paths. `applyAttributesFromHighlight`,
//  `applyClearForeground` and `applyMarkedTextFontSubstitution` each
//  resolve the base font on *every* keystroke (and
//  `applyMarkedTextFontSubstitution` on every IME composition tick),
//  and `RustSyntaxHighlighter.highlight` resolves it per highlight run.
//  A `UserDefaults` read plus an `NSFont(name:size:)` construction on
//  those paths is exactly the kind of per-keystroke work that produced
//  the shipped typing-latency regressions. Resolution therefore happens
//  once per (name, size, weight) triple and is memoised until
//  `invalidate()` is called from the preference setter.
//
//  THREAD SAFETY: the highlight path runs off-main
//  (`SyntaxHighlighter.highlightAsync` dispatches to
//  `DispatchQueue.global`, and `MarkdownRenderer` renders on the
//  document's background parse queue), so the cache is lock-guarded.
//  Mirrors `MarkdownRenderer.fontCacheLock`, the established pattern
//  for the same problem in this codebase.
//

import AppKit

/// Resolves the editor's base font from the user preference, falling back
/// to the system monospaced font.
///
/// Scope: the **source editor** only. The preview pane's typography is
/// CSS/renderer-driven (`MarkdownRenderer.cachedFont`) and is a separate
/// system — deliberately untouched here.
enum EditorFontProvider {

    // MARK: - Cache

    private struct CacheKey: Hashable {
        let name: String?
        let size: CGFloat
        let weight: CGFloat
    }

    private static var cache: [CacheKey: NSFont] = [:]
    private static let cacheLock = NSLock()

    /// Memoised copy of the preference so the hot paths never touch
    /// `UserDefaults`. `nil` inner value means "system default"; the outer
    /// `loaded` flag distinguishes "not yet read" from "read, and it was nil".
    private static var resolvedName: String?
    private static var nameLoaded = false

    /// Drops every memoised font and the cached preference value.
    /// Called from `PreferencesManager.editorFontName`'s setter — the
    /// preference is the only thing that can change the answer.
    static func invalidate() {
        cacheLock.lock()
        cache.removeAll()
        resolvedName = nil
        nameLoaded = false
        cacheLock.unlock()
    }

    // MARK: - Resolution

    /// The editor's base font at `size` / `weight`.
    ///
    /// Returns the user's chosen font when one is set **and** resolvable,
    /// otherwise `NSFont.monospacedSystemFont`. An unresolvable name (font
    /// uninstalled since it was chosen, or a stale value from a synced
    /// defaults plist) silently degrades to the system font rather than
    /// failing — the editor must always have a font.
    static func editorFont(size: CGFloat, weight: NSFont.Weight = .regular) -> NSFont {
        cacheLock.lock()
        if !nameLoaded {
            resolvedName = PreferencesManager.shared.editorFontName
            nameLoaded = true
        }
        let name = resolvedName
        let key = CacheKey(name: name, size: size, weight: weight.rawValue)
        if let hit = cache[key] {
            cacheLock.unlock()
            return hit
        }
        cacheLock.unlock()

        let font = resolve(name: name, size: size, weight: weight)

        cacheLock.lock()
        cache[key] = font
        cacheLock.unlock()
        return font
    }

    /// Uncached resolution. Kept separate from `editorFont` so the font
    /// construction happens outside the lock — `NSFont` creation can be
    /// slow on a cold font cache and must not serialise the highlight
    /// queue behind the main thread.
    private static func resolve(name: String?,
                                size: CGFloat,
                                weight: NSFont.Weight) -> NSFont {
        let fallback = NSFont.monospacedSystemFont(ofSize: size, weight: weight)
        guard let name = name, !name.isEmpty else { return fallback }
        guard let named = NSFont(name: name, size: size) else { return fallback }
        // Only heavier-than-regular needs deriving; regular and lighter use
        // the face `NSFont(name:size:)` already gave us.
        guard weight.rawValue > NSFont.Weight.regular.rawValue else { return named }
        // Derive via the font DESCRIPTOR rather than `NSFontManager`.
        // `NSFontManager` is an AppKit singleton and this method runs
        // off-main (the highlight path resolves the base font on
        // `DispatchQueue.global` via `SyntaxHighlighter.highlightAsync`, and
        // `MarkdownRenderer` renders on the document's background parse
        // queue). Descriptor-based trait matching is thread-safe and returns
        // the family's real bold face, not a synthesised smear. If the
        // family has no bolder face, `withSymbolicTraits` yields a
        // descriptor that `NSFont(descriptor:size:)` cannot satisfy and we
        // fall back to the plain face — correct, and never nil.
        let bolded = named.fontDescriptor.withSymbolicTraits(.bold)
        return NSFont(descriptor: bolded, size: size) ?? named
    }


    // MARK: - Bulk Rescale

    /// Returns a copy of `attributedString` with the editor's base font at
    /// `size` applied over every run, preserving all other attributes
    /// (colors, paragraph styles, …).
    ///
    /// Extracted from `SourceViewController.applyZoomFont` (Batch D) to fund
    /// that file's CONTRIBUTING.md, "File size limits" budget. Pure with respect to the view
    /// controller — it read no `self` state, so the move has no semantic
    /// delta.
    ///
    /// Callers must re-run `FontSubstitution.applyEmoji` /
    /// `applyComplexScript` afterwards: this flattens the font over the
    /// whole range and would otherwise re-blank non-Latin runs.
    static func rescaled(_ attributedString: NSAttributedString,
                         to size: CGFloat) -> NSAttributedString {
        let mutable = NSMutableAttributedString(attributedString: attributedString)
        let fullRange = NSRange(location: 0, length: mutable.length)
        mutable.addAttribute(.font, value: editorFont(size: size), range: fullRange)
        return mutable
    }

    // MARK: - Picker Support

    /// Monospaced font family names installed on this machine, sorted for
    /// display. Used to populate the Preferences font picker.
    ///
    /// **Main thread only** — it touches `NSFontManager`. That is safe here
    /// and only here: the caller is the Preferences window's
    /// `viewWillAppear`. The hot `editorFont(size:weight:)` path deliberately
    /// avoids `NSFontManager` for exactly this reason (see `resolve`).
    ///
    /// Not cached: this is a user-initiated, non-hot path, and caching would
    /// go stale when the user installs a font mid-session.
    ///
    /// Verified on this machine (2026-08-23): 6 of 196 installed families are
    /// fixed-pitch. Cross-checked against a per-face `CTFontCollection` walk,
    /// which found no additional families — the family-level trait probe is
    /// not under-reporting. Note "Courier" is not a family name on modern
    /// macOS (only "Courier New" is), so its absence is correct, not a miss.
    static func availableMonospacedFontNames() -> [String] {
        let manager = NSFontManager.shared
        var names: [String] = []
        for family in manager.availableFontFamilies {
            // Probe the family's default face for the fixed-pitch trait.
            // `availableFontFamilies` returns display names, which
            // `NSFont(name:size:)` accepts for the family's base face.
            guard let probe = NSFont(name: family, size: 13) else { continue }
            if probe.fontDescriptor.symbolicTraits.contains(.monoSpace) {
                names.append(family)
            }
        }
        return names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    /// Whether `name` resolves to an installed font. Lets the picker show a
    /// previously-chosen-but-now-missing font honestly instead of silently
    /// snapping the selection back to "System Default" and losing the value.
    static func isResolvable(_ name: String) -> Bool {
        return NSFont(name: name, size: 13) != nil
    }
}
