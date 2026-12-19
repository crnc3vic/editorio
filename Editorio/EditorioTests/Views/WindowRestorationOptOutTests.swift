//
//  WindowRestorationOptOutTests.swift
//  EditorioTests
//
//  D-076 addendum (2026-09-28, GUI report D1). Guards the AppKit Resume
//  opt-out on document windows. A titled NSWindow is restorable by default and
//  `NSWindowController.document` makes the shared NSDocumentController its
//  restoration class; after a SIGTERM/SIGKILL/crash AppKit then reopened the
//  previous session's documents next to the file the user actually opened.
//  Lives in its own file because DocumentWindowControllerTests.swift is over
//  the §6 budget and may not grow.
//

@testable import Editorio
import XCTest

final class WindowRestorationOptOutTests: XCTestCase {
    var sut: DocumentWindowController!

    /// Must match the private key in WindowStateManager for cleanup.
    private let windowFrameKey = "EditorioTextWindowFrame"

    override func setUp() {
        super.setUp()
        UserDefaults.standard.removeObject(forKey: windowFrameKey)
        sut = DocumentWindowController()
    }

    override func tearDown() {
        sut.window?.orderOut(nil)
        sut.close()
        sut = nil
        UserDefaults.standard.removeObject(forKey: windowFrameKey)
        super.tearDown()
    }

    /// D-FSRESTORE: leaving fullscreen, the window came back at its minimum
    /// size (730×300); it must return to the frame it had before.
    func test_documentWindow_leavesFullScreenAtItsFormerFrame() throws {
        let window = try XCTUnwrap(sut.window)
        let before = NSRect(x: 100, y: 100, width: 1100, height: 900)
        window.setFrame(before, display: false)
        NotificationCenter.default.post(name: NSWindow.willEnterFullScreenNotification, object: window)
        window.setFrame(NSRect(x: 100, y: 100, width: 730, height: 300), display: false)  // what AppKit restored
        NotificationCenter.default.post(name: NSWindow.didExitFullScreenNotification, object: window)
        XCTAssertEqual(window.frame.size, before.size)
    }

    func test_documentWindow_isNotRestorable() throws {
        let window = try XCTUnwrap(sut.window)
        XCTAssertFalse(
            window.isRestorable,
            "D-076: a document window must never be restored by AppKit Resume; after a force-kill "
                + "the previous session's documents came back next to the file the user opened "
                + "(GUI report D1). Keep `window.isRestorable = false` in configureWindow()."
        )
    }

    /// Titled windows are what AppKit makes restorable by default. If someone
    /// "fixed" restoration by dropping the title bar, the opt-out assertion
    /// above would pass for the wrong reason — this pins the precondition.
    func test_documentWindow_isStillTitled() throws {
        let window = try XCTUnwrap(sut.window)
        XCTAssertTrue(
            window.styleMask.contains(.titled),
            "Document windows must keep a title bar; the restoration opt-out is meaningful only for titled windows."
        )
    }

    /// The opt-out must survive binding a document: `setDocument:` is where
    /// AppKit assigns NSDocumentController as the restoration class.
    func test_documentWindow_staysNotRestorable_afterDocumentBinding() throws {
        let document = MarkdownDocument()
        sut.document = document
        let window = try XCTUnwrap(sut.window)
        XCTAssertFalse(window.isRestorable, "D-076: binding a document must not re-enable AppKit Resume.")
    }

    /// N2 (RC sweep 6b28a95): Resume state written by shipped 5.7 must not be
    /// replayed by this build. The application's restoration funnel claims every
    /// window and hands back nil, immediately.
    func test_restorationFunnel_refusesEveryWindow_andCompletesImmediately() {
        let app = EditorioApplication.shared as? EditorioApplication
        let data = try? NSKeyedArchiver.archivedData(withRootObject: [String: String](), requiringSecureCoding: false)
        guard let coder = try? NSKeyedUnarchiver(forReadingFrom: data ?? Data()) else { return XCTFail("coder") }
        var calls = 0
        var restored: NSWindow?
        let claimed = (app ?? EditorioApplication()).restoreWindow(
            withIdentifier: NSUserInterfaceItemIdentifier("com.editorio.5.7.window"),
            state: coder) { window, _ in calls += 1; restored = window }
        XCTAssertTrue(claimed, "claimed, so AppKit does not fall back to NSDocumentController's reopen")
        XCTAssertEqual(calls, 1, "the completion handler must run exactly once or launch never finishes restoring")
        XCTAssertNil(restored, "no window is ever restored")
    }
}
