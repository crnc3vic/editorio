//
//  LineEditing.swift
//  Editorio
//
//  Keys that work on whole lines, or on several selections, in both source editors:
//  Tab and ⇧Tab on selected lines, Return with the line ending of the file, and
//  typing over the selections that ⌘D makes.
//

import AppKit

extension NSTextView {
    /// Replaces `range` as one undo step. Undo brings back the selection too.
    @discardableResult
    func replaceInOneStep(_ range: NSRange, with text: String) -> Bool {
        guard isEditable, NSMaxRange(range) <= (string as NSString).length else { return false }
        breakUndoCoalescing()
        let before = selectedRanges
        if undoManager?.isUndoRegistrationEnabled == true {
            undoManager?.registerUndo(withTarget: self) { view in
                let length = (view.string as NSString).length
                if before.allSatisfy({ NSMaxRange($0.rangeValue) <= length }) { view.selectedRanges = before }
            }
        }
        if self is EditorTextView {
            insertText(text, replacementRange: range)
        } else {
            guard shouldChangeText(in: range, replacementString: text) else { return false }
            textStorage?.replaceCharacters(in: range, with: text)
            didChangeText()
        }
        breakUndoCoalescing()
        return true
    }

    /// The end of the line at the caret, or of the line before it; "\n" in a text of one line.
    var lineEndingAtCaret: String {
        let text = string as NSString
        let line = text.lineRange(for: NSRange(location: min(selectedRange().location, text.length), length: 0))
        for end in [NSMaxRange(line), line.location] where end > 0 {
            switch text.character(at: end - 1) {
            case 0x0A: return end > 1 && text.character(at: end - 2) == 0x0D ? "\r\n" : "\n"
            case 0x0D: return "\r"
            default: continue
            }
        }
        return "\n"
    }

    /// Return in a CRLF or CR file. False: AppKit's own Return is right.
    func insertedForeignNewline() -> Bool {
        let ending = lineEndingAtCaret
        guard ending != "\n" else { return false }
        insertText(ending, replacementRange: selectedRange())
        return true
    }

    /// Moves the selected lines one level in or out. False when Tab must write a tab: nothing
    /// is selected, or only a part of one line.
    func shiftSelectedLines(outward: Bool) -> Bool {
        let text = string as NSString
        let selection = selectedRange()
        guard isEditable, selectedRanges.count == 1, NSMaxRange(selection) <= text.length else { return false }
        // A selection that ends at the start of a line does not hold that line.
        let last = max(selection.location, NSMaxRange(selection) - 1)
        let lines = text.lineRange(for: NSRange(location: selection.location, length: last - selection.location))
        if !outward {
            var end = NSMaxRange(lines)
            while end > lines.location, [0x0A, 0x0D].contains(text.character(at: end - 1)) { end -= 1 }
            let holdsLine = selection.location <= lines.location && NSMaxRange(selection) >= end
            guard selection.length > 0, holdsLine || text.substring(with: selection).contains(where: \.isNewline) else { return false }
        }
        return shift(lines, outward: outward)
    }

    private func shift(_ lines: NSRange, outward: Bool) -> Bool {
        let text = string as NSString
        let width = IndentationDetector.detect(in: string).width
        let unit = width.map { String(repeating: " ", count: $0) } ?? "\t"
        var result = ""
        text.enumerateSubstrings(in: lines, options: [.byLines]) { line, _, enclosing, _ in
            let line = line ?? "", whole = text.substring(with: enclosing)
            if !outward {
                result += line.isEmpty ? whole : unit + whole
            } else if line.hasPrefix("\t") {
                result += whole.dropFirst()
            } else {
                result += whole.dropFirst(line.prefix(width ?? 4).prefix { $0 == " " }.count)
            }
        }
        let caret = selectedRange()
        guard result != text.substring(with: lines), replaceInOneStep(lines, with: result) else { return true }
        let length = (result as NSString).length
        if caret.length > 0 {
            setSelectedRange(NSRange(location: lines.location, length: length))
        } else {
            setSelectedRange(NSRange(location: max(lines.location, caret.location + length - lines.length), length: 0))
        }
        return true
    }
}

extension PlainTextPasteTextView {
    override func insertTab(_ sender: Any?) {
        if !shiftSelectedLines(outward: false) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) { _ = shiftSelectedLines(outward: true) }

