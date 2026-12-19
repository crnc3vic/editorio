//
//  TabModel.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Data structure for a single
//  tab in the persistent in-window tab bar. Each tab represents one open
//  document (NSWindow with a MarkdownDocument); tabs are mirrored from
//  the host window's `NSWindow.tabGroup.windows` collection.
//

import Cocoa

// MARK: - DisplayMode

/// Per-tab editor surface: rendered preview vs raw source. Persisted on
/// the underlying `MarkdownDocument` so the choice survives restarts and
/// switching tabs (spec §5).
enum TabDisplayMode: String, Codable, Equatable {
    case source
    case preview

    /// Default for newly opened tabs. Markdown documents prefer preview;
    /// every other document kind falls back to source via `availableModes`.
    static let `default`: TabDisplayMode = .preview
}

// MARK: - TabModel

/// Pure data view-model row for a single tab.
///
/// Identity: the `ObjectIdentifier` of the underlying `NSWindow` (stable
/// for the window's lifetime). When the window closes the tab is removed
/// from the tab bar's view model in the next refresh.
struct TabModel: Equatable, Identifiable {

    /// Stable identity tied to the underlying window object.
    /// Stored as a string so the model survives Equatable comparisons and
    /// Codable round-trips (used by drag-payloads).
    let id: String

    /// Filename or "Untitled" when no fileURL is available.
    let title: String

    /// Full path used as a tooltip on hover.
    let tooltip: String?

    /// SF Symbol name picked from the document's extension via
    /// `TabModel.iconSymbol(for:)`. Always non-nil; defaults to
    /// `"doc.text"` when no specific match exists.
    let iconSymbol: String

    /// `true` when the underlying document has unsaved changes.
    let isDirty: Bool

    /// `true` for the placeholder tab shown when the window has zero
    /// open documents. Placeholder tabs are non-closable, italic, and
    /// rendered in `tab.inactiveForeground` only.
    let isPlaceholder: Bool

    /// Whether the document supports the preview pane. Drives whether
    /// the segmented control's Preview segment is enabled.
    let supportsPreview: Bool

    /// Currently-selected display mode for this tab.
    let displayMode: TabDisplayMode

    /// True when anything a TAB PILL renders differs between the two lists —
    /// i.e. any stored field except `displayMode`. Only the trailing-zone
    /// Source/Preview pills show the mode, and every mode-change path already
    /// repaints them via `TabBarView.updateTrailingZoneState()`. Lets
    /// `TabBarViewModel.refreshNow()` skip the full pill teardown+rebuild on a
    /// mode-only change (D-079: that rebuild cost 10–34 ms per ⌘U).
    static func pillContentDiffers(_ a: [TabModel], _ b: [TabModel]) -> Bool {
        guard a.count == b.count else { return true }
        return zip(a, b).contains { x, y in
            x.id != y.id || x.title != y.title || x.tooltip != y.tooltip
                || x.iconSymbol != y.iconSymbol || x.isDirty != y.isDirty
                || x.isPlaceholder != y.isPlaceholder
                || x.supportsPreview != y.supportsPreview
        }
    }

    // MARK: Construction

    /// Build a tab model from an `NSWindow`. Pulls the document title,
    /// dirty flag, fileURL and document kind from the underlying
    /// `MarkdownDocument` when present; falls back to safe defaults
    /// otherwise so the bar never renders garbage.
    init(window: NSWindow) {
        // Identity: ObjectIdentifier on NSWindow is stable for the
        // window's lifetime. We stringify it to keep the model Codable.
        self.id = String(UInt(bitPattern: ObjectIdentifier(window).hashValue))

        let document = (window.windowController as? DocumentWindowController)?.document as? MarkdownDocument
        let url = document?.fileURL
        self.title = url?.lastPathComponent ?? document?.displayName ?? window.title
        self.tooltip = url?.path
        self.iconSymbol = TabModel.iconSymbol(for: url, kind: document?.documentKind ?? .untitled)
        self.isDirty = document?.isDocumentEdited ?? false
        self.isPlaceholder = false
        self.supportsPreview = document?.documentKind.supportsPreview ?? false
        self.displayMode = TabModel.persistedDisplayMode(for: document)
    }

