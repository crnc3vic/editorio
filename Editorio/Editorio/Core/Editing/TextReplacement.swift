//
//  TextReplacement.swift
//  Editorio
//
//  The one replacement that turns an old text into a new one.
//

import Foundation

struct TextReplacement: Equatable {
    var range: NSRange
    var text: String

    /// Nil when the texts are equal, unit for unit. As small as one range can be, and it never
    /// cuts a surrogate pair or a CRLF in half.
    init?(from old: String, to new: String) {
        let a = Array(old.utf16), b = Array(new.utf16)
        let shared = min(a.count, b.count)
        var head = 0
        while head < shared, a[head] == b[head] { head += 1 }
        if head == a.count, head == b.count { return nil }
        var tail = 0
        while tail < shared - head, a[a.count - 1 - tail] == b[b.count - 1 - tail] { tail += 1 }
        func splits(_ text: [UInt16], _ index: Int) -> Bool {
            guard index > 0, index < text.count else { return false }
            return (UTF16.isLeadSurrogate(text[index - 1]) && UTF16.isTrailSurrogate(text[index]))
                || (text[index - 1] == 0x0D && text[index] == 0x0A)
        }
        while splits(a, head) || splits(b, head) { head -= 1 }
        while splits(a, a.count - tail) || splits(b, b.count - tail) { tail -= 1 }
        range = NSRange(location: head, length: a.count - head - tail)
        text = String(decoding: b[head..<(b.count - tail)], as: UTF16.self)
    }
}
