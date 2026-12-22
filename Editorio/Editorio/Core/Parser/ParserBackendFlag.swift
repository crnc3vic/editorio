//
//  ParserBackendFlag.swift
//  Editorio
//

import Foundation

/// Tiny container that resolves the backend choice once and caches it.
///
/// Resolution order (highest priority first):
///   1. Test override set via `MarkdownParser.setRustParserEnabledForTesting`.
///   2. Env var `EDITORIO_RUST_PARSER` — accepts `1`/`0`/`true`/`false`/`yes`/`no`.
///   3. UserDefaults key `rustParserDisabled` — set to `YES` to force the
///      legacy cmark backend. Absent or `NO` means the Rust backend runs.
///
/// Default is **enabled** (Rust on). The opt-out flag is named
/// `…Disabled` deliberately so the absence of the key resolves to "use
/// the modern path" without a per-install migration.
final class ParserBackendFlag {
    private let lock = NSLock()
    private var resolved: Bool?

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        if let r = resolved { return r }

        // 1. Env var (highest priority — perf harness / CI uses this)
        if let raw = ProcessInfo.processInfo.environment["EDITORIO_RUST_PARSER"] {
            let truthy = ["1", "true", "yes", "on", "YES", "TRUE", "Yes", "On"].contains(raw)
            let falsy = ["0", "false", "no", "off", "NO", "FALSE", "No", "Off"].contains(raw)
            if truthy {
                resolved = true
                return true
            }
            if falsy {
                resolved = false
                return false
            }
            // Anything else: ignore the env var and fall through.
        }
        // 2. Explicit opt-out via UserDefaults (`rustParserDisabled = YES`).
        //    Absence of the key resolves to "Rust enabled" by design.
        if UserDefaults.standard.bool(forKey: "rustParserDisabled") {
            resolved = false
            return false
        }
        // 3. Default: Rust on.
        resolved = true
        return true
    }

    func override(_ enabled: Bool) {
        lock.lock()
        defer { lock.unlock() }
        resolved = enabled
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        resolved = nil
    }
}
