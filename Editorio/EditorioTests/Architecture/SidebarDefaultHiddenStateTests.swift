//
//  SidebarDefaultHiddenStateTests.swift
//  EditorioTests
//
//  Architectural regression test (Stage 2 of the
//  013-architectural-refactor-stop-the-regression-cycle brief).
//
//  Invariant: a freshly-instantiated `ContentContainerViewController`
//  has `isShowingSidebar == false`. Persisted state (settings.json
//  may contain `sidebarVisible: true` from a prior session) is
//  applied later in `viewDidLoad`; the in-code default — before any
//  restore — is "hidden". This locks in the invariant that no
//  initializer or `loadView()` path silently inverts the chrome
//  default to visible.
//
//  Currently passes — locks in the invariant against future
//  regressions. Companion to the existing
//  `SidebarDefaultHiddenTests` (which also covers toggle behaviour).
//

import XCTest
@testable import Editorio

final class SidebarDefaultHiddenStateTests: XCTestCase {

    /// Construct the container and call `loadView()` (which builds
    /// the view hierarchy without consulting `SettingsStore`).
    /// `viewDidLoad` is intentionally NOT invoked because that is
    /// the path that applies persisted user state. The invariant
    /// under test is the in-code default, before any restore.
    func test_freshContainer_isShowingSidebarIsFalse() {
        let container = ContentContainerViewController()
        container.loadView()
        XCTAssertFalse(container.isShowingSidebar,
                       "Sidebar must be hidden by default in a freshly-instantiated ContentContainerViewController — before any persisted-state restore")
    }
}
