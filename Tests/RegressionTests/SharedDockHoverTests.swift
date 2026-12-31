import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

final class SharedDockHoverTests: XCTestCase {
    func testOwnedDockAlwaysUsesAboveIconLayoutAtScreenEdge() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        // Near a left edge: native side inference could open to the right,
        // but Spatial Dock's rail is always along the bottom.
        let anchor = CGRect(x: 4, y: 35, width: 48, height: 80)
        let panel = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen, visible: screen,
                                              size: CGSize(width: 300, height: 120), forceBottom: true)
        XCTAssertGreaterThanOrEqual(panel.minY, anchor.maxY + 8)
        XCTAssertGreaterThanOrEqual(panel.minX, screen.minX)
        XCTAssertTrue(DockHoverLayout.keepsPanelOpen(point: CGPoint(x: anchor.midX, y: anchor.maxY + 4), anchor: anchor, panel: panel))
    }

    func testNativeDockListLeavesRoomForSystemTitle() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let anchor = CGRect(x: 620, y: 10, width: 70, height: 90)
        let panel = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen, visible: screen,
                                              size: CGSize(width: 300, height: 130), gap: 30)
        XCTAssertEqual(panel.minY, anchor.maxY + 30)
        XCTAssertTrue(DockHoverLayout.keepsPanelOpen(point: CGPoint(x: anchor.midX, y: anchor.maxY + 15), anchor: anchor, panel: panel))
    }

    @MainActor
    func testSpatialHoverResolvesOnlySettledCandidateAndDiscardsAbandonedSweep() {
        _=NSApplication.shared
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var overrides=original;overrides[AppSettingsKey.dockHoverWindowListEnabled.storageKey]=true
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}
        let point=CGPoint(x:100,y:100),anchor=CGRect(x:80,y:80,width:40,height:40)
        let service=DockHoverWindowListService(pointerLocation:{point},installEventMonitors:false)
        defer{service.stop()}
        service.configure(enabled:true,excluded:[])
        let owner=NSObject()
        var resolutions=0,firstFallback=0,secondFallback=0
        let a=SpatialDockRailItem(id:.pin("qa-a"),section:.pinnedApps,title:"A",runningElsewhere:true)
        let b=SpatialDockRailItem(id:.pin("qa-b"),section:.pinnedApps,title:"B",runningElsewhere:true)
        // No process identity or AX lookup is performed when merely passing over A.
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:a,displayID:1,runningPID:{resolutions+=1;return nil},anchor:{anchor},fallbackName:{firstFallback+=1}))
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:b,displayID:1,runningPID:{resolutions+=1;return nil},anchor:{anchor},fallbackName:{secondFallback+=1}))
        XCTAssertEqual(resolutions,0)
        // Allow delayed main-queue delivery when earlier tests leave the runner busy.
        let deadline=ProcessInfo.processInfo.systemUptime+10.0
        while secondFallback==0,ProcessInfo.processInfo.systemUptime<deadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.025))
        }
        XCTAssertEqual(resolutions,1)
        XCTAssertEqual(firstFallback,0)
        XCTAssertEqual(secondFallback,1)
        XCTAssertFalse(service.offerSpatialHover(owner:owner,entry:b,displayID:1,runningPID:{resolutions+=1;return nil},anchor:{anchor},fallbackName:{secondFallback+=1}))
        service.endSpatialHover(owner:owner,immediately:true)
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:a,displayID:1,runningPID:{resolutions+=1;return nil},anchor:{anchor},fallbackName:{firstFallback+=1}))
        service.endSpatialHover(owner:owner,immediately:true)
        // A marker on the same queue observes work after the cancelled hover's
        // dwell, even when the runner delivers delayed timers late.
        var markerReached=false
        DispatchQueue.main.asyncAfter(deadline:.now()+0.25) {markerReached=true}
        let cancellationDeadline=ProcessInfo.processInfo.systemUptime+10.0
        while !markerReached,ProcessInfo.processInfo.systemUptime<cancellationDeadline {
            RunLoop.main.run(until:Date().addingTimeInterval(0.025))
        }
        XCTAssertTrue(markerReached,"Main queue did not process the cancellation check")
        XCTAssertEqual(resolutions,1)
        XCTAssertEqual(firstFallback,0)
    }

    @MainActor
    func testLiveOwnedUnifiedHoverExpandsAllWindowCards() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SHARED_HOVER_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native owned unified-window hover fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let displayID = try XCTUnwrap(SpatialDockController.displayID(screen))
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 100)
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var override = original
        override[AppSettingsKey.dockHoverWindowListEnabled.storageKey] = true
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(override, forName: domain)
        let service = DockHoverWindowListService(pointerLocation: { point }, installEventMonitors: false)
        defer {
            service.stop()
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain)
        }
        let windows = (0..<2).map { i -> NSWindow in
            let window = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX-180+CGFloat(i)*30,
                y: screen.visibleFrame.midY-100+CGFloat(i)*20, width: 360, height: 200),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.title = "Unified fixture \(i)"
            window.isReleasedWhenClosed = false; window.orderFrontRegardless()
            return window
        }
        defer { windows.forEach { $0.close() } }
        let running = try XCTUnwrap(NSRunningApplication(processIdentifier: getpid()))
        let identity = try XCTUnwrap(SpatialDockProcessIdentity.read(running))
        var entry = SpatialDockRailItem.dynamic(SpatialDockAppGroup(pid: getpid(), windows: []), name: "Unified fixture")
        entry.group = nil; entry.isUnifiedApplication = true
        entry.unifiedPIDs = [getpid()]; entry.unifiedIdentity = identity
        let anchor = CGRect(x: point.x-24, y: point.y-24, width: 48, height: 48)
        let owner = NSObject()
        var fallback = false
        service.configure(enabled: true, excluded: [])
        XCTAssertTrue(service.offerSpatialHover(owner: owner, entry: entry, displayID: displayID, fullscreenReveal: true, anchor: { anchor }, fallbackName: { fallback = true }))
        let deadline = Date().addingTimeInterval(1.7)
        while service.spatialHoverPanelFrame == nil && !fallback && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        XCTAssertFalse(fallback)
        let panel = try XCTUnwrap(service.spatialHoverPanelForTesting)
        XCTAssertFalse(panel.isKeyWindow)
        XCTAssertTrue(panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertGreaterThan(panel.level.rawValue, NSWindow.Level.statusBar.rawValue)
        XCTAssertTrue(service.retainsSpatialHover(owner: owner, point: CGPoint(x: panel.frame.midX, y: panel.frame.midY)))
        XCTAssertTrue(service.retainsSpatialHover(owner: owner, point: CGPoint(x: anchor.midX, y: anchor.maxY + 4)))
        XCTAssertFalse(service.retainsSpatialHover(owner: owner, point: CGPoint(x: panel.frame.midX, y: panel.frame.maxY+100)))
        XCTAssertGreaterThanOrEqual(panel.frame.minY, anchor.maxY+8)
        panel.contentView?.layoutSubtreeIfNeeded()
        func descendants(_ root: NSView) -> [NSView] { [root] + root.subviews.flatMap(descendants) }
        let buttons = descendants(try XCTUnwrap(panel.contentView)).compactMap { $0 as? NSButton }
        XCTAssertTrue(Set(buttons.map(\.title)).isSuperset(of: windows.map(\.title)))
        service.endSpatialHover(owner: owner, immediately: true)
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:entry,displayID:displayID,fullscreenReveal:false,anchor:{anchor},fallbackName:{fallback=true}))
        let next=Date().addingTimeInterval(1.6)
        while service.spatialHoverPanelForTesting==nil && !fallback && Date()<next {
            RunLoop.main.run(until:Date().addingTimeInterval(0.025))
        }
        let reused=try XCTUnwrap(service.spatialHoverPanelForTesting)
        XCTAssertTrue(reused === panel)
        XCTAssertEqual(reused.level,.floating)
        XCTAssertFalse(reused.collectionBehavior.contains(.fullScreenAuxiliary))
        service.endSpatialHover(owner:owner,immediately:true)
        print("UNIFIED_HOVER_OWNED_CARDS count=\(buttons.count) dismissed=true")
    }

    @MainActor
    func testLiveOwnedSpatialHoverUsesSharedPanelAndReleases() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SHARED_HOVER_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native owned-window hover fixture")
        }
        _ = NSApplication.shared
        guard let screen = NSScreen.main ?? NSScreen.screens.first,
              let displayID = SpatialDockController.displayID(screen) else { throw XCTSkip("Need ordinary display") }
        // A deterministic pointer location; no synthetic mouse movement or
        // change to the user's real pointer/active window.
        let point = CGPoint(x: screen.visibleFrame.midX, y: screen.visibleFrame.minY + 100)
        let displays = NSScreen.screens.compactMap { screen -> SpatialDockDisplay? in
            guard let id = SpatialDockController.displayID(screen) else { return nil }
            return SpatialDockDisplay(id: id, bounds: CGDisplayBounds(id))
        }
        if let scope = SpatialDockSpaceScope.topology(displays: displays)?.first(where: { $0.display == displayID }), !scope.isOrdinary {
            throw XCTSkip("Current Space is native fullscreen")
        }
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var override = original
        override[AppSettingsKey.dockHoverWindowListEnabled.storageKey] = true
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(override, forName: domain)
        let service = DockHoverWindowListService(pointerLocation: { point }, installEventMonitors: false)
        defer {
            service.stop()
            defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain)
        }
        let native = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX-180, y: screen.visibleFrame.midY-100, width: 360, height: 200),
                              styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
        native.title = "Owned Spatial hover test"
        native.isReleasedWhenClosed = false
        native.orderFrontRegardless()
        defer { native.close() }
        RunLoop.main.run(until: Date().addingTimeInterval(0.15))
        guard let windowID = SpatialDockPolicy.windowID(for: native.windowNumber) else { throw XCTSkip("Fixture window not assigned a CG ID") }
        let bounds = CGRect(x: native.frame.minX, y: CGDisplayBounds(displayID).minY+100, width: native.frame.width, height: native.frame.height)
        let group = SpatialDockAppGroup(pid: getpid(), windows: [SpatialDockWindow(id: windowID, pid: getpid(), bounds: bounds)])
        let entry = SpatialDockRailItem.dynamic(group, name: "Owned hover fixture")
        let owner = NSObject()
        let anchor = CGRect(x: point.x-24, y: point.y-24, width: 48, height: 48)
        var fellBack = false
        service.configure(enabled: true, excluded: [])
        XCTAssertTrue(service.offerSpatialHover(owner: owner, entry: entry, displayID: displayID, anchor: { anchor }, fallbackName: { fellBack = true }))
        let deadline = Date().addingTimeInterval(1.7)
        while service.spatialHoverPanelFrame == nil && !fellBack && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        }
        XCTAssertFalse(fellBack)
        let frame = try XCTUnwrap(service.spatialHoverPanelFrame)
        XCTAssertGreaterThanOrEqual(frame.minY, anchor.maxY + 8)
        let firstPanel=try XCTUnwrap(service.spatialHoverPanelForTesting)
        service.endSpatialHover(owner: owner, immediately: true)
        XCTAssertNil(service.spatialHoverPanelFrame)
        XCTAssertFalse(firstPanel.isVisible)
        XCTAssertTrue(service.offerSpatialHover(owner:owner,entry:entry,displayID:displayID,anchor:{anchor},fallbackName:{fellBack=true}))
        let again=Date().addingTimeInterval(1.5)
        while service.spatialHoverPanelFrame==nil && !fellBack && Date()<again {
            RunLoop.main.run(until:Date().addingTimeInterval(0.03))
        }
        XCTAssertTrue(service.spatialHoverPanelForTesting === firstPanel,"Adjacent hover reuses the cleared native surface")
        service.endSpatialHover(owner:owner,immediately:true)
        XCTAssertFalse(firstPanel.isVisible)
        print("SHARED_DOCK_HOVER_LIVE presented=true dismissed=true reused=true")
    }
}
