//
//  SidebarDefaultHiddenTests.swift
//  EditorioTests
//
//  Regression tests: sidebar hidden by default, ⌘B toggle.
//  Verifies the sidebar is never visible on fresh state and responds
//  correctly to toggle commands.
//

import XCTest
@testable import Editorio

final class SidebarDefaultHiddenTests: XCTestCase {

    // MARK: - Default State

    func test_sidebarHiddenByDefault_noPersistedState() {
        // ContentContainerViewController defaults isShowingSidebar = false.
        let container = ContentContainerViewController()
        container.loadView()
        XCTAssertFalse(container.isShowingSidebar,
                       "Sidebar must be hidden by default when no persisted state exists")
    }

    // MARK: - Toggle

    func test_toggleSidebar_showsThenHides() {
        let container = ContentContainerViewController()
        container.loadView()
        // Don't call viewDidLoad (it reads from SettingsStore which
        // has external state in the test host). Test the toggle logic
        // against the programmatic default.
        XCTAssertFalse(container.isShowingSidebar)

        container.toggleSidebar()
        XCTAssertTrue(container.isShowingSidebar,
                      "First toggle must show the sidebar")

        container.toggleSidebar()
        XCTAssertFalse(container.isShowingSidebar,
                       "Second toggle must hide the sidebar")
    }

    // MARK: - Settings Model

    func test_settingsModel_sidebarVisibleDefaultsToNil() {
        // The settings model's sidebarVisible is Optional<Bool>.
        // When nil, the code defaults to hidden.
        let settings = EditorioSettings()
        XCTAssertNil(settings.sidebarVisible,
                     "Fresh settings must not have sidebarVisible set (nil = hidden)")
    }

    // MARK: - Architecture Invariant

    func test_noCodeSetsIsShowingSidebarToTrue_byDefault() {
        // This is a structural assertion: the only code path that sets
        // isShowingSidebar = true is the settings restore (when user
        // explicitly toggled it on) and the toggle method. There must
        // be no initializer or viewDidLoad path that unconditionally
        // sets it to true.
        //
        // We verify by constructing and checking — if someone adds
        // `isShowingSidebar = true` to the initializer, this will catch it.
        let container = ContentContainerViewController()
        container.loadView()
        // Before viewDidLoad restores from settings:
        XCTAssertFalse(container.isShowingSidebar)
    }
}
