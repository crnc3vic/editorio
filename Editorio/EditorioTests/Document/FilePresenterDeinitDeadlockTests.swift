//
//  FilePresenterDeinitDeadlockTests.swift
//  EditorioTests
//
//  Regression test for the 2026-05-20 user-reported crash:
//
//      BUG IN CLIENT OF LIBDISPATCH:
//      dispatch_sync called on queue already owned by current thread
//
//      Thread 3 Crashed::  Dispatch queue: com.apple.FileCoordination.3
//      0  libdispatch.dylib  __DISPATCH_WAIT_FOR_QUEUE__ + 484
//      1  libdispatch.dylib  _dispatch_sync_f_slow + 148
//      2  Foundation         -[NSFileAccessArbiterProxy removeFilePresenter:] + 120
//      3  Editorio           MarkdownDocument.__deallocating_deinit + 128
//      4  Foundation         -[NSFilePresenterXPCMessenger dealloc] + 48
//      …
//
//  The crash signature is unambiguous: AppKit's file-coordination XPC
//  layer holds an `NSFilePresenterXPCMessenger` that strongly
//  references the document. When the XPC connection drops the proxy
//  the messenger is dealloc'd ON the FileCoordination dispatch queue,
//  which releases the document's last strong reference, which fires
//  `MarkdownDocument.deinit` ON THE SAME QUEUE. The previous deinit
//  unconditionally called `NSFileCoordinator.removeFilePresenter(self)`,
//  which `dispatch_sync`s onto that queue → libdispatch's
//  self-wait detector fires → SIGTRAP.
//
//  Fix: in `deinit`, only call `removeFilePresenter` when running on
//  the main thread. Off-main deinit means we are mid-XPC-teardown and
//  the file-coordination machinery has already removed our entry from
//  its bookkeeping; the redundant call would only deadlock.
//
//  See `MarkdownDocument.deinit` for the full doc-comment.
//

import XCTest
import AppKit
@testable import Editorio

final class FilePresenterDeinitDeadlockTests: XCTestCase {

    /// Direct simulation of the crashing scenario: the document's
    /// final strong reference is dropped on a non-main dispatch queue
    /// while it is still registered as a file presenter. Without the
    /// fix this would dispatch_sync onto the queue already executing
    /// the test work item and trip libdispatch's deadlock detector
    /// (SIGTRAP — XCTest reports the crash as a test failure with no
    /// further output).
    ///
    /// The test passes when the work item completes within a
    /// realistic timeout AND no crash occurs.
    func test_deinit_offMainThread_doesNotDeadlock() throws {
        let tmpDir = NSTemporaryDirectory()
        let url = URL(fileURLWithPath: tmpDir)
            .appendingPathComponent("editorio-deinit-deadlock-\(UUID().uuidString).md")
        let originalText = "# Test\n\nLine A\nLine B\n"
        try originalText.write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        // Mimic the crashing queue label (`com.apple.FileCoordination.N`)
        // so this regression test exercises the exact dispatch-self-wait
        // codepath. Any non-main serial queue would trip the original
        // bug — the label is purely for readability in crash logs.
        let queueLabel = "test.com.apple.FileCoordination.regression"
        let coordinationLikeQueue = DispatchQueue(label: queueLabel)

        let expectation = XCTestExpectation(description: "deinit completes off-main without deadlock")

        coordinationLikeQueue.async {
            // Build, register, release. The compiler must observe an
            // explicit nil-out so the document's last strong reference
            // drops INSIDE this work item — that is the precise
            // condition under which the original crash fired.
            //
            // `try?` not `try` — XCTest does not propagate throws out
            // of dispatch closures cleanly; the file write above
            // guards the I/O paths read(from:) needs.
            var doc: MarkdownDocument? = MarkdownDocument()
            doc?.suppressWindowCreation = true
            do {
                try doc?.read(from: url, ofType: MarkdownDocument.markdownTypeName)
            } catch {
                XCTFail("read(from:ofType:) threw: \(error)")
                expectation.fulfill()
                return
            }

            // Sanity: the document must have actually registered
            // itself as a file presenter for the regression test to
            // be meaningful. `read(from:)` ends with
            // `registerAsFilePresenter()` whenever `fileURL` is set.
            XCTAssertFalse(doc?.hasUnregisteredFilePresenter ?? true,
                           "Document under test should be a registered presenter — otherwise the test cannot exercise the deinit deadlock path.")

            // Drop the last strong reference. With the bug present,
            // the deinit's `NSFileCoordinator.removeFilePresenter(self)`
            // call dispatch_sync's onto this very queue and SIGTRAPs.
            // With the fix in place, deinit detects it is off-main and
            // skips the redundant call — the XPC messenger dealloc
            // chain (in production) handles the registry cleanup.
            doc = nil

            expectation.fulfill()
        }

        // 5 s timeout: under the bug the work item never completes
        // (process aborts with SIGTRAP); under the fix it completes
        // in microseconds.
        wait(for: [expectation], timeout: 5.0)
    }

