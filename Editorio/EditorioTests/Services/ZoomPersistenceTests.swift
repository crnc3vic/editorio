//
//  ZoomPersistenceTests.swift
//  Editorio Tests
//
//  Verifies the per-screen-category zoom persistence:
//    - settings.json stores `editor.fontSize` (legacy fallback) and
//      `editor.fontSizeByScreen` (the per-category map).
//    - SettingsStore.saveFontSize debounces to a single disk write.
//    - Background queue is used for the actual file I/O.
//    - Screen-parameter changes apply the saved zoom for the new category.
//

import XCTest
@testable import Editorio

final class ZoomPersistenceTests: XCTestCase {

    // MARK: - Setup

    private var savedFontSize: Double?
    private var savedFontSizeByScreen: [String: Double]?

    override func setUp() {
        super.setUp()
        // Snapshot whatever is in the settings store now so tearDown can
        // restore it. The per-test state mutates the global singleton.
        savedFontSize = SettingsStore.shared.current.fontSize
        savedFontSizeByScreen = SettingsStore.shared.current.fontSizeByScreen
        SettingsStore.shared.resetZoomPersistenceForTesting()
    }

    override func tearDown() {
        try? SettingsStore.shared.update { settings in
            settings.fontSize = savedFontSize
            settings.fontSizeByScreen = savedFontSizeByScreen
        }
        SettingsStore.shared.resetZoomPersistenceForTesting()
        super.tearDown()
    }

    // MARK: - §5.1 — saved zoom is read on launch for the current category

    func test_settings_loadsFontSizeForCurrentCategory() {
        try? SettingsStore.shared.update { settings in
            settings.fontSize = 13
            settings.fontSizeByScreen = ["standard": 18]
        }
        XCTAssertEqual(SettingsStore.shared.fontSize(for: .standard), 18)
        XCTAssertEqual(SettingsStore.shared.fontSize(for: .compact), 13,
                        "Falls back to the legacy global fontSize when category is missing")
    }

    // MARK: - §5.2 — moving to a different category picks up that value

    func test_settings_picksDifferentValueForDifferentCategory() {
        try? SettingsStore.shared.update { settings in
            settings.fontSize = 13
            settings.fontSizeByScreen = ["standard": 18, "ultrawide": 24]
        }
        XCTAssertEqual(SettingsStore.shared.fontSize(for: .standard), 18)
        XCTAssertEqual(SettingsStore.shared.fontSize(for: .ultrawide), 24)
    }

    // MARK: - §5.3 — debounce: rapid writes coalesce into one disk write

    func test_saveFontSize_debounces_toSingleDiskWrite() {
        SettingsStore.shared.resetZoomPersistenceForTesting()
        XCTAssertEqual(SettingsStore.shared.zoomDiskWriteCount, 0)
        for size in stride(from: 12.0, through: 22.0, by: 1.0) {
            SettingsStore.shared.saveFontSize(size, for: .standard)
        }
        // Before the debounce fires nothing has been written.
        XCTAssertEqual(
            SettingsStore.shared.zoomDiskWriteCount, 0,
            "Disk writes must be deferred until 500 ms after the last call"
        )
        // Force the queued write to drain.
        SettingsStore.shared.flushPendingZoomWrite()
        XCTAssertEqual(
            SettingsStore.shared.zoomDiskWriteCount, 1,
            "After flushing, exactly one disk write must have occurred"
        )
    }

    // MARK: - §5.4 — first launch: no per-screen map → write one on first zoom

    func test_saveFontSize_initialMapIsCreated_onFirstZoom() {
        try? SettingsStore.shared.update { settings in
            settings.fontSize = 13
            settings.fontSizeByScreen = nil
        }
        XCTAssertNil(SettingsStore.shared.current.fontSizeByScreen)
        SettingsStore.shared.saveFontSize(15, for: .compact)
        XCTAssertNotNil(SettingsStore.shared.current.fontSizeByScreen)
        XCTAssertEqual(SettingsStore.shared.current.fontSizeByScreen?["compact"], 15)
    }

