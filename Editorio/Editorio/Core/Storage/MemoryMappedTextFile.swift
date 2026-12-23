//
//  MemoryMappedTextFile.swift
//  Editorio
//
//  Memory-mapped text file for O(1) open and O(visible) rendering of
//  arbitrarily large files. The kernel handles paging; we never allocate
//  the full file content as a contiguous String.
//
//  Architecture:
//  1. File is memory-mapped via `Data(contentsOf:options:.alwaysMapped)`.
//     Open is instant — no physical RAM consumed until pages are accessed.
//  2. A line-offset table is built by scanning raw bytes for 0x0A.
//     This runs on a background thread; until it completes, line count
//     is estimated from file size.
//  3. Content extraction decodes only the requested byte range to String.
//     The viewport window is typically 5–10 MB regardless of file size.
//

import Foundation
import os.log

/// A memory-mapped text file that supports O(1) open and viewport-only
/// String decoding for files of arbitrary size.
final class MemoryMappedTextFile {

    // MARK: - Properties

    /// The memory-mapped raw data. Pages are loaded on demand by the kernel.
    let data: Data  // read by the fence scan (+Fences)

    /// File size in bytes.
    let fileSize: Int

    /// The file that is mapped, also after it was moved, replaced or deleted, and its state before it was mapped.
    private let source: FileHandle?
    private let mappedState: [Int]?

    /// Detected encoding. Currently only UTF-8 is supported for the
    /// mmap path; if encoding detection fails, falls back to latin1.
    let encoding: String.Encoding

    /// Byte offsets where each line starts. `lineOffsets[0]` is always 0.
    /// Built progressively on a background queue.
    private(set) var lineOffsets: [Int] = [0]

    /// Whether the line-offset scan has completed.
    private(set) var isLineIndexReady: Bool = false

    /// Estimated total line count. Before the scan completes, this is
    /// derived from file size (assuming ~80 bytes/line average). After
    /// the scan, it's exact.
    var estimatedLineCount: Int {
        if isLineIndexReady {
            return lineOffsets.count
        }
        // Heuristic: average markdown line is ~80 bytes.
        return max(1, fileSize / 80)
    }

    /// Exact line count — only valid after `isLineIndexReady == true`.
    var lineCount: Int {
        return lineOffsets.count
    }

    /// Callback invoked on the main thread when line scanning completes.
    var onLineIndexReady: (() -> Void)?

    /// Serial queue for line offset scanning.
    let scanQueue = DispatchQueue(label: "com.editorio.mmap-line-scan", qos: .userInitiated)

    /// Whether scanning has been started.
    private var scanStarted = false

    // MARK: - Constants

    /// DEPRECATED (2026-08-24 → line-count bounds in `extractWindow` /
    /// `extractHead`). Was used by `extractLines` to clamp decoded bytes,
    /// which truncated content while reporting the untruncated line range
    /// (UX-01). Window size is bounded by `defaultWindowLines` instead.
    /// Retained only so any out-of-tree/experimental caller still compiles;
    /// remove in a dedicated cleanup task after a zero-reference check.
    static let maxChunkBytes: Int = 10 * 1024 * 1024  // 10 MB

    /// Default window size in lines for viewport display.
    static let defaultWindowLines: Int = 50_000

    /// Number of lines of overscan beyond the viewport edges.
    static let overscanLines: Int = 5_000

    // MARK: - Init

    /// Opens a file via memory-mapping. Returns nil if mapping fails.
    /// This is O(1) — no file content is read into RAM at this point.
    init?(url: URL) {
        source = try? FileHandle(forReadingFrom: url)
        mappedState = source.flatMap(Self.state)
        do {
            self.data = try Data(contentsOf: url, options: .alwaysMapped)
        } catch {
            NSLog("[MMapTextFile] Failed to memory-map %@: %@", url.path, error.localizedDescription)
            return nil
        }
        self.fileSize = data.count

        // Detect encoding from first few KB.
        self.encoding = Self.detectEncoding(data: data)
    }

    // MARK: - Saving

