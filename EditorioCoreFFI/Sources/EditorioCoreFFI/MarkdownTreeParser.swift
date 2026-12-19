// EditorioCoreFFI — Markdown tree parser
//
// Bridges `editorio_parse_tree` from the Rust core into Swift, returning a
// generic `Node` tree that the app can map to its own AST shape.
//
// Public surface:
//   - `MarkdownTreeParser.parse(_:)` → Node?
//   - `MarkdownTreeParser.formatVersion` (mirrors the Rust constant)
//
// The Node shape is intentionally close to cmark-gfm's tree (paragraphs,
// headings, code blocks, lists, links, tables, etc.) so callers can drop
// in a 1:1 conversion without re-thinking the AST. Tag bytes match the
// `KIND_*` constants in `EditorioCore/src/tree.rs`.

import Foundation
import CEditorioCore

/// A node kind tag emitted by the Rust serializer. Values are stable across
/// the wire and align with `KIND_*` in `tree.rs`.
public enum MarkdownNodeKindCode: UInt8, Sendable {
    case document = 0x01
    case paragraph = 0x02
    case heading = 0x03
    case blockquote = 0x04
    case list = 0x05
    case listItem = 0x06
    case codeBlock = 0x07
    case htmlBlock = 0x08
    case thematicBreak = 0x09
    case text = 0x0A
    case softBreak = 0x0B
    case lineBreak = 0x0C
    case code = 0x0D
    case htmlInline = 0x0E
    case emphasis = 0x0F
    case strong = 0x10
    case link = 0x11
    case image = 0x12
    case strikethrough = 0x13
    case table = 0x14
    case tableHeader = 0x15
    case tableRow = 0x16
    case tableCell = 0x17
    case taskListItem = 0x18
    case unknown = 0xFF
}

/// A single AST node decoded from the Rust tree blob.
public struct MarkdownTreeNode: Equatable, Sendable {
    public let kind: MarkdownNodeKindCode
    /// Heading level (1–6) for `.heading`.
    public let headingLevel: Int?
    /// `true` if this list is ordered. Only meaningful for `.list`.
    public let listOrdered: Bool?
    /// First number of an ordered list. Only meaningful for `.list`.
    public let listStart: Int?
    /// Task-list checked state. Only meaningful for `.taskListItem`.
    public let taskChecked: Bool?
    /// Inline literal: text/code/code-block content/HTML body.
    public let literal: String?
    /// Link or image URL.
    public let url: String?
    /// Link or image title.
    public let title: String?
    /// Code-block info string (e.g. the language tag).
    public let info: String?
    public let children: [MarkdownTreeNode]
}

public enum MarkdownTreeParserError: Error, Equatable {
    case nullInput
    case parseFailed
    /// Returned blob version doesn't match this build.
    case versionMismatch(received: UInt32, expected: UInt32)
    case truncatedBlob
    case malformedNode
    case invalidUTF8
}

public enum MarkdownTreeParser {

    /// Wire-format version this build understands. Must match the Rust side.
    public static var formatVersion: UInt32 {
        editorio_tree_format_version()
    }

    /// Parses a markdown source string into a tree. Returns `nil` for
    /// trivially-empty / unrecoverable inputs; throws on framing failures
    /// that indicate a Rust-side bug or format-version skew.
    public static func parse(_ source: String) throws -> MarkdownTreeNode {
        let blob = source.withCString { cstr -> EditorioTreeBlob in
            editorio_parse_tree(cstr)
        }
        defer { editorio_free_tree(blob) }

        guard blob.bytes != nil, blob.len >= 8 else {
            // Empty / NULL input case — synthesize an empty document so
            // callers don't have to special-case it.
            if blob.bytes == nil && source.isEmpty {
                return MarkdownTreeNode.emptyDocument()
            }
            throw MarkdownTreeParserError.parseFailed
        }

        let buffer = UnsafeBufferPointer(start: blob.bytes, count: Int(blob.len))
        var cursor = Cursor(buffer: buffer)

        let version = try cursor.readU32()
        guard version == formatVersion else {
            throw MarkdownTreeParserError.versionMismatch(
                received: version, expected: formatVersion)
        }
        let payloadLen = Int(try cursor.readU32())
        guard cursor.remaining >= payloadLen else {
            throw MarkdownTreeParserError.truncatedBlob
        }

        return try cursor.readNode()
    }

