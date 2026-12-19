//
//  WheelInertiaBannedAPITests.swift
//  EditorioTests
//
//  Created on 2026-05-15 (wheel scroll inertia —
//  the Sublime-Smoothness pass).
//
//  Static (grep) tests pinning the wheel-inertia contract:
//
//   * No `Timer.scheduledTimer` / `DispatchQueue.main.asyncAfter` /
//     `NSAnimationContext.runAnimationGroup` / `NSView.animator()` is
//     used to drive scroll-position smoothing. The display link is
//     the only acceptable animation source.
//   * No second `WheelInertiaAnimator` instance is constructed
//     anywhere in production sources — the scroll view owns the one.
//   * No code path smooths trackpad / precise-deltas events.
//

import XCTest
import Foundation

final class WheelInertiaBannedAPITests: XCTestCase {

    // MARK: - Project paths

    private static var sourceRoot: URL {
        let thisFile = URL(fileURLWithPath: #filePath)
        // .../Editorio/EditorioTests/Core/WheelInertiaBannedAPITests.swift
        return thisFile
            .deletingLastPathComponent()    // Core
            .deletingLastPathComponent()    // EditorioTests
            .deletingLastPathComponent()    // Editorio
            .appendingPathComponent("Editorio")
    }

    // MARK: - Rule 1 — only one WheelInertiaAnimator construction site

    /// Production sources contain **exactly one** call to
    /// `WheelInertiaAnimator(scrollView:)`. The animator is owned by
    /// `FastEditorScrollView` and instantiated lazily; any second
    /// construction would mean a stale animator could fight a fresh
    /// one over the kernel.
    func test_wheelInertia_oneAnimatorConstructor() throws {
        let count = try grepProductionSources(
            regex: #"WheelInertiaAnimator\s*\(\s*scrollView\s*:"#
        )
        XCTAssertEqual(
            count, 1,
            """
            Exactly one WheelInertiaAnimator(scrollView:) construction is permitted in \
            production sources. Found \(count). \
            One animator per scroll view, owned by the scroll view.
            """
        )
    }

    // MARK: - Rule 2 — no NSAnimationContext / NSView.animator() for scroll position

    /// `NSAnimationContext.runAnimationGroup` and `NSView.animator()`
    /// are forbidden as scroll-position animation sources — the
    /// `WheelInertiaAnimator`'s display link is the only acceptable
    /// driver. The minimap-click animated jump is the documented
    /// exception (intentional 150 ms ease, not a wheel smoothing path)
    /// and is whitelisted via the magic comment
    /// `// SCROLL-KERNEL-EXEMPT: minimap-click-animation` from the
    /// previous round.
    func test_wheelInertia_noNSAnimationContextForScroll() throws {
        var violations: [String] = []
        try forEachSwiftFile { url, content in
            let lines = content.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                if trimmed.hasPrefix("*") || trimmed.hasPrefix("/*") { continue }
                if Self.lineIsExempt(at: idx, lines: lines) { continue }

                // NSAnimationContext.runAnimationGroup is OK in general (used by
                // tab-bar animations, theme transitions, etc.) — only flag uses
                // that mutate `bounds.origin`. We approximate: the minimap-click
                // animation is the only call site that does this and is exempt.
                // Detect any `runAnimationGroup` block whose body contains
                // `bounds.origin` mutation — line-based scan within the next
                // 8 lines is sufficient.
                if line.range(of: #"NSAnimationContext\.runAnimationGroup"#, options: .regularExpression) != nil {
                    let lookahead = lines[idx..<min(idx + 12, lines.count)].joined(separator: "\n")
                    if lookahead.contains("bounds.origin") && !lookahead.contains("SCROLL-KERNEL-EXEMPT") {
                        violations.append("\(url.lastPathComponent):\(idx + 1): NSAnimationContext mutating bounds.origin")
                    }
                }
                if line.range(of: #"\.animator\(\)\.bounds\.origin"#, options: .regularExpression) != nil
                    && !line.contains("SCROLL-KERNEL-EXEMPT") {
                    // KeyboardHandler page-up/down uses animator().bounds.origin and is
                    // exempt — verify via the lookahead helper.
                    if !Self.lineIsExempt(at: idx, lines: lines) {
                        violations.append("\(url.lastPathComponent):\(idx + 1): NSView.animator().bounds.origin = ...")
                    }
                }
            }
        }
        XCTAssertTrue(
            violations.isEmpty,
            """
            NSAnimationContext / NSView.animator() must not animate `bounds.origin` \
            outside the documented exempt sites. The WheelInertiaAnimator display \
            link is the only allowed scroll-position animator. Whitelist via \
            `// SCROLL-KERNEL-EXEMPT: <reason>` only.
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Rule 3 — no Timer/asyncAfter for scroll smoothing

    /// `Timer.scheduledTimer` / `DispatchQueue.main.asyncAfter` are
    /// timer-driven (drift relative to display refresh) and are
    /// forbidden as scroll-position animators. The animator's display
    /// link is the only acceptable driver.
    ///
    /// We approximate the rule by flagging Timer / asyncAfter call
    /// sites whose lookahead window (next 6 lines) calls into
    /// `scrollBy(deltaY:` or `bounds.origin`. Other Timer uses
    /// (minimap throttle, theme debounce, etc.) are unaffected.
    func test_wheelInertia_noTimerOrAsyncAfterForScroll() throws {
        var violations: [String] = []
        try forEachSwiftFile { url, content in
            let lines = content.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                guard line.range(of: #"(Timer\.scheduledTimer|DispatchQueue\.main\.asyncAfter)"#,
                                 options: .regularExpression) != nil else { continue }
                let lookahead = lines[idx..<min(idx + 8, lines.count)].joined(separator: "\n")
                if lookahead.range(of: #"scrollBy\s*\(\s*deltaY"#,
                                   options: .regularExpression) != nil
                    || lookahead.range(of: #"\bbounds\.origin\b"#, options: .regularExpression) != nil {
                    if !Self.lineIsExempt(at: idx, lines: lines) {
                        violations.append("\(url.lastPathComponent):\(idx + 1): Timer/asyncAfter near scroll mutation")
                    }
                }
            }
        }
        XCTAssertTrue(
            violations.isEmpty,
            """
            Timer.scheduledTimer / DispatchQueue.main.asyncAfter must not drive \
            scroll-position smoothing — the WheelInertiaAnimator's display link is \
            the only acceptable source.
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Rule 4 — no smoothing of trackpad / precise events

    /// Production sources must not enqueue a precise-deltas event into
    /// the wheel inertia animator. Apple's pipeline already produces
    /// continuous deltas; double-smoothing adds floatiness and
    /// perceptible latency. The contract: `enqueue` is reachable only
    /// from the discrete-wheel branch.
    func test_wheelInertia_preciseEventsBypassAnimator() throws {
        // Find every `wheelAnimator.enqueue(` call. For each, the
        // *enclosing* function body must contain a check on
        // `hasPreciseScrollingDeltas` that gates the enqueue away from
        // precise events.
        var violations: [String] = []
        try forEachSwiftFile { url, content in
            let lines = content.components(separatedBy: "\n")
            for (idx, line) in lines.enumerated() {
                guard line.contains("wheelAnimator.enqueue(") else { continue }
                // Look back up to 60 lines for the function body's
                // hasPreciseScrollingDeltas guard.
                let lookback = lines[max(0, idx - 60)..<idx].joined(separator: "\n")
                if !lookback.contains("hasPreciseScrollingDeltas") {
                    violations.append("\(url.lastPathComponent):\(idx + 1): enqueue without hasPreciseScrollingDeltas guard")
                }
            }
        }
        XCTAssertTrue(
            violations.isEmpty,
            """
            wheelAnimator.enqueue(_:) must be guarded by an \
            `event.hasPreciseScrollingDeltas == false` check (or the equivalent \
            `else` of an `if event.hasPreciseScrollingDeltas` block). Trackpad / \
            precise events must not be smoothed.
            Violations:
            \(violations.joined(separator: "\n"))
            """
        )
    }

    // MARK: - Helpers

    private static func lineIsExempt(at idx: Int, lines: [String]) -> Bool {
        if lines[idx].contains("SCROLL-KERNEL-EXEMPT:") { return true }
        // Check the previous 6 non-blank lines for the magic comment.
        var j = idx - 1
        var nonBlankSeen = 0
        while j >= 0 && nonBlankSeen < 6 {
            let trimmed = lines[j].trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                nonBlankSeen += 1
                if trimmed.contains("SCROLL-KERNEL-EXEMPT:") { return true }
            }
            j -= 1
        }
        return false
    }

    private func forEachSwiftFile(_ visit: (URL, String) -> Void) throws {
        let fm = FileManager.default
        let root = Self.sourceRoot
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: root.path, isDirectory: &isDir), isDir.boolValue else {
            throw XCTSkip("Production source tree not visible at \(root.path)")
        }
        guard let enumerator = fm.enumerator(at: root,
                                             includingPropertiesForKeys: [.isRegularFileKey],
                                             options: [.skipsHiddenFiles]) else {
            return
        }
        for case let url as URL in enumerator {
            guard url.pathExtension == "swift" else { continue }
            if url.path.contains("/EditorioTests/") { continue }
            guard let data = try? Data(contentsOf: url),
                  let text = String(data: data, encoding: .utf8) else { continue }
            visit(url, text)
        }
    }

    private func grepProductionSources(regex pattern: String) throws -> Int {
        let regex = try NSRegularExpression(pattern: pattern, options: [])
        var total = 0
        try forEachSwiftFile { _, content in
            for raw in content.split(separator: "\n", omittingEmptySubsequences: false) {
                let line = String(raw)
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("//") || trimmed.hasPrefix("///") { continue }
                let nsLine = line as NSString
                let range = NSRange(location: 0, length: nsLine.length)
                total += regex.numberOfMatches(in: line, options: [], range: range)
            }
        }
        return total
    }
}
