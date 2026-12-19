//
//  PieceTreeTextStorage.swift
//  Editorio
//
//  Part of the piece-tree storage layer.
//
//  An `NSTextStorage` subclass that proxies content to a `PieceTree`
//  and attributes to an `AttributeStore`. Replaces the editor's
//  default `NSConcreteTextStorage` (whose backing is
//  `NSMutableAttributedString`).
//
//  Key behaviour:
//   - `replaceCharacters(in:with:)` calls `PieceTree.replace` →
//     O(P) splice + memcpy of the new text only.  No full-string
//     reallocation.
//   - `setAttributes(_:range:)` mutates the `AttributeStore` only.
//     The piece tree is untouched.
//   - `string` returns a cached `NSString` snapshot of the entire
//     document; the cache is invalidated on any edit.
//   - All `NSString`-side primitives (`length`, `character(at:)`,
//     `substring(with:)`, `getCharacters(_:range:)`) are served
//     directly from the piece tree without materialising a Swift
//     `String`.
//
//  Bridging discipline:
//   - This subclass's `string` *is* an `NSString` (the AppKit-required
//     property `string: String` bridges automatically — but this
//     happens at the AppKit boundary, not inside our hot paths).
//   - We override `mutableString` to return a custom
//     `PieceTreeNSMutableString` so that mutations go through the
//     piece tree even when AppKit calls into the storage's
//     mutable-string proxy (which happens in find/replace and
//     a few other code paths inside AppKit).
//

import Foundation
import AppKit

/// `NSTextStorage` backed by a `PieceTree` (text) and an
/// `AttributeStore` (attributes).
@objc final class PieceTreeTextStorage: NSTextStorage {

    // MARK: - State

    /// The piece-tree text storage.
    let pieceTree: PieceTree

    /// Per-document attributes.
    let attributeStore: AttributeStore

    /// Cached `NSString` snapshot of the document. Invalidated on
    /// every edit. Materialised lazily by `string` (AppKit calls
    /// `string` very frequently — once per layout pass — so the cache
    /// matters even though materialisation is fast).
    private var cachedString: NSString?

    /// Tracks the length delta caused by emoji→shortcode conversion
    /// in the most recent replaceCharacters call. Read by the paste
    /// handler to adjust the caret position. Reset to 0 after read.
    var lastConversionLengthDelta: Int = 0

    // MARK: - Init

    /// Empty document.
    override init() {
        self.pieceTree = PieceTree()
        self.attributeStore = AttributeStore(length: 0)
        super.init()
    }

    /// Initialise with an attributed string (used by tests and the
    /// rare AppKit code path that constructs a storage from a
    /// pasted attributed string).
    /// (allowed full-document read: this is a constructor, not a hot path.)
    override init(attributedString attrStr: NSAttributedString) {
        let s = attrStr.string
        let utf16 = Array(s.utf16)
        self.pieceTree = PieceTree(initialUTF16: utf16)
        self.attributeStore = AttributeStore(length: utf16.count)
        super.init()
        // Copy any attribute runs.
        // allowed full-document read: constructor copies the source attributed string.
        let fullRange = NSRange(location: 0, length: attrStr.length)
        attrStr.enumerateAttributes(
            in: fullRange,
            options: []
        ) { attrs, range, _ in
            if !attrs.isEmpty {
                attributeStore.setAttributes(attrs, range: range)
            }
        }
    }

    /// Initialise with a Swift `String`.
    convenience override init(string s: String) {
        self.init()
        if !s.isEmpty {
            replaceCharacters(in: NSRange(location: 0, length: 0), with: s)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("PieceTreeTextStorage init(coder:) is unavailable")
    }

    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) {
        return nil
    }

    // MARK: - NSAttributedString primitives (required overrides)

    /// AppKit's `string` is `String`; our backing is `NSString`. The
    /// bridge happens here once per AppKit query and is cached
    /// across queries until the next edit.
    override var string: String {
        if let cached = cachedString { return cached as String }
        let snap = pieceTree.fullString()
        cachedString = snap
        return snap as String
    }

    /// `NSString`-typed accessor (no Swift bridge). Call sites inside
    /// the editor that want to avoid materialising a Swift `String`
    /// should use this directly.
    @objc var nsString: NSString {
        if let cached = cachedString { return cached }
        let snap = pieceTree.fullString()
        cachedString = snap
        return snap
    }

    override var length: Int {
        return pieceTree.length
    }

    override func attributes(
        at location: Int,
        effectiveRange range: NSRangePointer?
    ) -> [NSAttributedString.Key: Any] {
        // AppKit asks `attributes(at: 0)` on empty docs; honour that.
        if pieceTree.length == 0 {
            range?.pointee = NSRange(location: 0, length: 0)
            return [:]
        }
        return attributeStore.attributes(at: location, effectiveRange: range)
    }

    // MARK: - NSTextStorage primitives (required overrides)

