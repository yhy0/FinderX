import AppKit
import XCTest
@testable import FinderX

@MainActor
final class MenuBarExtrasModalAndIslandRestoreTests: XCTestCase {
    func testOutsideClickAndHoverLeaveStaySuppressedWhileMenuBarExtrasDialogIsPresenting() {
        XCTAssertTrue(ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: true))
        XCTAssertFalse(ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: false))
        let before = MenuBarExtrasModalGuard.depth
        MenuBarExtrasModalGuard.begin()
        XCTAssertTrue(MenuBarExtrasModalGuard.isPresenting)
        XCTAssertTrue(ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: MenuBarExtrasModalGuard.isPresenting))
        MenuBarExtrasModalGuard.end()
        XCTAssertEqual(MenuBarExtrasModalGuard.depth, before)
        XCTAssertFalse(ControlCenterHoverPolicy.suppressesDismissal(presentingMenuBarExtrasModal: MenuBarExtrasModalGuard.isPresenting))
    }

    func testDynamicIslandRestoresCompactMusicAfterControlCenterCloses() throws {
        _ = NSApplication.shared
        guard let screen = NSScreen.screens.first else { throw XCTSkip("No screen") }
        let hud = DynamicIslandHUD.motionFixture()
        defer {
            hud.setControlCenterPresented(false, restore: false)
            hud.dismissMotionFixture()
        }
        let track = SpatialMediaTrack(
            source: .music, title: "Restore track", artist: "Artist",
            playing: true, duration: 180, position: 20,
            updatedAt: ProcessInfo.processInfo.systemUptime, appName: "Music"
        )
        hud.presentNotchPeekFixture(screen: screen, track: track, expanded: false)
        XCTAssertEqual(hud.motionFixtureMode, "peek")
        hud.setControlCenterPresented(true)
        XCTAssertNotEqual(hud.motionFixtureMode, "peek")
        XCTAssertFalse(hud.motionFixtureIsVisible)
        hud.setControlCenterPresented(false, restore: true)
        XCTAssertEqual(hud.motionFixtureMode, "peek", "Closing Control Center should restore the compact music peek")
        XCTAssertTrue(hud.motionFixtureIsVisible)
    }

    func testSettingsHideSwitchReflectsAppSettings() throws {
        _ = NSApplication.shared
        let view = SystemEnhancementsSettingsView()
        func find(_ root: NSView) -> NSSwitch? {
            if root.identifier?.rawValue == "settings.menuBarExtrasHideOriginalIcons" { return root as? NSSwitch }
            return root.subviews.lazy.compactMap(find).first
        }
        let toggle = try XCTUnwrap(find(view.hud))
        let original = AppSettings.shared.menuBarExtrasHideOriginalIcons
        defer { AppSettings.shared.menuBarExtrasHideOriginalIcons = original }
        AppSettings.shared.menuBarExtrasHideOriginalIcons = true
        view.syncFromSettings()
        XCTAssertEqual(toggle.state, .on)
        AppSettings.shared.menuBarExtrasHideOriginalIcons = false
        view.syncFromSettings()
        XCTAssertEqual(toggle.state, .off)
    }
}
