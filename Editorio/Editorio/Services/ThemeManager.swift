//
//  ThemeManager.swift
//  Editorio
//
//  Created on 2026-02-01.
//

import Cocoa
import os.log

// MARK: - Notifications

/// Notification posted when the active theme changes.
extension Notification.Name {
    static let themeDidChange = Notification.Name("EditorioTextThemeDidChange")
    static let themeRegistryDidChange = Notification.Name("EditorioTextThemeRegistryDidChange")
}

// MARK: - Error Types

/// Errors that can occur during theme import.
enum ThemeImportError: Error {
    /// The source file could not be read.
    case fileNotReadable
    /// CSS parsing produced errors.
    case parseError([ThemeParseError])
    /// File copy to user themes directory failed.
    case copyFailed(Error)
    /// A theme with the same ID already exists (provides the conflicting ID).
    case duplicateID(String)
}

/// Errors that can occur during theme deletion.
enum ThemeDeletionError: Error {
    /// Attempted to delete a bundled (read-only) theme.
    case cannotDeleteBundledTheme
    /// File removal failed.
    case removalFailed(Error)
}

// MARK: - ThemeManager

/// Manages application themes and appearance.
/// Handles discovery, caching, selection, file watching, import/export.
class ThemeManager {
    
    // MARK: - Singleton
    
    static let shared = ThemeManager()
    
    // MARK: - Logging
    
    private static let log = OSLog(subsystem: "com.editorio.app", category: "ThemeManager")
    
    // MARK: - Current Theme
    
    /// The currently active, fully resolved theme.
    /// Existing call sites read this property — contract is unchanged.
    private(set) var currentTheme: Theme
    
    // MARK: - Theme Registry
    
    /// All discovered theme descriptors, keyed by ID.
    /// Populated during discovery, never empty (always has bundled themes or fallback).
    private(set) var registry: [String: ThemeDescriptor] = [:]
    
    /// Ordered list of descriptors for grid display.
    /// Active theme first, then bundled alphabetical, then user alphabetical.
    var orderedDescriptors: [ThemeDescriptor] {
        let activeID = resolveEffectiveThemeID()
        var active: [ThemeDescriptor] = []
        var bundled: [ThemeDescriptor] = []
        var user: [ThemeDescriptor] = []
        
        for descriptor in registry.values {
            if descriptor.id == activeID {
                active.append(descriptor)
            } else if descriptor.isBundled {
                bundled.append(descriptor)
            } else {
                user.append(descriptor)
            }
        }
        
        bundled.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        user.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        
        return active + bundled + user
    }
    
    // MARK: - Theme Cache
    
    /// Parsed themes, keyed by descriptor ID. Lazily populated.
    private var themeCache: [String: Theme] = [:]
    
    // MARK: - File Watching
    
    /// File system watcher for the user themes directory.
    private var fileWatcher: DispatchSourceFileSystemObject?
    private var watchedDirectoryFD: Int32 = -1
    
    /// Debounce work item for file watcher events.
    private var fileWatcherDebounceWork: DispatchWorkItem?
    
    // MARK: - System Appearance
    
    private var appearanceObserver: NSKeyValueObservation?
    
    /// Debounce timer for appearance changes.
    private var appearanceChangeTimer: Timer?
    private let appearanceChangeDebounce: TimeInterval = 0.1
    
    /// Whether "Follow System Appearance" is enabled.
    /// Reads from / writes to PreferencesManager.
    var isFollowingSystemAppearance: Bool {
        get { PreferencesManager.shared.followSystemAppearance }
        set {
            PreferencesManager.shared.followSystemAppearance = newValue
            if newValue {
                reevaluateSystemAppearance()
            }
        }
    }
    
    // MARK: - Initialization
    
