//
//  WindowStateManagerTests.swift
//  Editorio Tests
//
//  Created on 2026-02-01.
//

import XCTest
@testable import Editorio

final class WindowStateManagerTests: XCTestCase {
    
    // MARK: - Properties
    
    var sut: WindowStateManager!
    
    // Keys must match the private keys in WindowStateManager
    private let windowFrameKey = "EditorioTextWindowFrame"
    private let minimapVisibleKey = "EditorioTextMinimapVisible"
    private let zoomLevelKey = "EditorioTextZoomLevel"
    
    // MARK: - Setup
    
    override func setUp() {
        super.setUp()
        sut = WindowStateManager.shared
        
        // Clear any existing values to ensure test isolation
        clearUserDefaultsKeys()
    }
    
    override func tearDown() {
        // Clean up UserDefaults after each test
        clearUserDefaultsKeys()
        sut = nil
        super.tearDown()
    }
    
    private func clearUserDefaultsKeys() {
        UserDefaults.standard.removeObject(forKey: windowFrameKey)
        UserDefaults.standard.removeObject(forKey: minimapVisibleKey)
        UserDefaults.standard.removeObject(forKey: zoomLevelKey)
    }
    
    // MARK: - Singleton Tests
    
    func test_sharedInstanceExists() {
        // Given/When
        let instance = WindowStateManager.shared
        
        // Then
        XCTAssertNotNil(instance, "WindowStateManager.shared should not be nil")
    }
    
    func test_sharedInstanceIsSameObject() {
        // Given
        let instance1 = WindowStateManager.shared
        let instance2 = WindowStateManager.shared
        
        // Then
        XCTAssertTrue(instance1 === instance2, "WindowStateManager.shared should always return the same instance")
    }
    
    // MARK: - Window Frame Tests
    
    func test_saveWindowFrame() {
        // Given
        let frame = NSRect(x: 100, y: 200, width: 800, height: 600)
        
        // When
        sut.saveWindowFrame(frame)
        
        // Then - Verify saved to UserDefaults
        let savedString = UserDefaults.standard.string(forKey: windowFrameKey)
        XCTAssertNotNil(savedString, "Window frame should be saved to UserDefaults")
    }
    
