//
//  WordCounter.swift
//  Editorio
//
//  Keeps the word count in the status bar up to date, a moment after the typing stops.
//

import Cocoa

final class WordCounter {
    private weak var bar: StatusBarView?
    private var pending: DispatchWorkItem?
    private var total: WordCount?
    private var totalIsOld = true
    /// Goes up with each count that starts: the answer of an older one is left out.
    private var run = 0
    private static let queue = DispatchQueue(label: "com.editorio.wordcount", qos: .utility)

    init(_ bar: StatusBarView) {
        self.bar = bar
        for name in [Notification.Name.documentContentDidChange, .workspaceDidChange] {
            NotificationCenter.default.addObserver(self, selector: #selector(textDidChange), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(viewDidChangeSelection(_:)),
                                               name: NSTextView.didChangeSelectionNotification, object: nil)
    }

    deinit { NotificationCenter.default.removeObserver(self) }

    @objc func textDidChange() {
        totalIsOld = true
        schedule()
    }

    func selectionDidChange() { schedule() }

    /// The source tells the status bar itself. The preview has nobody else to tell.
    @objc private func viewDidChangeSelection(_ note: Notification) {
        guard let window = bar?.window, let view = note.object as? NSTextView, view.window === window, !view.isEditable else { return }
        schedule()
    }

    private func schedule() {
        guard pending == nil || totalIsOld else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.count() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    private func count() {
        pending = nil
        run += 1
        let current = run
        guard let bar else { return }
        guard let container = (bar.window?.windowController as? DocumentWindowController)?.contentContainer,
              let document = container.sourceViewController?.activeDocument, document.documentKind.isMarkdown,
              !document.markdownPreviewDisabledForSize, !document.isMemoryMappedMode else {
            totalIsOld = true
            total = nil
            return bar.updateWordCount("", tooltip: "")
        }
        let known = totalIsOld ? nil : total
        let markdown = known == nil ? document.markdownContent : ""
        let selection = container.selectedText
        totalIsOld = false
        Self.queue.async { [weak self] in
            let total = known ?? WordCount.of(markdown: markdown)
            let selected = selection.flatMap { $0.fromSource ? WordCount.of(markdown: $0.text) : WordCount.of(text: $0.text) }
            DispatchQueue.main.async {
                guard let self, self.run == current else { return }
                self.total = total
                self.bar?.updateWordCount(total?.label(selected: selected) ?? "", tooltip: total?.explanation ?? "")
            }
        }
    }
}
