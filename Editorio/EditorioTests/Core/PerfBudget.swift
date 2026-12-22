//
//  PerfBudget.swift
//  EditorioTests
//
//  The switch for wall-clock budgets. A shared CI runner can stall for longer
//  than a budget allows, so CI sets EDITORIO_SKIP_PERF_BUDGETS=1.
//
//  Every budget under 3 s reads it. A limit of 3 s or more only catches a hang,
//  has room for a slow runner, and stays on.
//

import XCTest

enum PerfBudget {
    static let isEnforced = ProcessInfo.processInfo.environment["EDITORIO_SKIP_PERF_BUDGETS"] != "1"

    /// For a test that measures only time. A test that also checks behaviour runs
    /// everywhere and puts its budget behind `isEnforced`.
    static func skipUnlessEnforced() throws {
        try XCTSkipUnless(isEnforced, "Wall-clock budget; skipped on shared CI runners")
    }
}
