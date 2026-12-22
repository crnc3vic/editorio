//
//  PreviewViewController+Interaction.swift
//  Editorio
//
//  The preview answers the hand: a click on a link or a task, a key that starts
//  editing at the place that was clicked, the context menu. Both preview text
//  views (small and large documents) report here, through their delegate.
//

import Cocoa

/// The delegate of a text view that shows a preview.
protocol PreviewInteraction: AnyObject {
    /// After the mouse button came up without a drag.
    func previewClicked(at point: NSPoint, in view: NSTextView)
    /// True when the key was used.
    func previewTyped(_ event: NSEvent) -> Bool
    func previewMenu(for event: NSEvent, in view: NSTextView) -> NSMenu
    /// Copies the selection with its formatting. False when that is not possible.
    func previewCopy(from view: NSTextView) -> Bool
}

extension NSTextView {
    var previewInteraction: PreviewInteraction? { delegate as? PreviewInteraction }

    /// The character drawn at `point`, not merely the nearest one.
    func character(at point: NSPoint) -> Int? {
        guard let window, let length = textStorage?.length, length > 0 else { return nil }
        let nearest = characterIndexForInsertion(at: point)
        for index in [nearest, nearest - 1] where index >= 0 && index < length {
            let screen = firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil)
            let rect = convert(window.convertFromScreen(screen), from: nil)
            if rect.width > 0, rect.insetBy(dx: -1, dy: -2).contains(point) { return index }
        }
        return nil
    }

    /// Runs AppKit's own handling of a press and tells whether the text was only clicked, not selected.
    func wasPlainClick(_ event: NSEvent, _ track: () -> Void) -> Bool {
        track()
        return event.clickCount == 1 && selectedRange().length == 0
            && event.modifierFlags.isDisjoint(with: [.shift, .control, .option])
    }
}

/// What the preview shows at a place.
enum PreviewTarget: Equatable {
    case link(String, text: String)
    case task(Int, isChecked: Bool)

    init?(in text: NSAttributedString, at index: Int) {
        if let number = text.attribute(.editorioTask, at: index, effectiveRange: nil) as? NSNumber {
            let isChecked = (text.string as NSString).substring(with: NSRange(location: index, length: 1)) != "☐"
            self = .task(number.intValue, isChecked: isChecked)
            return
        }
        var range = NSRange()
        let whole = NSRange(location: 0, length: text.length)
        guard let link = text.attribute(.editorioLinkURL, at: index, longestEffectiveRange: &range, in: whole) as? String else { return nil }
        self = .link(link, text: (text.string as NSString).substring(with: range))
    }
}

extension PreviewViewController: NSTextViewDelegate, PreviewInteraction {
    var container: ContentContainerViewController? { parent as? ContentContainerViewController }

    /// The link or task drawn at `point`.
    func target(at point: NSPoint, in view: NSTextView) -> PreviewTarget? {
        guard let text = view.textStorage, let index = view.character(at: point) else { return nil }
        return PreviewTarget(in: text, at: index)
    }

    func previewClicked(at point: NSPoint, in view: NSTextView) {
        switch target(at: point, in: view) {
        case .link(let link, let text): openLink(link, text: text)
        case .task(let number, let isChecked): container?.toggleTask(number, isChecked: isChecked)
        case nil: hasChosenPlace = true
        }
    }

    func previewCopy(from view: NSTextView) -> Bool {
        let range = view.selectedRange()
        // Not the text on screen: that one is as large as the zoom makes it.
        guard let text = unzoomedContent, range.length > 0, NSMaxRange(range) <= text.length else { return false }
        RichCopy.write(text.attributedSubstring(from: range), to: .general)
        return true
    }

    // MARK: Typing

    func previewTyped(_ event: NSEvent) -> Bool {
        guard Self.startsEditing(event) else { return false }
        let isReturn = event.keyCode == 36 || event.keyCode == 76
        guard hasChosenPlace || visibleTextView.selectedRange().length > 0 || isReturn || visibleTextView.string.isEmpty else {
            container?.statusBar?.showFlashMessage("Click where you want to write, then type.", duration: 4)
            return true
        }
        container?.startEditing(at: visibleTextView.selectedRange(), typing: isReturn ? nil : event)
        return true
    }

    /// A key that writes text, or Return. Not Space, which turns the page, and no shortcut.
    static func startsEditing(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.isDisjoint(with: [.command, .control]) else { return false }
        if event.keyCode == 36 || event.keyCode == 76 { return event.modifierFlags.isDisjoint(with: [.shift, .option]) }
        guard let text = event.characters else { return false }
        // A dead key (´ on a German keyboard) has no characters yet.
        guard let first = text.unicodeScalars.first else { return true }
        return !first.properties.isWhitespace && first.properties.generalCategory != .control
            && !(0xF700...0xF8FF).contains(first.value)
    }

    // MARK: Menu

    func previewMenu(for event: NSEvent, in view: NSTextView) -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: @escaping () -> Void) { menu.addItem(ActionMenuItem(title, action)) }
        let point = view.convert(event.locationInWindow, from: nil)
        let index = view.character(at: point)
        if let index, let text = view.textStorage {
            if case .link(let link, let title) = PreviewTarget(in: text, at: index) {
                add("Open Link") { [weak self] in self?.openLink(link, text: title) }
                add("Copy Link") { NSPasteboard.general.setPlainText(link) }
                menu.addItem(.separator())
            }
            if let code = text.attribute(.editorioCode, at: index, effectiveRange: nil) as? CodeSource {
                add("Copy Code Block") { NSPasteboard.general.setPlainText(code.copied) }
                menu.addItem(.separator())
            }
        }
        let copy = NSMenuItem(title: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "")
        copy.target = view
        menu.addItem(copy)
        add("Copy as HTML") { [weak self] in self?.container?.copyAsHTML() }
        let all = NSMenuItem(title: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "")
        all.target = view
        menu.addItem(all)
        menu.addItem(.separator())
        let place = view.selectedRange().length > 0 ? view.selectedRange()
            : NSRange(location: view.characterIndexForInsertion(at: point), length: 0)
        add("Edit Here") { [weak self] in self?.container?.startEditing(at: place, typing: nil) }
        return menu
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let run: () -> Void

    init(_ title: String, _ run: @escaping () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(runAction), keyEquivalent: "")
        target = self
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    @objc private func runAction() { run() }
}

extension NSPasteboard {
    /// The text when it is short enough to be an address. A large one never becomes a second copy in memory.
    var shortText: String? {
        guard let data = data(forType: .string), data.count < 8_192 else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func setPlainText(_ text: String) {
        clearContents()
        setString(text, forType: .string)
    }
}