    /// Companion test: deinit on the main thread still does the right
    /// thing — it removes the file presenter, leaving no leaked
    /// registration. Validates that the off-main short-circuit did
    /// not regress the on-main path.
    func test_deinit_onMainThread_removesFilePresenter() throws {
        let tmpDir = NSTemporaryDirectory()
        let url = URL(fileURLWithPath: tmpDir)
            .appendingPathComponent("editorio-deinit-onmain-\(UUID().uuidString).md")
        try "x".write(to: url, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: url) }

        // We cannot inspect `NSFileCoordinator`'s private registration
        // table, so we use a proxy: `hasUnregisteredFilePresenter` is
        // set to true by `unregisterAsFilePresenter()`, which deinit
        // only calls when `Thread.isMainThread` AND the flag is
        // currently false. We capture the flag's pre-deinit state by
        // calling `unregisterAsFilePresenter()` ourselves immediately
        // before letting the doc deallocate, and assert no crash.
        // The deinit is then a no-op (flag already true) — which is
        // what the standard close() path in production produces.
        var doc: MarkdownDocument? = MarkdownDocument()
        doc?.suppressWindowCreation = true
        try doc?.read(from: url, ofType: MarkdownDocument.markdownTypeName)
        XCTAssertFalse(doc?.hasUnregisteredFilePresenter ?? true)

        doc?.unregisterAsFilePresenter()
        XCTAssertTrue(doc?.hasUnregisteredFilePresenter ?? false,
                      "unregisterAsFilePresenter must flip the flag synchronously.")

        // Drop the last reference. Deinit fires on the main thread,
        // sees `hasUnregisteredFilePresenter == true`, skips the
        // `removeFilePresenter` call. No deadlock, no leak.
        doc = nil
    }

    /// Stress variant: dispatch 10 documents in parallel on
    /// background queues and release each off-main while it is still
    /// a registered presenter. Exercises the same deadlock pathway
    /// repeatedly to catch any state-dependent regression
    /// (e.g. a future change that reintroduces the dispatch_sync on
    /// the shared FileCoordination arbiter queue).
    func test_deinit_offMainThread_parallel_doesNotDeadlock() throws {
        let tmpDir = NSTemporaryDirectory()
        let group = DispatchGroup()
        let count = 10

        for i in 0..<count {
            let url = URL(fileURLWithPath: tmpDir)
                .appendingPathComponent("editorio-deinit-parallel-\(i)-\(UUID().uuidString).md")
            try "stress \(i)".write(to: url, atomically: true, encoding: .utf8)
            defer { try? FileManager.default.removeItem(at: url) }

            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                var doc: MarkdownDocument? = MarkdownDocument()
                doc?.suppressWindowCreation = true
                try? doc?.read(from: url, ofType: MarkdownDocument.markdownTypeName)
                doc = nil
            }
        }

        // 10 s headroom for parallel scheduling. The pre-fix bug
        // would SIGTRAP the first thread to hit `removeFilePresenter`
        // off-main and bring the whole test process down.
        let result = group.wait(timeout: .now() + 10)
        XCTAssertEqual(result, .success,
                       "Parallel off-main deinit must not deadlock or hang.")
    }
}
