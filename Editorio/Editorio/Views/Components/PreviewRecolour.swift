//
//  PreviewRecolour.swift
//  Editorio
//
//  Marks a re-render of unchanged text (a theme switch) for the preview.
//

import Foundation

enum PreviewRecolour {
    private static let lock = NSLock()
    private static let marked = NSHashTable<NSAttributedString>(options: [.weakMemory, .objectPointerPersonality])  // by identity

    /// `MarkdownDocument.rerender` marks its render: the preview shows it
    /// although the text is unchanged, and keeps the reader's top line.
    static func mark(_ render: NSAttributedString) {
        lock.lock(); defer { lock.unlock() }
        marked.add(render)
    }

    /// True once for a marked render.
    static func take(_ render: NSAttributedString) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard marked.contains(render) else { return false }
        marked.remove(render)
        return true
    }
}
