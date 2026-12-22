//
//  EditorioSettings.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  User settings persisted to `~/Library/Application Support/Editorio/settings.json`.
//

import Foundation

/// Schema for user-level Editorio preferences serialised to JSON.
///
/// All fields are optional in the JSON so partial files are tolerated.
struct EditorioSettings: Codable, Equatable {

    // MARK: - Visual
    var fontFamily: String?           // e.g. "SF Mono"
    var fontSize: Double?             // points (global fallback)
    /// Per-screen-size-category zoom override. Keys are the raw values of
    /// `ScreenCategory` ("compact", "standard", "wide", "ultrawide").
    /// when present, a window picks the entry matching the
    /// screen it currently occupies; falls back to `fontSize` otherwise.
    var fontSizeByScreen: [String: Double]?
    var lineHeight: Double?           // multiplier (1.0 = default)
    var letterSpacing: Double?        // points
    var theme: String?                // theme identifier

    // MARK: - Editor
    var tabSize: Int?                 // columns per tab
    var indentUsingTabs: Bool?        // true = tabs, false = spaces
    var trimTrailingWhitespace: Bool?
    var lineEndings: String?          // "lf" | "crlf" | "cr"
    var autoSaveInterval: Double?     // seconds; 0 disables
    var smartPairing: Bool?           // bracket / quote auto-pair

    /// Sublime-Text-style current-line indication.
    /// `"none"` (default) — no body decoration; the gutter line-number is the only cue.
    /// `"gutter"` — synonym for `none` (gutter line-number is always brightened on the active line).
    /// `"line"` — adds a subtle ≤4% luminance-delta tint on the caret line(s).
    /// `"both"` — gutter brighten + subtle line tint.
    /// Per spec §2 / §16, the body never paints a full-row highlight on top of glyphs by default.
    var highlightCurrentLine: String?

    /// ScrollKernel —
    /// number of logical lines advanced per discrete-wheel notch.
    /// Default `3`, range `1–10`. Trackpad / Magic Mouse precise
    /// scrolling is unaffected (deltas already in points). Out-of-
    /// range values are clamped at the accessor boundary.
    var linesPerWheelNotch: Int?

    /// WheelInertiaAnimator
    /// — exponential-decay time constant in seconds. Default `0.045`
    /// (≈ 135 ms to 99 % settled, the Sublime Text feel). Range
    /// `0.020–0.100`; values outside collapse the smoothing into
    /// either pure step (`< 0.02`) or noticeable drift (`> 0.10`).
    /// Out-of-range values clamp at the accessor boundary.
    var wheelInertiaTimeConstant: Double?

    // MARK: - UI
    var minimapVisible: Bool?
    /// Keeps the preview's text in a column. Default `true`.
    var readableLineWidth: Bool?
    var sidebarVisible: Bool?
    var sidebarWidth: Double?
    var statusBarVisible: Bool?
    var lineWrap: Bool?

    // MARK: - Side-by-Side Split View (docs/design/split-view.md)

    /// Whether side-by-side split view (source | live preview) was active
    /// when the app last quit. Restored on the next launch for documents
    /// that support preview and are under the 10 MB preview ceiling.
    ///
    /// App-level, NOT per document: the spec explicitly chose one global
    /// boolean over per-URL state ("divider position remembered per app
    /// (not per document) — keep it simple"). Per-URL display state is
    /// also the mechanism that caused the 006→011 regression chain and is
    /// banned by `HiddenStateBannedAPITests`.
    var sideBySideEnabled: Bool?

    /// Fraction of the content area's width given to the source pane in
    /// split view (0.1…0.9, default 0.5). Written when the user finishes
    /// dragging the divider, not on every delta.
    var sideBySideFraction: Double?

    // MARK: - Tab Bar

    /// Show the persistent tab bar even when only one document is open.
    /// Default `true` — the bar is always present.
    var tabBarAlwaysVisible: Bool?

    /// Render an SF Symbol icon to the left of each tab's filename.
    /// Default `true`.
    var tabBarShowFileIcons: Bool?

