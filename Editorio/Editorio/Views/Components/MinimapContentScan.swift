//
//  MinimapContentScan.swift
//  Editorio
//
//  One pass over a document's UTF-8 bytes for `EditorMinimapView`: per-line byte
//  lengths, per-line classes and heading levels. memchr/memmem keep a 10 MB
//  document at milliseconds even in Debug. The Character-level `String.split`
//  version it replaces grapheme-walked a bridged NSString on the main thread for
//  ~9 s (Debug) after every large-tier edit, which also pushed the D-UK undo
//  flush past its 3 s bound (RC sweep fdb0cae, 10 MB 0/3).
//

import Foundation

enum MinimapContentScan {
    typealias LineClass = EditorMinimapView.LineClass

    struct Result: Equatable {
        var lineLengths: [Int]
        var lineClasses: [LineClass]
        /// Line index → ATX heading level 1–6: `#`s at column 0, then a space.
        var headingLevels: [Int: Int]
    }

    static func scan(_ text: String) -> Result {
        var native = text
        native.makeContiguousUTF8()  // a bridged NSString transcodes once here
        return native.utf8.withContiguousStorageIfAvailable(scan(bytes:))
            ?? Array(native.utf8).withUnsafeBufferPointer(scan(bytes:))
    }

    static func scan(bytes: UnsafeBufferPointer<UInt8>) -> Result {
        var result = Result(lineLengths: [], lineClasses: [], headingLevels: [:])
        guard let base = bytes.baseAddress, !bytes.isEmpty else {
            return Result(lineLengths: [0], lineClasses: [.body], headingLevels: [:])
        }
        result.lineLengths.reserveCapacity(bytes.count / 40)
        result.lineClasses.reserveCapacity(bytes.count / 40)
        var inFence = false
        var start = 0
        while true {
            let newline = memchr(base + start, 0x0A, bytes.count - start)
            let end = newline.map { UnsafeRawPointer(base).distance(to: UnsafeRawPointer($0)) } ?? bytes.count
            let line = UnsafeBufferPointer(rebasing: bytes[start..<end])
            let index = result.lineLengths.count
            result.lineLengths.append(line.count)
            result.lineClasses.append(classify(line, inFence: &inFence))
            if let level = headingLevel(line) { result.headingLevels[index] = level }
            guard newline != nil else { break }
            start = end + 1
        }
        return result
    }

    private static let space = UInt8(ascii: " "), tab = UInt8(ascii: "\t"), hash = UInt8(ascii: "#")

    /// Markdown heuristics only (no parser), so the minimap works while a large
    /// file's parse is still in flight.
    private static func classify(_ line: UnsafeBufferPointer<UInt8>, inFence: inout Bool) -> LineClass {
        let count = line.count
        var lead = 0
        while lead < count, line[lead] == space || line[lead] == tab { lead += 1 }
        // Fences toggle: every line between ``` (or ~~~) markers is code.
        if has(line, "```", at: lead) || has(line, "~~~", at: lead) {
            inFence.toggle()
            return .code
        }
        if inFence { return .code }
        // Indented code: the leading whitespace itself is the signal.
        if (has(line, "    ", at: 0) || has(line, "\t", at: 0)) && lead < count { return .code }
        if lead < count {
            let first = line[lead]
            if first == hash {
                var level = 0
                while lead + level < count, line[lead + level] == hash, level <= 6 { level += 1 }
                let after = lead + level
                if level <= 6 && (after == count || line[after] == space) { return .heading }
            } else if first == UInt8(ascii: ">") {
                return .quote
            } else if first == UInt8(ascii: "-") || first == UInt8(ascii: "*") || first == UInt8(ascii: "+") {
                if lead + 1 == count || line[lead + 1] == space { return .list }
            } else if isDigit(first) {
                var i = lead
                while i < count, isDigit(line[i]) { i += 1 }
                if i + 1 < count, line[i] == UInt8(ascii: "."), line[i + 1] == space { return .list }
            }
        }
        // Cheap inline sniff: emphasis, then links.
        if contains(line, "**") || contains(line, "__") { return .emphasis }
        if contains(line, "](") || contains(line, "http://") || contains(line, "https://") { return .link }
        return .body
    }

    /// `#`s from column 0 followed by a space; more than six reads as 6.
    private static func headingLevel(_ line: UnsafeBufferPointer<UInt8>) -> Int? {
        var level = 0
        while level < line.count, line[level] == hash { level += 1 }
        guard level > 0, level < line.count, line[level] == space else { return nil }
        return min(level, 6)
    }

    private static func isDigit(_ byte: UInt8) -> Bool { byte >= 0x30 && byte <= 0x39 }

    private static func has(_ line: UnsafeBufferPointer<UInt8>, _ literal: StaticString, at offset: Int) -> Bool {
        let length = literal.utf8CodeUnitCount
        guard offset + length <= line.count, let base = line.baseAddress else { return false }
        return memcmp(base + offset, literal.utf8Start, length) == 0
    }

    private static func contains(_ line: UnsafeBufferPointer<UInt8>, _ literal: StaticString) -> Bool {
        guard let base = line.baseAddress, line.count >= literal.utf8CodeUnitCount else { return false }
        return memmem(base, line.count, literal.utf8Start, literal.utf8CodeUnitCount) != nil
    }
}
