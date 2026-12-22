//
//  ReadingWidth.swift
//  Editorio
//
//  Long lines are hard to read: the eye loses the start of the next one. The preview keeps
//  its text in a column in the middle. View ▸ Readable Line Width turns that off.
//

import Cocoa

enum ReadingWidth {
    /// The smallest margin, and the only one with the setting off.
    static let margin: CGFloat = 16
    static let topMargin: CGFloat = 20
    /// `lineFragmentPadding` of the text views.
    private static let padding: CGFloat = 5
    /// About 85 characters of the body font.
    private static let columnInEms: CGFloat = 44

    static var isOn: Bool { SettingsStore.shared.current.readableLineWidth ?? true }

    /// Both margins of a pane that is `width` wide.
    static func inset(for width: CGFloat, fontSize: CGFloat, isOn: Bool = Self.isOn) -> NSSize {
        let free = isOn ? floor((width - columnInEms * fontSize) / 2) - padding : 0
        return NSSize(width: max(margin, free), height: topMargin)
    }

    /// What is left for the text.
    static func textWidth(for width: CGFloat, fontSize: CGFloat) -> CGFloat {
        width - 2 * (inset(for: width, fontSize: fontSize).width + padding)
    }
}

extension PreviewViewController {
    /// The size of the body text on screen.
    var shownFontSize: CGFloat { PreferencesManager.shared.fontSize * zoomLevel }

    func updateMargins() {
        var inset = ReadingWidth.inset(for: view.bounds.width, fontSize: shownFontSize)
        // The bar that asks for a folder lies over the top of the text.
        if let bar = view.subviews.first(where: { $0 is ImageFolderAccessBar }), !bar.isHidden { inset.height += ImageFolderAccessBar.height }
        let texts = [textView, largePreviewTextView].compactMap { $0 }.filter { $0.textContainerInset != inset && !$0.isBetweenWidths }
        guard !texts.isEmpty else { return }
        for text in texts { text.textContainerInset = inset }
        hover.hide()
        view.subviews.lazy.compactMap { $0 as? PreviewImageWidthTracker }.first?.schedule()
    }
}

private extension NSTextView {
    /// AppKit can lay out the window while it gives the text view a new width. New margins
    /// at that moment would bring back the old width, and the text would run out of the pane.
    /// `TopKeepingTextView` asks again when the new width is there.
    var isBetweenWidths: Bool {
        guard self is TopKeepingTextView, let clip = enclosingScrollView?.contentView else { return false }
        return frame.width != clip.bounds.width
    }
}

/// View ▸ Readable Line Width.
final class ReadingWidthMenu: NSObject, NSMenuItemValidation {
    static let shared = ReadingWidthMenu()

    func install(in menu: NSMenu) { menu.addTargetedItem("Readable Line Width", #selector(toggle), "", target: self) }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        menuItem.state = ReadingWidth.isOn ? .on : .off
        return true
    }

    @objc func toggle() {
        let isOn = !ReadingWidth.isOn
        try? SettingsStore.shared.update { $0.readableLineWidth = isOn }
        for window in NSApp.windows {
            (window.windowController as? DocumentWindowController)?.contentContainer?.previewViewController?.updateMargins()
        }
    }
}
