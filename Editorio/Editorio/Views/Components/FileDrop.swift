//
//  FileDrop.swift
//  Editorio
//
//  Files dropped anywhere on a document window open as tabs of that window.
//

import AppKit

enum FileDrop {
    static func holdsFiles(_ drag: NSDraggingInfo) -> Bool {
        drag.draggingPasteboard.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true])
    }

    static func open(_ drag: NSDraggingInfo, in window: NSWindow?) -> Bool {
        let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
        guard let controller = window?.windowController as? DocumentWindowController,
              let documents = NSDocumentController.shared as? MDDocumentController,
              let urls = drag.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [URL],
              !urls.isEmpty else { return false }
        for url in urls {
            if DocumentWindowController.isFolder(url) {
                controller.showFolder(url)
            } else {
                documents.openDocument(withContentsOf: url, in: controller.workspace) { _, _, error in
                    if let error, !AppEnvironment.isRunningTests { NSApp.presentError(error) }
                }
            }
        }
        return true
    }
}

/// The content of a document window. It takes the drops that no view on it takes.
final class FileDropView: NSView {
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.fileURL])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.holdsFiles(sender) ? .copy : []
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool { FileDrop.open(sender, in: window) }
}

/// An editable text view takes every drag over it, and AppKit's own answer to a file is to write its path.
extension PaneWideTextView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.holdsFiles(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.holdsFiles(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.holdsFiles(sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.holdsFiles(sender) ? FileDrop.open(sender, in: window) : super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, FileDrop.holdsFiles(sender) { return }
        super.concludeDragOperation(sender)
    }
}

extension EditorTextView {
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.holdsFiles(sender) ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        FileDrop.holdsFiles(sender) ? .copy : super.draggingUpdated(sender)
    }

    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.holdsFiles(sender) || super.prepareForDragOperation(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        FileDrop.holdsFiles(sender) ? FileDrop.open(sender, in: window) : super.performDragOperation(sender)
    }

    override func concludeDragOperation(_ sender: NSDraggingInfo?) {
        if let sender, FileDrop.holdsFiles(sender) { return }
        super.concludeDragOperation(sender)
    }
}
