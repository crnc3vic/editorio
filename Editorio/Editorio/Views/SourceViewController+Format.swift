//
//  SourceViewController+Format.swift
//  Editorio
//
//  The Format commands and the paste of an address, in both editors.
//

import Cocoa

/// The commands of the Format menu.
enum FormatCommand: Int, CaseIterable {
    case bold, italic, strikethrough, code, link
    case heading1, heading2, heading3, body
    case bullets, numbers, tasks, quote, codeBlock

    func edit(_ text: NSString, _ selection: NSRange, clipboard: String?) -> MarkdownEdit? {
        switch self {
        case .bold: return MarkdownFormat.toggle(.bold, in: text, selection: selection)
        case .italic: return MarkdownFormat.toggle(.italic, in: text, selection: selection)
        case .strikethrough: return MarkdownFormat.toggle(.strikethrough, in: text, selection: selection)
        case .code: return MarkdownFormat.toggle(.code, in: text, selection: selection)
        case .link: return MarkdownFormat.link(in: text, selection: selection, clipboard: clipboard)
        case .heading1: return MarkdownFormat.heading(1, in: text, selection: selection)
        case .heading2: return MarkdownFormat.heading(2, in: text, selection: selection)
        case .heading3: return MarkdownFormat.heading(3, in: text, selection: selection)
        case .body: return MarkdownFormat.heading(0, in: text, selection: selection)
        case .bullets: return MarkdownFormat.toggle(.bullets, in: text, selection: selection)
        case .numbers: return MarkdownFormat.toggle(.numbers, in: text, selection: selection)
        case .tasks: return MarkdownFormat.toggle(.tasks, in: text, selection: selection)
        case .quote: return MarkdownFormat.toggle(.quote, in: text, selection: selection)
        case .codeBlock: return MarkdownFormat.codeBlock(in: text, selection: selection)
        }
    }
}

extension SourceViewController {
    /// Runs a Format command on the selection, as one undo step. False when there was nothing to format.
    @discardableResult
    func format(_ command: FormatCommand) -> Bool {
        guard let view = editableTextView(), !view.hasMarkedText(),
              let edit = command.edit(view.string as NSString, view.selectedRange(),
                                      clipboard: command == .link ? NSPasteboard.general.string(forType: .string) : nil) else { return false }
        return apply(edit, in: view)
    }

    fileprivate func apply(_ edit: MarkdownEdit, in view: NSTextView) -> Bool {
        if (view.string as NSString).substring(with: edit.range) == edit.text {
            select([edit.selection])
            return true
        }
        return replaceAsUser(edit.range, with: edit.text, selecting: [edit.selection])
    }
}

extension NSTextView {
    /// An address pasted over a selected text becomes a link with that text. False when it is to be pasted as it is.
    func pasteAsLink(_ pasted: String) -> Bool {
        let selection = selectedRange()
        guard selection.length > 0, selection.length < 2_000, selectedRanges.count == 1, MarkdownFormat.address(in: pasted) != nil,
              let source = sequence(first: self as NSResponder, next: \.nextResponder).lazy.compactMap({ $0 as? SourceViewController }).first,
              source.activeDocument?.documentKind.isMarkdown == true, source.editableTextView() === self else { return false }
        let text = string as NSString
        guard let edit = MarkdownFormat.paste(pasted, over: selection, in: text),
              MarkdownFenceIndex(string).opener(at: selection.location, in: text) == nil else { return false }
        return source.apply(edit, in: self)
    }
}

extension EditorTextView {
    override func paste(_ sender: Any?) {
        if isEditable, let pasted = NSPasteboard.general.string(forType: .string), pasteAsLink(pasted) { return }
        super.paste(sender)
    }
}