    // MARK: - §5.5 — disk I/O does not run on the main actor

    /// The previous test was meaningless — it dispatched
    /// its own block to a background queue and read that block's queue
    /// label. The actual write path was never instrumented. The new
    /// implementation records `lastZoomWriteRanOffMain` from inside the
    /// dedicated `performZoomDiskWrite` function so we can directly assert
    /// the production path's threading.
    func test_saveFontSize_diskWriteHappensOffMainThread() {
        SettingsStore.shared.resetZoomPersistenceForTesting()
        XCTAssertFalse(SettingsStore.shared.lastZoomWriteRanOffMain,
                       "Precondition: counter must be reset")
        SettingsStore.shared.saveFontSize(13, for: .standard)
        SettingsStore.shared.flushPendingZoomWrite()
        XCTAssertTrue(
            SettingsStore.shared.lastZoomWriteRanOffMain,
            "performZoomDiskWrite() must run on the dedicated background queue, never on main"
        )
        XCTAssertEqual(
            SettingsStore.shared.zoomDiskWriteCount, 1,
            "Exactly one disk write must have happened after flushPendingZoomWrite()"
        )
    }

    /// Verifies that calling `flushPendingZoomWrite()` from main does NOT
    /// itself perform main-thread I/O. The synchronous flush jumps to the
    /// dedicated background queue.
    func test_flushPendingZoomWrite_doesNotPerformMainThreadIO() {
        SettingsStore.shared.resetZoomPersistenceForTesting()
        // Sanity: precondition we're on main here.
        XCTAssertTrue(Thread.isMainThread)
        SettingsStore.shared.saveFontSize(15, for: .compact)
        SettingsStore.shared.flushPendingZoomWrite()
        XCTAssertTrue(SettingsStore.shared.lastZoomWriteRanOffMain,
                      "Even when flushed from main, the write must run off-main")
    }

    // MARK: - ScreenCategory boundaries

    func test_screenCategory_compactBoundary() {
        XCTAssertEqual(ScreenCategory.category(for: 1366), .compact)
        XCTAssertEqual(ScreenCategory.category(for: 1280), .compact)
        XCTAssertEqual(ScreenCategory.category(for: 800), .compact)
    }

    func test_screenCategory_standardBoundary() {
        XCTAssertEqual(ScreenCategory.category(for: 1367), .standard)
        XCTAssertEqual(ScreenCategory.category(for: 1440), .standard)
        XCTAssertEqual(ScreenCategory.category(for: 1599), .standard)
    }

    func test_screenCategory_wideBoundary() {
        XCTAssertEqual(ScreenCategory.category(for: 1600), .wide)
        XCTAssertEqual(ScreenCategory.category(for: 1728), .wide)
        XCTAssertEqual(ScreenCategory.category(for: 1919), .wide)
    }

    func test_screenCategory_ultrawideBoundary() {
        XCTAssertEqual(ScreenCategory.category(for: 1920), .ultrawide)
        XCTAssertEqual(ScreenCategory.category(for: 3440), .ultrawide)
        XCTAssertEqual(ScreenCategory.category(for: 5120), .ultrawide)
    }

    // MARK: - JSON round-trip with the new map

    func test_settings_roundTripsFontSizeByScreen() throws {
        var settings = EditorioSettings()
        settings.fontSize = 13
        settings.fontSizeByScreen = [
            "compact": 12,
            "standard": 13,
            "wide": 14,
            "ultrawide": 14
        ]
        let data = try settings.encoded()
        let decoded = EditorioSettings.decode(from: data)
        XCTAssertEqual(decoded.fontSize, 13)
        XCTAssertEqual(decoded.fontSizeByScreen?["compact"], 12)
        XCTAssertEqual(decoded.fontSizeByScreen?["standard"], 13)
        XCTAssertEqual(decoded.fontSizeByScreen?["wide"], 14)
        XCTAssertEqual(decoded.fontSizeByScreen?["ultrawide"], 14)
    }
}
