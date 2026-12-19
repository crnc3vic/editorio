//
//  GoToLinePanel.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Modal panel for `Ctrl+G` go-to-line.
//

import Cocoa

/// Lightweight panel that prompts for a line number and (optionally) column.
/// Input format: `LINE` or `LINE:COL`.
final class GoToLinePanel: NSPanel, NSTextFieldDelegate {

    private let textField = NSTextField()
    private var completion: ((Int, Int?) -> Void)?

    convenience init() {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 320, height: 64),
            styleMask: [.titled, .closable, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        self.title = "Go To Line"
        self.titleVisibility = .hidden
        self.titlebarAppearsTransparent = true
        self.isFloatingPanel = true
        self.hidesOnDeactivate = true
        self.isReleasedWhenClosed = false
        self.center()
        setupUI()
    }

    private func setupUI() {
        guard let content = self.contentView else { return }
        textField.translatesAutoresizingMaskIntoConstraints = false
        textField.placeholderString = "Line number (or LINE:COL)"
        textField.delegate = self
        textField.font = .systemFont(ofSize: 16)
        textField.bezelStyle = .roundedBezel
        content.addSubview(textField)
        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            textField.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            textField.centerYAnchor.constraint(equalTo: content.centerYAnchor),
            textField.heightAnchor.constraint(equalToConstant: 28)
        ])
    }

    /// Show the panel and call `completion(line, col?)` when the user submits.
    /// Cancel (Esc) calls completion with nil.
    func prompt(over window: NSWindow?, completion: @escaping (Int, Int?) -> Void) {
        self.completion = completion
        textField.stringValue = ""
        if let window = window {
            window.beginSheet(self) { _ in }
        } else {
            self.makeKeyAndOrderFront(nil)
        }
        DispatchQueue.main.async { [weak self] in
            self?.makeFirstResponder(self?.textField)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        endPrompt(submit: false)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            endPrompt(submit: true)
            return true
        case #selector(NSResponder.cancelOperation(_:)):
            endPrompt(submit: false)
            return true
        default:
            return false
        }
    }

    private func endPrompt(submit: Bool) {
        let result = parse(textField.stringValue)
        if let parent = sheetParent {
            parent.endSheet(self)
        } else {
            self.orderOut(nil)
        }
        guard submit, let (line, col) = result else {
            completion = nil
            return
        }
        completion?(line, col)
        completion = nil
    }

    /// Public for unit testing — parses `"42"` or `"42:5"` into (line, col?).
    static func parse(_ input: String) -> (Int, Int?)? {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { return nil }
        let parts = trimmed.split(separator: ":", maxSplits: 1).map(String.init)
        guard let line = Int(parts[0]), line > 0 else { return nil }
        if parts.count == 2, let col = Int(parts[1]), col > 0 {
            return (line, col)
        }
        return (line, nil)
    }

    func parse(_ input: String) -> (Int, Int?)? {
        return GoToLinePanel.parse(input)
    }
}