    /// Allow tearing a tab off the bar into a new window when dragged
    /// out by more than 30 pt. Default `true`.
    var tabBarAllowTearOff: Bool?

    /// Overflow strategy when too many tabs to fit: `"scroll"` (default,
    /// matches Sublime) or `"collapse"` (chevron disclosure menu).
    var tabBarOverflow: String?

    /// **DEPRECATED.** Persisted per-document display mode
    /// keyed by absolute URL string. This field is retained only for
    /// JSON backward-compatibility (existing settings.json files may
    /// contain it). It is never read by `TabModel.persistedDisplayMode`
    /// and is actively cleared on load and on default-mode changes.
    ///
    /// The per-URL mechanism caused 5+ regressions by silently
    /// overriding the user's visible global default preference.
    var tabBarDisplayModeByURL: [String: String]?

    /// Default display mode for newly opened markdown documents.
    /// `"source"` | `"preview"` (default). Applied when no per-document
    /// mode has been persisted yet. Controlled via the Preferences →
    /// Appearance panel.
    var defaultDisplayMode: String?

    // MARK: - Key bindings
    /// User key-binding overrides.
    var keyBindings: [String: KeyBindingEntry]?

    /// Free-form color overrides for theme tokens.
    var colors: [String: String]?

    // MARK: - Storage Path

    /// Path to the on-disk settings file.
    static var url: URL {
        let support = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)
            .first!
            .appendingPathComponent("Editorio", isDirectory: true)
        try? FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
        return support.appendingPathComponent("settings.json")
    }

    /// Codable surrogate for KeyBinding so we can spell modifiers as strings.
    struct KeyBindingEntry: Codable, Equatable {
        var key: String
        var modifiers: [String]   // ["command", "shift", …]

        init(key: String, modifiers: [String]) {
            self.key = key
            self.modifiers = modifiers
        }

        init(from binding: KeyBinding) {
            self.key = binding.key
            var mods: [String] = []
            if binding.modifiers.contains(.control) { mods.append("control") }
            if binding.modifiers.contains(.option)  { mods.append("option") }
            if binding.modifiers.contains(.shift)   { mods.append("shift") }
            if binding.modifiers.contains(.command) { mods.append("command") }
            self.modifiers = mods
        }

        func toBinding() -> KeyBinding {
            var flags: NSEvent.ModifierFlags = []
            for m in modifiers {
                switch m.lowercased() {
                case "command", "cmd":  flags.insert(.command)
                case "shift":           flags.insert(.shift)
                case "option", "alt":   flags.insert(.option)
                case "control", "ctrl": flags.insert(.control)
                default: break
                }
            }
            return KeyBinding(key: key, modifiers: flags)
        }
    }

    // MARK: - Loading

    /// Decode settings from JSON `Data`. Returns the default empty settings on
    /// any decode error (best-effort tolerance).
    static func decode(from data: Data) -> EditorioSettings {
        let decoder = JSONDecoder()
        return (try? decoder.decode(EditorioSettings.self, from: data)) ?? EditorioSettings()
    }

    /// Encode to pretty-printed JSON.
    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}

// MARK: - Sublime-style current line indication mode

/// Resolved value for `EditorioSettings.highlightCurrentLine`.
/// `"none"` is the default per spec §16.
enum CurrentLineHighlightMode: String {
    case none
    case gutter
    case line
    case both

    /// Spec §16 default.
    static let `default`: CurrentLineHighlightMode = .none

    /// Whether the editor body should paint a subtle row tint behind the
    /// caret line(s). The gutter brighten is always on regardless of mode —
    /// only the in-body tint is opt-in.
    var paintsBodyTint: Bool {
        switch self {
        case .line, .both: return true
        case .none, .gutter: return false
        }
    }

    init(rawSetting: String?) {
        switch rawSetting?.lowercased() {
        case "gutter": self = .gutter
        case "line":   self = .line
        case "both":   self = .both
        default:       self = .none
        }
    }
}

import Cocoa  // for KeyBinding's NSEvent.ModifierFlags