    /// All bytes of the file. The mapping shows what another app writes into the same file, and has no more
    /// text where it was cut off: then these are not the bytes of any version, and no save may write them.
    func unchangedBytes() throws -> Data {
        guard let mappedState, source.flatMap(Self.state) == mappedState else { throw DocumentSaveError.changedOnDisk }
        return data
    }

    private static func state(of file: FileHandle) -> [Int]? {
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0 else { return nil }
        return [Int(info.st_size), info.st_mtimespec.tv_sec, info.st_mtimespec.tv_nsec]
    }

    // MARK: - Line Scanning

    /// Starts the background line-offset scan. Call once after init.
    /// The scan produces the line-offset table needed for exact line
    /// addressing. Until it completes, `extractLines` uses byte-offset
    /// estimation.
    ///
    /// For very large files (> 500 MB), only the initial portion is
    /// scanned eagerly. The remainder is scanned lazily on demand or
    /// progressively in the background to avoid paging in the entire
    /// file on open.
    func startLineScan() {
        guard !scanStarted else { return }
        scanStarted = true

        // For small-ish files (< 100 MB), scan synchronously on current
        // thread to avoid the async coordination complexity.
        if fileSize < 100 * 1024 * 1024 {
            performLineScan()
            return
        }

        // For large files, scan only the initial portion eagerly (enough
        // for the default window), then continue progressively in the
        // background. This avoids paging in the entire multi-GB file on open.
        let eagerBytes = min(fileSize, Self.eagerScanBytes)
        performPartialScan(upTo: eagerBytes)

        // Continue scanning the rest progressively in the background.
        if fileSize > Self.eagerScanBytes {
            scanQueue.async { [weak self] in
                self?.continueProgressiveScan(from: eagerBytes)
            }
        }
    }

    /// Bytes to scan eagerly on open. ~50 MB covers ~600K lines at 80 bytes/line,
    /// well beyond the default window size of 50K lines.
    private static let eagerScanBytes: Int = 50 * 1024 * 1024

    /// Scans line offsets up to the given byte position. Synchronous.
    private func performPartialScan(upTo endByte: Int) {
        let startTime = CFAbsoluteTimeGetCurrent()
        var offsets: [Int] = [0]
        let scanEnd = min(endByte, fileSize)
        offsets.reserveCapacity(scanEnd / 60)

        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

            appendLineStarts(in: 0..<scanEnd, of: basePtr, to: &offsets)
        }

        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        NSLog("[MMapTextFile] Partial scan: %d lines in %.2f sec (first %.1f MB of %.1f MB file)",
              offsets.count, elapsed,
              Double(scanEnd) / 1_048_576.0,
              Double(fileSize) / 1_048_576.0)

        self.lineOffsets = offsets
        self.scannedUpToByte = scanEnd

        // Mark as ready even though the full scan isn't done.
        // The viewport window can display with partial data.
        if scanEnd >= fileSize {
            self.isLineIndexReady = true
        } else {
            // Partial readiness — enough for initial display.
            self.isLineIndexReady = true
        }

