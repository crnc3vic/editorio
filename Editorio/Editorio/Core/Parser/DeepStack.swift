//
//  DeepStack.swift
//  Editorio
//
//  Room for work that calls itself once per level of a document. A background queue has
//  512 KB of stack, which about 40 quotes inside each other use up while they are rendered.
//

import Foundation

enum DeepStack {
    private static let size = 32 * 1024 * 1024
    /// Fewer levels fit on every thread, and most documents have only a few.
    private static let harmlessDepth = 12

    /// Runs `work` for `tree` and returns its result. The caller waits.
    static func run<Result>(for tree: MarkdownAST, _ work: @escaping () -> Result) -> Result {
        guard tree.isDeeper(than: harmlessDepth), Thread.current.stackSize < size else { return work() }
        var result: Result?
        let done = DispatchSemaphore(value: 0)
        let thread = Thread {
            result = autoreleasepool { work() }
            done.signal()
        }
        thread.stackSize = size
        thread.qualityOfService = Thread.isMainThread ? .userInteractive : .userInitiated
        thread.start()
        done.wait()
        return result!
    }
}

private extension MarkdownAST {
    /// HTML in a document counts: its elements become levels of the tree later.
    func isDeeper(than limit: Int) -> Bool {
        if limit == 0 || type == .htmlBlock || type == .htmlInline { return true }
        return children.contains { $0.isDeeper(than: limit - 1) }
    }
}
