//
//  BinaryDetector.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Heuristic detection of binary content
//  (binary detection + refusal dialog).
//

import Foundation

enum BinaryDetector {

    /// Returns `true` when the data is "binary" by these heuristics:
    /// 1. Contains any NUL byte in the first 8 KB.
    /// 2. >5% of bytes in the first 8 KB are non-text control codes
    ///    (outside `\n`, `\r`, `\t`, `printable ASCII`, `valid UTF-8 multi-byte`).
    static func isBinary(_ data: Data, maxBytes: Int = 8192) -> Bool {
        let scan = data.prefix(maxBytes)
        if scan.isEmpty { return false }
        // UTF-16 and UTF-32 text with a byte-order mark is NUL-heavy by nature;
        // `FileEncodingDetector` decodes it by the mark.
        if hasUnicodeByteOrderMark(scan) { return false }

        // Quick NUL check.
        if scan.contains(0x00) { return true }

        // Try strict UTF-8 decode of the prefix; if successful with low
        // control-char ratio, treat as text.
        if let decoded = String(data: scan, encoding: .utf8) {
            let bad = decoded.unicodeScalars.reduce(into: 0) { acc, sc in
                let v = sc.value
                if v < 0x20 && v != 0x09 && v != 0x0A && v != 0x0D {
                    acc += 1
                }
            }
            return Double(bad) / Double(decoded.unicodeScalars.count) > 0.05
        }

        // Couldn't decode as UTF-8 with strict rules; fall back to byte ratio.
        var bad = 0
        for b in scan {
            if b < 0x20 && b != 0x09 && b != 0x0A && b != 0x0D {
                bad += 1
            }
        }
        return Double(bad) / Double(scan.count) > 0.05
    }

    /// A UTF-16 or UTF-32 byte-order mark, which `FileEncodingDetector` decodes by.
    static func hasUnicodeByteOrderMark(_ data: Data) -> Bool {
        data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) || data.starts(with: [0, 0, 0xFE, 0xFF])
    }
}
