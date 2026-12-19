//
//  SecurityScopedBookmarkManager.swift
//  Editorio
//
//  Manages security-scoped bookmarks for persistent directory access
//  in a sandboxed environment. Prevents repeated TCC prompts for
//  Downloads, Documents, Desktop, etc.
//

import Cocoa
import os.log

/// Manages security-scoped bookmarks so the sandboxed app can persistently
/// access directories (e.g., the parent folder of a user-opened file) without
/// triggering repeated TCC permission prompts.
///
/// Usage:
/// - Call `resolveAllBookmarks()` on app launch to restore previous access.
/// - Call `storeBookmark(for:)` after the user grants access via NSOpenPanel.
/// - Call `accessDirectory(_:)` before accessing a directory's contents.
/// - Call `stopAccessingAll()` on app termination.
final class SecurityScopedBookmarkManager {

    // MARK: - Singleton

    static let shared = SecurityScopedBookmarkManager()

    // MARK: - Private

    private static let bookmarkKey = "com.editorio.securityScopedBookmarks"
    private let logger = Logger(subsystem: "app.editorio", category: "BookmarkManager")

    /// URLs currently being accessed (startAccessingSecurityScopedResource called).
    private var accessedURLs: [URL] = []

    /// Lock for thread safety.
    private let lock = NSLock()

    private init() {}

    // MARK: - Public API

    /// Resolves all stored bookmarks and begins accessing their security-scoped
    /// resources. Call this once during `applicationDidFinishLaunching`.
    func resolveAllBookmarks() {
        let bookmarks = loadBookmarkData()
        var validBookmarks: [String: Data] = [:]
        var resolvedCount = 0

        for (path, data) in bookmarks {
            var isStale = false
            do {
                let url = try URL(
                    resolvingBookmarkData: data,
                    options: .withSecurityScope,
                    relativeTo: nil,
                    bookmarkDataIsStale: &isStale
                )

                if isStale {
                    // Re-create bookmark from the resolved URL.
                    if let refreshed = createBookmarkData(for: url) {
                        validBookmarks[url.path] = refreshed
                    }
                    logger.info("Refreshed stale bookmark for: \(url.path)")
                } else {
                    validBookmarks[path] = data
                }

                if url.startAccessingSecurityScopedResource() {
                    lock.lock()
                    accessedURLs.append(url)
                    lock.unlock()
                    resolvedCount += 1
                }
            } catch {
                logger.warning("Failed to resolve bookmark for \(path): \(error.localizedDescription)")
                // Drop invalid bookmarks silently.
            }
        }

        // Persist cleaned-up bookmarks.
        saveBookmarkData(validBookmarks)
        logger.info("Resolved \(resolvedCount) security-scoped bookmarks")
    }

    /// Stores a security-scoped bookmark for the given directory URL.
    /// Call this after NSOpenPanel grants access to a file — pass the file's
    /// parent directory to enable future sidebar access.
    func storeBookmark(for url: URL) {
        guard url.isFileURL else { return }

        // Standardize so path comparisons work reliably.
        let standardized = url.standardizedFileURL

        guard let data = createBookmarkData(for: standardized) else {
            logger.warning("Failed to create bookmark for: \(standardized.path)")
            return
        }

        var bookmarks = loadBookmarkData()
        bookmarks[standardized.path] = data
        saveBookmarkData(bookmarks)
        logger.info("Stored bookmark for: \(standardized.path)")
    }

    /// Checks whether access to the directory is already granted. If a stored
    /// bookmark exists and resolves, begins accessing and returns `true`.
    /// If no bookmark exists, returns `false` (caller should request access).
    @discardableResult
    func accessDirectory(_ url: URL) -> Bool {
        let standardized = url.standardizedFileURL

        // Already accessed?
        lock.lock()
        let alreadyAccessed = accessedURLs.contains(where: { $0.path == standardized.path })
        lock.unlock()
        if alreadyAccessed { return true }

        // Try to resolve from stored bookmarks.
        let bookmarks = loadBookmarkData()
        guard let data = bookmarks[standardized.path] else { return false }

        var isStale = false
        do {
            let resolved = try URL(
                resolvingBookmarkData: data,
                options: .withSecurityScope,
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            )
            if resolved.startAccessingSecurityScopedResource() {
                lock.lock()
                accessedURLs.append(resolved)
                lock.unlock()
                return true
            }
        } catch {
            logger.warning("Failed to access directory \(standardized.path): \(error.localizedDescription)")
        }
        return false
    }

    /// Stops accessing all security-scoped resources. Call on app termination.
    func stopAccessingAll() {
        lock.lock()
        let urls = accessedURLs
        accessedURLs.removeAll()
        lock.unlock()

        for url in urls {
            url.stopAccessingSecurityScopedResource()
        }
        logger.info("Stopped accessing \(urls.count) security-scoped resources")
    }

    // Sole caller: SessionRestoreManager (opt-in launch restore, ticket 437).
    /// Adopts a scope the caller has ALREADY started, so `stopAccessingAll()`
    /// balances it at quit.
    ///
    /// Added 2026-08-24: `SessionRestoreManager`'s launch-time resolver calls
    /// `startAccessingSecurityScopedResource()` on each resolved bookmark and
    /// documented the scope as "released wholesale at quit by
    /// `stopAccessingAll()`" — which was false, because nothing ever told this
    /// manager about those URLs. They were started and never stopped, so the
    /// claim described a release path that did not exist.
    ///
    /// Deliberately does NOT start access itself: the session restorer must
    /// start the scope before the document controller reads the file and needs
    /// the start's success/failure at that moment. This only takes ownership of
    /// the teardown. De-duplicated by path so a URL adopted twice is stopped
    /// once — `stopAccessingSecurityScopedResource` is not reference-counted
    /// per call in a way worth relying on.
    func adoptStartedAccess(for url: URL) {
        let standardized = url.standardizedFileURL
        lock.lock()
        defer { lock.unlock() }
        guard !accessedURLs.contains(where: { $0.standardizedFileURL.path == standardized.path }) else { return }
        accessedURLs.append(url)
    }

    // MARK: - Private Helpers

    private func createBookmarkData(for url: URL) -> Data? {
        do {
            return try url.bookmarkData(
                options: .withSecurityScope,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        } catch {
            logger.warning("bookmarkData creation failed for \(url.path): \(error.localizedDescription)")
            return nil
        }
    }

    private func loadBookmarkData() -> [String: Data] {
        UserDefaults.standard.dictionary(forKey: Self.bookmarkKey) as? [String: Data] ?? [:]
    }

    private func saveBookmarkData(_ bookmarks: [String: Data]) {
        UserDefaults.standard.set(bookmarks, forKey: Self.bookmarkKey)
    }
}