    /// DEPRECATED (2026-08-24 → no replacement needed). Was "skip mojibake
    /// repair AND emoji conversion"; the emoji conversion is gone (UX-12) and no
    /// caller has ever set this to true, so it now only describes a state
    /// nothing requests. Kept for one release in case an out-of-tree caller sets
    /// it; remove in a dedicated cleanup after a zero-reference check.
    var skipEmojiConversion = false

    override func replaceCharacters(in range: NSRange, with str: String) {
        // Fix mojibake: AppKit's pasteAsPlainText delivers emoji as
        // double-encoded text (UTF-8 bytes misread as Mac Roman).
        //
        // **UX-12 (2026-08-24):** mojibake repair is KEPT — it undoes real
        // double-encoding — but the emoji→shortcode rewrite that used to follow
        // it is gone. Repaired emoji is stored as emoji.
        let finalStr: String
        if !skipEmojiConversion,
           str.unicodeScalars.contains(where: { $0.value >= 0x80 && $0.value <= 0xFF || $0.value == 0xF8FF }),
           let macRomanData = str.data(using: .macOSRoman),
           let repaired = String(data: macRomanData, encoding: .utf8),
           repaired != str {
            finalStr = repaired
        } else {
            finalStr = str
        }

        let oldLen = range.length
        let newLen = (finalStr as NSString).length

        beginEditing()

        if newLen > 0 {
            (finalStr as NSString).getUTF16Buffer { ptr, len in
                pieceTree.replace(range: range, withUTF16: ptr, length: len)
            }
        } else if oldLen > 0 {
            pieceTree.delete(range)
        }

        attributeStore.handleEdit(
            editedRange: range,
            oldLength: oldLen,
            newLength: newLen,
            documentNewLength: pieceTree.length
        )

        cachedString = nil

        edited(.editedCharacters,
               range: range,
               changeInLength: newLen - oldLen)

        endEditing()
    }

    /// NSAttributedString overload — AppKit's pasteAsPlainText and
    /// other internal paths use this to insert attributed content.
    /// We strip attributes and apply emoji → shortcode conversion.
    override func replaceCharacters(in range: NSRange, with attrString: NSAttributedString) {
        replaceCharacters(in: range, with: attrString.string)
    }

    /// Catch setAttributedString which AppKit may use for paste.
    ///
    /// **Render fix (2026-05-22):** The previous implementation
    /// dropped to `replaceCharacters(in:with: String)` and discarded
    /// the attributed string's run table. The syntax highlighter
    /// returns an `NSAttributedString` with the editor foreground
    /// colour baked into every run; without those runs the
    /// `attributeStore` ended up empty, the layout manager queried
    /// it for runs that weren't there, and the typesetter raised
    /// `NSRunStorage _replaceElements(): replaced range … extends
    /// beyond current run storage size …` — at which point glyph
    /// generation aborted and the source pane painted empty even
    /// though `pieceTree` had the full text. Replace characters
    /// THEN materialise the attribute runs into `attributeStore` so
    /// layout has consistent metadata.
    override func setAttributedString(_ attrString: NSAttributedString) {
        let fullRange = NSRange(location: 0, length: pieceTree.length)
        replaceCharacters(in: fullRange, with: attrString.string)
        let newLen = (attrString.string as NSString).length
        if newLen > 0 {
            let newRange = NSRange(location: 0, length: newLen)
            beginEditing()
            attrString.enumerateAttributes(in: newRange, options: []) {
                attrs, runRange, _ in
                if !attrs.isEmpty {
                    attributeStore.setAttributes(attrs, range: runRange)
                }
            }
            edited(.editedAttributes, range: newRange, changeInLength: 0)
            endEditing()
        }
    }

    /// Fast path: replace `range` with the contents of an already-
    /// materialised UTF-16 buffer. Used by the paste pipeline to
    /// avoid re-bridging Swift `String` ↔ `NSString` on the main
    /// thread (the bridge for a 10 MB ASCII string costs ~200 ms
    /// even though the underlying memcpy is ~5 ms).  The off-main
    /// `Task.detached` materialises the UTF-16 buffer; main thread
    /// receives it and calls this method directly.
    @objc(replaceCharactersInRange:withUTF16Buffer:length:)
    func replaceCharacters(
        in range: NSRange,
        withUTF16 utf16: UnsafePointer<UInt16>?,
        length newLen: Int
    ) {
        // **UX-12 (2026-08-24):** the emoji→shortcode branch that used to sit
        // here is gone, and with it a full `NSString`→`String` bridge plus
        // grapheme walk of every buffer that reached this method. The UTF-16
        // buffer is now always stored directly — which is also what the
        // "avoid the bridge on main" contract in the doc comment above wanted.
        let oldLen = range.length
        beginEditing()
        if newLen > 0, let ptr = utf16 {
            pieceTree.replace(range: range, withUTF16: ptr, length: newLen)
        } else if oldLen > 0 {
            pieceTree.delete(range)
        }
        attributeStore.handleEdit(
            editedRange: range,
            oldLength: oldLen,
            newLength: newLen,
            documentNewLength: pieceTree.length
        )
        cachedString = nil
        edited(.editedCharacters,
               range: range,
               changeInLength: newLen - oldLen)
        endEditing()
    }

