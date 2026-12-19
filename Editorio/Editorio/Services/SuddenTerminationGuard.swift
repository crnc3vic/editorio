//
//  SuddenTerminationGuard.swift
//  Editorio
//
//  Created on 2026-12-14 for D-437-2.
//
//  Info.plist declares `NSSupportsSuddenTermination` (and automatic
//  termination), so with only clean documents ⌘Q and logout end the process
//  with no AppKit hook at all: `applicationShouldTerminate` and
//  `applicationWillTerminate` never run. NSDocument opts out by itself while a
//  document is edited; it cannot see state that ONLY a quit hook writes — the
//  undone-past-an-autosave text (UX-03 / D-UK) and the opt-in session record
//  (ticket 437). Each such state holds this guard under its own key; while any
//  key is held the process opts out, so ⌘Q takes the normal path and the hook
//  runs. With no holds the fast exit stays.
//
//  Balanced by construction: one process-level disable for the first key, one
//  enable when the last key goes. Main thread only (CONTRIBUTING.md, "Engineering standards").
//

import Foundation

final class SuddenTerminationGuard {

    static let shared = SuddenTerminationGuard()

    /// `true` = opt out of sudden + automatic termination, `false` = opt back in.
    private let setDisabled: (Bool) -> Void
    private var holds: Set<AnyHashable> = []

    init(setDisabled: @escaping (Bool) -> Void = SuddenTerminationGuard.processTermination) {
        self.setDisabled = setDisabled
    }

    var isHolding: Bool { !holds.isEmpty }

    func isHeld(_ key: AnyHashable) -> Bool { holds.contains(key) }

    /// Idempotent per key.
    func hold(_ key: AnyHashable) {
        guard holds.insert(key).inserted, holds.count == 1 else { return }
        setDisabled(true)
    }

    /// Idempotent per key; an unknown key is a no-op.
    func release(_ key: AnyHashable) {
        guard holds.remove(key) != nil, holds.isEmpty else { return }
        setDisabled(false)
    }

    static func processTermination(disabled: Bool) {
        let info = ProcessInfo.processInfo
        let reason = "Editorio has state that only the quit path writes"
        if disabled {
            info.disableSuddenTermination()
            info.disableAutomaticTermination(reason)
        } else {
            info.enableSuddenTermination()
            info.enableAutomaticTermination(reason)
        }
    }
}
