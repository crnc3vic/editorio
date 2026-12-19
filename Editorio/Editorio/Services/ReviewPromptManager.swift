//
//  ReviewPromptManager.swift
//  Editorio
//
//  Created on 2026-08-25.
//

import AppKit
import Foundation
#if APPSTORE
import StoreKit
#endif

/// Asks the App Store review sheet to appear after *sustained genuine use*.
///
/// **Why this exists**: Editorio shipped with zero ratings, and the missing
/// ratings signal is what makes the app unrankable in App Store search
/// (searching the exact brand name returns 11 results, none of them Editorio).
/// A review prompt is the durable fix for that, not a growth hack.
///
/// **Architecture**: singleton, `UserDefaults`-backed
/// counters behind private static keys, silent no-op on every ineligible path.
///
/// Three hard constraints shape the design:
///
/// 1. **App Store builds only.** The whole StoreKit surface sits behind
///    `#if APPSTORE`, which only `deploy-appstore.sh` injects. In every other
///    build (Debug, XCTest) `requestReview()` compiles to nothing and the
///    binary never links StoreKit, which keeps the `PaymentRemovalTests` dyld
///    tripwire green.
/// 2. **Never on the open critical path.** Counting is a single integer bump;
///    the actual sheet is deferred by `promptDelaySeconds` so it can never be
///    attributed to open latency. Earlier versions froze when synchronous
///    main-thread work or mode selection blocked opening a file — the
///    lesson from both is that *nothing* new gets to run
///    synchronously while a document is opening.
/// 3. **Sustained use, not first contact.** Apple gives an app a small,
///    non-replenishing budget of review sheets per user per year, so spending
///    one on a first-launch user is worse than not asking at all.
final class ReviewPromptManager {
    // MARK: - Singleton

    static let shared = ReviewPromptManager()

    private init() {}

    // MARK: - Eligibility policy

    /// Successful document opens required before we ever ask.
    private static let requiredOpenCount = 5

    /// Distinct app launches required. Opening five files in one sitting is a
    /// single evaluation session, not a habit — requiring three launches is
    /// what makes this "sustained" rather than merely "busy". Counted on the
    /// first successful open per process (see `recordSuccessfulDocumentOpen`).
    private static let requiredLaunchCount = 3

    /// Minimum gap between two prompts, in seconds (30 days).
    private static let minimumPromptInterval: TimeInterval = 30 * 24 * 60 * 60

    /// Delay before the sheet is requested. Long enough that the open has
    /// visibly finished and the user is looking at their document, so the
    /// prompt can never be perceived as part of open latency.
    private static let promptDelaySeconds: TimeInterval = 2

    // MARK: - UserDefaults keys

    private static let openCountKey = "ReviewPrompt.successfulOpenCount"
    private static let launchCountKey = "ReviewPrompt.launchCount"
    private static let lastPromptDateKey = "ReviewPrompt.lastPromptDate"
    private static let lastPromptedVersionKey = "ReviewPrompt.lastPromptedVersion"

    // MARK: - Counters

    /// Whether this process has already been counted as a launch. Main-thread
    /// confined: the only caller is the document-open completion, which AppKit
    /// always invokes on main.
    private var didCountLaunchThisSession = false

    /// Records one successful document open and, if the user now qualifies,
    /// schedules the review request.
    ///
    /// Cheap by construction: two `UserDefaults` integer read/writes plus a few
    /// comparisons. Everything else is behind the `isEligible` gate, and the
    /// sheet itself is deferred off the open path.
    func recordSuccessfulDocumentOpen() {
        guard !AppEnvironment.isRunningTests else { return }
        let defaults = UserDefaults.standard

        // The launch counter is bumped here, on the first successful open of
        // the process, rather than from `applicationDidFinishLaunching`. Two
        // reasons: it keeps the frozen `AppDelegate` untouched (CONTRIBUTING.md, "File size limits"
        // ratchet), and it measures a strictly better signal — "launches in
        // which the user actually opened a document" instead of "launches",
        // which would also count a launch that only showed an empty window.
        if !didCountLaunchThisSession {
            didCountLaunchThisSession = true
            defaults.set(defaults.integer(forKey: Self.launchCountKey) + 1,
                         forKey: Self.launchCountKey)
        }

        let opens = defaults.integer(forKey: Self.openCountKey) + 1
        defaults.set(opens, forKey: Self.openCountKey)

        guard isEligible(openCount: opens) else { return }
        scheduleReviewRequest()
    }

    // MARK: - Eligibility

    /// True when the user has shown sustained use AND we have not already
    /// spent a prompt on this version or within the interval.
    private func isEligible(openCount: Int) -> Bool {
        guard openCount >= Self.requiredOpenCount else { return false }

        let defaults = UserDefaults.standard
        guard defaults.integer(forKey: Self.launchCountKey) >= Self.requiredLaunchCount else {
            return false
        }

        // At most once per app version.
        if let current = Self.currentAppVersion,
           defaults.string(forKey: Self.lastPromptedVersionKey) == current {
            return false
        }

        // Honour the cooling-off window across versions too, so a burst of
        // releases cannot turn into a burst of prompts.
        if let last = defaults.object(forKey: Self.lastPromptDateKey) as? Date,
           Date().timeIntervalSince(last) < Self.minimumPromptInterval {
            return false
        }

        return true
    }

    private static var currentAppVersion: String? {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }

    // MARK: - Request

    /// Marks the prompt as spent and asks StoreKit for the sheet after
    /// `promptDelaySeconds`.
    ///
    /// The bookkeeping is written *before* the deferred block runs, not inside
    /// it: StoreKit may silently decline to show anything (it enforces its own
    /// per-user annual budget and gives no callback), so treating "we asked"
    /// as the recorded event is the only honest interpretation. Recording
    /// afterwards would let a declined request re-arm on the very next open.
    private func scheduleReviewRequest() {
        let defaults = UserDefaults.standard
        defaults.set(Date(), forKey: Self.lastPromptDateKey)
        if let current = Self.currentAppVersion {
            defaults.set(current, forKey: Self.lastPromptedVersionKey)
        }

        DispatchQueue.main.asyncAfter(deadline: .now() + Self.promptDelaySeconds) {
            // The block genuinely runs on main, but the compiler cannot infer
            // that for a `DispatchQueue` closure, so hop explicitly to satisfy
            // the main-actor isolation of `requestReview()`.
            MainActor.assumeIsolated {
                Self.requestReview()
            }
        }
    }

    /// Presents the review sheet in App Store builds; compiles to nothing
    /// elsewhere so no other build links or references StoreKit.
    ///
    /// `@MainActor` is required, not decorative: `AppStore.requestReview(in:)`
    /// is main-actor-isolated, and without the annotation the APPSTORE build
    /// fails to compile ("call to main actor-isolated static method in a
    /// synchronous nonisolated context"). The Debug/DMG build cannot catch
    /// that, because there the body compiles away — so this must stay put.
    @MainActor
    private static func requestReview() {
        #if APPSTORE
        // `AppStore.requestReview(in:)` is macOS 13.0+ (verified against the
        // SDK's StoreKit.swiftinterface) and the deployment target is 14.0, so
        // this needs no availability guard and the deprecated
        // `SKStoreReviewController` path is not required.
        guard let anchor = NSApp.keyWindow?.contentViewController
                ?? NSApp.mainWindow?.contentViewController else { return }
        AppStore.requestReview(in: anchor)
        #endif
    }
}
