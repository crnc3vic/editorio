//
//  MinimapWrap.swift
//  Editorio
//
//  The font and the width that decide where the editor's rows end, and the
//  advance of each character in that font. Filled while the text is read, from
//  any thread: two threads can only write the same value.
//

import AppKit

final class MinimapWrap: @unchecked Sendable {
    let font: NSFont
    /// Width of a row, in points.
    let width: Double
    /// Distance of the tab stops: the text views keep AppKit's 28 points.
    let tabWidth: Double
    let table: Table

    init(font: NSFont, width: CGFloat, tabWidth: CGFloat = 28) {
        self.font = font
        self.width = Double(width)
        table = Table.shared(for: font)
        self.tabWidth = Double(tabWidth)
    }

    func hasSameRows(as other: MinimapWrap) -> Bool {
        table === other.table && width == other.width && tabWidth == other.tabWidth
    }

    /// Advances and line-break classes of the characters of one font.
    final class Table: @unchecked Sendable {
        let font: NSFont
        let ascii: UnsafeMutablePointer<Float>
        let asciiClass: UnsafeMutablePointer<MinimapLineBreaks.Class>
        private static let size = 0x20000
        private let advances: UnsafeMutablePointer<Float>
        private let classes: UnsafeMutablePointer<UInt8>

        private static let lock = NSLock()
        private static var recent: [Table] = []

        static func shared(for font: NSFont) -> Table {
            lock.lock()
            defer { lock.unlock() }
            if let known = recent.first(where: { $0.font == font }) { return known }
            let table = Table(font)
            recent = Array(([table] + recent).prefix(4))
            return table
        }

        private init(_ font: NSFont) {
            self.font = font
            advances = .allocate(capacity: Self.size)
            advances.initialize(repeating: -1, count: Self.size)
            classes = .allocate(capacity: Self.size)
            classes.initialize(repeating: MinimapLineBreaks.Class.unknown.rawValue, count: Self.size)
            ascii = advances
            asciiClass = .allocate(capacity: 128)
            asciiClass.initialize(from: MinimapLineBreaks.ascii, count: 128)
            for code in 0..<128 { advances[code] = measure(UInt32(code)) }
        }

        deinit {
            advances.deallocate()
            classes.deallocate()
            asciiClass.deallocate()
        }

        func lineBreakClass(_ scalar: UInt32) -> MinimapLineBreaks.Class {
            let index = Int(scalar)
            guard index < Self.size else { return MinimapLineBreaks.classify(scalar) }
            if let known = MinimapLineBreaks.Class(rawValue: classes[index]), known != .unknown { return known }
            let found = MinimapLineBreaks.classify(scalar)
            classes[index] = found.rawValue
            return found
        }

        func advance(_ scalar: UInt32) -> Float {
            let index = Int(scalar)
            guard index < Self.size else { return measure(scalar) }
            if advances[index] < 0 { advances[index] = measure(scalar) }
            return advances[index]
        }

        private func measure(_ scalar: UInt32) -> Float {
            if scalar < 0x20 { return scalar == 0x09 ? measure(0x20) : 0 }
            guard let value = Unicode.Scalar(scalar) else { return measure(0x3F) }
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(value), attributes: [.font: font]))
            return Float(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
    }
}
