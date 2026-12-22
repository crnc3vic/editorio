//
//  ThemeManager+Default.swift
//  Editorio
//
//  The theme people get when they have not picked one.
//

import Foundation

extension ThemeManager {
    /// The default theme, as a pair for dark and light. Dark comes first: each variant names the
    /// other as its pair, so with "Follow System Appearance" on (its registered default) the Mac's
    /// appearance picks the variant.
    static let defaultDarkID = "heather-dark"
    static let defaultLightID = "heather-light"

    /// The pair that was the default up to version 7.1, and what takes its place.
    private static let replacedDefaults = ["default-dark": defaultDarkID, "default-light": defaultLightID]

    /// Set when this Mac has had the change to the present default.
    static let defaultMoveKey = "EditorioTextMovedToHeatherTheme"

    /// First launch: select the default theme. A Mac on the old default moves to the new one, once:
    /// the old pair stays in the list, and a person who goes back to it keeps it. A theme that
    /// somebody picked stays, and so does "Follow System Appearance".
    func performMigrationIfNeeded() {
        let prefs = PreferencesManager.shared, defaults = UserDefaults.standard
        guard let selected = prefs.selectedThemeID else {
            prefs.selectedThemeID = Self.defaultDarkID
            defaults.set(true, forKey: Self.defaultMoveKey)
            return
        }
        guard !defaults.bool(forKey: Self.defaultMoveKey) else { return }
        defaults.set(true, forKey: Self.defaultMoveKey)
        // A person's own theme file can have the old default's name: that is a pick too.
        guard let new = Self.replacedDefaults[selected], registry[new] != nil, registry[selected]?.isBundled != false else { return }
        prefs.selectedThemeID = new
    }
}