    /// Build a tab model from a `MarkdownDocument` directly. Phase 7
    /// of the in-window-tabs refactor — identity comes from the
    /// document instance (stable for the document's lifetime), not
    /// the window. This is the constructor the workspace-driven
    /// `TabBarViewModel` uses; the `init(window:)` constructor is
    /// retained as a fall-back for the registry-only code path.
    init(document: MarkdownDocument) {
        self.id = "doc-\(UInt(bitPattern: ObjectIdentifier(document).hashValue))"
        let url = document.fileURL
        self.title = url?.lastPathComponent ?? document.displayName
        self.tooltip = url?.path
        self.iconSymbol = TabModel.iconSymbol(for: url, kind: document.documentKind)
        self.isDirty = document.isDocumentEdited
        self.isPlaceholder = false
        self.supportsPreview = document.documentKind.supportsPreview
        self.displayMode = TabModel.persistedDisplayMode(for: document)
    }

    /// Build the placeholder tab used when no documents are open.
    /// Renders as italic, non-closable, secondary color.
    static func placeholder() -> TabModel {
        return TabModel(
            id: "placeholder",
            title: "No file open",
            tooltip: nil,
            iconSymbol: "doc",
            isDirty: false,
            isPlaceholder: true,
            supportsPreview: false,
            displayMode: .source
        )
    }

    /// Memberwise init kept private — clients use the convenience
    /// initialisers above so identity rules stay consistent.
    private init(id: String,
                 title: String,
                 tooltip: String?,
                 iconSymbol: String,
                 isDirty: Bool,
                 isPlaceholder: Bool,
                 supportsPreview: Bool,
                 displayMode: TabDisplayMode) {
        self.id = id
        self.title = title
        self.tooltip = tooltip
        self.iconSymbol = iconSymbol
        self.isDirty = isDirty
        self.isPlaceholder = isPlaceholder
        self.supportsPreview = supportsPreview
        self.displayMode = displayMode
    }

    /// Internal test seam — lets the test target build a synthetic
    /// `TabModel` without a real `NSWindow`. The argument label
    /// `testID:` keeps this distinct from the placeholder/window
    /// initialisers; production code never calls it.
    init(testID: String,
         title: String,
         tooltip: String?,
         iconSymbol: String,
         isDirty: Bool,
         isPlaceholder: Bool,
         supportsPreview: Bool,
         displayMode: TabDisplayMode) {
        self.id = testID
        self.title = title
        self.tooltip = tooltip
        self.iconSymbol = iconSymbol
        self.isDirty = isDirty
        self.isPlaceholder = isPlaceholder
        self.supportsPreview = supportsPreview
        self.displayMode = displayMode
    }
}

// MARK: - Icon Mapping

extension TabModel {

    /// Returns an SF Symbol name appropriate for the given document.
    /// Map is intentionally small — covering the most common file
    /// types we actually render. Defaults to a generic document icon.
    static func iconSymbol(for url: URL?, kind: DocumentKind) -> String {
        if let ext = url?.pathExtension.lowercased(), !ext.isEmpty {
            switch ext {
            case "md", "markdown", "mdown", "mkdn": return "text.alignleft"
            case "swift": return "swift"
            case "json": return "curlybraces"
            case "html", "htm": return "chevron.left.forwardslash.chevron.right"
            case "css", "scss", "less": return "paintbrush"
            case "js", "jsx", "mjs", "cjs", "ts", "tsx": return "curlybraces"
            case "py", "pyw": return "chevron.left.forwardslash.chevron.right"
            case "sh", "bash", "zsh": return "terminal"
            case "txt", "log": return "doc.plaintext"
            case "yml", "yaml", "toml", "ini", "conf", "cfg": return "doc.text"
            default: break
            }
        }
        switch kind {
        case .markdown:                  return "text.alignleft"
        case .code:                      return "chevron.left.forwardslash.chevron.right"
        case .plainText, .untitled:      return "doc.text"
        }
    }
}

