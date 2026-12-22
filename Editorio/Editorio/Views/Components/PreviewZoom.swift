//
//  PreviewZoom.swift
//  Editorio
//
//  The preview's zoom as a pure transform: every font of the rendered text
//  scaled by the zoom level.
//

import Cocoa

enum PreviewZoom {
    /// Shows `content` at `level` in the large-file preview `view`, keeping its
    /// top line. The fonts are scaled off the main thread (1–2 s on 2 MB);
    /// the result is dropped when `isCurrent` says a newer zoom or render came.
    @MainActor static func reload(_ view: EditorTextView, with content: NSAttributedString, at level: CGFloat,
                       isCurrent: @escaping () -> Bool) {
        // Read now: by the time the fonts are scaled the frame may have moved.
        let top = view.stableGeometry?.topLineOffset(evenAtBottom: true)
        DispatchQueue.global(qos: .userInitiated).async {
            let zoomed = scaled(content, by: level)
            DispatchQueue.main.async { [weak view] in
                guard let view, isCurrent() else { return }
                view.stableGeometry?.keepTopLine(at: top)
                view.loadAttributedContent(zoomed)
                view.stableGeometry?.fontDidChange()
            }
        }
    }

    static func scaled(_ attributedString: NSAttributedString, by zoomLevel: CGFloat) -> NSAttributedString {
        guard zoomLevel != 1.0 else { return attributedString }
        let mutable = NSMutableAttributedString(attributedString: attributedString)
        var scaled: [NSFont: NSFont] = [:]  // a render has few distinct fonts and many runs
        mutable.beginEditing()
        mutable.enumerateAttribute(.font, in: NSRange(location: 0, length: mutable.length),
                                   options: .longestEffectiveRangeNotRequired) { value, range, _ in
            if let font = value as? NSFont {
                let scaledFont = scaled[font] ?? NSFont(descriptor: font.fontDescriptor, size: font.pointSize * zoomLevel) ?? font
                scaled[font] = scaledFont
                mutable.addAttribute(.font, value: scaledFont, range: range)
            }
        }
        mutable.enumerateAttribute(.editorioCode, in: NSRange(location: 0, length: mutable.length)) { value, range, _ in
            guard value != nil, let style = mutable.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  style.defaultTabInterval > 0 else { return }
            mutable.addAttribute(.paragraphStyle, value: CodeSource.zoomed(style, by: zoomLevel), range: range)
        }
        mutable.endEditing()
        return mutable
    }
}