    /// Convenience: parse but swallow errors and return `nil` so the caller
    /// can fall back to the legacy parser.
    public static func parseOrNil(_ source: String) -> MarkdownTreeNode? {
        try? parse(source)
    }
}

// MARK: - Helpers

private extension MarkdownTreeNode {
    static func emptyDocument() -> MarkdownTreeNode {
        MarkdownTreeNode(
            kind: .document,
            headingLevel: nil,
            listOrdered: nil,
            listStart: nil,
            taskChecked: nil,
            literal: nil,
            url: nil,
            title: nil,
            info: nil,
            children: []
        )
    }
}

// MARK: - Byte cursor

private struct Cursor {
    let buffer: UnsafeBufferPointer<UInt8>
    var offset: Int = 0

    var remaining: Int { buffer.count - offset }

    mutating func readU8() throws -> UInt8 {
        guard remaining >= 1 else { throw MarkdownTreeParserError.truncatedBlob }
        let v = buffer[offset]
        offset += 1
        return v
    }

    mutating func readU32() throws -> UInt32 {
        guard remaining >= 4 else { throw MarkdownTreeParserError.truncatedBlob }
        let v = UInt32(buffer[offset])
            | (UInt32(buffer[offset + 1]) << 8)
            | (UInt32(buffer[offset + 2]) << 16)
            | (UInt32(buffer[offset + 3]) << 24)
        offset += 4
        return v
    }

    mutating func readU64() throws -> UInt64 {
        guard remaining >= 8 else { throw MarkdownTreeParserError.truncatedBlob }
        var v: UInt64 = 0
        for i in 0..<8 {
            v |= UInt64(buffer[offset + i]) << (8 * i)
        }
        offset += 8
        return v
    }

    mutating func readString() throws -> String {
        let len = Int(try readU32())
        guard remaining >= len else { throw MarkdownTreeParserError.truncatedBlob }
        if len == 0 {
            return ""
        }
        let slice = UnsafeBufferPointer(rebasing: buffer[offset..<offset + len])
        offset += len
        guard let s = String(bytes: slice, encoding: .utf8) else {
            throw MarkdownTreeParserError.invalidUTF8
        }
        return s
    }

    mutating func readNode() throws -> MarkdownTreeNode {
        let kindByte = try readU8()
        let kind = MarkdownNodeKindCode(rawValue: kindByte) ?? .unknown

        var headingLevel: Int? = nil
        var listOrdered: Bool? = nil
        var listStart: Int? = nil
        var taskChecked: Bool? = nil
        var literal: String? = nil
        var url: String? = nil
        var title: String? = nil
        var info: String? = nil

        switch kind {
        case .heading:
            headingLevel = Int(try readU8())
        case .list:
            listOrdered = (try readU8()) != 0
            listStart = Int(try readU64())
        case .taskListItem:
            taskChecked = (try readU8()) != 0
        case .codeBlock:
            info = try readString()
            literal = try readString()
        case .htmlBlock, .htmlInline, .text, .code:
            literal = try readString()
        case .link, .image:
            url = try readString()
            title = try readString()
        default:
            break
        }

        let childCount = Int(try readU32())
        // Defensive: cap blow-up so a malicious / corrupt blob can't OOM the app.
        guard childCount <= 1_000_000 else {
            throw MarkdownTreeParserError.malformedNode
        }
        var children: [MarkdownTreeNode] = []
        children.reserveCapacity(childCount)
        for _ in 0..<childCount {
            children.append(try readNode())
        }

        return MarkdownTreeNode(
            kind: kind,
            headingLevel: headingLevel,
            listOrdered: listOrdered,
            listStart: listStart,
            taskChecked: taskChecked,
            literal: literal,
            url: url,
            title: title,
            info: info,
            children: children
        )
    }
}