// MARK: - SettingsStore

/// Read / write the on-disk `settings.json`. Atomic writes; tolerates
/// missing files; never throws on read.
final class SettingsStore {
    static let shared = SettingsStore()

    private(set) var current: EditorioSettings = EditorioSettings()

    /// Load the file (or use defaults). Returns `current` after merge.
    @discardableResult
    func load(from url: URL = EditorioSettings.url) -> EditorioSettings {
        if let data = try? Data(contentsOf: url) {
            current = EditorioSettings.decode(from: data)
        } else {
            current = EditorioSettings()
        }

        // Migration: clear legacy per-URL display mode entries.
        // The per-URL mechanism is retired — `defaultDisplayMode` is now the
        // single authoritative source for opening mode.
        if current.tabBarDisplayModeByURL != nil {
            current.tabBarDisplayModeByURL = nil
            try? save(to: url)
        }

        applyKeyBindingOverrides()
        return current
    }

    /// Write the in-memory snapshot to disk. Atomic.
    func save(to url: URL = EditorioSettings.url) throws {
        let data = try current.encoded()
        try data.write(to: url, options: .atomic)
    }

    /// Update the current snapshot via mutation closure and persist.
    func update(_ mutate: (inout EditorioSettings) -> Void) throws {
        mutate(&current)
        try save()
        applyKeyBindingOverrides()
    }

    // MARK: - Debounced per-category zoom persistence

    /// Coalesces a flurry of zoom events into one disk write 500 ms after
    /// the last call. Disk I/O runs on a background queue so the main actor
    /// is never blocked. Tests can poke at `pendingZoomFlush` to observe the
    /// debounce state, and call `flushPendingZoomWrite()` to drain the
    /// queue without waiting.
    private var zoomDebounceWorkItem: DispatchWorkItem?
    /// uses a `DispatchSpecificKey` so tests can probe
    /// whether the actual write path runs on the dedicated background
    /// queue vs the main thread.
    static let zoomQueueLabel = "com.editorio.settings.zoom"
    private static let zoomQueueIdentityKey = DispatchSpecificKey<String>()
    private let zoomDebounceQueue: DispatchQueue = {
        let q = DispatchQueue(label: SettingsStore.zoomQueueLabel, qos: .utility)
        q.setSpecific(key: SettingsStore.zoomQueueIdentityKey,
                       value: SettingsStore.zoomQueueLabel)
        return q
    }()
    /// Number of disk writes performed by the debounced zoom path. Test-only.
    private(set) var zoomDiskWriteCount: Int = 0
    /// Records whether the most recent disk write ran on the dedicated
    /// background queue (true == off-main / off any other queue).
    /// Tests assert this is `true` after `flushPendingZoomWrite()`.
    private(set) var lastZoomWriteRanOffMain: Bool = false

