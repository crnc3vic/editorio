//
//  HTMLExport.swift
//  Editorio
//
//  File ▸ Export as HTML…, and Copy as HTML.
//

import Cocoa
import UniformTypeIdentifiers

final class HTMLExport: NSObject, NSMenuItemValidation {
    static let shared = HTMLExport()

    func install(in menu: NSMenu) { menu.addTargetedItem("Export as HTML…", #selector(export), "", target: self) }

    private var delegate: AppDelegate? { NSApp.delegate as? AppDelegate }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let document = delegate?.keyWorkspaceDocument() else { return false }
        return document.documentKind.isMarkdown && !document.markdownPreviewDisabledForSize
    }

    @objc private func export() {
        guard let document = delegate?.keyWorkspaceDocument(), let window = NSApp.keyWindow else { return }
        delegate?.withImageAccess(document, verb: "Export") { [weak self] in self?.ask(for: document, in: window) }
    }

    private func ask(for document: MarkdownDocument, in window: NSWindow) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.html]
        panel.canCreateDirectories = true
        panel.directoryURL = document.fileURL?.deletingLastPathComponent()
        panel.nameFieldStringValue = Self.name(of: document) + ".html"
        panel.message = "One file with its pictures inside, for any browser."
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let url = panel.url else { return }
            self?.write(document, to: url) { error in
                if let error { NSAlert(error: error).beginSheetModal(for: window) } else {
                    (window.windowController as? DocumentWindowController)?.contentContainer?.statusBar?
                        .showFlashMessage("Exported “\(url.lastPathComponent)”.", duration: 4)
                }
            }
        }
    }

    static func name(of document: MarkdownDocument) -> String {
        document.fileURL?.deletingPathExtension().lastPathComponent ?? document.displayName ?? "Untitled"
    }

    /// Writes the page off the main thread: pictures are read and code is coloured for it.
    func write(_ document: MarkdownDocument, to url: URL, done: @escaping (Error?) -> Void) {
        let markdown = document.markdownContent
        let name = Self.name(of: document)
        let folder = document.fileURL?.deletingLastPathComponent()
        DispatchQueue.global(qos: .userInitiated).async {
            var failure: Error?
            do {
                try Data(HTMLPage.page(for: markdown, name: name, folder: folder).utf8).write(to: url, options: .atomic)
            } catch { failure = error }
            DispatchQueue.main.async { done(failure) }
        }
    }
}

extension ContentContainerViewController {
    /// The HTML code of the selection, or of the whole document, goes to the clipboard.
    func copyAsHTML() {
        guard let document = sourceViewController?.activeDocument, document.documentKind.isMarkdown,
              !document.markdownPreviewDisabledForSize else { return }
        let selection = selectedMarkdown(of: document)
        let markdown = selection ?? document.markdownContent
        DispatchQueue.global(qos: .userInitiated).async {
            let html = HTMLPage.fragment(for: markdown)
            DispatchQueue.main.async { [weak self] in
                NSPasteboard.general.setPlainText(html)
                self?.statusBar?.showFlashMessage(selection == nil ? "The document is copied as HTML." : "The selection is copied as HTML.", duration: 3)
            }
        }
    }

    /// What is selected, as it stands in the source or as it is read in the preview.
    var selectedText: (text: String, fromSource: Bool)? {
        let editor = sourceViewController?.editableTextView()
        let fromSource = isShowingSource || (isSplitView && editor.map { view.window?.firstResponder === $0 } == true)
        guard let shown = fromSource ? editor : previewViewController?.visibleTextView else { return nil }
        let range = shown.selectedRange()
        guard range.length > 0, range.length <= WordCount.maxBytes else { return nil }
        return ((shown.string as NSString).substring(with: range), fromSource)
    }

    /// The source of the selection. One in the preview counts from its first to its last source line, so no mark is cut in two.
    func selectedMarkdown(of document: MarkdownDocument) -> String? {
        let text = document.markdownContent as NSString
        if let editor = sourceViewController?.editableTextView(), isShowingSource || (isSplitView && view.window?.firstResponder === editor) {
            let range = editor.selectedRange()
            return range.length > 0 && NSMaxRange(range) <= text.length ? text.substring(with: range) : nil
        }
        guard let preview = previewViewController?.visibleTextView, preview.selectedRange().length > 0 else { return nil }
        let rendered = preview.string as NSString
        let range = preview.selectedRange()
        let ends = [range.location, NSMaxRange(range)].map { position in
            Self.place(of: NSRange(location: position, length: 0), in: rendered, source: text) { offset in
                self.toggleScrollAnchors?.sourceOffset(forPreviewOffset: offset) ?? offset * text.length / max(1, rendered.length)
            }.range.location
        }
        guard ends[1] >= ends[0] else { return nil }
        return text.substring(with: text.lineRange(for: NSRange(location: ends[0], length: ends[1] - ends[0])))
    }
}
