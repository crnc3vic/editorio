//
//  PerfLogger.swift
//  Editorio
//
//  User-action telemetry logger for automated performance
//  analysis. Writes timestamped events to a flat file at
//  `/tmp/editorio-perf.log` so analysis scripts can scrape latency
//  metrics, detect freezes, and reconstruct user sessions without
//  parsing the unified system log.
//
//  Log format — one event per line:
//
//      <abs-time-secs> ACTION <type> [key=value ...]
//
//  Example session lines:
//
//      9203.123456 ACTION app_launch
//      9203.567890 ACTION file_open path=test.md size_bytes=15276940 duration_ms=42.1
//      9210.111222 ACTION tab_switch from=A.md to=B.md duration_ms=12.3
//      9211.333444 ACTION view_toggle from=preview to=source doc=B.md duration_ms=5.7
//      9215.555666 ACTION key_press char=X doc=B.md
//      9220.777888 ACTION main_thread_freeze duration_ms=185.0
//
//  - **Disabled in Release.** All `mark` / `markStart` / `markEnd`
//    calls compile to no-ops in non-DEBUG builds.
//  - **Lock-free fast path.** A serial queue serialises writes;
//    callers on any thread can `mark` without blocking other
//    threads beyond queue enqueue (~1 µs).
//  - **High-resolution timestamp.** `CFAbsoluteTimeGetCurrent`
//    delivers microsecond precision.
//

import Foundation

enum PerfLogger {

    /// Path of the flat log file. Test harnesses clear this file
    /// at the start of a run; the app appends per `mark(_:)` call.
    ///
    /// Resolves to `<repo-root>/testing/results/perf-session.log`
    /// when the repo root is discoverable from the running binary's
    /// path; otherwise falls back to `/tmp/editorio-perf.log`. The
    /// repo path is preferred so the log lives next to its
    /// analysis docs and persists across
    /// test sessions for git-tracked diffing.
    static let logPath: String = {
        // Walk up from the executable's directory looking for a
        // sibling `testing/` folder — the repo's well-known
        // performance log location.
        let exe = Bundle.main.bundlePath
        var url = URL(fileURLWithPath: exe).deletingLastPathComponent()
        for _ in 0..<10 {
            let candidate = url.appendingPathComponent("testing")
            if FileManager.default.fileExists(atPath: candidate.path) {
                let resultsDir = candidate.appendingPathComponent("results")
                try? FileManager.default.createDirectory(
                    at: resultsDir,
                    withIntermediateDirectories: true
                )
                return resultsDir.appendingPathComponent("perf-session.log").path
            }
            let parent = url.deletingLastPathComponent()
            if parent.path == url.path { break }
            url = parent
        }
        // Fallback for builds whose binary lives outside the repo
        // (e.g. installed apps): honour EDITORIO_PERF_LOG, otherwise /tmp.
        if let custom = ProcessInfo.processInfo.environment["EDITORIO_PERF_LOG"], !custom.isEmpty {
            return custom
        }
        return "/tmp/editorio-perf.log"
    }()

    /// Serial queue for ordered writes. Marked `userInitiated` so
    /// it doesn't lag behind UI work but also doesn't preempt the
    /// main thread.
    private static let queue = DispatchQueue(
        label: "com.editorio.perflogger",
        qos: .userInitiated
    )

    /// File handle, lazily opened with O_APPEND so each write is
    /// atomic and the test harness can `tail -f` the log live.
    private static var handle: FileHandle? = {
        if !FileManager.default.fileExists(atPath: logPath) {
            FileManager.default.createFile(atPath: logPath, contents: nil)
        }
        let url = URL(fileURLWithPath: logPath)
        if let h = try? FileHandle(forWritingTo: url) {
            try? h.seekToEnd()
            return h
        }
        return nil
    }()

    /// In-flight start timestamps keyed on user-supplied event ID.
    /// Used by `markStart` / `markEnd` to compute durations
    /// without the caller having to plumb timestamps manually.
    private static var pendingStarts: [String: CFAbsoluteTime] = [:]
    private static let startsLock = NSLock()

    // MARK: - Public API

    /// Record an event with optional key=value attributes.
    /// Safe to call from any thread; never blocks the caller
    /// beyond queue enqueue. No-op in Release.
    static func action(_ type: String, _ attrs: [String: String] = [:]) {
        #if DEBUG
        let t = CFAbsoluteTimeGetCurrent()
        let attrString = attrs.isEmpty
            ? ""
            : " " + attrs.sorted { $0.key < $1.key }
                .map { "\($0.key)=\(escape($0.value))" }
                .joined(separator: " ")
        let line = String(format: "%.6f ACTION %@%@\n", t, type, attrString)
        write(line)
        #endif
    }

    /// Begin timing a long-running action; pair with `markEnd(id:)`
    /// to log it with `duration_ms` automatically.
    static func markStart(_ id: String, _ type: String, _ attrs: [String: String] = [:]) {
        #if DEBUG
        let t = CFAbsoluteTimeGetCurrent()
        startsLock.lock()
        pendingStarts[id] = t
        startsLock.unlock()
        action("\(type)_start", attrs)
        #endif
    }

    /// End a previously-started action, logging duration.
    static func markEnd(_ id: String, _ type: String, _ attrs: [String: String] = [:]) {
        #if DEBUG
        let t = CFAbsoluteTimeGetCurrent()
        startsLock.lock()
        let start = pendingStarts.removeValue(forKey: id)
        startsLock.unlock()
        var merged = attrs
        if let start = start {
            let durationMs = (t - start) * 1000
            merged["duration_ms"] = String(format: "%.2f", durationMs)
        }
        action("\(type)_end", merged)
        #endif
    }

    /// Record a single-shot action with a measured duration block.
    /// Convenient for inline timing of synchronous work.
    @discardableResult
    static func measure<T>(_ type: String,
                           _ attrs: [String: String] = [:],
                           _ body: () throws -> T) rethrows -> T {
        #if DEBUG
        let start = CFAbsoluteTimeGetCurrent()
        let result = try body()
        let durationMs = (CFAbsoluteTimeGetCurrent() - start) * 1000
        var merged = attrs
        merged["duration_ms"] = String(format: "%.2f", durationMs)
        action(type, merged)
        return result
        #else
        return try body()
        #endif
    }

    /// Reset the log file. Test harnesses call this before a run
    /// so the file only contains marks from the current session.
    static func reset() {
        #if DEBUG
        queue.async {
            try? handle?.seek(toOffset: 0)
            try? handle?.truncate(atOffset: 0)
        }
        #endif
    }

    /// Block until every queued write reaches disk. Test harnesses
    /// call this before reading the log so they don't miss events
    /// that were enqueued seconds before app termination but never
    /// drained because the app was abruptly killed.
    static func flush() {
        #if DEBUG
        queue.sync {
            try? handle?.synchronize()
        }
        #endif
    }

    // MARK: - Private

    private static func write(_ line: String) {
        queue.async {
            if let data = line.data(using: .utf8), let h = handle {
                try? h.write(contentsOf: data)
            }
        }
    }

    /// Escape a value so it can be safely round-tripped via
    /// whitespace-split parsing on the analyser side. Replaces
    /// spaces with `_` and newlines with `\n`. Quotes intentionally
    /// not used so naive `cut`-based parsers work.
    private static func escape(_ s: String) -> String {
        var t = s
        t = t.replacingOccurrences(of: "\n", with: "\\n")
        t = t.replacingOccurrences(of: " ", with: "_")
        return t
    }
}
