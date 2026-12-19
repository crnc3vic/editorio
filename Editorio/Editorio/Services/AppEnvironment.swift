//
//  AppEnvironment.swift
//  Editorio
//
//  Created on 2026-05-14.
//

import Foundation

/// Process-level environment flags. Single source of truth for "are we
/// running inside a test bundle?" — used to short-circuit any code path
/// that would otherwise present a blocking modal (NSAlert.runModal,
/// NSOpenPanel/NSSavePanel, AppStore.sync, etc.) during automated test
/// runs. Production behaviour is byte-identical to before whenever
/// `isRunningTests` is `false`.
enum AppEnvironment {

    /// True when the process is hosted by the XCTest runner.
    ///
    /// Detection uses the standard environment variables Apple sets for
    /// every XCTest invocation, plus a final fallback that checks for
    /// the `XCTestCase` symbol (covers cases where the env vars are not
    /// inherited, e.g. when tests are launched from a custom harness).
    /// The result is cached because none of these inputs change after
    /// process start.
    static let isRunningTests: Bool = {
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil { return true }
        if env["XCTestSessionIdentifier"] != nil { return true }
        if env["XCTestBundlePath"] != nil { return true }
        if NSClassFromString("XCTestCase") != nil { return true }
        return false
    }()

    /// True when the app is being driven by the AppleScript-based perf
    /// test harness (`testing/scripts/run-tests.sh`). The runner exports
    /// `EDITORIO_PERF_HARNESS=1` before launching the app, so:
    ///
    ///   • Autosave is disabled (no on-disk fixture mutation while a
    ///     scenario is mid-flight).
    ///   • Crash-recovery snapshot writes are disabled (recovery files
    ///     would persist across test runs and pop the recovery alert
    ///     on next launch).
    ///   • Dirty-doc save sheets are skipped on quit (the harness uses
    ///     `osascript -e 'quit'` for graceful shutdown — without this,
    ///     AppKit shows a modal "Save changes?" sheet and the harness
    ///     hangs until a human dismisses it, AND any "Save" click
    ///     writes the test's typed garbage to the on-disk fixture,
    ///     corrupting the next run's baseline).
    ///
    /// Production behaviour is unchanged when the env var is absent.
    /// Distinct from `isRunningTests` because XCTest needs different
    /// hermetic guards (modal panels suppression, dock-icon
    /// suppression) than the perf harness, which still wants the full
    /// UI to be present so input automation can drive it.
    static let isRunningPerfHarness: Bool = {
        return ProcessInfo.processInfo.environment["EDITORIO_PERF_HARNESS"] == "1"
    }()
}
