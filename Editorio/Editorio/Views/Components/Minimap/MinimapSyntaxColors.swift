//
//  MinimapSyntaxColors.swift
//  Editorio
//
//  The editor's syntax colours for the rows on the strip. The highlighter reads
//  a stretch of whole lines around them, behind the opening line of a code block that
//  is open there, off the main thread. Until it is done the text keeps its last colours.
//

import AppKit

@MainActor
final class MinimapSyntaxColors {
    /// A colour that starts at a UTF-16 offset and holds up to the next one.
    struct Run {
        var start: Int
        let color: MinimapColor
    }

    /// What to highlight: whole lines, and the opening line of the code block they start in.
    struct Request {
        let start: Int
        let text: String
        let opener: String?
        let language: String
    }

    var onChange: (() -> Void)?
    private(set) var foreground = MinimapColor(.textColor)
    private var foregroundColor = NSColor.textColor
    private var theme: Theme?
    private var runs: [Run] = []
    private var covered = 0..<0
    private var generation = 0
    private var isWorking = false
    private var highlighter = RustSyntaxHighlighter()
    /// One job at a time: jobs side by side would take every thread, and AppKit waits for one at a click.
    private var isBusy = false
    private var next: (() -> Void)?

    /// Highlighting this much takes a few milliseconds: a jump shows its colours in the same frame.
    private static let immediateLength = 6_000

    func use(_ theme: Theme) {
        self.theme = theme
        foregroundColor = theme.textColor
        foreground = MinimapColor(theme.textColor)
        highlighter = RustSyntaxHighlighter()
        forget()
    }

    /// Another text, or other colours.
    func forget() {
        generation += 1
        (runs, covered, isWorking, next) = ([], 0..<0, false, nil)
    }

    /// An edit: the colours after it move along, and the lines around it are read again.
    func didEdit(_ range: NSRange, newLength: Int) {
        let delta = newLength - range.length
        generation += 1
        isWorking = false
        guard range.location < covered.upperBound else { return }
        if NSMaxRange(range) <= covered.lowerBound {
            covered = (covered.lowerBound + delta)..<(covered.upperBound + delta)
        } else {
            covered = 0..<0
        }
        for index in runs.indices where runs[index].start >= NSMaxRange(range) { runs[index].start += delta }
    }

    /// The colours from `range`'s start on. `request` gives the lines around a range; nil while they are not known.
    func runs(for range: Range<Int>, request: (Range<Int>) -> Request?) -> ArraySlice<Run> {
        if range.lowerBound < covered.lowerBound || range.upperBound > covered.upperBound {
            if !isWorking || !range.overlaps(covered) { load(range, request) }
        }
        var low = 0, high = runs.count
        while low < high {
            let mid = (low + high) / 2
            if runs[mid].start <= range.lowerBound { low = mid + 1 } else { high = mid }
        }
        return runs[max(0, low - 1)...]
    }

    private func load(_ range: Range<Int>, _ request: (Range<Int>) -> Request?) {
        guard let theme else { return }
        generation += 1
        if range.count <= Self.immediateLength, let exact = request(range) {
            take(Self.highlight(exact, highlighter, theme, foregroundColor), exact)
            return
        }
        let margin = range.count
        guard let wide = request(max(0, range.lowerBound - margin)..<(range.upperBound + margin)) else { return }
        isWorking = true
        let expected = generation, highlighter = highlighter, color = foregroundColor
        run { Self.highlight(wide, highlighter, theme, color) } then: { [weak self] found in
            guard let self, self.generation == expected else { return }
            self.take(found, wide)
            self.onChange?()
        }
    }

    /// Off the main thread, after the job that runs now. The newest of the waiting jobs wins.
    private func run(_ job: @escaping @Sendable () -> [Run], then done: @escaping ([Run]) -> Void) {
        guard !isBusy else { next = { [weak self] in self?.run(job, then: done) }; return }
        isBusy = true
        DispatchQueue.global(qos: .userInitiated).async {
            let found = job()
            DispatchQueue.main.async { [weak self] in
                done(found)
                guard let self else { return }
                let waiting = self.next
                (self.isBusy, self.next) = (false, nil)
                waiting?()
            }
        }
    }

    private func take(_ found: [Run], _ request: Request) {
        isWorking = false
        runs = found
        covered = request.start..<(request.start + request.text.utf16.count)
        // A request at the end of the text gives less than was asked for: nothing more will come.
        if request.text.utf16.count == 0 { covered = request.start..<(request.start + 1) }
    }

    nonisolated private static func highlight(_ request: Request, _ highlighter: RustSyntaxHighlighter, _ theme: Theme,
                                              _ foreground: NSColor) -> [Run] {
        let prefix = request.opener.map { $0 + "\n" } ?? ""
        let skipped = prefix.utf16.count
        var code = prefix + request.text
        code.makeContiguousUTF8()  // each step through a bridged string starts anew: many seconds for one long line
        let highlighted = highlighter.highlight(code, language: request.language,
                                                defaultForeground: foreground, theme: theme)
        guard highlighted.length > skipped else { return [] }
        var found: [Run] = []
        var last: NSColor?, color = MinimapColor(foreground)
        let part = NSRange(location: skipped, length: highlighted.length - skipped)
        highlighted.enumerateAttribute(.foregroundColor, in: part, options: []) { value, range, _ in
            let next = value as? NSColor ?? foreground
            if next !== last { (last, color) = (next, MinimapColor(next)) }
            found.append(Run(start: request.start + range.location - skipped, color: color))
        }
        return found
    }
}
