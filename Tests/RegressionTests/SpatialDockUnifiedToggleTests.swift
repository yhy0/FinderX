import AppKit
import XCTest
@testable import FinderX

/// Unified Spatial Dock (native Dock hidden) repeat-click toggle:
/// show -> minimize/hide -> restore.
final class SpatialDockUnifiedToggleTests: XCTestCase {
    private typealias Policy = SpatialDockUnifiedTogglePolicy

    private func input(enabled: Bool = true, excluded: Bool = false,
                       behavior: DockClickBehavior = .minimizeWindows,
                       recorded: Bool = false, hidden: Bool = false, frontmost: Bool = true,
                       visible: Bool = true, finder: Bool = false) -> Policy.Input {
        .init(enabled: enabled, excluded: excluded, behavior: behavior,
              hasRecordedMinimizedWindows: recorded, hidden: hidden, frontmost: frontmost,
              hasVisibleWindowsOnCurrentSpace: visible, isFinder: finder)
    }

    /// Mirrors the runtime effect of one click on a tiny app model.
    private struct AppModel {
        var frontmost = false
        var hidden = false
        var visibleOnCurrentSpace = false
        var onOtherSpace = false
        var recorded = 0
        var windows = 2

        mutating func click(behavior: DockClickBehavior, finder: Bool = false,
                            enabled: Bool = true, excluded: Bool = false) -> Policy.Action {
            let action = Policy.action(.init(enabled: enabled, excluded: excluded, behavior: behavior,
                                             hasRecordedMinimizedWindows: recorded > 0, hidden: hidden,
                                             frontmost: frontmost, hasVisibleWindowsOnCurrentSpace: visibleOnCurrentSpace,
                                             isFinder: finder))
            switch action {
            case .proceed:
                hidden = false
                if onOtherSpace { onOtherSpace = false }
                visibleOnCurrentSpace = true
                frontmost = true
            case .minimize:
                recorded = windows
                visibleOnCurrentSpace = false
            case .hide:
                hidden = true
                frontmost = false
            case .restore:
                recorded = 0
                visibleOnCurrentSpace = true
                frontmost = true
            }
            return action
        }
    }

