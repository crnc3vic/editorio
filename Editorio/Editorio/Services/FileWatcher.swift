//
//  FileWatcher.swift
//  Editorio
//
//  Says when the file at a path has a new version, whoever wrote it.
//
//  `NSFilePresenter` hears only about programs that coordinate their writes. Git,
//  a terminal, most editors and AI agents do not: they write in place, or put a new
//  file over the old one. This watches the file itself and follows the path when the
//  file behind it is replaced. The kernel says nothing about files on a server, so
//  coming back to Editorio counts as a reason to look too.
//

import Cocoa

final class FileWatcher {
    private let url: URL
    private let changed: () -> Void
    private var source: DispatchSourceFileSystemObject?
    private var isScheduled = false
    /// Grows with the time that a check takes, so a file that is written all the time cannot stall the app.
    private var pause: TimeInterval = 0.15
    private var activation: NSObjectProtocol?

    /// `changed` runs on the main thread, also when the file is gone. Main thread only.
    init(url: URL, changed: @escaping () -> Void) {
        self.url = url
        self.changed = changed
        attach()
        activation = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                            object: nil, queue: .main) { [weak self] _ in self?.schedule() }
    }

    deinit {
        source?.cancel()
        if let activation { NotificationCenter.default.removeObserver(activation) }
    }

    @discardableResult
    private func attach() -> Bool {
        let file = open(url.path, O_EVTONLY)
        guard file >= 0 else { return false }
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: file, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
        source.setCancelHandler { Darwin.close(file) }
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, source === self.source else { return }
            if source.data.isDisjoint(with: [.delete, .rename, .revoke]) {
                schedule()
            } else {
                source.cancel()
                self.source = nil
                follow(attempt: 0)
            }
        }
        self.source = source
        source.resume()
        return true
    }

    /// Finds the file that took the place of the old one. A replacement is there within
    /// moments; when none comes, the file is gone, and this keeps looking slowly.
    private func follow(attempt: Int) {
        if attach() { return schedule() }
        if attempt == 10 { schedule() }
        DispatchQueue.main.asyncAfter(deadline: .now() + (attempt < 10 ? 0.1 : 1)) { [weak self] in
            guard let self, source == nil else { return }
            follow(attempt: attempt + 1)
        }
    }

    private func schedule() {
        guard !isScheduled else { return }
        isScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + pause) { [weak self] in
            guard let self else { return }
            isScheduled = false
            let start = Date()
            changed()
            pause = min(5, max(0.15, Date().timeIntervalSince(start) * 10))
        }
    }
}
