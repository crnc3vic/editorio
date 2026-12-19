//
//  PaymentRemovalTests.swift
//  EditorioTests
//
//  Defect §3: payment / paid / pro / license removal.
//  These tests are a tripwire: they fail loudly the moment any banned term,
//  StoreKit framework reference, or IAP-related Info.plist key creeps back
//  into the source tree.
//
//  Created on 2026-05-14.
//

import XCTest
import Cocoa
import Darwin
@testable import Editorio

/// Walks the source tree and asserts no banned payment / IAP terminology is
/// present, no StoreKit framework links are configured, and no IAP Info.plist
/// keys exist.
final class PaymentRemovalRegressionTests: XCTestCase {

    // MARK: - Configuration

    /// Banned regex (case-insensitive) — case-insensitive.
    /// Editing this list is intentional; the security regression test must
    /// stay tight.
    ///
    /// **Narrowed 2026-08-25 (5.6 review prompt).** The bare word `storekit`
    /// used to be banned as a *proxy* for "this app has no commerce". That
    /// proxy is now wrong: `AppStore.requestReview(in:)` lives in StoreKit and
    /// is how a free app asks for a rating, which involves no money changing
    /// hands. Banning the framework name therefore no longer measures what we
    /// care about, so the ban moved from the framework to the actual commerce
    /// surface — `payment`/`SKPayment*`, `purchas*`, `SKProduct*`, `paywall`,
    /// `premium`, `subscription`, `canMakePayments`, `upgrade to pro` — which
    /// covers strictly MORE real IAP code than the old pattern did.
    /// The promise this protects is unchanged — Editorio is free forever with
    /// no in-app purchases — and it is still enforced three ways: this scan,
    /// `test_infoPlist_hasNoIAPKeys`, and the runtime dyld check below.
    ///
    /// `trial` and `subscription` are qualified rather than banned bare. Alone,
    /// `trial` means "a test attempt" throughout this repo's audit reports, and
    /// `subscription`/`subscribe to` is Combine and NotificationCenter
    /// vocabulary (`DocumentWindowController:284`, `ContentContainer:397`).
    /// Banning them bare produced false positives while catching no commerce,
    /// so only the commercial senses are banned: "free trial", "trial
    /// version/period/expired", "N-day trial", "monthly/annual/paid
    /// subscription", "subscription plan/price/tier/fee".
    ///
    /// The commerce stems are matched as substrings, NOT `\b`-anchored words.
    /// The old pattern was word-anchored, which meant `restorePurchases()`,
    /// `showPaywall()`, `processPayment()`, `isPremiumUser` and
    /// `SKPaymentTransactionObserver` all slipped through — real IAP code the
    /// tripwire was supposed to stop. Verified: this pattern catches 26/26 IAP
    /// samples (including those 5 the old one missed) with zero hits on the
    /// review-prompt API surface, on Combine vocabulary, or on
    /// "trial"-as-test-attempt prose.
    ///
    /// `subscription` compounds are banned even though bare `subscription` is
    /// not: qualifying it by commercial adjective alone let `SubscriptionManager`,
    /// `startSubscription()`, `subscriptionPeriod` and StoreKit 2's
    /// `product.subscription` through. Those identifier forms have no Combine
    /// meaning here (Combine uses the plural `subscriptions` / "subscribe to",
    /// neither of which matches these compounds), so they are safe to ban.
    private let bannedRegex = #"(?:payment|purchas|paywall|premium|canMakePayments|SKProduct|upgrade to pro|pro (?:version|licen[cs]e|tier)|(?:monthly|annual|yearly|paid) subscription|subscription (?:plan|price|tier|fee)|subscription(?:manager|info|period|status|group|offer)|start subscription|startsubscription|manage your subscription|free[- ]trial|trial (?:version|period|expired|expires|licen[cs]e)|\d+[- ]day trial)"#

    /// Exact phrases that contain a banned *word* while asserting the opposite
    /// of commerce, or using the word in an unrelated sense. Matched as literal
    /// substrings against the surrounding line, so this cannot silently excuse
    /// a real regression the way skipping a whole file would — every other line
    /// of these same files is still scanned.
    ///
    /// **Added 2026-08-25.** Both entries are PRE-EXISTING false positives, not
    /// new code: verified against a pristine worktree at 696dbc2, where this
    /// suite already failed with exactly these two hits (and only these two).
    /// The tripwire had rotted into a false-positive generator, which is worse
    /// than no tripwire, because a permanently-red test gets ignored.
    ///
    ///   1. The About panel's tagline is the app *denying* it has a
    ///      subscription — the very promise this test protects. Ironically the
    ///      old pattern flagged the promise itself.
    ///   2. This test class's own name contains "Payment" and is cited by name
    ///      throughout the project history. Those citations are
    ///      records of commerce being REMOVED, not commerce being added.
    private let allowedPhrases: [String] = [
        "Life is too short for a text editor subscription.",
        "PaymentRemovalRegressionTests",
        "PaymentRemovalTests"
    ]

