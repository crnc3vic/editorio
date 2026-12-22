//
//  PreviewHover.swift
//  Editorio
//
//  What follows the pointer in the preview: a hand over links and tasks, and a
//  Copy button on the code block under it.
//

import Cocoa

final class PreviewHover: NSResponder {
    private unowned let preview: PreviewViewController
    private(set) var shown: CodeSource?

    private(set) lazy var button: NSButton = {
        let button = NSButton(title: "Copy", target: self, action: #selector(copyCode))
        button.image = NSImage(systemSymbolName: "doc.on.doc", accessibilityDescription: nil)
        button.imagePosition = .imageLeading
        button.controlSize = .small
        button.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        button.bezelStyle = .rounded
        button.refusesFirstResponder = true
        button.toolTip = "Copy this code block"
        button.setAccessibilityLabel("Copy code block")
        button.isHidden = true
        return button
    }()

    init(_ preview: PreviewViewController) {
        self.preview = preview
        super.init()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func install() {
        preview.view.addTrackingArea(NSTrackingArea(
            rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    func hide() {
        guard shown != nil else { return }
        shown = nil
        button.isHidden = true
    }

    func contentDidChange() { hide() }

    override func mouseEntered(with event: NSEvent) { mouseMoved(with: event) }
    override func mouseExited(with event: NSEvent) { hide() }

    override func mouseMoved(with event: NSEvent) {
        if !button.isHidden, button.frame.contains(preview.view.convert(event.locationInWindow, from: nil)) {
            NSCursor.arrow.set()
            return
        }
        let view = preview.visibleTextView
        let point = view.convert(event.locationInWindow, from: nil)
        // Something lies over the text: the folder bar, the find bar.
        guard let content = event.window?.contentView,
              let hit = content.hitTest(content.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow),
              hit === view else { return hide() }
        (preview.target(at: point, in: view) == nil ? NSCursor.iBeam : NSCursor.pointingHand).set()
        showButton(at: point, in: view)
    }

    /// Shows the button on the code block in the line at `point`, at its top or at the top of the pane.
    func showButton(at point: NSPoint, in view: NSTextView) {
        guard let text = view.textStorage, text.length > 0, let window = view.window else { return hide() }
        func line(_ index: Int) -> NSRect {
            window.convertFromScreen(view.firstRect(forCharacterRange: NSRange(location: index, length: 1), actualRange: nil))
        }
        let index = min(view.characterIndexForInsertion(at: point), text.length - 1)
        let y = view.convert(point, to: nil).y
        guard let code = text.attribute(.editorioCode, at: index, effectiveRange: nil) as? CodeSource,
              line(index).insetBy(dx: 0, dy: -3).minY...line(index).insetBy(dx: 0, dy: -3).maxY ~= y else { return hide() }
        guard code !== shown else { return }
        var range = NSRange()
        text.attribute(.editorioCode, at: index, longestEffectiveRange: &range, in: NSRange(location: 0, length: text.length))
        let pane = preview.view
        if button.superview !== pane { pane.addSubview(button) }
        setTitle("Copy", symbol: "doc.on.doc")
        var top = pane.bounds.maxY - 8
        // A start above the visible part is not measured: that would lay out all text up to it.
        let firstVisible = SplitPane.preview(of: preview).flatMap {
            SplitAnchorScroll.topVisibleOffset(in: $0.documentView, scrollView: $0.scrollView)
        } ?? 0
        if range.location >= firstVisible { top = min(top, pane.convert(line(range.location), from: nil).maxY + 3) }
        // The code ends at the margin of the text, not at the edge of the pane.
        let edge = pane.convert(NSPoint(x: view.bounds.maxX - view.textContainerInset.width, y: 0), from: view).x
        button.setFrameOrigin(NSPoint(x: min(edge, pane.bounds.maxX - 8) - button.frame.width - 6, y: top - button.frame.height))
        button.appearance = NSAppearance(named: ThemeManager.shared.currentTheme.backgroundColor.isDark ? .darkAqua : .aqua)
        shown = code
        button.isHidden = false
    }

    private func setTitle(_ title: String, symbol: String) {
        let right = button.frame.maxX
        button.title = title
        button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        button.sizeToFit()
        button.setFrameOrigin(NSPoint(x: right - button.frame.width, y: button.frame.minY))
    }

    @objc func copyCode() {
        guard let code = shown else { return }
        NSPasteboard.general.setPlainText(code.copied)
        setTitle("Copied", symbol: "checkmark")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            if let self, self.shown === code { self.setTitle("Copy", symbol: "doc.on.doc") }
        }
    }
}