    /// Persist a font size (in points) for a screen category. Updates the
    /// in-memory snapshot synchronously so subsequent reads see the new
    /// value immediately, and flushes to disk after a 500 ms debounce on a
    /// background queue.
    func saveFontSize(_ pt: Double, for category: ScreenCategory) {
        // Synchronous in-memory update so consumers always see the latest.
        current.fontSize = pt
        var map = current.fontSizeByScreen ?? [:]
        map[category.rawValue] = pt
        current.fontSizeByScreen = map

        // Cancel any pending debounce.
        zoomDebounceWorkItem?.cancel()

        let snapshotURL = EditorioSettings.url
        let snapshot = current
        let work = DispatchWorkItem { [weak self] in
            // Run the actual file write off the main thread.
            self?.zoomDebounceQueue.async {
                guard let self = self else { return }
                self.performZoomDiskWrite(snapshot: snapshot, url: snapshotURL)
            }
        }
        zoomDebounceWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Returns the persisted font size for the given category — falling
    /// back to the legacy global `fontSize`, then to a sensible 13pt default.
    func fontSize(for category: ScreenCategory) -> Double {
        if let map = current.fontSizeByScreen, let value = map[category.rawValue], value > 0 {
            return value
        }
        if let global = current.fontSize, global > 0 {
            return global
        }
        return 13
    }

    /// Returns the user's `editor.linesPerWheelNotch` setting clamped
    /// to the documented range `[1, 10]`.
    /// Default `3` mirrors
    /// AppKit's stock `NSScrollView.lineScroll` × Sublime's wheel feel.
    func linesPerWheelNotch() -> Int {
        let raw = current.linesPerWheelNotch ?? 3
        return max(1, min(10, raw))
    }

    /// Returns the user's `editor.wheelInertiaTimeConstant` setting
    /// clamped to `[0.020, 0.100]` seconds.
    /// Default `0.045` ≈ 135 ms to 99 % settled.
    func wheelInertiaTimeConstant() -> Double {
        let raw = current.wheelInertiaTimeConstant ?? 0.045
        return max(0.020, min(0.100, raw))
    }

    /// True while a debounced disk write is queued. Used by tests.
    var pendingZoomFlush: Bool {
        return zoomDebounceWorkItem != nil && !(zoomDebounceWorkItem?.isCancelled ?? true)
    }

    /// Force any pending zoom-write to run synchronously on the dedicated
    /// background queue — never on the calling thread, so this is safe to
    /// invoke from main without violating the "no main-thread I/O" invariant.
    /// Regression fix.
    func flushPendingZoomWrite() {
        guard let work = zoomDebounceWorkItem, !work.isCancelled else { return }
        work.cancel()
        zoomDebounceWorkItem = nil
        let snapshot = current
        let snapshotURL = EditorioSettings.url
        // sync onto the dedicated queue so the write is still off-main, but
        // the call returns only after the file has been written. Avoid
        // sync-on-self-deadlock by checking whether we're already on the
        // background queue.
        if DispatchQueue.getSpecific(key: SettingsStore.zoomQueueIdentityKey) == SettingsStore.zoomQueueLabel {
            // Already on the zoom queue — perform synchronously.
            performZoomDiskWrite(snapshot: snapshot, url: snapshotURL)
        } else {
            zoomDebounceQueue.sync {
                self.performZoomDiskWrite(snapshot: snapshot, url: snapshotURL)
            }
        }
    }

    /// Single source of truth for the actual disk write. Asserts it is
    /// running on the dedicated background queue.
    /// We probe the queue identity via `DispatchSpecificKey` rather than
    /// `Thread.isMainThread` because `DispatchQueue.sync` may execute the
    /// closure on the calling thread (still "main thread") even though the
    /// dispatch target is a background queue. The queue specific is the
    /// only reliable signal.
    private func performZoomDiskWrite(snapshot: EditorioSettings, url: URL) {
        let onZoomQueue = DispatchQueue.getSpecific(key: SettingsStore.zoomQueueIdentityKey)
            == SettingsStore.zoomQueueLabel
        if !onZoomQueue {
            // Should never happen — saveFontSize and flushPendingZoomWrite
            // both ensure execution on the dedicated queue. Record the
            // violation but do NOT write.
            assertionFailure("performZoomDiskWrite must not run outside the zoom queue")
            lastZoomWriteRanOffMain = false
            return
        }
        lastZoomWriteRanOffMain = true
        if let data = try? snapshot.encoded() {
            try? data.write(to: url, options: .atomic)
            zoomDiskWriteCount += 1
        }
    }

    /// Reset the disk-write counter and any pending work. Test-only.
    func resetZoomPersistenceForTesting() {
        zoomDebounceWorkItem?.cancel()
        zoomDebounceWorkItem = nil
        zoomDiskWriteCount = 0
        lastZoomWriteRanOffMain = false
    }

    private func applyKeyBindingOverrides() {
        guard let entries = current.keyBindings else {
            KeyBindingRegistry.shared.resetToDefaults()
            return
        }
        var overrides: [String: KeyBinding] = [:]
        for (k, v) in entries {
            overrides[k] = v.toBinding()
        }
        KeyBindingRegistry.shared.loadOverrides(overrides)
    }
}