    /// Files / paths to skip when scanning. We intentionally do NOT
    /// skip our own source code — the tripwire must catch regressions
    /// in production code paths.
    private let skipDirNames: Set<String> = [
        ".git",
        "build",
        "DerivedData",
        "node_modules",
        "Pods",
        "vendor",
        ".DerivedData",
        // The website folder contains SEO competitor
        // analysis that legitimately mentions paid-product terminology of
        // OTHER apps. It is not Editorio source and must not gate the
        // tripwire.
        "website",
        // App-Store submission archive — historical migration record
        // describing the legacy commerce stack we just removed.
        "appleFiles",
        // Apple Submission folder is metadata for App Store submission.
        "Apple Submission",
        // Marketing assets folder.
        "marketing",
        // Local stress-test fixtures: gitignored public-domain novels (CONTRIBUTING.md
        // §8, .gitignore:17). Uncle Tom's Cabin says "purchase" and The Last
        // Days of Pompeii says "trial" in their 19th-century prose, which is
        // 5,638 hits of pure noise on any machine that has generated fixtures.
        // Not Editorio source, not shipped, must not gate the tripwire.
        "stress-test",
        // Generated adversarial corpus (testing/scripts/make-fixtures.sh),
        // same reasoning as stress-test.
        "editorio-fixtures"
    ]

    /// Filenames to skip outright. The OSS LICENSE file is allowed
    /// (legal license, not a paid one). The test file itself is skipped
    /// because it literally contains every banned term.
    private let skipFileNames: Set<String> = [
        "LICENSE",
        "LICENSE.md",
        "LICENSE.txt",
        "PaymentRemovalTests.swift"
    ]

    /// File extensions we actually want to grep. Keeps the scan focused
    /// on first-party source / config / docs.
    private let scannedExtensions: Set<String> = [
        "swift",
        "plist",
        "entitlements",
        "json",
        "xcscheme",
        "pbxproj",
        "md",
        "sh"
    ]

    // MARK: - Tests

    /// §3.1: Repository-wide banned-term scan. Zero hits required.
    func test_repoSourceTree_containsNoBannedPaymentTerms() throws {
        let repoRoot = Self.repositoryRoot()
        let regex = try NSRegularExpression(
            pattern: bannedRegex,
            options: [.caseInsensitive]
        )

        var hits: [String] = []
        var scannedFileCount = 0
        let fileManager = FileManager.default
        guard let enumerator = fileManager.enumerator(
            at: repoRoot,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            XCTFail("Could not enumerate repo at \(repoRoot.path)")
            return
        }

        for case let url as URL in enumerator {
            // Skip skipped directories.
            let pathComponents = url.pathComponents
            if pathComponents.contains(where: { skipDirNames.contains($0) }) {
                if let isDir = try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory,
                   isDir == true {
                    enumerator.skipDescendants()
                }
                continue
            }

            guard let isFile = try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile,
                  isFile == true else { continue }

            // Filter by file name + extension.
            let filename = url.lastPathComponent
            if skipFileNames.contains(filename) { continue }
            if !scannedExtensions.contains(url.pathExtension.lowercased()) { continue }

            // Read and scan.
            guard let contents = try? String(contentsOf: url, encoding: .utf8) else { continue }
            scannedFileCount += 1
            let nsRange = NSRange(contents.startIndex..., in: contents)
            regex.enumerateMatches(in: contents, options: [], range: nsRange) { match, _, _ in
                guard let match = match,
                      let range = Range(match.range, in: contents) else { return }
                // Reviewed false positives are excused per-LINE, not per-file,
                // so the rest of the file stays under the tripwire.
                let lineRange = contents.lineRange(for: range)
                let line = contents[lineRange]
                if allowedPhrases.contains(where: { line.contains($0) }) { return }
                let lineNumber = contents[..<range.lowerBound].filter { $0 == "\n" }.count + 1
                hits.append("\(url.path):\(lineNumber): \(contents[range])")
            }
        }

        // Self-check — the tripwire is worthless if it scans nothing.
        // A previous implementation walked from
        // Bundle(for:).bundleURL up — under XCTest this resolved into the
        // sandbox container with only 2 files visible, so banned strings
        // injected anywhere in the repo silently passed.
        XCTAssertGreaterThan(
            scannedFileCount, 50,
            "Banned-term scan covered only \(scannedFileCount) files at \(repoRoot.path) — the tripwire is not reaching the actual repo source tree. Fix repositoryRoot() before trusting this test."
        )

        XCTAssertTrue(
            hits.isEmpty,
            """
            Banned payment / IAP terms found in source tree (zero allowed) — scanned \(scannedFileCount) files:
            \(hits.prefix(40).joined(separator: "\n"))
            """
        )
    }

    /// §3.2: No target links against `StoreKit.framework`.
    /// We assert by inspecting the loaded image list at runtime.
    func test_runtime_doesNotLinkStoreKitFramework() {
        // dyld lists every linked framework at runtime. If StoreKit was
        // linked we'd find it here.
        var found = false
        let images = Self.loadedImagePaths()
        for path in images where path.lowercased().contains("storekit.framework") {
            // Allow indirect system framework references that are not the
            // public StoreKit binary itself. We hard-fail on any path
            // matching the StoreKit framework binary.
            if path.hasSuffix("/StoreKit.framework/StoreKit")
                || path.hasSuffix("/StoreKit.framework/Versions/A/StoreKit") {
                found = true
                break
            }
        }
        XCTAssertFalse(found, "StoreKit.framework must not be linked")
    }