// MARK: - Per-tab Display Mode Persistence

extension TabModel {

    /// Reads the display mode for a document.
    ///
    /// **As of Stage 3 of the 013 architectural refactor**, this is a
    /// thin adapter over `EffectiveModeResolver.resolve(...)` — the
    /// pure single-source-of-truth function. Both the visible toggle
    /// and the rendered view consult the same resolver with the same
    /// inputs, making the regression class
    /// (toggle-vs-rendered-view divergence) structurally impossible.
    ///
    /// Decision chain (delegated to `EffectiveModeResolver.resolve`):
    /// 1. **Non-Markdown clamp** — when the document's `documentKind`
    ///    does not support preview (every non-Markdown kind), `.source`
    ///    is returned regardless of any pinned or default override.
    /// 2. **In-memory pin** (`document.preferredDisplayMode`) — set by
    ///    an explicit toggle during the current session, NOT persisted
    ///    to disk.
    /// 3. **The user's global `defaultDisplayMode` preference** (persisted).
    /// 4. `.preview` as the historic fallback when no preference is set.
    ///
    /// **Per-URL persistence is retired.** The legacy
    /// `tabBarDisplayModeByURL` field in settings.json is ignored here.
    /// It caused 5+ consecutive regressions by silently overriding the
    /// user's visible global default. The banned-API test
    /// `HiddenStateBannedAPITests` forbids any production write to that
    /// field outside the canonical migration site in
    /// `EditorioSettings.swift`.
    static func persistedDisplayMode(for document: MarkdownDocument?) -> TabDisplayMode {
        guard let document = document else { return .source }
        return EffectiveModeResolver.resolve(
            documentKind: document.documentKind,
            defaultDisplayMode: SettingsStore.shared.current.defaultDisplayMode,
            preferredDisplayMode: document.preferredDisplayMode,
            previewDisabledForSize: document.markdownPreviewDisabledForSize
        )
    }

    /// Records an explicit per-document display mode toggle during the
    /// current session. The choice is stored in-memory only
    /// (`document.preferredDisplayMode`) and is NOT persisted to disk.
    ///
    /// Cross-session per-URL persistence has been retired
    /// because it caused silent overrides of the user's global default.
    static func persistDisplayMode(_ mode: TabDisplayMode, for document: MarkdownDocument?) {
        guard let document = document else { return }
        document.preferredDisplayMode = mode
    }
}

// MARK: - Truncation

extension TabModel {

    /// Sublime-parity middle truncation: for a very long filename, drop
    /// the middle while preserving the extension. Keeps approximately
    /// `head` characters of the prefix and the full extension. Strings
    /// shorter than `maxLength` are returned unchanged.
    static func middleTruncated(_ filename: String, maxLength: Int = 28) -> String {
        guard filename.count > maxLength else { return filename }
        let nsString = filename as NSString
        let dotRange = nsString.range(of: ".", options: .backwards)
        let ext: String
        let stem: String
        if dotRange.location != NSNotFound {
            ext = nsString.substring(from: dotRange.location)
            stem = nsString.substring(to: dotRange.location)
        } else {
            ext = ""
            stem = filename
        }
        // We need: [head]…[tail][ext] to fit within maxLength.
        let ellipsis = "…"
        let reserved = ext.count + ellipsis.count
        let stemBudget = max(4, maxLength - reserved)
        let head = stemBudget * 2 / 3
        let tail = stemBudget - head
        let stemNS = stem as NSString
        guard stemNS.length > head + tail else { return filename }
        let leading = stemNS.substring(to: head)
        let trailing = stemNS.substring(from: stemNS.length - tail)
        return "\(leading)\(ellipsis)\(trailing)\(ext)"
    }
}
