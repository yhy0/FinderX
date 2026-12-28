import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

final class SpatialDockTests: XCTestCase {
    private let displays = [
        SpatialDockDisplay(id: 1, bounds: CGRect(x: -1440, y: 0, width: 1440, height: 900)),
        SpatialDockDisplay(id: 2, bounds: CGRect(x: 0, y: 0, width: 1728, height: 1117)),
        SpatialDockDisplay(id: 3, bounds: CGRect(x: 0, y: -900, width: 1440, height: 900))
    ]
    private func window(_ id: UInt32, _ pid: pid_t, _ x: CGFloat, _ y: CGFloat = 50,
                        _ w: CGFloat = 400, _ h: CGFloat = 280, minimized: Bool = false) -> SpatialDockWindow {
        SpatialDockWindow(id: id, pid: pid, bounds: CGRect(x: x, y: y, width: w, height: h), minimized: minimized)
    }

    func testSameApplicationMayHaveDifferentWindowsOnTwoDisplays() {
        let windows = [window(10, 100, -1200), window(11, 100, 100), window(12, 200, 200, -750)]
        let result = SpatialDockPolicy.groups(windows: windows, displays: displays, previousOwners: [:], previousOrder: [:])
        XCTAssertEqual(result.groups[1]?.first?.windows.map(\.id), [10])
        XCTAssertEqual(result.groups[2]?.first?.windows.map(\.id), [11])
        XCTAssertEqual(result.groups[3]?.first?.windows.map(\.id), [12])
        XCTAssertEqual(result.owners.count, 3)
    }

    func testSpanningWindowHysteresisAndLargeMove() {
        let centered = window(10, 100, -206, 80)
        XCTAssertEqual(SpatialDockPolicy.owner(of: centered.bounds, displays: displays, previous: 2), 2)
        XCTAssertEqual(SpatialDockPolicy.owner(of: centered.bounds, displays: displays, previous: 1), 1)
        XCTAssertEqual(SpatialDockPolicy.owner(of: window(10,100,-340).bounds, displays: displays, previous: 2), 1)
        XCTAssertEqual(SpatialDockPolicy.owner(of: window(10,100,140).bounds, displays: displays, previous: 1), 2)
        XCTAssertNil(SpatialDockPolicy.owner(of: window(10,100,3000).bounds, displays: displays))
    }

    func testGroupsMigrateOnlyMovedWindowAndKeepStableAppOrder() {
        let first = [window(1, 10, -800), window(2, 10, 80), window(3, 20, 500)]
        let a = SpatialDockPolicy.groups(windows: first, displays: displays, previousOwners: [:], previousOrder: [:])
        let next = [window(3, 20, 500), window(2, 10, 80), window(1, 10, 120)]
        let b = SpatialDockPolicy.groups(windows: next, displays: displays,
            previousOwners: a.owners, previousOrder: a.groups.mapValues { $0.map(\.pid) })
        XCTAssertEqual(b.groups[1], [])
        XCTAssertEqual(b.groups[2]?.map(\.pid), [10,20])
        XCTAssertEqual(Set(b.groups[2]!.first!.windows.map(\.id)), [1,2])
    }

    func testKnownMinimizedWindowRetainsItsScreenAndAmbiguousAXMatchFails() {
        let parked = window(1, 10, -1100, minimized: true)
        let a = SpatialDockPolicy.groups(windows: [parked, window(2,10,100)], displays: displays,
                                        previousOwners: [:], previousOrder: [:])
        XCTAssertEqual(a.groups[1]?.first?.windows, [parked])
        XCTAssertNil(SpatialDockPolicy.uniqueMatch(frame: parked.bounds, candidates: [parked, window(3,10,-1100)]))
        XCTAssertEqual(SpatialDockPolicy.uniqueMatch(frame: parked.bounds, candidates: [parked])?.id, parked.id)
    }

    func testStageManagerThumbnailMatchesStableWindowIDNotCoordinates() {
        let thumb = window(101, 22, 15, 205, 124, 152)
        let real = CGRect(x: 292, y: 59, width: 1287, height: 904)
        XCTAssertNil(SpatialDockPolicy.windowMatch(id: nil, frame: real, candidates: [thumb]))
        XCTAssertEqual(SpatialDockPolicy.windowMatch(id: 101, frame: real, candidates: [thumb]), thumb)
        XCTAssertNil(SpatialDockPolicy.windowMatch(id: 999, frame: thumb.bounds, candidates: [thumb]))
        XCTAssertEqual(SpatialDockPolicy.windowMatch(id: nil, frame: thumb.bounds, candidates: [thumb]), thumb)
    }

