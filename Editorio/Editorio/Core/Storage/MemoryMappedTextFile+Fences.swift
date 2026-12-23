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
    /// `line`, or nil. Call it off the main thread, after the line scan.
    func fenceOpener(beforeLine line: Int) -> String? {
        guard isLineIndexReady, line > 0 else { return nil }
        return FileFences(self, upTo: line).opener(at: line)
    }
}

/// The fenced code blocks of a file. One pass over the line starts (it reads
/// only lines that open with "`" or "~"). UTF-8 files only (none for others).
/// Runs on the scan queue, so it waits for a progressive scan (files of 100 MB
/// and more) to finish instead of reading line starts while they grow.
struct FileFences {
    private let file: MemoryMappedTextFile
    /// Each fence line, and the line of the block that is open after it, or -1.
    private var fences: [(line: Int, open: Int)] = []

    /// On the scan queue itself, give the line starts.
    init(_ file: MemoryMappedTextFile, upTo limit: Int = .max, lineStarts: [Int]? = nil) {
        self.file = file
        guard file.encoding == .utf8 else { return }
        let offsets = lineStarts ?? file.scanQueue.sync { file.lineOffsets }
        var open: MarkdownFence?
        file.data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            let bytes = raw.bindMemory(to: UInt8.self)
            for index in 0..<min(limit, offsets.count) {
                let start = offsets[index]
                let end = index + 1 < offsets.count ? offsets[index + 1] : bytes.count
                var first = start
                while first < end, first - start < 3, bytes[first] == 0x20 { first += 1 }
                guard first < end, bytes[first] == 0x60 || bytes[first] == 0x7E,
                      let fence = MarkdownFence.parse(bytes[start..<min(end, start + 4096)]) else { continue }
                if let current = open {
                    guard fence.closes(current) else { continue }
                    open = nil
                    fences.append((index, -1))
                } else {
                    open = fence
                    fences.append((index, index))
                }
            }
        }
    }

    /// The opening line of the block that is open at the start of `line`, or nil.
    func opener(at line: Int) -> String? {
        var low = 0, high = fences.count
        while low < high {
            let mid = (low + high) / 2
            if fences[mid].line < line { low = mid + 1 } else { high = mid }
        }
        guard low > 0, fences[low - 1].open >= 0 else { return nil }
        let open = fences[low - 1].open
        return file.extractLines(open..<(open + 1)).text.trimmingCharacters(in: .newlines)
    }
}