    private init() {
        // 1. Start with hardcoded theme (guarantees currentTheme is never nil)
        currentTheme = ThemeManager.themeForCurrentAppearance()
        
        // 2. Discover all theme files
        discoverThemes()
        
        // 3. Migration: set defaults on first launch
        performMigrationIfNeeded()
        
        // 4. Load effective theme (may fail if bundle doesn't have themes)
        let effectiveID = resolveEffectiveThemeID()
        if let theme = loadTheme(for: effectiveID) {
            currentTheme = theme
        }
        
        // 5. Start file watcher on user themes directory
        startFileWatcher()
        
        // 6. Observe system appearance changes
        appearanceObserver = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in
            self?.scheduleAppearanceChange()
        }
    }
    
    // MARK: - Migration
    
    /// Performs first-launch migration from the old hardcoded theme system.
    /// If no selectedThemeID is stored, defaults to "default-dark" with follow system ON.
    ///
    /// **UX-10 fix (2026-08-24):** this used to *write*
    /// `followSystemAppearance = false` here, clobbering the registered
    /// default of `true` (PreferencesManager.registerDefaults) on every fresh
    /// install — so a brand-new user in system Dark Mode got a light window
    /// and byte-identical light/dark screenshots
    /// (found in UI testing). Only the theme *identity*
    /// is migration's business; whether to track the system is the user's
    /// preference and its default belongs in exactly one place. `default-dark`
    /// declares `Pair: default-light`, so with follow-system ON
    /// `resolveEffectiveThemeID()` picks the correct variant either way.
    ///
    /// Scope note: users who already ran the old migration have `false`
    /// persisted. They keep it — a re-migration would silently overwrite a
    /// setting some of them chose deliberately, and there is no stored signal
    /// distinguishing "migration wrote this" from "user unchecked this".
    private func performMigrationIfNeeded() {
        let prefs = PreferencesManager.shared

        if prefs.selectedThemeID == nil {
            // First launch with new theme system
            prefs.selectedThemeID = "default-dark"

            os_log(.info, log: ThemeManager.log, "Theme migration: set default-dark; follow-system left at its registered default")
        }
    }
    
    // MARK: - Theme Discovery
    
    /// Scans bundled and user theme directories, populates registry.
    /// Called once during init, and again when file watcher fires.
    func discoverThemes() {
        var newRegistry: [String: ThemeDescriptor] = [:]
        
        // 1. Bundled themes
        if let bundledURL = Bundle.main.resourceURL?.appendingPathComponent("Themes") {
            let bundledFiles = (try? FileManager.default.contentsOfDirectory(
                at: bundledURL,
                includingPropertiesForKeys: nil
            )) ?? []
            
            for fileURL in bundledFiles where fileURL.pathExtension == "editorio-theme" {
                // Skip template file
                if fileURL.lastPathComponent.hasPrefix("_") { continue }
                
                if let descriptor = createDescriptor(from: fileURL, isBundled: true) {
                    newRegistry[descriptor.id] = descriptor
                }
            }
        }
        
        // 2. User themes
        let userThemesURL = userThemesDirectoryURL()
        ensureDirectoryExists(userThemesURL)
        
        let userFiles = (try? FileManager.default.contentsOfDirectory(
            at: userThemesURL,
            includingPropertiesForKeys: nil
        )) ?? []
        
        for fileURL in userFiles where fileURL.pathExtension == "editorio-theme" {
            // Skip template file
            if fileURL.lastPathComponent.hasPrefix("_") { continue }
            
            if let descriptor = createDescriptor(from: fileURL, isBundled: false) {
                // User themes can override bundled themes with same ID
                newRegistry[descriptor.id] = descriptor
            }
        }
        
        registry = newRegistry
    }
    
    /// Creates a ThemeDescriptor from a CSS file URL using fast header-only parsing.
    /// - Parameters:
    ///   - fileURL: URL of the .editorio-theme file.
    ///   - isBundled: Whether this theme is bundled (read-only).
    /// - Returns: A ThemeDescriptor, or nil if the file cannot be parsed.
    func createDescriptor(from fileURL: URL, isBundled: Bool) -> ThemeDescriptor? {
        guard let cssString = try? String(contentsOf: fileURL, encoding: .utf8) else {
            os_log(.error, log: ThemeManager.log, "Cannot read theme file: %{public}@", fileURL.path)
            return nil
        }
        
        let header = CSSThemeParser.parseHeader(cssString: cssString)
        
        guard let name = header.name, !name.isEmpty else {
            os_log(.error, log: ThemeManager.log, "Theme file missing name: %{public}@", fileURL.path)
            return nil
        }
        
        guard let appearanceStr = header.appearance,
              let appearance = ThemeAppearance(rawValue: appearanceStr) else {
            os_log(.error, log: ThemeManager.log, "Theme file missing/invalid appearance: %{public}@", fileURL.path)
            return nil
        }
        
        let previewColors = CSSThemeParser.extractPreviewColors(cssString: cssString) ?? []
        let id = fileURL.deletingPathExtension().lastPathComponent
        
        return ThemeDescriptor(
            id: id,
            name: name,
            author: header.author ?? "Unknown",
            version: header.version ?? "1.0",
            appearance: appearance,
            previewColors: previewColors,
            cssFileURL: fileURL,
            isBundled: isBundled,
            pairedThemeID: header.pairedThemeID
        )
    }
    
    // MARK: - Lazy Loading
    
    /// Returns the fully parsed Theme for a descriptor. Uses cache.
    /// Parses CSS on first access; subsequent calls return cached value.
    /// - Parameter descriptorID: The theme descriptor ID.
    /// - Returns: The resolved Theme, or nil if parsing fails.
    func loadTheme(for descriptorID: String) -> Theme? {
        // Handle custom theme (not file-backed)
        if descriptorID == ThemeManager.customThemeID {
            return loadCustomTheme()
        }
        
        // Check cache first
        if let cached = themeCache[descriptorID] {
            return cached
        }
        
        // Find descriptor
        guard let descriptor = registry[descriptorID] else {
            os_log(.error, log: ThemeManager.log, "No descriptor found for theme ID: %{public}@", descriptorID)
            return nil
        }
        
        // Read and parse CSS
        guard let cssString = try? String(contentsOf: descriptor.cssFileURL, encoding: .utf8) else {
            os_log(.error, log: ThemeManager.log, "Cannot read CSS for theme: %{public}@", descriptorID)
            return nil
        }
        
        switch CSSThemeParser.parse(cssString: cssString, themeID: descriptorID) {
        case .success(let theme):
            themeCache[descriptorID] = theme
            return theme
        case .failure(let failure):
            for error in failure.errors {
                os_log(.error, log: ThemeManager.log, "Theme parse error in '%{public}@': %{public}@",
                       descriptorID, error.description)
            }
            return nil
        }
    }
    
    // MARK: - Theme Selection
    
    /// Applies a theme by descriptor ID. Persists selection.
    /// - Parameter descriptorID: ID of the theme to apply.
    func applyTheme(descriptorID: String) {
        guard let theme = loadTheme(for: descriptorID) else {
            os_log(.error, log: ThemeManager.log, "Failed to load theme for apply: %{public}@", descriptorID)
            return
        }
        
        PreferencesManager.shared.selectedThemeID = descriptorID
        
        guard theme.name != currentTheme.name || theme.id != currentTheme.id else { return }
        
        currentTheme = theme
        invalidateAllCaches()
        notifyThemeChange()
    }
    
    /// The effective theme ID considering Follow System Appearance.
    /// If follow system is ON and the selected theme has a paired variant,
    /// returns the appropriate variant for the current system appearance.
    var effectiveThemeID: String {
        return resolveEffectiveThemeID()
    }
    
    /// Internal resolution of effective theme ID.
    private func resolveEffectiveThemeID() -> String {
        let prefs = PreferencesManager.shared
        let selectedID = prefs.selectedThemeID ?? "default-dark"
        
        guard prefs.followSystemAppearance else {
            return selectedID
        }
        
        // Check if the selected theme has a paired variant
        guard let descriptor = registry[selectedID],
              let pairedID = descriptor.pairedThemeID,
              registry[pairedID] != nil else {
            return selectedID
        }
        
        // Determine current system appearance
        let isDark = ThemeManager.systemAppearanceIsDark()
        
        // If the selected theme's appearance matches the system, use it
        if (isDark && descriptor.appearance == .dark) || (!isDark && descriptor.appearance == .light) {
            return selectedID
        }
        
        // Otherwise, use the paired variant
        return pairedID
    }
    
    // MARK: - System Appearance
    
    /// Returns whether the current system appearance is dark.
    static func systemAppearanceIsDark() -> Bool {
        let appearance = NSApp.effectiveAppearance
        return appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }
    
    /// Returns the appropriate hardcoded theme for the current system appearance.
    private static func themeForCurrentAppearance() -> Theme {
        return systemAppearanceIsDark() ? Theme.dark : Theme.light
    }
    
    /// Schedules appearance change handling with debouncing.
    private func scheduleAppearanceChange() {
        appearanceChangeTimer?.invalidate()
        appearanceChangeTimer = Timer.scheduledTimer(
            withTimeInterval: appearanceChangeDebounce,
            repeats: false
        ) { [weak self] _ in
            self?.reevaluateSystemAppearance()
        }
    }
    
    /// Re-evaluates effective theme after system appearance changes.
    /// Called by the existing appearance observer.
    func reevaluateSystemAppearance() {
        let effectiveID = resolveEffectiveThemeID()
        
        // Try loading the CSS theme
        if let theme = loadTheme(for: effectiveID) {
            guard theme.name != currentTheme.name || theme.id != currentTheme.id else { return }
            currentTheme = theme
            invalidateAllCaches()
            notifyThemeChange()
        } else {
            // Fallback to hardcoded themes
            let newTheme = ThemeManager.themeForCurrentAppearance()
            guard newTheme.name != currentTheme.name else { return }
            currentTheme = newTheme
            invalidateAllCaches()
            notifyThemeChange()
        }
    }
    
    // MARK: - Cache Management
    
    /// Invalidates all performance caches when theme changes.
    private func invalidateAllCaches() {
        MarkdownRenderer.invalidateCache()
    }
    
    /// Invalidates cache entries for user (non-bundled) themes.
    private func invalidateUserThemeCache() {
        let userIDs = registry.filter { !$0.value.isBundled }.map { $0.key }
        for id in userIDs {
            themeCache.removeValue(forKey: id)
        }
    }
    
    /// Notifies observers of theme change.
    private func notifyThemeChange() {
        NotificationCenter.default.post(name: .themeDidChange, object: self)
    }
    
    // MARK: - Manual Theme Selection (Backward Compatible)
    
    /// Sets a specific theme, overriding system appearance.
    /// Preserves backward compatibility with existing call sites.
    func setTheme(_ theme: Theme) {
        guard theme.name != currentTheme.name || theme.id != currentTheme.id else { return }
        
        currentTheme = theme
        invalidateAllCaches()
        notifyThemeChange()
    }
    
    /// Resets to follow system appearance.
    /// Preserves backward compatibility with existing call sites.
    func followSystemAppearance() {
        isFollowingSystemAppearance = true
        reevaluateSystemAppearance()
    }
    
    // MARK: - File Watching
    
    /// Starts watching the user themes directory for changes.
    private func startFileWatcher() {
        let userDir = userThemesDirectoryURL()
        ensureDirectoryExists(userDir)
        
        let fd = open(userDir.path, O_EVTONLY)
        guard fd >= 0 else {
            os_log(.error, log: ThemeManager.log, "Cannot open user themes directory for watching: %{public}@", userDir.path)
            return
        }
        watchedDirectoryFD = fd
        
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .rename, .delete],
            queue: DispatchQueue.global(qos: .utility)
        )
        
        source.setEventHandler { [weak self] in
            guard let self = self else { return }
            
            // Cancel any pending debounce
            self.fileWatcherDebounceWork?.cancel()
            
            // Debounce: wait 200ms for file writes to settle
            let work = DispatchWorkItem { [weak self] in
                guard let self = self else { return }
                
                // Invalidate cache for user themes
                self.invalidateUserThemeCache()
                
                // Re-discover
                self.discoverThemes()
                
                // If the active theme was a user theme that was modified, reload it
                if let selectedID = PreferencesManager.shared.selectedThemeID,
                   let descriptor = self.registry[selectedID],
                   !descriptor.isBundled {
                    self.themeCache.removeValue(forKey: selectedID)
                    let effectiveID = self.resolveEffectiveThemeID()
                    if let reloaded = self.loadTheme(for: effectiveID) {
                        self.currentTheme = reloaded
                        self.invalidateAllCaches()
                        self.notifyThemeChange()
                    }
                }
                
                // Notify the Preferences UI to refresh the grid
                NotificationCenter.default.post(name: .themeRegistryDidChange, object: self)
            }
            self.fileWatcherDebounceWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
        }
        
        source.setCancelHandler { [fd] in
            close(fd)
        }
        
        source.resume()
        fileWatcher = source
    }
    
    /// Stops the file watcher.
    private func stopFileWatcher() {
        fileWatcher?.cancel()
        fileWatcher = nil
        // Note: fd is closed by the cancel handler
        watchedDirectoryFD = -1
    }
    
    // MARK: - Import / Export
    
    /// Validates and imports a theme file into the user themes directory.
    /// - Parameter sourceURL: URL of the .editorio-theme file.
    /// - Returns: Result with the new ThemeDescriptor on success.
    func importTheme(from sourceURL: URL) -> Result<ThemeDescriptor, ThemeImportError> {
        // Read the source file
        guard let cssString = try? String(contentsOf: sourceURL, encoding: .utf8) else {
            return .failure(.fileNotReadable)
        }
        
        // Validate by parsing
        let themeID = sourceURL.deletingPathExtension().lastPathComponent
        switch CSSThemeParser.parse(cssString: cssString, themeID: themeID) {
        case .success:
            break
        case .failure(let failure):
            return .failure(.parseError(failure.errors))
        }
        
        // Determine destination filename, handling duplicates
        let userDir = userThemesDirectoryURL()
        ensureDirectoryExists(userDir)
        
        var destinationFilename = sanitizeFilename(sourceURL.lastPathComponent)
        var destinationURL = userDir.appendingPathComponent(destinationFilename)
        var counter = 1
        
        while FileManager.default.fileExists(atPath: destinationURL.path) {
            let stem = (destinationFilename as NSString).deletingPathExtension
            destinationFilename = "\(stem)-\(counter).editorio-theme"
            destinationURL = userDir.appendingPathComponent(destinationFilename)
            counter += 1
        }
        
        // Copy file
        do {
            try FileManager.default.copyItem(at: sourceURL, to: destinationURL)
        } catch {
            return .failure(.copyFailed(error))
        }
        
        // Re-discover and return the new descriptor
        discoverThemes()
        
        let newID = destinationURL.deletingPathExtension().lastPathComponent
        if let descriptor = registry[newID] {
            NotificationCenter.default.post(name: .themeRegistryDidChange, object: self)
            return .success(descriptor)
        }
        
        return .failure(.fileNotReadable)
    }
    
    /// Exports a theme to a destination URL.
    /// - Parameters:
    ///   - descriptorID: The theme to export.
    ///   - destinationURL: Where to write the file.
    func exportTheme(descriptorID: String, to destinationURL: URL) throws {
        guard let descriptor = registry[descriptorID] else {
            throw NSError(
                domain: "ThemeManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Theme not found: \(descriptorID)"]
            )
        }
        
        try FileManager.default.copyItem(at: descriptor.cssFileURL, to: destinationURL)
    }
    
    /// Creates a new theme from the built-in template in the user themes directory.
    /// - Parameter filename: Desired filename (without extension).
    /// - Returns: URL of the created file.
    func createFromTemplate(filename: String) throws -> URL {
        let userDir = userThemesDirectoryURL()
        ensureDirectoryExists(userDir)
        
        let destinationURL = userDir.appendingPathComponent("\(filename).editorio-theme")
        
        // Find the template in the bundle
        if let templateURL = Bundle.main.resourceURL?
            .appendingPathComponent("Themes")
            .appendingPathComponent("_template.editorio-theme"),
           FileManager.default.fileExists(atPath: templateURL.path) {
            try FileManager.default.copyItem(at: templateURL, to: destinationURL)
        } else {
            // If template isn't in bundle, create a minimal template
            let minimalCSS = """
            /* Editorio Theme: \(filename) */
            /* Author: User */
            /* Version: 1.0 */
            /* Appearance: dark */
            
            :root {
                --bn-background: #1E1E2E;
                --bn-text: #CDD6F4;
                --bn-heading: #F5E0DC;
                --bn-link: #89B4FA;
                --bn-code-bg: #313244;
                --bn-code-text: #F38BA8;
                --bn-blockquote: #9399B2;
                --bn-separator: #45475A;
            }
            """
            try minimalCSS.write(to: destinationURL, atomically: true, encoding: .utf8)
        }
        
        discoverThemes()
        NotificationCenter.default.post(name: .themeRegistryDidChange, object: self)
        
        return destinationURL
    }
    
    /// Duplicates a theme into the user themes directory.
    /// - Parameter descriptorID: The theme to duplicate.
    /// - Returns: The new ThemeDescriptor.
    func duplicateTheme(descriptorID: String) throws -> ThemeDescriptor {
        guard let descriptor = registry[descriptorID] else {
            throw NSError(
                domain: "ThemeManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Theme not found: \(descriptorID)"]
            )
        }
        
        let userDir = userThemesDirectoryURL()
        ensureDirectoryExists(userDir)
        
        // Generate unique filename with "-copy" suffix
        var copyName = "\(descriptorID)-copy"
        var destinationURL = userDir.appendingPathComponent("\(copyName).editorio-theme")
        var counter = 1
        
        while FileManager.default.fileExists(atPath: destinationURL.path) {
            copyName = "\(descriptorID)-copy-\(counter)"
            destinationURL = userDir.appendingPathComponent("\(copyName).editorio-theme")
            counter += 1
        }
        
        try FileManager.default.copyItem(at: descriptor.cssFileURL, to: destinationURL)
        
        discoverThemes()
        NotificationCenter.default.post(name: .themeRegistryDidChange, object: self)
        
        guard let newDescriptor = registry[copyName] else {
            throw NSError(
                domain: "ThemeManager",
                code: 2,
                userInfo: [NSLocalizedDescriptionKey: "Failed to create descriptor for duplicated theme"]
            )
        }
        
        return newDescriptor
    }
    
    // MARK: - Deletion
    
    /// Deletes a user theme. Bundled themes cannot be deleted.
    /// If the deleted theme was active, falls back to default based on system appearance.
    /// - Parameter descriptorID: The user theme to delete.
    func deleteTheme(descriptorID: String) throws {
        guard let descriptor = registry[descriptorID] else {
            throw NSError(
                domain: "ThemeManager",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Theme not found: \(descriptorID)"]
            )
        }
        
        guard !descriptor.isBundled else {
            throw ThemeDeletionError.cannotDeleteBundledTheme
        }
        
        // Remove from file system
        do {
            try FileManager.default.removeItem(at: descriptor.cssFileURL)
        } catch {
            throw ThemeDeletionError.removalFailed(error)
        }
        
        // Remove from cache
        themeCache.removeValue(forKey: descriptorID)
        
        // If deleted theme was active, fall back to default
        let effectiveID = resolveEffectiveThemeID()
        if effectiveID == descriptorID || PreferencesManager.shared.selectedThemeID == descriptorID {
            let isDark = ThemeManager.systemAppearanceIsDark()
            let fallbackID = isDark ? "default-dark" : "default-light"
            PreferencesManager.shared.selectedThemeID = fallbackID
        }
        
        // Re-discover
        discoverThemes()
        
        // Reload active theme if it was the deleted one
        let newEffectiveID = resolveEffectiveThemeID()
        if let theme = loadTheme(for: newEffectiveID) {
            currentTheme = theme
            invalidateAllCaches()
            notifyThemeChange()
        } else {
            // Ultimate fallback
            currentTheme = ThemeManager.themeForCurrentAppearance()
            invalidateAllCaches()
            notifyThemeChange()
        }
        
        NotificationCenter.default.post(name: .themeRegistryDidChange, object: self)
    }
    
    // MARK: - Custom Theme
    
    /// The special ID used for the custom background theme.
    static let customThemeID = "custom"
    
    /// Generates a custom theme from a user-chosen background color.
    /// Automatically selects light or dark text palette based on background luminance,
    /// unless the user has explicitly chosen a text mode.
    /// - Parameters:
    ///   - backgroundColor: The user-chosen background color.
    ///   - textMode: "light", "dark", or "auto" (determined by luminance).
    /// - Returns: A fully resolved Theme.
    func generateCustomTheme(backgroundColor: NSColor, textMode: String) -> Theme {
        let useLightText: Bool
        switch textMode {
        case "light":
            useLightText = true
        case "dark":
            useLightText = false
        default: // "auto"
            useLightText = backgroundColor.isDark
        }
        
        if useLightText {
            return Theme.customWithLightText(backgroundColor: backgroundColor)
        } else {
            return Theme.customWithDarkText(backgroundColor: backgroundColor)
        }
    }
    
    /// Applies a custom theme with the given background color and text mode.
    /// Persists the choices in PreferencesManager.
    func applyCustomTheme(backgroundColor: NSColor, textMode: String) {
        let prefs = PreferencesManager.shared
        prefs.selectedThemeID = ThemeManager.customThemeID
        prefs.customBackgroundColorHex = backgroundColor.hexString
        prefs.customTextMode = textMode
        
        let theme = generateCustomTheme(backgroundColor: backgroundColor, textMode: textMode)
        currentTheme = theme
        invalidateAllCaches()
        notifyThemeChange()
    }
    
    /// Loads the custom theme from persisted preferences.
    /// Returns nil if no custom background has been set.
    func loadCustomTheme() -> Theme? {
        guard let hexString = PreferencesManager.shared.customBackgroundColorHex,
              let bgColor = NSColor(hex: hexString) else {
            return nil
        }
        let textMode = PreferencesManager.shared.customTextMode
        return generateCustomTheme(backgroundColor: bgColor, textMode: textMode)
    }
    
    // MARK: - Directory Helpers
    
    /// Returns the URL for the user themes directory.
    /// Path: ~/Library/Application Support/Editorio/Themes/
    func userThemesDirectoryURL() -> URL {
        let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first!
        return appSupport
            .appendingPathComponent("Editorio")
            .appendingPathComponent("Themes")
    }
    
    /// Sanitizes a filename to allow only safe characters.
    private func sanitizeFilename(_ name: String) -> String {
        let baseName = (name as NSString).deletingPathExtension
        let ext = (name as NSString).pathExtension
        
        // Allow only alphanumeric, hyphens, underscores, spaces
        let sanitized = baseName
            .components(separatedBy: CharacterSet.alphanumerics
                .union(CharacterSet(charactersIn: "-_ ")).inverted)
            .joined()
        
        let finalName = sanitized.isEmpty ? "imported-theme" : sanitized
        return ext.isEmpty ? finalName : "\(finalName).\(ext)"
    }

    /// Creates the directory at the given URL if it doesn't exist, with owner-only permissions.
    private func ensureDirectoryExists(_ url: URL) {
        if !FileManager.default.fileExists(atPath: url.path) {
            try? FileManager.default.createDirectory(
                at: url,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        }
    }
    
    // MARK: - Cleanup
    
    deinit {
        appearanceChangeTimer?.invalidate()
        stopFileWatcher()
    }
}