    /// Continues markdown lists on Return. Markdown documents only — gated on
    /// `highlightLanguage` so `- foo` in a `.swift` comment stays untouched.
    override func insertNewline(_ sender: Any?) {
        guard sourceController?.highlightLanguage == "markdown", selectedRange().length == 0 else {
            if !insertedForeignNewline() { super.insertNewline(sender) }
            return
        }
        switch ListContinuationHandler.continuation(in: string, caret: selectedRange().location) {
        case .none:
            if !insertedForeignNewline() { super.insertNewline(sender) }
        case .continue(let marker):
            insertText(lineEndingAtCaret + marker, replacementRange: selectedRange())
        case .terminate(let removeRange):
            // Replace "indent + orphan marker" with a bare newline in ONE
            // edit, so a single ⌘Z restores the empty list item intact.
            replaceInOneStep(removeRange, with: lineEndingAtCaret)
        }
    }

    // MARK: - Several selections (⌘D)

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        typedInAll = []  // the caret goes to another place, or to another document
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
    }

    /// Types `text` over every selection, and then after every copy of what was typed. AppKit
    /// changes only the first selection, and it cannot hold more than one caret. False: there
    /// is one selection, and it is AppKit's.
    func typeInAll(_ text: String) -> Bool {
        let ranges = selectedRanges.map(\.rangeValue)
        if ranges.count > 1 {
            return replaceAll(ranges, typed: ranges.map { NSRange(location: $0.location, length: 0) }) { selected in
                guard smartPairingEnabled, case .pair(let open, let close) = BracketPairing.evaluate(
                    insertion: text, in: self.string, selection: ranges[0]) else { return text }
                return open + selected + close
            }
        }
        guard isAfterTypedInAll else { typedInAll = []; return false }
        return replaceAll(typedInAll.map { NSRange(location: NSMaxRange($0), length: 0) }, typed: typedInAll) { _ in text }
    }

    /// ⌫ over every selection, or over the last character that was typed in all.
    func deleteInAll() -> Bool {
        let ranges = selectedRanges.map(\.rangeValue)
        if ranges.count > 1 {
            return replaceAll(ranges, typed: ranges.map { NSRange(location: $0.location, length: 0) }) { _ in "" }
        }
        guard isAfterTypedInAll, typedInAll.allSatisfy({ $0.length > 0 }) else { typedInAll = []; return false }
        let text = string as NSString
        let last = typedInAll.map { text.rangeOfComposedCharacterSequence(at: NSMaxRange($0) - 1) }
        return replaceAll(last, typed: zip(typedInAll, last).map { NSRange(location: $0.location, length: $0.length - $1.length) }) { _ in "" }
    }

    private var isAfterTypedInAll: Bool {
        guard let last = typedInAll.last else { return false }
        return selectedRange() == NSRange(location: NSMaxRange(last), length: 0)
    }

    /// One edit from the first range to the last: one undo step. `typed` is what each place keeps of the text typed before.
    private func replaceAll(_ ranges: [NSRange], typed: [NSRange], with replacement: (String) -> String) -> Bool {
        let text = string as NSString
        guard isEditable, let first = ranges.first, let last = ranges.last, NSMaxRange(last) <= text.length else { return false }
        let result = NSMutableString()
        var copied = first.location, shift = 0
        var places: [NSRange] = []
        for (range, kept) in zip(ranges, typed) {
            result.append(text.substring(with: NSRange(location: copied, length: range.location - copied)))
            let new = replacement(text.substring(with: range))
            result.append(new)
            copied = NSMaxRange(range)
            let length = (new as NSString).length
            places.append(NSRange(location: kept.location + shift, length: kept.length + length))
            shift += length - range.length
        }
        guard replaceInOneStep(NSUnionRange(first, last), with: result as String) else { return false }
        setSelectedRange(NSRange(location: NSMaxRange(places[places.count - 1]), length: 0))
        typedInAll = places
        return true
    }
}

extension EditorTextView {
    override func insertTab(_ sender: Any?) {
        if !shiftSelectedLines(outward: false) { super.insertTab(sender) }
    }

    override func insertBacktab(_ sender: Any?) { _ = shiftSelectedLines(outward: true) }

    override func insertNewline(_ sender: Any?) {
        if !insertedForeignNewline() { super.insertNewline(sender) }
    }
}
