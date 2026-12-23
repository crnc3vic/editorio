//
//  DocumentLoadError.swift
//  Editorio
//
//  Why a file is refused on open, with the reason the open alert shows.
//

import Foundation

/// Why a save writes nothing.
enum DocumentSaveError: Error, LocalizedError {
    case changedOnDisk
    var errorDescription: String? { "Another app changed the file while it was open. Nothing was saved." }
    var recoverySuggestion: String? { "Close the file and open it again to see the new version." }
}

enum DocumentLoadError: Error, LocalizedError {
    case binaryFile, nulBytes
    /// NUL bytes in a file without a UTF-16/32 byte-order mark: text editors
    /// cannot keep them, so the file is refused with that specific reason.
    static func refusal(for probe: Data) -> DocumentLoadError {
        probe.contains(0x00) ? .nulBytes : .binaryFile
    }
    var errorDescription: String? {
        switch self {
        case .binaryFile:
            return "Editorio cannot open binary files. The selected file appears to contain binary data."
        case .nulBytes:
            return "The file contains NUL (zero) bytes, so Editorio treats it as binary data."
        }
    }
    // NSDocument shows its own "could not be opened" title; this is the reason under it.
    var failureReason: String? { errorDescription }
    var recoverySuggestion: String? {
        self == .nulBytes ? "Remove the NUL bytes with another tool, or save the file as UTF-16 with a byte-order mark." : nil
    }
}
