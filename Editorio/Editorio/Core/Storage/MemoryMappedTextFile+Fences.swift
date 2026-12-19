//
//  MemoryMappedTextFile+Fences.swift
//  Editorio
//
//  Which fenced code block is open where a window of the file starts, so
//  the window's first lines are coloured as code when they are code.
//

import Foundation

extension MemoryMappedTextFile {
    /// The opening line of the fenced code block open at the start of
    /// `line`, or nil. One pass over the line starts before `line` (reads
    /// only lines that open with "`" or "~"); call it off the main thread,
    /// after the line scan. UTF-8 files only (nil for others). Runs on the
    /// scan queue, so it waits for a progressive scan (files of 100 MB and
    /// more) to finish instead of reading line starts while they grow.
    func fenceOpener(beforeLine line: Int) -> String? {
        guard isLineIndexReady, encoding == .utf8, line > 0 else { return nil }
        let offsets = scanQueue.sync { lineOffsets }
        let target = min(line, offsets.count)
        var open: (fence: MarkdownFence, line: Int)?
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in 0..<target {
                let start = offsets[index]
                let end = index + 1 < offsets.count ? offsets[index + 1] : bytes.count
                var first = start
                while first < end, first - start < 3, bytes[first] == 0x20 { first += 1 }
                guard first < end, bytes[first] == 0x60 || bytes[first] == 0x7E,
                      let fence = MarkdownFence.parse(bytes[start..<min(end, start + 4096)]) else { continue }
                if let current = open {
                    if fence.closes(current.fence) { open = nil }
                } else {
                    open = (fence, index)
                }
            }
        }
        guard let open else { return nil }
        return extractLines(open.line..<(open.line + 1)).text.trimmingCharacters(in: .newlines)
    }
}
