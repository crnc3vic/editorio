//
//  EditorMinimapView+StructuralMark.swift
//  Editorio
//
//  The marks of the structural minimap: headings and section breaks.
//

import CoreGraphics

extension EditorMinimapView {
    struct StructuralMark: Equatable {
        enum Kind: Equatable {
            case heading(level: Int)
            case section
        }
        let kind: Kind
        /// Line index (0-based) the mark was placed at.
        let line: Int
        /// y-position in minimap coordinates where the mark was drawn.
        let y: CGFloat

        /// A mark at the start of every run of three or more empty lines.
        static func sections(lineLengths: [Int], height: CGFloat) -> [Self] {
            let last = CGFloat(max(1, lineLengths.count - 1))
            var marks: [Self] = []
            var run = 0
            for (line, length) in (lineLengths + [1]).enumerated() {
                if length == 0 { run += 1; continue }
                if run >= 3 { marks.append(Self(kind: .section, line: line - run, y: CGFloat(line - run) / last * height)) }
                run = 0
            }
            return marks
        }
    }
}
