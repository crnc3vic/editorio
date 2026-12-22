//
//  MappedMinimapContent.swift
//  Editorio
//
//  What the minimap needs to know about a file over 50 MB: where its lines
//  start and which of them are fences. The text itself stays on disk: the strip
//  reads only the lines it shows, so the cost does not grow with the file.
//

import CoreGraphics
import Foundation

struct MappedMinimapContent {
    private let data: Data
    private let lineStarts: [Int]
    /// Lines that open or close a code block, in order.
    private let fenceLines: [Int]

    var lines: Range<Int> { lineStarts.indices }

    /// The start of a line is enough for its colour: one line can be the whole file.
    private static let classifiedBytes = 4096

    /// Reads the lines on the file's scan queue, after a line scan that still
    /// runs there; `completion` runs on the main thread.
    static func load(_ file: MemoryMappedTextFile, completion: @escaping (MappedMinimapContent) -> Void) {
        file.scanQueue.async {
            let content = MappedMinimapContent(data: file.data, lineStarts: file.lineOffsets)
            DispatchQueue.main.async { completion(content) }
        }
    }

    init(data: Data, lineStarts: [Int]) {
        self.data = data
        self.lineStarts = lineStarts
        fenceLines = data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            return lineStarts.indices.filter { index in
                let end = index + 1 < lineStarts.count ? lineStarts[index + 1] : bytes.count
                var first = lineStarts[index]
                while first < end, bytes[first] == 0x20 || bytes[first] == 0x09 { first += 1 }
                guard first + 2 < end, bytes[first] == 0x60 || bytes[first] == 0x7E else { return false }
                return bytes[first + 1] == bytes[first] && bytes[first + 2] == bytes[first]
            }
        }
    }

    /// The bitmap of the lines in `band`.
    func image(band: Range<Int>, layout: MinimapCellRenderer.Layout,
               color: (EditorMinimapView.LineClass) -> CGColor) -> CGImage? {
        let classes = lineClasses(in: band)
        return data.withUnsafeBytes { raw in
            MinimapCellRenderer.render(bytes: raw.bindMemory(to: UInt8.self), lineStarts: lineStarts,
                                       band: band, layout: layout) { color(classes[$0 - band.lowerBound]) }
        }
    }

    /// The same classes as `MinimapContentScan` gives a document in memory.
    func lineClasses(in band: Range<Int>) -> [EditorMinimapView.LineClass] {
        var inFence = fenceCount(before: band.lowerBound) % 2 == 1
        return data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            return band.map { index in
                let start = lineStarts[index]
                let end = index + 1 < lineStarts.count ? lineStarts[index + 1] - 1 : bytes.count
                let line = bytes[start..<min(max(start, end), start + Self.classifiedBytes)]
                return MinimapContentScan.classify(UnsafeBufferPointer(rebasing: line), inFence: &inFence)
            }
        }
    }

    private func fenceCount(before line: Int) -> Int {
        var low = 0, high = fenceLines.count
        while low < high {
            let mid = (low + high) / 2
            if fenceLines[mid] < line { low = mid + 1 } else { high = mid }
        }
        return low
    }
}
