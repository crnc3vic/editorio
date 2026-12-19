//
//  PieceTreeNode.swift
//  Editorio
//
//  Part of the piece-tree storage layer.
//
//  A `Piece` is a *reference* into one of the piece tree's append-only
//  `PieceTreeBuffer`s. Pieces are immutable value types (struct):
//  mutating an "edit" creates new piece records and either splices
//  them into the document order or replaces existing ones.
//
//  Algorithm reference: vscode-textbuffer/src/pieceTreeBase.ts.
//
//  The current version ships a sorted-array indexing strategy (see PieceTree.swift);
//  the future RB-tree upgrade will live in this file as `PieceTreeNode`
//  carrying the augmented metadata. Currently this file holds only the
//  piece value type; that is sufficient for the array variant.
//

import Foundation

/// One contiguous slice into a `PieceTreeBuffer`. Multiple pieces
/// in document order produce the document's UTF-16 sequence.
///
/// Invariants:
/// - `bufferIndex` is a valid index into `PieceTree.buffers`.
/// - `start >= 0`, `length >= 0`, `start + length <= buffer.length`.
/// - `lineFeedCount == buffer.lineFeedCount(start:end:)` over the
///   piece's range — precomputed so cumulative metadata can be
///   maintained in O(1) per piece.
struct Piece: Equatable {
    /// Index into `PieceTree.buffers`. `0` = the change buffer.
    let bufferIndex: Int

    /// UTF-16 offset within the buffer.
    let start: Int

    /// UTF-16 length of this piece.
    let length: Int

    /// Number of line feeds inside `[start, start+length)`.
    let lineFeedCount: Int
}