    func testExternalAppThreeClickCycleMinimizesThenRestores() {
        var app = AppModel()
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .proceed, "first click shows the background app")
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .minimize, "second click on the frontmost app minimizes")
        XCTAssertEqual(app.recorded, 2)
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .restore, "third click restores recorded windows")
        XCTAssertEqual(app.recorded, 0)
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .minimize, "cycle repeats")
    }

    func testExternalAppHideModeHidesThenNextClickShows() {
        var app = AppModel()
        XCTAssertEqual(app.click(behavior: .hideApplication), .proceed)
        XCTAssertEqual(app.click(behavior: .hideApplication), .hide)
        XCTAssertTrue(app.hidden)
        XCTAssertEqual(app.click(behavior: .hideApplication), .proceed, "hidden app is shown, never hidden again")
        XCTAssertFalse(app.hidden)
        XCTAssertEqual(app.click(behavior: .hideApplication), .hide)
    }

    func testFinderFallsBackToMinimizeInBothModes() {
        for behavior in [DockClickBehavior.minimizeWindows, .hideApplication] {
            var finder = AppModel()
            XCTAssertEqual(finder.click(behavior: behavior, finder: true), .proceed)
            XCTAssertEqual(finder.click(behavior: behavior, finder: true), .minimize)
            XCTAssertEqual(finder.click(behavior: behavior, finder: true), .restore)
        }
        XCTAssertTrue(Policy.isFinder(bundleIdentifier: "com.apple.finder"))
        XCTAssertFalse(Policy.isFinder(bundleIdentifier: "com.apple.finder.fake"))
    }

    func testFinderXMultiWindowRecordsAndRestoresEveryWindow() {
        var own = AppModel()
        own.windows = 3
        XCTAssertEqual(own.click(behavior: .minimizeWindows), .proceed)
        XCTAssertEqual(own.click(behavior: .minimizeWindows), .minimize)
        XCTAssertEqual(own.recorded, 3)
        XCTAssertEqual(own.click(behavior: .minimizeWindows), .restore)
        XCTAssertTrue(own.visibleOnCurrentSpace)
    }

    func testDisabledSettingAndExcludedAppNeverToggle() {
        var disabled = AppModel(frontmost: true, visibleOnCurrentSpace: true)
        XCTAssertEqual(disabled.click(behavior: .minimizeWindows, enabled: false), .proceed)
        XCTAssertEqual(disabled.click(behavior: .hideApplication, enabled: false), .proceed)
        var excluded = AppModel(frontmost: true, visibleOnCurrentSpace: true)
        XCTAssertEqual(excluded.click(behavior: .minimizeWindows, excluded: true), .proceed)
        XCTAssertEqual(Policy.action(input(excluded: true, recorded: true)), .proceed)
    }

    func testCrossSpaceFirstOpenShowsInsteadOfMinimizing() {
        var app = AppModel(frontmost: true, visibleOnCurrentSpace: false, onOtherSpace: true)
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .proceed, "windows on another Space are brought here first")
        XCTAssertTrue(app.visibleOnCurrentSpace)
        XCTAssertEqual(app.click(behavior: .minimizeWindows), .minimize)
    }

    func testBackgroundOrHiddenAppIsShownNotMinimized() {
        XCTAssertEqual(Policy.action(input(frontmost: false)), .proceed)
        XCTAssertEqual(Policy.action(input(hidden: true)), .proceed)
        XCTAssertEqual(Policy.action(input(recorded: true, frontmost: false)), .restore)
    }

    func testUnifiedLeftClickRunsToggleBeforeOpenHere() throws {
        let source = try Self.source("Services/SpatialDockController.swift")
        let route = try XCTUnwrap(source.range(of: "case .some(.openHere):"))
        let tail = String(source[route.lowerBound...].prefix(600))
        let toggle = try XCTUnwrap(tail.range(of: "beginUnifiedClickToggle(entry, in: panel)"))
        let open = try XCTUnwrap(tail.range(of: "openPinnedHere(entry,in:panel)"))
        XCTAssertLessThan(toggle.lowerBound, open.lowerBound)
        // The context-menu "Open on This Desktop" still calls openPinnedHere directly.
        XCTAssertTrue(source.contains("if let panel { self?.openPinnedHere(entry, in: panel) }"))
        let helper = try XCTUnwrap(source.range(of: "private func beginUnifiedClickToggle"))
        let body = String(source[helper.lowerBound...].prefix(3200))
        XCTAssertTrue(body.contains("settings.dockClickMinimizeEnabled"))
        XCTAssertTrue(body.contains("settings.dockClickExcludedApps"))
        XCTAssertTrue(body.contains("frontmostApplication?.processIdentifier"))
        XCTAssertTrue(body.contains("case .consumed:"))
        XCTAssertTrue(body.contains("self.openPinnedHere(entry, in: panel)"))
        // Not running: nothing to toggle, existing launch path stays.
        XCTAssertTrue(body.contains("!entry.unifiedPIDs.isEmpty"))
    }

    func testOwnWindowsNeverUseBackgroundAccessibility() throws {
        let source = try Self.source("Services/SpatialDockWindowIndex.swift")
        let start = try XCTUnwrap(source.range(of: "private func unifiedOwnToggleNow"))
        let body = String(source[start.lowerBound...])
        XCTAssertFalse(body.contains("AXUIElement"))
        XCTAssertTrue(body.contains("window.miniaturize(nil)"))
        XCTAssertTrue(body.contains("window.deminiaturize(nil)"))
        XCTAssertTrue(body.contains("SpatialDockUnifiedToggleStorage.own[number]"))
        let entry = try XCTUnwrap(source.range(of: "func performUnifiedClickToggle"))
        let entryBody = String(source[entry.lowerBound...].prefix(900))
        XCTAssertTrue(entryBody.contains("if pid == getpid()"))
        XCTAssertTrue(entryBody.contains("DispatchQueue.main.async"))
    }

    func testExternalToggleDoesNotRequireFocusedWindow() throws {
        let source = try Self.source("Services/SpatialDockWindowIndex.swift")
        let start = try XCTUnwrap(source.range(of: "private func unifiedExternalMinimize"))
        let end = try XCTUnwrap(source.range(of: "private func unifiedOwnToggleNow"))
        let body = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertFalse(body.contains("guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute"))
        XCTAssertTrue(body.contains("SpatialDockAXWindowID.read(handle)"))
        XCTAssertTrue(body.contains("unifiedToggleLooseMatch"))
        XCTAssertTrue(body.contains("kAXMinimizedAttribute as CFString, kCFBooleanTrue"))
    }

    func testUnifiedSelectionStillRoutesNormalLeftClickToOpenHere() {
        var entry = SpatialDockRailItem(id: .process(4242), section: .windows, title: "Fixture")
        entry.isUnifiedApplication = true
        entry.unifiedPIDs = [4242]
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: false, forceMenu: false, ordinaryUnified: true), .openHere)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: false, forceMenu: true, ordinaryUnified: true), .contextMenu)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: true, forceMenu: false, ordinaryUnified: true), .nativeOpen)
    }

    private static func source(_ path: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }
}
