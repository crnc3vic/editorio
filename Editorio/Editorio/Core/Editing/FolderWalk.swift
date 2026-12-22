//
//  FolderWalk.swift
//  Editorio
//
//  Every file a person can edit in a folder and the folders in it, the nearest first.
//  Quick Open lists them, Search in Folder reads them.
//

import Foundation

enum FolderWalk {
    /// Folders full of files that a tool wrote or downloaded.
    static let skippedNames: Set<String> = [
        ".git", ".svn", ".hg", "node_modules", "build", "DerivedData", ".build",
        ".idea", "Pods", "vendor", ".venv", "__pycache__", ".DS_Store",
    ]

    /// Calls `visit` for each file until it returns false. Hidden files, packages and links to other folders are left out.
    static func visit(_ root: URL, _ visit: (_ file: URL, _ size: Int) -> Bool) {
        var folders = [root], next = 0
        while next < folders.count {
            let entries = (try? FileManager.default.contentsOfDirectory(
                at: folders[next], includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey],
                options: [.skipsHiddenFiles])) ?? []
            next += 1
            for url in entries.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey, .fileSizeKey])
                if values?.isDirectory == true {
                    if values?.isPackage != true, !skippedNames.contains(url.lastPathComponent) { folders.append(url) }
                } else if !visit(url, values?.fileSize ?? 0) {
                    return
                }
            }
        }
    }

    /// The files Editorio can edit, at most `limit`.
    static func editableFiles(in root: URL, limit: Int = 20_000, isCancelled: () -> Bool = { false }) -> [URL] {
        var files: [URL] = []
        visit(root) { url, _ in
            if FileTypeDescriptor.isEditableFile(at: url) { files.append(url) }
            return files.count < limit && !isCancelled()
        }
        return files
    }

    /// The path of `url` in `root`, or with `~` when it is somewhere else.
    static func shortPath(_ url: URL, in root: URL?) -> String {
        let path = url.standardizedFileURL.path
        if let root = root?.standardizedFileURL.path, path.hasPrefix(root + "/") { return String(path.dropFirst(root.count + 1)) }
        return (path as NSString).abbreviatingWithTildeInPath
    }
}
