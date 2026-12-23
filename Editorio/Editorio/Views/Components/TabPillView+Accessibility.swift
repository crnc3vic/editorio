//
//  TabPillView+Accessibility.swift
//  Editorio
//
//  A tab and the Source and Preview switch, for VoiceOver.
//

import AppKit

extension TabPillView {
    override func accessibilityPerformPress() -> Bool {
        switch kind {
        case .tab(let tab): delegate?.tabPillView(self, didActivateTab: tab)
        case .modeToggle(let mode): delegate?.tabPillView(self, didActivateModeToggle: mode)
        }
        return true
    }

    func updateAccessibility() {
        setAccessibilityElement(true)
        setAccessibilityRole(.radioButton)
        setAccessibilityValue(isActive ? 1 : 0)
        switch kind {
        case .tab(let tab):
            setAccessibilitySubrole(.tabButtonSubrole)
            var components: [String] = ["Tab", tab.title]
            if tab.isDirty { components.append("dirty") }
            components.append(isActive ? "active" : "inactive")
            setAccessibilityLabel(components.joined(separator: ", "))
        case .modeToggle(let mode):
            let modeName = (mode == .preview) ? "Preview" : "Source"
            // Spec §16: "Display mode, Source, selected" pattern.
            let state = isActive ? "selected" : "not selected"
            setAccessibilityLabel("Display mode, \(modeName), \(state)")
        }
    }
}