    /// Convenience: replace `range` with the contents of an
    /// `[UInt16]` buffer. Used by the paste pipeline.
    func replaceCharacters(in range: NSRange, withUTF16 buffer: [UInt16]) {
        buffer.withUnsafeBufferPointer { ptr in
            replaceCharacters(in: range, withUTF16: ptr.baseAddress, length: buffer.count)
        }
    }

    override func setAttributes(
        _ attrs: [NSAttributedString.Key: Any]?,
        range: NSRange
    ) {
        beginEditing()
        attributeStore.setAttributes(attrs, range: range)
        edited(.editedAttributes, range: range, changeInLength: 0)
        endEditing()
    }

    override func addAttribute(
        _ name: NSAttributedString.Key,
        value: Any,
        range: NSRange
    ) {
        beginEditing()
        attributeStore.addAttributes([name: value], range: range)
        edited(.editedAttributes, range: range, changeInLength: 0)
        endEditing()
    }

    override func addAttributes(
        _ attrs: [NSAttributedString.Key: Any] = [:],
        range: NSRange
    ) {
        beginEditing()
        attributeStore.addAttributes(attrs, range: range)
        edited(.editedAttributes, range: range, changeInLength: 0)
        endEditing()
    }

    override func removeAttribute(
        _ name: NSAttributedString.Key,
        range: NSRange
    ) {
        beginEditing()
        attributeStore.removeAttribute(name, range: range)  // D1: one pass, not one rewrite per span
        edited(.editedAttributes, range: range, changeInLength: 0)
        endEditing()
    }

    override var mutableString: NSMutableString {
        // NSTextStorage's default implementation routes mutations via
        // our `replaceCharacters(in:with:)` / `length` / `string`
        // primitives. Forwarding to `super.mutableString` keeps the
        // chain in place so AppKit code paths that mutate via the
        // mutable-string proxy still hit the piece tree.
        return super.mutableString
    }

    /// `NSTextStorage`'s default `processEditing()` invokes
    /// `fixAttributes(in: editedRange)` on every transaction. The
    /// stock `fixAttributes` walks the entire edited range character-
    /// by-character to enforce attribute-run consistency on the
    /// underlying `NSMutableAttributedString`. Our backing isn't
    /// `NSMutableAttributedString` — attributes live in
    /// `AttributeStore`, which keeps its own consistency by
    /// construction (spans never overlap; coalescing happens at
    /// mutation time). For a 10 MB paste, the stock fixAttributes
    /// pass alone costs ~200 ms on Release; overriding it as a no-op
    /// is what unlocks the spec's ≤ 16 ms `Document.apply()` budget.
    ///
    /// Font substitution for emoji is handled at the view-controller
    /// level by `applyEmojiFont(in:storage:)` after syntax
    /// highlighting applies attributes.
    override func fixAttributes(in range: NSRange) {
        // Intentionally empty — see file header.
        // Emoji font substitution handled by SourceViewController.
    }

    // MARK: - Optional NSAttributedString fast paths

    /// Convenience: read a substring of `range` directly from the
    /// piece tree as an `NSString`. This is *not* an `NSTextStorage`
    /// override (AppKit uses `getCharacters(_:range:)` via the
    /// `mutableString` proxy for layout reads); it's exposed so
    /// editor code that wants a substring without bridging to Swift
    /// `String` can call it.
    @objc func nsSubstring(in range: NSRange) -> NSString {
        return pieceTree.substring(range: range)
    }
}

// MARK: - NSString UTF-16 helper

extension NSString {

    /// Provide a temporary `UnsafePointer<UInt16>` over this NSString's
    /// UTF-16 contents. If the NSString's internal storage is already
    /// UTF-16 (the common case after a Swift `String` bridge), AppKit
    /// returns a pointer into that storage and the closure runs
    /// without an extra copy. If the storage is not UTF-16, we
    /// allocate a transient buffer.
    @inline(__always)
    func getUTF16Buffer<R>(_ body: (UnsafePointer<UInt16>?, Int) -> R) -> R {
        let len = self.length
        if len == 0 { return body(nil, 0) }
        if let fast = CFStringGetCharactersPtr(self as CFString) {
            return body(fast, len)
        }
        // Fallback: copy into a transient buffer.
        var buf = [UInt16](repeating: 0, count: len)
        getCharacters(&buf, range: NSRange(location: 0, length: len))
        return buf.withUnsafeBufferPointer { ptr in
            body(ptr.baseAddress, len)
        }
    }
}