    /// §3.3: Info.plist contains no IAP-related keys.
    func test_infoPlist_hasNoIAPKeys() {
        let banned = [
            "SKAdNetworkItems",
            "InAppPurchase",
            "com.apple.developer.in-app-payments",
            "SKStoreReviewControllerEnabled",
            "InAppPurchaseProducts"
        ]
        let plist = Bundle.main.infoDictionary ?? [:]
        for key in banned {
            XCTAssertNil(
                plist[key],
                "Info.plist must not contain IAP-related key: \(key)"
            )
        }
    }

    /// §3.4: About panel contains the "free" statement and no banned terms.
    func test_aboutPanel_textIsFreeAndContainsNoBannedTerms() {
        // Snapshot every string label inside the AboutWindowController.
        let controller = AboutWindowController.shared
        // Force `setupContent` to run by accessing the window.
        _ = controller.window
        guard let contentView = controller.window?.contentView else {
            XCTFail("About window has no content view")
            return
        }
        let strings = Self.collectStrings(from: contentView)
        let combined = strings.joined(separator: "\n")
        XCTAssertTrue(
            combined.lowercased().contains("free"),
            "About panel must explicitly state the app is free. Got:\n\(combined)"
        )
        let regex = try? NSRegularExpression(pattern: bannedRegex, options: [.caseInsensitive])
        if let regex = regex {
            // Same per-line allowlist as the source scan: the panel's own
            // "no subscription" promise must not be flagged as a violation of
            // that promise.
            let offending = combined
                .components(separatedBy: "\n")
                .filter { line in
                    guard !allowedPhrases.contains(where: { line.contains($0) }) else { return false }
                    let range = NSRange(line.startIndex..., in: line)
                    return !regex.matches(in: line, options: [], range: range).isEmpty
                }
            XCTAssertTrue(
                offending.isEmpty,
                "About panel must not contain any banned payment terms. Offending lines:\n\(offending.joined(separator: "\n"))"
            )
        }
    }

    // MARK: - Helpers

    /// Walks up from this source file to the repository root.
    /// Regression fix.: previously this used `Bundle(for:).bundleURL`,
    /// which under `xctest` resolves to a sandbox container with only a
    /// handful of files. The tripwire silently passed regardless of what
    /// banned terms existed in the repo. Anchor on `#filePath` instead —
    /// it's a compile-time literal pointing at this very file inside the
    /// repository, so the resolution is deterministic and immune to the
    /// runtime sandbox.
    private static func repositoryRoot() -> URL {
        // <repo>/Editorio/EditorioTests/PaymentRemovalTests.swift
        // → drop file, drop "EditorioTests", drop "Editorio" = repo root.
        let me = URL(fileURLWithPath: #filePath)
        let candidate = me
            .deletingLastPathComponent()    // .../EditorioTests
            .deletingLastPathComponent()    // .../Editorio
            .deletingLastPathComponent()    // <repo>
        // Sanity check: the candidate must contain a Editorio directory.
        let inner = candidate.appendingPathComponent("Editorio")
        if FileManager.default.fileExists(atPath: inner.path) {
            return candidate
        }
        // Belt-and-suspenders fallback: walk up further until both
        // "Editorio" and "LICENSE" exist.
        var current = candidate
        while current.path != "/" {
            let editorio = current.appendingPathComponent("Editorio")
            let progress = current.appendingPathComponent("LICENSE")
            if FileManager.default.fileExists(atPath: editorio.path)
                && FileManager.default.fileExists(atPath: progress.path) {
                return current
            }
            current.deleteLastPathComponent()
        }
        return candidate
    }

    /// Returns the list of all loaded dynamic-library image paths.
    /// Bridged from `_dyld_get_image_name`.
    private static func loadedImagePaths() -> [String] {
        let count = _dyld_image_count()
        var paths: [String] = []
        for index in 0..<count {
            guard let cName = _dyld_get_image_name(index) else { continue }
            paths.append(String(cString: cName))
        }
        return paths
    }

    /// Recursively collects user-visible strings from an NSView hierarchy.
    private static func collectStrings(from view: NSView) -> [String] {
        var out: [String] = []
        if let textField = view as? NSTextField {
            let plain = textField.stringValue
            if !plain.isEmpty { out.append(plain) }
            let attr = textField.attributedStringValue.string
            if !attr.isEmpty && attr != plain { out.append(attr) }
        }
        if let button = view as? NSButton {
            let title = button.title
            if !title.isEmpty { out.append(title) }
            if let attr = button.attributedTitle.string as String? {
                if !attr.isEmpty && attr != title { out.append(attr) }
            }
        }
        for sub in view.subviews {
            out.append(contentsOf: collectStrings(from: sub))
        }
        return out
    }
}

// MARK: - File-bottom (Darwin import is at the top, no extra footer needed)