        DispatchQueue.main.async { [weak self] in
            self?.onLineIndexReady?()
        }
    }

    /// Adds the start of each line that follows a line feed in `range`, unless
    /// the file ends there. A line feed in UTF-16 is two bytes on an even
    /// offset; a start between them would decode the whole part wrong.
    private func appendLineStarts(in range: Range<Int>, of bytes: UnsafePointer<UInt8>, to starts: inout [Int]) {
        guard encoding == .utf16LittleEndian || encoding == .utf16BigEndian else {
            // Byte by byte: this saturates the memory bandwidth (~10 GB/s).
            for i in range where bytes[i] == 0x0A && i + 1 < fileSize { starts.append(i + 1) }
            return
        }
        let low = encoding == .utf16LittleEndian ? 0 : 1
        for i in stride(from: range.lowerBound, to: range.upperBound, by: 2)
        where i + 2 < fileSize && bytes[i + low] == 0x0A && bytes[i + 1 - low] == 0 { starts.append(i + 2) }
    }

    /// How far the line scan has progressed (byte offset).
    private var scannedUpToByte: Int = 0

    /// Continues scanning from `startByte` to the end of file in chunks.
    /// Runs on background queue. Each chunk is ~50 MB to allow interleaving.
    private func continueProgressiveScan(from startByte: Int) {
        let chunkSize = 50 * 1024 * 1024  // 50 MB per chunk
        var currentByte = startByte

        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }

            while currentByte < fileSize {
                let chunkEnd = min(currentByte + chunkSize, fileSize)
                var newOffsets: [Int] = []
                newOffsets.reserveCapacity(chunkSize / 60)

                appendLineStarts(in: currentByte..<chunkEnd, of: basePtr, to: &newOffsets)

                // Append to the main array (thread-safe: only scan queue writes).
                self.lineOffsets.append(contentsOf: newOffsets)
                self.scannedUpToByte = chunkEnd
                currentByte = chunkEnd

                // Yield briefly to reduce memory pressure from page-ins.
                Thread.sleep(forTimeInterval: 0.01)
            }
        }

        NSLog("[MMapTextFile] Full scan complete: %d lines total", self.lineOffsets.count)
    }

    private func performLineScan() {
        let startTime = CFAbsoluteTimeGetCurrent()
        var offsets: [Int] = [0]
        offsets.reserveCapacity(fileSize / 60)  // Slightly denser estimate for reservation

        data.withUnsafeBytes { rawBuffer in
            guard let basePtr = rawBuffer.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            appendLineStarts(in: 0..<rawBuffer.count, of: basePtr, to: &offsets)
        }

        let elapsed = CFAbsoluteTimeGetCurrent() - startTime
        NSLog("[MMapTextFile] Line scan complete: %d lines in %.2f sec (%.1f MB file)",
              offsets.count, elapsed, Double(fileSize) / 1_048_576.0)

        // Publish results.
        self.lineOffsets = offsets
        self.scannedUpToByte = fileSize
        self.isLineIndexReady = true

        DispatchQueue.main.async { [weak self] in
            self?.onLineIndexReady?()
        }
    }

    // MARK: - Content Extraction

    /// Extracts a String for the given line range. Only decodes the
    /// byte range corresponding to those lines — O(requested lines),
    /// NOT O(file size).
    ///
    /// - Parameters:
    ///   - range: Half-open line range (0-based). Clamped to valid bounds.
    /// - Returns: Decoded string for those lines, and the actual line range used.
    func extractLines(_ range: Range<Int>) -> (text: String, actualRange: Range<Int>) {
        let clampedStart = max(0, min(range.lowerBound, lineCount - 1))
        let clampedEnd = max(clampedStart + 1, min(range.upperBound, lineCount))
        let actualRange = clampedStart..<clampedEnd

        let startByte = lineOffsets[clampedStart]
        let endByte: Int
        if clampedEnd < lineOffsets.count {
            endByte = lineOffsets[clampedEnd]
        } else {
            endByte = fileSize
        }

        // **UX-01 fix (2026-08-24):** decode the FULL byte range for the
        // requested lines. The previous `min(endByte - startByte,
        // maxChunkBytes)` clamp silently truncated the decoded text while
        // still reporting `actualRange` as the full 50 K-line span, so every
        // consumer (`windowedLoadedRange`, find, scroll mapping, status bar)
        // believed it held lines N…N+50000 when it actually held only the
        // first 10 MB of them. Files with long lines (> ~209 B average, e.g.
        // minified JSON or single-paragraph-per-line prose) hit this and lost
        // content with no indication.
        //
        // Memory safety is bounded by LINE COUNT at the callers
        // (`extractWindow`/`extractHead` pass at most `defaultWindowLines`),
        // which is the correct axis: it keeps the range honest. A byte clamp
        // cannot be applied here without also shrinking `actualRange`, and a
        // shrinking range would fight the scroll-driven window slide.
        let byteLen = endByte - startByte
        let slice = data[startByte..<(startByte + byteLen)]

        let text: String
        if encoding == .utf8 {
            text = String(decoding: slice, as: UTF8.self)
        } else {
            text = String(data: Data(slice), encoding: encoding) ?? String(decoding: slice, as: UTF8.self)
        }

        return (text, actualRange)
    }

    /// Extracts a viewport window centered around `centerLine`.
    /// Returns the text and the actual line range loaded.
    func extractWindow(centerLine: Int, windowSize: Int = defaultWindowLines) -> (text: String, range: Range<Int>) {
        let halfWindow = windowSize / 2
        let start = max(0, min(centerLine, lineCount - 1) - halfWindow)
        let end = min(lineCount, start + windowSize)
        let result = extractLines(start..<end)
        return (text: result.text, range: result.actualRange)
    }

    /// Extracts the first N lines for initial display (before scroll).
    func extractHead(lines: Int = defaultWindowLines) -> (text: String, range: Range<Int>) {
        let result = extractLines(0..<min(lines, lineCount))
        return (text: result.text, range: result.actualRange)
    }

    /// Converts a scroll fraction (0.0–1.0) to a line number.
    func lineForFraction(_ fraction: CGFloat) -> Int {
        let count = isLineIndexReady ? lineCount : estimatedLineCount
        return max(0, min(count - 1, Int(fraction * CGFloat(count))))
    }

    /// Byte offset where `line` starts, or nil when the index does not
    /// reach that far yet. Needed by find navigation (UX-01) to translate a
    /// whole-file character offset into a line to slide the window to.
    func byteOffset(forLine line: Int) -> Int? {
        guard line >= 0, line < lineOffsets.count else { return nil }
        return lineOffsets[line]
    }

    /// The 0-based line containing `byteOffset`, via binary search over the
    /// line-offset index. Returns nil until the index covers that offset.
    ///
    /// UX-01 (2026-08-24): find searches the whole file and gets back a
    /// character offset; the windowed editor is addressed in LINES. This is
    /// the bridge. It is deliberately byte-based — `lineOffsets` are byte
    /// offsets — so callers converting from UTF-16 character offsets must
    /// convert to bytes first (see `utf8Offset(forUTF16Offset:)`).
    func line(containingByteOffset byteOffset: Int) -> Int? {
        guard byteOffset >= 0, !lineOffsets.isEmpty else { return nil }
        guard byteOffset >= lineOffsets[0] else { return 0 }
        // Offsets past the scanned prefix cannot be resolved yet.
        if byteOffset >= lineOffsets[lineOffsets.count - 1] {
            return isLineIndexReady ? lineOffsets.count - 1 : nil
        }
        var lo = 0
        var hi = lineOffsets.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) / 2
            if lineOffsets[mid] <= byteOffset { lo = mid } else { hi = mid }
        }
        return lo
    }

    // MARK: - UTF-8 byte ↔ UTF-16 offset conversion (UX-01)

    /// UTF-16 offset equivalent to a UTF-8 `byteOffset`.
    ///
    /// Find works in UTF-16 offsets (`NSRange`) against the document string,
    /// while `lineOffsets` are byte offsets into the mapped file. Converting
    /// via `String` — `substring(to:).utf8.count` or walking `String.utf8` —
    /// costs a multi-megabyte allocation or an index walk per call, on the
    /// main thread, for a 58 MB file. Both scans below instead read the mapped
    /// bytes directly with no allocation, using UTF-8's structure:
    ///
    ///   • every byte that is not a continuation byte (`0b10xxxxxx`) starts
    ///     exactly one Unicode scalar;
    ///   • a scalar whose lead byte is `0xF0…0xF7` is outside the BMP and so
    ///     occupies TWO UTF-16 code units (a surrogate pair), everything else
    ///     occupies one.
    ///
    /// Non-UTF-8 encodings fall back to a 1:1 assumption, which is correct for
    /// the single-byte latin1 fallback — the only other encoding this class
    /// produces.
    ///
    /// **Cost.** A conversion is O(bytes scanned), so a one-entry memo is kept
    /// per direction. `MemoryMappedFindTarget` asks for the same window-start
    /// offset on every selection read and highlight pass and only gets a new
    /// one when the window slides, so in practice the scan runs once per slide
    /// rather than once per keystroke. Callers on the main thread must still
    /// avoid conversions in a per-frame path.
    func utf16Offset(forByteOffset byteOffset: Int) -> Int {
        guard encoding == .utf8 else { return min(byteOffset, fileSize) }
        let end = max(0, min(byteOffset, fileSize))
        guard end > 0 else { return 0 }
        if let cached = utf16ForByteMemo, cached.byte == end { return cached.utf16 }
        var units = 0
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<end {
                let b = base[i]
                if b & 0xC0 == 0x80 { continue }        // continuation byte
                units += (b >= 0xF0) ? 2 : 1           // 4-byte lead → surrogate pair
            }
        }
        utf16ForByteMemo = (end, units)
        return units
    }

    /// Inverse of `utf16Offset(forByteOffset:)`: the UTF-8 byte offset that a
    /// given UTF-16 offset corresponds to. Same allocation-free scan and memo.
    ///
    /// A UTF-16 offset can land *inside* a surrogate pair (e.g. offset 1 of a
    /// 2-unit emoji), which has no byte boundary of its own. Such an offset is
    /// resolved to the START of the scalar that contains it — the only mapping
    /// that keeps a subsequent byte→UTF-16 conversion self-consistent, and the
    /// behaviour a text selection wants (never split a character). Verified by
    /// `test_offsetConversion_roundTrips`, which caught the original version
    /// returning the *next* scalar and so drifting by one unit per emoji.
    func byteOffset(forUTF16Offset utf16Offset: Int) -> Int {
        guard encoding == .utf8 else { return min(utf16Offset, fileSize) }
        guard utf16Offset > 0 else { return 0 }
        if let cached = byteForUTF16Memo, cached.utf16 == utf16Offset { return cached.byte }
        var units = 0
        var byteIndex = fileSize
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress?.assumingMemoryBound(to: UInt8.self) else { return }
            for i in 0..<fileSize {
                let b = base[i]
                if b & 0xC0 == 0x80 { continue }        // continuation byte
                if units >= utf16Offset {
                    byteIndex = i
                    return
                }
                let width = (b >= 0xF0) ? 2 : 1
                // The requested offset falls inside this scalar (only possible
                // for a surrogate pair): this scalar's own start is the answer.
                if units + width > utf16Offset {
                    byteIndex = i
                    return
                }
                units += width
            }
        }
        byteForUTF16Memo = (byteIndex, utf16Offset)
        return byteIndex
    }

    /// One-entry memos for the two conversions above. The access pattern is
    /// "same offset repeatedly, then a new one after a window slide", which a
    /// single slot serves as well as a dictionary and without growth.
    private var utf16ForByteMemo: (byte: Int, utf16: Int)?
    private var byteForUTF16Memo: (byte: Int, utf16: Int)?

    // MARK: - Encoding Detection

    private static func detectEncoding(data: Data) -> String.Encoding {
        // Check first 8 KB for BOM or encoding markers.
        let probeSize = min(8192, data.count)
        let probe = data.prefix(probeSize)

        // UTF-8 BOM
        if probe.count >= 3, probe[0] == 0xEF, probe[1] == 0xBB, probe[2] == 0xBF {
            return .utf8
        }
        // UTF-16 LE BOM
        if probe.count >= 2, probe[0] == 0xFF, probe[1] == 0xFE {
            return .utf16LittleEndian
        }
        // UTF-16 BE BOM
        if probe.count >= 2, probe[0] == 0xFE, probe[1] == 0xFF {
            return .utf16BigEndian
        }

        // Try to validate as UTF-8 by checking the first few KB. The probe may end inside a
        // character: up to three bytes of it are then left out.
        let isCut = probe.count < data.count
        if (0...(isCut ? 3 : 0)).contains(where: { isValidUTF8(probe.dropLast($0)) }) {
            return .utf8
        }

        // Fallback to ISO Latin 1 (single-byte, always succeeds).
        return .isoLatin1
    }

    /// Quick UTF-8 validity check on a data prefix.
    private static func isValidUTF8(_ data: Data) -> Bool {
        var iter = data.makeIterator()
        var decoder = UTF8()
        while true {
            switch decoder.decode(&iter) {
            case .scalarValue: continue
            case .emptyInput: return true
            case .error: return false
            }
        }
    }
}