    func test_restoreWindowFrame() {
        // Given
        let frame = NSRect(x: 100, y: 200, width: 800, height: 600)
        sut.saveWindowFrame(frame)
        
        // When
        let restoredFrame = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restoredFrame, "restoreWindowFrame should return a frame")
        XCTAssertEqual(restoredFrame?.origin.x, frame.origin.x, "X origin should match")
        XCTAssertEqual(restoredFrame?.origin.y, frame.origin.y, "Y origin should match")
        XCTAssertEqual(restoredFrame?.size.width, frame.size.width, "Width should match")
        XCTAssertEqual(restoredFrame?.size.height, frame.size.height, "Height should match")
    }
    
    func test_restoreWindowFrame_whenNotSet_returnsNil() {
        // Given - No frame saved (cleared in setUp)
        
        // When
        let restoredFrame = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNil(restoredFrame, "restoreWindowFrame should return nil when no frame is saved")
    }
    
    func test_windowFramePersists() {
        // Given
        let frame = NSRect(x: 50, y: 100, width: 1024, height: 768)
        
        // When
        sut.saveWindowFrame(frame)
        
        // Then - Verify it persists in UserDefaults
        let frameString = UserDefaults.standard.string(forKey: windowFrameKey)
        XCTAssertNotNil(frameString, "Frame should persist as string in UserDefaults")
        
        // Verify the string converts back to the correct frame
        let parsedFrame = NSRectFromString(frameString!)
        XCTAssertEqual(parsedFrame.origin.x, frame.origin.x)
        XCTAssertEqual(parsedFrame.origin.y, frame.origin.y)
        XCTAssertEqual(parsedFrame.size.width, frame.size.width)
        XCTAssertEqual(parsedFrame.size.height, frame.size.height)
    }
    
    func test_saveWindowFrame_overwritesPrevious() {
        // Given
        let frame1 = NSRect(x: 0, y: 0, width: 400, height: 300)
        let frame2 = NSRect(x: 100, y: 100, width: 800, height: 600)
        
        // When
        sut.saveWindowFrame(frame1)
        sut.saveWindowFrame(frame2)
        
        // Then
        let restoredFrame = sut.restoreWindowFrame()
        XCTAssertEqual(restoredFrame?.origin.x, frame2.origin.x, "Should have second frame's X")
        XCTAssertEqual(restoredFrame?.origin.y, frame2.origin.y, "Should have second frame's Y")
        XCTAssertEqual(restoredFrame?.size.width, frame2.size.width, "Should have second frame's width")
        XCTAssertEqual(restoredFrame?.size.height, frame2.size.height, "Should have second frame's height")
    }
    
    // MARK: - Minimap Visibility Tests
    
    func test_saveMinimapVisible_true() {
        // Given/When
        sut.saveMinimapVisible(true)
        
        // Then
        XCTAssertTrue(UserDefaults.standard.bool(forKey: minimapVisibleKey), "Minimap visible should be saved as true")
    }
    
    func test_saveMinimapVisible_false() {
        // Given - First set to true, then to false
        sut.saveMinimapVisible(true)
        
        // When
        sut.saveMinimapVisible(false)
        
        // Then
        XCTAssertFalse(UserDefaults.standard.bool(forKey: minimapVisibleKey), "Minimap visible should be saved as false")
    }
    
    func test_restoreMinimapVisible_whenTrue() {
        // Given
        sut.saveMinimapVisible(true)
        
        // When
        let result = sut.restoreMinimapVisible()
        
        // Then
        XCTAssertTrue(result, "restoreMinimapVisible should return true")
    }
    
    func test_restoreMinimapVisible_whenFalse() {
        // Given
        sut.saveMinimapVisible(false)
        
        // When
        let result = sut.restoreMinimapVisible()
        
        // Then
        XCTAssertFalse(result, "restoreMinimapVisible should return false")
    }
    
    func test_restoreMinimapVisible_defaultFalse() {
        // Given - No value saved (cleared in setUp)
        
        // When
        let result = sut.restoreMinimapVisible()
        
        // Then
        XCTAssertFalse(result, "restoreMinimapVisible should default to false when not set")
    }
    
    func test_minimapVisiblePersists() {
        // Given
        sut.saveMinimapVisible(true)
        
        // When - Read directly from UserDefaults
        let stored = UserDefaults.standard.bool(forKey: minimapVisibleKey)
        
        // Then
        XCTAssertTrue(stored, "Minimap visibility should persist in UserDefaults")
    }
    
    // MARK: - Zoom Level Tests
    
    func test_saveZoomLevel() {
        // Given
        let zoomLevel: CGFloat = 1.5
        
        // When
        sut.saveZoomLevel(zoomLevel)
        
        // Then
        let stored = UserDefaults.standard.double(forKey: zoomLevelKey)
        XCTAssertEqual(CGFloat(stored), zoomLevel, "Zoom level should be saved")
    }
    
    func test_restoreZoomLevel() {
        // Given
        let zoomLevel: CGFloat = 2.0
        sut.saveZoomLevel(zoomLevel)
        
        // When
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, zoomLevel, "restoreZoomLevel should return saved value")
    }
    
    func test_restoreZoomLevel_defaultOne() {
        // Given - No value saved (cleared in setUp)
        
        // When
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, 1.0, "restoreZoomLevel should default to 1.0 when not set")
    }
    
    func test_saveZoomLevel_zero_restoresToOne() {
        // Given
        let zeroZoom: CGFloat = 0.0
        
        // When
        sut.saveZoomLevel(zeroZoom)
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, 1.0, "Zero zoom level should restore to 1.0")
    }
    
    func test_saveZoomLevel_negative_restoresToOne() {
        // Given
        let negativeZoom: CGFloat = -1.0
        
        // When
        sut.saveZoomLevel(negativeZoom)
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, 1.0, "Negative zoom level should restore to 1.0")
    }
    
    func test_zoomLevelPersists() {
        // Given
        let zoomLevel: CGFloat = 1.25
        
        // When
        sut.saveZoomLevel(zoomLevel)
        
        // Then - Read directly from UserDefaults
        let stored = UserDefaults.standard.double(forKey: zoomLevelKey)
        XCTAssertEqual(CGFloat(stored), zoomLevel, "Zoom level should persist in UserDefaults")
    }
    
    // MARK: - Edge Case Tests
    
    func test_saveVeryLargeWindowFrame() {
        // Given
        let largeFrame = NSRect(x: 10000, y: 10000, width: 5000, height: 3000)
        
        // When
        sut.saveWindowFrame(largeFrame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored, "Should handle very large window frames")
        XCTAssertEqual(restored?.origin.x, largeFrame.origin.x)
        XCTAssertEqual(restored?.origin.y, largeFrame.origin.y)
        XCTAssertEqual(restored?.size.width, largeFrame.size.width)
        XCTAssertEqual(restored?.size.height, largeFrame.size.height)
    }
    
    func test_saveZoomLevelVeryLarge() {
        // Given
        let largeZoom: CGFloat = 10.0
        
        // When
        sut.saveZoomLevel(largeZoom)
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, largeZoom, "Should handle large zoom levels")
    }
    
    func test_windowFrameWithNegativeOrigin() {
        // Given - Windows can have negative origins on multi-monitor setups
        let negativeFrame = NSRect(x: -500, y: -200, width: 800, height: 600)
        
        // When
        sut.saveWindowFrame(negativeFrame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.origin.x, negativeFrame.origin.x)
        XCTAssertEqual(restored?.origin.y, negativeFrame.origin.y)
    }
    
    func test_windowFrameWithZeroSize() {
        // Given
        let zeroSizeFrame = NSRect(x: 100, y: 100, width: 0, height: 0)
        
        // When
        sut.saveWindowFrame(zeroSizeFrame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(restored?.size.width, 0)
        XCTAssertEqual(restored?.size.height, 0)
    }
    
    func test_zoomLevelDecimalPrecision() {
        // Given
        let preciseZoom: CGFloat = 1.333333
        
        // When
        sut.saveZoomLevel(preciseZoom)
        let restored = sut.restoreZoomLevel()
        
        // Then
        XCTAssertEqual(restored, preciseZoom, accuracy: 0.000001, "Should preserve decimal precision")
    }
    
    // MARK: - Persistence Tests
    
    func test_allStatesPersistIndependently() {
        // Given
        let frame = NSRect(x: 100, y: 100, width: 800, height: 600)
        let minimapVisible = true
        let zoomLevel: CGFloat = 1.5
        
        // When
        sut.saveWindowFrame(frame)
        sut.saveMinimapVisible(minimapVisible)
        sut.saveZoomLevel(zoomLevel)
        
        // Then - Each value should be retrievable independently
        XCTAssertNotNil(sut.restoreWindowFrame())
        XCTAssertTrue(sut.restoreMinimapVisible())
        XCTAssertEqual(sut.restoreZoomLevel(), zoomLevel)
    }
    
    func test_changingOneStateDoesNotAffectOthers() {
        // Given
        let frame = NSRect(x: 100, y: 100, width: 800, height: 600)
        let zoomLevel: CGFloat = 1.5
        sut.saveWindowFrame(frame)
        sut.saveMinimapVisible(true)
        sut.saveZoomLevel(zoomLevel)
        
        // When - Change only minimap visibility
        sut.saveMinimapVisible(false)
        
        // Then - Other values should remain unchanged
        let restoredFrame = sut.restoreWindowFrame()
        XCTAssertEqual(restoredFrame?.origin.x, frame.origin.x)
        XCTAssertEqual(sut.restoreZoomLevel(), zoomLevel)
    }
    
    // MARK: - Multiple Save/Restore Cycles Tests
    
    func test_multipleWindowFrameSaveRestoreCycles() {
        // Given/When/Then
        for i in 0..<5 {
            let frame = NSRect(x: CGFloat(i * 100), y: CGFloat(i * 50), width: 800, height: 600)
            sut.saveWindowFrame(frame)
            let restored = sut.restoreWindowFrame()
            XCTAssertEqual(restored?.origin.x, frame.origin.x, "Cycle \(i) failed")
            XCTAssertEqual(restored?.origin.y, frame.origin.y, "Cycle \(i) failed")
        }
    }
    
    func test_multipleZoomLevelSaveRestoreCycles() {
        // Given/When/Then
        let zoomLevels: [CGFloat] = [0.5, 1.0, 1.5, 2.0, 3.0]
        
        for zoom in zoomLevels {
            sut.saveZoomLevel(zoom)
            let restored = sut.restoreZoomLevel()
            
            if zoom <= 0 {
                XCTAssertEqual(restored, 1.0, "Zero/negative zoom should restore to 1.0")
            } else {
                XCTAssertEqual(restored, zoom, "Zoom \(zoom) failed to restore correctly")
            }
        }
    }
    
    func test_minimapToggleMultipleTimes() {
        // Given/When/Then
        for _ in 0..<10 {
            sut.saveMinimapVisible(true)
            XCTAssertTrue(sut.restoreMinimapVisible())
            
            sut.saveMinimapVisible(false)
            XCTAssertFalse(sut.restoreMinimapVisible())
        }
    }
    
    // MARK: - Frame Component Tests
    
    func test_frameXComponentSavesCorrectly() {
        // Given
        let frame = NSRect(x: 123.456, y: 0, width: 100, height: 100)
        
        // When
        sut.saveWindowFrame(frame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(Double(restored!.origin.x), 123.456, accuracy: 0.001)
    }
    
    func test_frameYComponentSavesCorrectly() {
        // Given
        let frame = NSRect(x: 0, y: 789.123, width: 100, height: 100)
        
        // When
        sut.saveWindowFrame(frame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(Double(restored!.origin.y), 789.123, accuracy: 0.001)
    }
    
    func test_frameWidthComponentSavesCorrectly() {
        // Given
        let frame = NSRect(x: 0, y: 0, width: 1234.5, height: 100)
        
        // When
        sut.saveWindowFrame(frame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(Double(restored!.size.width), 1234.5, accuracy: 0.001)
    }
    
    func test_frameHeightComponentSavesCorrectly() {
        // Given
        let frame = NSRect(x: 0, y: 0, width: 100, height: 567.89)
        
        // When
        sut.saveWindowFrame(frame)
        let restored = sut.restoreWindowFrame()
        
        // Then
        XCTAssertNotNil(restored)
        XCTAssertEqual(Double(restored!.size.height), 567.89, accuracy: 0.001)
    }
}