import AppKit
import CoreGraphics
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockEdgeRevealTests: XCTestCase {
    func testOnlyProvenNativeFullscreenReceivesEdgeDwellAndNativeFallbackRemains() {
        let verified = SpatialDockSnapshot(windows: [], blockedDisplays: [2, 3, 4],
                                           activeSpaceIDs: [1: 10, 2: 20, 3: 30],
                                           authoritativeSpace: true, fullscreenDisplays: [2, 4])
        XCTAssertEqual(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: verified, nativeSuppressed: true), [2])
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: verified, nativeSuppressed: false).isEmpty)
        let unknown = SpatialDockSnapshot(windows: [], blockedDisplays: [2], activeSpaceIDs: [2: 20],
                                          authoritativeSpace: false, fullscreenDisplays: [2])
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.fullscreenEligible(snapshot: unknown, nativeSuppressed: true).isEmpty)
    }

    func testDwellAndRetreatGeometryOnNegativeOriginDisplay() {
        let screen = CGRect(x: -1440, y: -200, width: 1440, height: 900)
        let dock = CGRect(x: -900, y: -204, width: 400, height: 88)
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.touchesBottom(CGPoint(x: -700, y: -200), of: screen))
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.touchesBottom(CGPoint(x: -700, y: -197), of: screen))
        XCTAssertFalse(SpatialDockEdgeRevealPolicy.touchesBottom(CGPoint(x: -700, y: -196), of: screen))
        XCTAssertFalse(SpatialDockEdgeRevealPolicy.touchesBottom(CGPoint(x: 1, y: -200), of: screen))
        XCTAssertFalse(SpatialDockEdgeRevealPolicy.touchesBottom(CGPoint(x: -700, y: -201), of: screen))
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.retains(CGPoint(x: -720, y: -195), screen: screen, dockFrame: dock))
        XCTAssertTrue(SpatialDockEdgeRevealPolicy.retains(CGPoint(x: -720, y: -130), screen: screen, dockFrame: dock))
        XCTAssertFalse(SpatialDockEdgeRevealPolicy.retains(CGPoint(x: -200, y: -130), screen: screen, dockFrame: dock))
        XCTAssertFalse(SpatialDockEdgeRevealPolicy.retains(CGPoint(x: -720, y: 0), screen: screen, dockFrame: dock))
        XCTAssertGreaterThanOrEqual(SpatialDockEdgeRevealPolicy.dwell, 0.25)
        XCTAssertGreaterThanOrEqual(SpatialDockEdgeRevealPolicy.retreat, 0.15)
    }

    @MainActor
    func testLiveFullscreenAuxiliaryPanelIsNonactivatingAndHiddenDoesNotIntercept() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_FULLSCREEN_EDGE_QA"] == "1" else {
            throw XCTSkip("Opt-in nonactivating native panel fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let id = try XCTUnwrap(SpatialDockController.displayID(screen))
        let panel = SpatialDockPanel(displayID: id)
        defer { panel.close() }
        let before = NSWorkspace.shared.frontmostApplication?.processIdentifier
        panel.setFullscreenReveal(true)
        panel.setNativeDockSuppressed(true)
        let trash = SpatialDockRailItem(id: .trash, section: .resources, title: "Fixture")
        panel.renderRail([trash], media: nil, on: screen, availableFrame: screen.frame,
                         icon: { _ in nil }, present: false)
        XCTAssertTrue(panel.panel.styleMask.contains(.nonactivatingPanel))
        XCTAssertTrue(panel.panel.collectionBehavior.contains(.fullScreenAuxiliary))
        XCTAssertEqual(panel.panel.level, .statusBar)
        XCTAssertFalse(panel.panel.isVisible)
        XCTAssertTrue(panel.panel.ignoresMouseEvents)
        let dwellStart = ProcessInfo.processInfo.systemUptime
        panel.showForEdgeDwell()
        // Wait for the actual input gate, not a fixed sleep slightly longer
        // than the nominal 180ms animation. WindowServer/CoreAnimation can
        // deliver the completion after the next run-loop turn under load.
        while panel.panel.ignoresMouseEvents,
              ProcessInfo.processInfo.systemUptime - dwellStart < 0.8 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        print("DOCK_FULLSCREEN_INPUT_READY ms=\(Int((ProcessInfo.processInfo.systemUptime-dwellStart)*1000))")
        XCTAssertTrue(panel.panel.isVisible)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        XCTAssertFalse(panel.panel.isKeyWindow)
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, before)
        var selected: [SpatialDockRailID] = []
        panel.bar.selectItem = { item, _, _ in selected.append(item.id) }
        let tile = try XCTUnwrap(panel.bar.membershipFrames[.trash])
        let local = CGPoint(x: tile.midX, y: tile.midY)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: panel.bar.convert(local, to: nil),
                modifierFlags: [], timestamp: CACurrentMediaTime(), windowNumber: panel.panel.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 0))
            panel.panel.sendEvent(event)
        }
        XCTAssertEqual(selected, [.trash], "The first stable revealed click reaches its exact tile")
        panel.hideForEdgeRetreat(animated: true)
        XCTAssertTrue(panel.panel.ignoresMouseEvents)
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))
        XCTAssertFalse(panel.panel.isVisible)
        panel.setFullscreenReveal(false)
        XCTAssertEqual(panel.panel.level, .floating)
        XCTAssertFalse(panel.panel.collectionBehavior.contains(.fullScreenAuxiliary))
    }
}
