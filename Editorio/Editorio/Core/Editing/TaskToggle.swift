//
//  TaskToggle.swift
//  Editorio
//
//  Ticks a task of a Markdown document from the preview.
//

import Foundation

enum TaskToggle {
    /// Text that may be a task's box. Only a parse tells whether it is one: this also finds `- [ ]` inside code.
    private static let box = try! NSRegularExpression(
        pattern: #"^[ \t]*(?:(?:>|[-*+]|\d{1,9}[.)])[ \t]*)*(?:[-*+]|\d{1,9}[.)])[ \t]+\[([ \txX])\](?=\s|$)"#, options: .anchorsMatchLines)

    /// How many boxes are tried before giving up: each one costs a parse of the document.
    private static let maxTries = 12

    /// The one-character edit that ticks or clears task `number` (counted from 0).
    ///
    /// Nil unless the task is now in the state `isChecked`, and the edit is proven: with it in place, a new
    /// parse shows exactly this task changed and every other task as before. So a click never changes
    /// anything else, whatever the document looks like.
    static func change(in source: String, task number: Int, isChecked: Bool) -> (range: NSRange, text: String)? {
        let states = self.states(in: source)
        guard states.indices.contains(number), states[number] == isChecked else { return nil }
        var wanted = states
        wanted[number].toggle()
        let text = source as NSString
        let boxes = box.matches(in: source, range: NSRange(location: 0, length: text.length)).map { $0.range(at: 1) }
        // With no false boxes the number fits at once. Each false one before it moves it one further.
        let likely = boxes.indices.filter { $0 >= number } + boxes.indices.filter { $0 < number }.reversed()
        for index in likely.prefix(maxTries) {
            let range = boxes[index]
            guard (text.substring(with: range).lowercased() == "x") == isChecked else { continue }
            let mark = isChecked ? " " : "x"
            if self.states(in: text.replacingCharacters(in: range, with: mark)) == wanted { return (range, mark) }
        }
        return nil
    }

    /// The tasks of the document in order, ticked or not, as the preview numbers them.
    static func states(in source: String) -> [Bool] {
        guard let document = MarkdownParser.parse(source) else { return [] }
        var states: [Bool] = []
        var pending = [PreviewTree.prepared(document)]
        while let node = pending.popLast() {
            if node.content.taskNumber != nil { states.append(node.content.isChecked ?? false) }
            pending.append(contentsOf: node.children.reversed())
        }
        return states
    }
}
