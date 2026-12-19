//
//  EOLDetector.swift
//  Editorio
//
//  Created on 2026-05-14.
//
//  Pure-logic detection of end-of-line conventions (LF / CRLF / CR).
//

import Foundation

enum LineEnding: String, Equatable {
    case lf    = "\n"
    case crlf  = "\r\n"
    case cr    = "\r"

    /// Human-readable label for the status bar.
    var displayName: String {
        switch self {
        case .lf:   return "LF"
        case .crlf: return "CRLF"
        case .cr:   return "CR"
        }
    }
}

enum EOLDetector {

    /// Scan up to `maxBytes` of `text` and return the dominant line ending.
    /// Defaults to `.lf` when the buffer has no line terminators or is empty.
    static func detect(in text: String, maxBytes: Int = 65_536) -> LineEnding {
        let nsText = text as NSString
        let length = min(nsText.length, maxBytes)
        var lf = 0, crlf = 0, cr = 0
        var i = 0
        while i < length {
            let ch = nsText.character(at: i)
            if ch == 0x0D {
                if i + 1 < length, nsText.character(at: i + 1) == 0x0A {
                    crlf += 1
                    i += 2
                    continue
                }
                cr += 1
            } else if ch == 0x0A {
                lf += 1
            }
            i += 1
        }
        let max = Swift.max(lf, Swift.max(crlf, cr))
        if max == 0 { return .lf }
        if max == crlf { return .crlf }
        if max == cr   { return .cr }
        return .lf
    }
}