    func testAppIconFallbackNeverRedirectsSpecificOrCrossDisplayWindow() {
        let clicked = window(10, 100, 20)
        XCTAssertTrue(SpatialDockPolicy.canActivateAppFallback(clicked: clicked, display: 2, displays: displays, live: [clicked]))
        XCTAssertFalse(SpatialDockPolicy.canActivateAppFallback(clicked: clicked, display: 2, displays: displays, live: [clicked,window(11,100,-1200)]))
        XCTAssertFalse(SpatialDockPolicy.canActivateAppFallback(clicked: clicked, display: 2, displays: displays, live: [window(11,100,30)]))
    }

    func testFinderMissingLaunchDateStillHasStrictIdentity() throws {
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier:"com.apple.finder").first else { throw XCTSkip("No Finder") }
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(finder))
        XCTAssertEqual(SpatialDockProcessIdentity.read(finder),identity)
    }

    /// Opt-in owned temporary fixture app only. Exercises the actual AX/CG
    /// path from a Stage Manager card, not direct synthetic layer callbacks.
    @MainActor
    func testLiveStageManagerFixtureActivation() throws {
        guard let raw = ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_ACTION_FIXTURE_PID"],
              let pid = pid_t(raw) else { throw XCTSkip("Opt-in owned external fixture") }
        guard AXIsProcessTrusted() else { throw XCTSkip("Accessibility permission unavailable") }
        let app = try XCTUnwrap(NSRunningApplication(processIdentifier:pid))
        XCTAssertTrue(app.bundleIdentifier?.hasPrefix("local.finderx.dockfixture.") == true)
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(app))
        let realDisplays = NSScreen.screens.compactMap { screen -> SpatialDockDisplay? in
            guard let id = SpatialDockController.displayID(screen) else { return nil }
            return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let windows = try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:[pid]))
        let target = try XCTUnwrap(windows.first)
        let owner = try XCTUnwrap(SpatialDockPolicy.owner(of:target.bounds,displays:realDisplays))
        let index = SpatialDockWindowIndex()
        defer { index.invalidate() }
        let token = index.beginInteraction()
        let list = expectation(description:"AX choices")
        var rows:[SpatialDockWindowChoice] = []
        index.choices(group:SpatialDockAppGroup(pid:pid,windows:windows),display:owner,displays:realDisplays,
                      expectedLaunch:identity,token:token) { choices in rows=choices;list.fulfill() }
        wait(for:[list],timeout:3)
        XCTAssertEqual(Set(rows.map { $0.window.id }),Set(windows.map(\.id)))
        let selected = try XCTUnwrap(rows.last?.window)
        // Fixture starts behind another app; ensure this actually changes focus.
        XCTAssertNotEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,pid)
        let focus = expectation(description:"window activation")
        var accepted=false
        index.perform(window:selected,display:owner,displays:realDisplays,toggleFocused:false,
                      expectedLaunch:identity,token:token) { result in accepted=result;focus.fulfill() }
        wait(for:[focus],timeout:4)
        XCTAssertTrue(accepted)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier,pid)
        let ax = DockWindowActionExecutor.makeAXApp(pid)
        var value:CFTypeRef?
        XCTAssertEqual(AXUIElementCopyAttributeValue(ax,kAXFocusedWindowAttribute as CFString,&value),.success)
        if let value, CFGetTypeID(value)==AXUIElementGetTypeID() {
            XCTAssertEqual(SpatialDockAXWindowID.read(value as! AXUIElement),selected.id)
        } else { XCTFail("No focused window") }
        print("SPATIAL_ACTION_LIVE cards=\(windows.count) mapped=\(rows.count) focusedID=\(selected.id) accepted=\(accepted) initialBounds=\(target.bounds)")
    }

    func testOnlyEntireDisplayIsFullscreenAndNotOrdinaryMaximizedWindow() {
        let display = displays[1].bounds
        XCTAssertTrue(SpatialDockPolicy.coversFullDisplay(display, display: display))
        XCTAssertFalse(SpatialDockPolicy.coversFullDisplay(display.insetBy(dx: 0,dy: 25), display: display))
    }

    func testThreeOptionsAndSingleDisplayOrdinaryDesktop() {
        XCTAssertFalse(SpatialDockMode.off.runs(displayCount: 3))
        XCTAssertFalse(SpatialDockMode.multipleDisplays.runs(displayCount: 1))
        XCTAssertTrue(SpatialDockMode.multipleDisplays.runs(displayCount: 2))
        XCTAssertTrue(SpatialDockMode.allDesktops.runs(displayCount: 1))
        XCTAssertTrue(SpatialDockMode.allDesktops.runs(displayCount: 3))
        XCTAssertFalse(SpatialDockMode.allDesktops.runs(displayCount: 0))
        XCTAssertTrue(SpatialDockMode.unified.runs(displayCount: 1))
        XCTAssertTrue(SpatialDockMode.unified.runs(displayCount: 3))
        XCTAssertFalse(SpatialDockMode.unified.runs(displayCount: 0))
        XCTAssertEqual(SpatialDockMode.allCases.count,4)
    }

    func testNativeFullscreenNotOrdinaryMaximizeOrTile() {
        let full = displays[1].bounds
        let tile = CGRect(x: full.minX, y: full.minY, width: full.width/2, height: full.height)
        let normalMax = full.insetBy(dx: 0,dy: 25)
        XCTAssertTrue(SpatialDockPolicy.fullscreenCandidate(full, display: full))
        XCTAssertTrue(SpatialDockPolicy.fullscreenCandidate(tile, display: full))
        XCTAssertFalse(SpatialDockPolicy.blocksCompanion(bounds: full, display: full, evidence: .regular))
        XCTAssertFalse(SpatialDockPolicy.blocksCompanion(bounds: tile, display: full, evidence: .regular))
        XCTAssertFalse(SpatialDockPolicy.blocksCompanion(bounds: tile, display: full, evidence: .unavailable))
        XCTAssertFalse(SpatialDockPolicy.blocksCompanion(bounds: normalMax, display: full, evidence: .unavailable))
        XCTAssertTrue(SpatialDockPolicy.blocksCompanion(bounds: full, display: full, evidence: .fullscreen))
        XCTAssertTrue(SpatialDockPolicy.blocksCompanion(bounds: tile, display: full, evidence: .fullscreen))
        XCTAssertTrue(SpatialDockPolicy.blocksCompanion(bounds: full, display: full, evidence: .unavailable))
    }

    func testSpaceSwitchRequiresSettledFreshMembershipAndIgnoresZOrder() {
        var t = SpatialDockSpaceTransition(startedAt: 0)
        let old = SpatialDockSnapshot(windows: [window(1,10,100), window(2,20,-1000)], blockedDisplays: [])
        let transitioning = SpatialDockSnapshot(windows: [window(1,10,100), window(2,20,-1000), window(3,30,300)], blockedDisplays: [])
        let current = SpatialDockSnapshot(windows: [window(3,30,300), window(2,20,-1000)], blockedDisplays: [])
        XCTAssertFalse(t.accepts(old, displays: displays, now: 0.10))
        XCTAssertFalse(t.accepts(transitioning, displays: displays, now: 0.22))
        XCTAssertFalse(t.accepts(current, displays: displays, now: 0.34))
        let reordered = SpatialDockSnapshot(windows: Array(current.windows.reversed()), blockedDisplays: [])
        XCTAssertTrue(t.accepts(reordered, displays: displays, now: 0.46))
        // Same window IDs on different displays cannot borrow earlier stability.
        var moved = SpatialDockSpaceTransition(startedAt: 0)
        XCTAssertFalse(moved.accepts(current, displays: displays, now: 0.30))
        let changed = SpatialDockSnapshot(windows: [window(3,30,-800),window(2,20,100)], blockedDisplays: [])
        XCTAssertFalse(moved.accepts(changed, displays: displays, now: 0.44))
        XCTAssertTrue(moved.accepts(changed, displays: displays, now: 0.56))
    }

    func testSpaceMembershipReordersOnlyAffectedDisplayAndKeepsCommonPID() {
        let old = [window(1,10,-1000), window(2,20,100), window(3,30,500)]
        let a = SpatialDockPolicy.groups(windows: old, displays: displays, previousOwners: [:], previousOrder: [:])
        let new = [window(1,10,-1000), window(4,40,420), window(5,30,80)]
        let b = SpatialDockPolicy.groups(windows: new, displays: displays,
            previousOwners: a.owners, previousOrder: a.groups.mapValues { $0.map(\.pid) })
        XCTAssertEqual(a.groups[1], b.groups[1], "The other screen stays untouched")
        XCTAssertEqual(b.groups[2]?.map(\.pid), [30,40], "Keep the common application and append newly present")
        XCTAssertEqual(b.groups[2]?.first?.windows.map(\.id), [5], "Only the new desktop window is clickable")
    }

    func testMagnificationIsContinuousBoundedAndNeighborsNeverOverlap() {
        for count in [1, 2, 5, 12, 32] {
            let width = SpatialDockMagnification.panelWidth(count: count)
            var last: [SpatialDockTileGeometry]?
            for x in stride(from: 0.0, through: width, by: 1) {
                let value = SpatialDockMagnification.geometry(count: count, width: width, pointerX: x, reduced: false)
                for (i, tile) in value.enumerated() {
                    XCTAssertGreaterThanOrEqual(tile.scale, 1)
                    XCTAssertLessThanOrEqual(tile.scale, SpatialDockMagnification.maxScale + 0.0001)
                    if i > 0 {
                        let before = value[i-1]
                        XCTAssertGreaterThanOrEqual(tile.center - before.center, (tile.scale + before.scale) * (SpatialDockMagnification.iconSide/2) - 0.0001)
                    }
                    if let last { XCTAssertLessThan(abs(tile.center - last[i].center), 2) }
                }
                XCTAssertGreaterThanOrEqual(value.first!.center - (SpatialDockMagnification.iconSide/2) * value.first!.scale, 0)
                XCTAssertLessThanOrEqual(value.last!.center + (SpatialDockMagnification.iconSide/2) * value.last!.scale, width)
                last = value
            }
        }
        let reduced = SpatialDockMagnification.geometry(count: 4, width: 300, pointerX: 140, reduced: true)
        XCTAssertTrue(reduced.allSatisfy { $0.scale == 1 })
    }

    func testNativeLikeCompactRatioAndBottomAnchoredTwofoldMagnification() {
        let count = 8
        let width = SpatialDockMagnification.panelWidth(count: count, expanded: true)
        let start = (width - CGFloat(count-1)*SpatialDockMagnification.baseStride)/2
        let geometry = SpatialDockMagnification.geometry(count: count, width: width,
            pointerX: start + 3*SpatialDockMagnification.baseStride, reduced: false)
        XCTAssertGreaterThanOrEqual(geometry[3].scale, 2)
        for (a,b) in zip(geometry,geometry.dropFirst()) {
            XCTAssertEqual(b.center-a.center-SpatialDockMagnification.iconSide*(a.scale+b.scale)/2,
                           SpatialDockMagnification.gap, accuracy: 0.001)
        }
        let glass = SpatialDockMagnification.occupiedGlassFrame(geometry, in: width)
        XCTAssertEqual(geometry.first!.center-SpatialDockMagnification.iconSide*geometry.first!.scale/2-glass.minX,
                       SpatialDockMagnification.glassEdgePadding, accuracy: 0.001)
        XCTAssertGreaterThan(SpatialDockMagnification.iconSide/SpatialDockMagnification.baseHeight, 0.72)
        XCTAssertEqual(SpatialDockMagnification.iconCenterY(scale: geometry[3].scale)
            - SpatialDockMagnification.iconSide*geometry[3].scale/2, SpatialDockMagnification.iconBottom, accuracy: 0.001)
        XCTAssertLessThan(SpatialDockMagnification.panelWidth(count: count, expanded: false), width)
        XCTAssertLessThan(SpatialDockMagnification.iconCenterY(scale: geometry[3].scale)
            + SpatialDockMagnification.iconSide*geometry[3].scale/2, SpatialDockMagnification.expandedHeight)
    }

    @MainActor
    func testRealAppKitBarKeepsAllControlsAndNoFullscreenOverlay() {
        _ = NSApplication.shared
        let panel = SpatialDockPanel(displayID: 1)
        defer { panel.close() }
        var values: [SpatialDockAppGroup] = []
        for i in 1...25 {
            let pid = pid_t(i)
            let entry = window(UInt32(i), pid, 100)
            values.append(SpatialDockAppGroup(pid: pid, windows: [entry]))
        }
        let width = panel.bar.render(values, availableWidth: 340,
            icon: { _ in NSImage(systemSymbolName: "app", accessibilityDescription: nil).flatMap(SpatialDockIconRaster.image) }, name: { "Demo \($0)" })
        panel.bar.frame = NSRect(x: 0, y: 0, width: width, height: 76)
        panel.bar.layoutSubtreeIfNeeded()
        XCTAssertLessThanOrEqual(width, 340)
        XCTAssertEqual(panel.bar.railItemIDs.count, values.count)
        XCTAssertEqual(panel.panel.level, .floating)
        XCTAssertTrue(panel.panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertFalse(panel.panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertFalse(panel.panel.isVisible)
    }

    @MainActor
    func testMembershipTransitionKeepsCommonAppViewAndRetiresOldActionTargets() {
        _ = NSApplication.shared
        let panel = SpatialDockPanel(displayID: 1)
        defer { panel.close() }
        let a = SpatialDockAppGroup(pid: 100, windows: [window(1,100,100)])
        let b = SpatialDockAppGroup(pid: 200, windows: [window(2,200,200)])
        let c = SpatialDockAppGroup(pid: 300, windows: [window(3,300,300)])
        let icon = NSImage(systemSymbolName: "app", accessibilityDescription: nil).flatMap(SpatialDockIconRaster.image)
        _ = panel.bar.render([a,b], availableWidth: 500, icon: { _ in icon }, name: { "Fixture \($0)" })
        panel.bar.layoutSubtreeIfNeeded()
        let common = panel.bar.membershipObjectID(for: 200)
        XCTAssertNotNil(common)
        panel.setScopeInteractionEnabled(false)
        XCTAssertTrue(panel.panel.ignoresMouseEvents)
        _ = panel.bar.render([b,c], availableWidth: 500, icon: { _ in icon }, name: { "Fixture \($0)" }, animatedMembership: true)
        XCTAssertEqual(panel.bar.membershipObjectID(for: 200),common)
        XCTAssertNil(panel.bar.membershipObjectID(for: 100))
        XCTAssertNotNil(panel.bar.membershipObjectID(for: 300))
        XCTAssertEqual(Set(panel.bar.membershipFrames.keys), [.process(200),.process(300)])
        panel.setScopeInteractionEnabled(true)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
    }

    func testSpatialDockOptionBelongsToDockDomainAndDefaultsOff() throws {
        XCTAssertEqual(AppSettingsKey.spatialDockEnabled.domain, .dock)
        let suite = "FinderX.SpatialDockFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertFalse(settings.spatialDockEnabled)
        XCTAssertFalse(settings.spatialDockHidesNativeDock)
        XCTAssertEqual(AppSettingsKey.spatialDockHidesNativeDock.domain, .dock)
        XCTAssertEqual(settings.spatialDockMode, .off)
        // Migrate from the old prototype Boolean without registering a raw
        // default that would hide existing user preferences.
        defaults.set(true, forKey: AppSettingsKey.spatialDockEnabled.storageKey)
        XCTAssertEqual(settings.spatialDockMode, .multipleDisplays)
        settings.spatialDockMode = .allDesktops
        XCTAssertTrue(settings.spatialDockEnabled)
        XCTAssertEqual(settings.spatialDockMode, .allDesktops)
        settings.spatialDockMode = .unified
        XCTAssertTrue(settings.spatialDockEnabled)
        XCTAssertEqual(settings.spatialDockMode, .unified)
        XCTAssertEqual(defaults.string(forKey:AppSettingsKey.spatialDockMode.storageKey), "unified")
        settings.spatialDockMode = .off
        XCTAssertFalse(settings.spatialDockEnabled)
        XCTAssertEqual(AppSettingsKey.spatialDockMode.domain, .dock)
        defaults.set("unknown-future-mode", forKey: AppSettingsKey.spatialDockMode.storageKey)
        XCTAssertEqual(settings.spatialDockMode, .off)
    }

    func testLiveQuartzMetadataSamplingCostWithoutWindowTitles() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_LIVE"] == "1" else {
            throw XCTSkip("Opt-in read-only real WindowServer metadata timing")
        }
        let regular = Set(NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map(\.processIdentifier))
        var elapsed: [Double] = []
        var count = 0
        for _ in 0..<30 {
            let start = ProcessInfo.processInfo.systemUptime
            let windows = try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs: regular))
            elapsed.append((ProcessInfo.processInfo.systemUptime - start) * 1000)
            count = windows.count
            Thread.sleep(forTimeInterval: 0.03)
        }
        elapsed.sort()
        print("SPATIAL_DOCK_LIVE samples=\(elapsed.count) windows=\(count) p50_ms=\(elapsed[15]) p95_ms=\(elapsed[28]) max_ms=\(elapsed.last ?? 0)")
    }
    @MainActor
    func testLiveEnabledModeStartsAndStopsNativePanel() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_LIFECYCLE"] == "1" else {
            throw XCTSkip("Opt-in enabled native panel, no foreign-window input")
        }
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.spatialDockEnabled.storageKey] = false
        overrides[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.allDesktops.rawValue
        overrides[SpatialDockPinsStore.key] = Data("[]".utf8)
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
        defaults.removeVolatileDomain(forName: domain)
        defaults.setVolatileDomain(overrides, forName: domain)
        let controller = SpatialDockController.shared
        defer {
            controller.stop()
            defaults.removeVolatileDomain(forName: domain)
            defaults.setVolatileDomain(original, forName: domain)
        }
        controller.syncRunningState()
        for _ in 0..<12 {
            if controller.runtimeSnapshot.visiblePanels > 0 { break }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        let snapshot = controller.runtimeSnapshot
        XCTAssertTrue(snapshot.sampling)
        XCTAssertTrue(snapshot.monitoringMouseUp)
        XCTAssertGreaterThan(snapshot.visiblePanels, 0, "Run from an ordinary desktop with at least one visible window")
        print("SPATIAL_DOCK_LIFECYCLE displays=\(NSScreen.screens.count) panels=\(snapshot.visiblePanels)")
        try await Task.sleep(nanoseconds: 1_500_000_000)
        controller.stop()
        XCTAssertEqual(controller.runtimeSnapshot.visiblePanels, 0)
        XCTAssertFalse(controller.runtimeSnapshot.sampling)
        XCTAssertFalse(controller.runtimeSnapshot.monitoringMouseUp)
    }

    @MainActor
    func testLiveAllDesktopsModeObservesSpaceChangeAndReleasesStaleInteraction() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_SPACE"] == "1" else {
            throw XCTSkip("Opt-in visible real panel and in-process Space notification")
        }
        _ = NSApplication.shared
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides[AppSettingsKey.spatialDockEnabled.storageKey] = false
        overrides[AppSettingsKey.spatialDockMode.storageKey] = SpatialDockMode.allDesktops.rawValue
        overrides[SpatialDockPinsStore.key] = Data("[]".utf8)
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey] = false
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(overrides, forName: domain)
        let controller = SpatialDockController.shared
        defer {
            controller.stop()
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain)
        }
        controller.syncRunningState() // ordinary one-screen mode, NOT preview
        for _ in 0..<15 {
            if controller.runtimeSnapshot.visiblePanels > 0 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let before = controller.runtimeSnapshot
        XCTAssertGreaterThan(before.visiblePanels,0)
        XCTAssertEqual(before.interactivePanels,before.visiblePanels)
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.activeSpaceDidChangeNotification, object: NSWorkspace.shared)
        for _ in 0..<8 {
            if controller.runtimeSnapshot.switchingSpace { break }
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        let during = controller.runtimeSnapshot
        XCTAssertTrue(during.switchingSpace)
        XCTAssertEqual(during.interactivePanels,0, "Stale visual icons may not receive clicks")
        XCTAssertEqual(during.visiblePanels,before.visiblePanels, "Do not unnecessarily hide every display")
        for _ in 0..<24 {
            if !controller.runtimeSnapshot.switchingSpace { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
        let after = controller.runtimeSnapshot
        XCTAssertFalse(after.switchingSpace)
        XCTAssertEqual(after.interactivePanels,after.visiblePanels)
        XCTAssertGreaterThan(after.visiblePanels,0)
        print("SPATIAL_DOCK_SPACE displays=\(NSScreen.screens.count) before=\(before.visiblePanels) pendingInteractive=\(during.interactivePanels) after=\(after.visiblePanels)")
        controller.stop()
        XCTAssertFalse(controller.runtimeSnapshot.sampling)
    }

    @MainActor
    func testLiveRightClickPresentsNativeOptionsMenu() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_MENU_LIVE"] == "1" else {
            throw XCTSkip("Opt-in real AppKit menu; no action is invoked")
        }
        _=NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        let candidates=NSWorkspace.shared.runningApplications.filter{$0.activationPolicy == .regular && !$0.isActive && $0.bundleURL != nil && $0.bundleIdentifier != "com.apple.finder"}
        let displays=NSScreen.screens.compactMap{screen->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(screen) else{return nil};return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let scope=SpatialDockSpaceScope.membership(displays:displays,pids:Set(candidates.map(\.processIdentifier)))
        let local=Set(scope?.apps.values.flatMap{$0} ?? [])
        let running=ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_MENU_RUNNING"]=="1"
            ? candidates.first(where:{!local.contains($0.processIdentifier)}) : nil
        let pin=try XCTUnwrap(SpatialDockPin.make(url:running?.bundleURL ?? URL(fileURLWithPath:"/System/Applications/Calculator.app"),kind:.application,title:"Menu QA",bundleID:running?.bundleIdentifier))
        var overrides=original
        overrides[AppSettingsKey.spatialDockEnabled.storageKey]=false
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.allDesktops.rawValue
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey]=false
        overrides[SpatialDockPinsStore.key]=try JSONEncoder().encode([pin])
        defaults.removeVolatileDomain(forName:domain)
        defaults.setVolatileDomain(overrides,forName:domain)
        let controller=SpatialDockController.shared
        defer {
            controller.stop()
            defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)
        }
        controller.syncRunningState()
        for _ in 0..<20 {
            if controller.runtimeSnapshot.interactivePanels>0 {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        let bar=try XCTUnwrap(NSApp.windows.compactMap{$0.contentView?.subviews.compactMap{$0 as? SpatialDockBarView}.first}.first)
        let win=try XCTUnwrap(bar.window)
        let frame=try XCTUnwrap(bar.membershipFrames[pin.id])
        let location=bar.convert(NSPoint(x:frame.midX,y:frame.midY),to:nil)
        var titles:[String]=[]
        var observed=false
        let observer=NotificationCenter.default.addObserver(forName:NSMenu.didBeginTrackingNotification,object:nil,queue:.main){note in
            MainActor.assumeIsolated {
                guard let menu=note.object as? NSMenu,menu.title=="Menu QA" else{return}
                observed=true
                titles=menu.items.flatMap{[$0.title]+($0.submenu?.items.map(\.title) ?? [])}
                let timer=Timer(timeInterval:0.1,repeats:false){_ in MainActor.assumeIsolated{menu.cancelTracking()}}
                RunLoop.main.add(timer,forMode:.common)
                RunLoop.main.add(timer,forMode:.eventTracking)
            }
        }
        defer {NotificationCenter.default.removeObserver(observer)}
        let event=try XCTUnwrap(NSEvent.mouseEvent(with:.rightMouseDown,location:location,modifierFlags:[],timestamp:ProcessInfo.processInfo.systemUptime,windowNumber:win.windowNumber,context:nil,eventNumber:1,clickCount:1,pressure:1))
        bar.rightMouseDown(with:event)
        // If the application was running, choices may be asynchronous.
        for _ in 0..<20 {
            if observed {break}
            try await Task.sleep(nanoseconds:50_000_000)
        }
        XCTAssertTrue(observed)
        XCTAssertTrue(titles.contains(L("选项","Options")))
        XCTAssertTrue(titles.contains(L("从 Dock 中移除","Remove from Dock")))
        XCTAssertTrue(titles.contains(L("在访达中显示","Show in Finder")))
        if running != nil {
            XCTAssertTrue(titles.contains(L("退出","Quit")))
            XCTAssertTrue(titles.contains(L("显示","Show")) || titles.contains(L("隐藏","Hide")))
        }
        print("SPATIAL_DOCK_NATIVE_MENU observed=\(observed) rows=\(titles.count) running=\(running != nil)")
    }

}
