import CoreGraphics
import Foundation
import XCTest
@testable import FinderX

final class DockWindowBehaviorTests: XCTestCase {
    func testLedgerStoresOnlyAcceptedHandlesAndPrunesNativeRestore() {
        var ledger = DockMinimizeLedger<String>(same: ==)
        ledger.recordAccepted("A", state: .minimized, wasFocused: true, now: 1)
        ledger.recordAccepted("B", state: .minimized, wasFocused: false, now: 1)
        // C was manually minimized before the operation; it was never accepted.
        XCTAssertTrue(ledger.reconcile(now: 1.5) { ["A": DockNativeWindowState.visible, "B": .minimized, "C": .minimized][$0] ?? .gone })
        XCTAssertEqual(ledger.entries.map(\.window), ["B"])
        ledger.forget("B")
        XCTAssertFalse(ledger.reconcile(now: 2) { _ in .minimized })
    }

    func testRapidRestoreWaitsBrieflyForNativeMinimizeReadback() {
        var ledger = DockMinimizeLedger<Int>(same: ==)
        ledger.recordAccepted(1, state: .visible, wasFocused: true, now: 10)
        XCTAssertTrue(ledger.reconcile(now: 10.2) { _ in .visible })
        XCTAssertFalse(ledger.entries[0].confirmed)
        XCTAssertTrue(ledger.reconcile(now: 10.4) { _ in .minimized })
        XCTAssertTrue(ledger.entries[0].confirmed)
        XCTAssertFalse(ledger.reconcile(now: 10.5) { _ in .visible })
        XCTAssertTrue(ledger.entries.isEmpty)
        ledger.recordAccepted(2, state: .unavailable, wasFocused: false, now: 20)
        XCTAssertFalse(ledger.reconcile(now: 21) { _ in .visible })
    }

    func testStaleHandleIsNeverSubstitutedByTitleOrGeometry() {
        var ledger = DockMinimizeLedger<String>(same: ==)
        ledger.recordAccepted("old handle", state: .minimized, wasFocused: true, now: 1)
        XCTAssertFalse(ledger.reconcile(now: 2) { _ in .gone })
        XCTAssertTrue(ledger.entries.isEmpty)
    }

    func testNativeMinimizeRejectsOtherSpacesFullscreenAndUnknownAXState() {
        let visible = CGRect(x: -1300, y: 300, width: 900, height: 600)
        let nearby = visible.offsetBy(dx: 4, dy: 0)
        XCTAssertTrue(DockNativeWindowPolicy.canMinimize(standard: true, minimized: .visible, fullScreen: false, frame: nearby, visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.canMinimize(standard: true, minimized: .visible, fullScreen: true, frame: visible, visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.canMinimize(standard: true, minimized: .unavailable, fullScreen: false, frame: visible, visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.canMinimize(standard: true, minimized: .minimized, fullScreen: false, frame: visible, visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.canMinimize(standard: false, minimized: .visible, fullScreen: false, frame: visible, visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.canMinimize(standard: true, minimized: .visible, fullScreen: false, frame: visible.offsetBy(dx: 2000, dy: 0), visibleFrames: [visible]))
        XCTAssertFalse(DockNativeWindowPolicy.unambiguousCurrentSpace(frame: visible, candidateFrames: [visible, nearby], visibleFrames: [visible]))
        XCTAssertTrue(DockNativeWindowPolicy.unambiguousCurrentSpace(frame: visible, candidateFrames: [visible, nearby], visibleFrames: [visible, nearby]))
    }

    func testFinderNeverHiddenAndFallbackOnlyOnExplicitOptInAndKnownUnsupported() {
        XCTAssertFalse(DockNativeWindowPolicy.permitsHide(bundleIdentifier: "com.apple.finder", explicitlyRequested: true, fallbackEnabled: true, allEligibleUnsupported: true))
        XCTAssertFalse(DockNativeWindowPolicy.permitsHide(bundleIdentifier: "com.apple.Safari", explicitlyRequested: false, fallbackEnabled: true, allEligibleUnsupported: false))
        XCTAssertFalse(DockNativeWindowPolicy.permitsHide(bundleIdentifier: "com.apple.Safari", explicitlyRequested: false, fallbackEnabled: false, allEligibleUnsupported: true))
        XCTAssertTrue(DockNativeWindowPolicy.permitsHide(bundleIdentifier: "com.apple.Safari", explicitlyRequested: false, fallbackEnabled: true, allEligibleUnsupported: true))
        XCTAssertTrue(DockNativeWindowPolicy.permitsHide(bundleIdentifier: "com.apple.Safari", explicitlyRequested: true, fallbackEnabled: false, allEligibleUnsupported: false))
    }

    func testRestorePriorityEvenWhenNativeDockAlreadyRestoredSibling() {
        let app = DockRunningAppSnapshot(processIdentifier: 100, bundleIdentifier: "example.app", bundleURL: URL(fileURLWithPath: "/example.app"), localizedName: "App", isHidden: false, launchDate: Date(timeIntervalSince1970: 1))
        let dock = DockItemSnapshot(title: "App", bundleURL: app.bundleURL, resolvedBundleIdentifier: app.bundleIdentifier, isRunning: true, subrole: "AXApplicationDockItem")
        let config = DockClickPolicyConfig(isEnabled: true, behavior: .minimizeWindows)
        let decision = DockClickDecisionPolicy.evaluateMouseDown(location: .zero, timestamp: 10, clickCount: 2, modifiers: [], dockItem: dock, frontmostApp: app, clickedApp: app, hasVisibleWindow: true, hasMinimizedWindow: true, config: config)
        XCTAssertEqual(try? decision.get().intent, .restoreMinimized)
        let reused = DockRunningAppSnapshot(processIdentifier: 100, bundleIdentifier: app.bundleIdentifier, bundleURL: app.bundleURL, localizedName: app.localizedName, isHidden: false, launchDate: Date(timeIntervalSince1970: 2))
        XCTAssertFalse(app.isSameProcess(as: reused))
        XCTAssertNil(DockClickDecisionPolicy.uniquelyResolve(dock, running: [app, reused]))
        XCTAssertEqual(DockClickDecisionPolicy.uniquelyResolve(dock, running: [app])?.processIdentifier, 100)
    }

    func testPassiveNativeActivationAndNativeRestoreCannotReverseSameGesture() {
        let a = DockRunningAppSnapshot(processIdentifier: 100, bundleIdentifier: "a.app", bundleURL: nil, localizedName: "A", isHidden: false)
        let b = DockRunningAppSnapshot(processIdentifier: 101, bundleIdentifier: "b.app", bundleURL: nil, localizedName: "B", isHidden: false)
        XCTAssertNil(DockClickDecisionPolicy.establishedFrontmost(current: b, observed: a, activatedAt: 10, eventTime: 20), "AX tap saw native Dock activate B before Workspace observation")
        XCTAssertNil(DockClickDecisionPolicy.establishedFrontmost(current: b, observed: b, activatedAt: 20, eventTime: 20.04), "Fresh native activation is not a repeat click")
        XCTAssertEqual(DockClickDecisionPolicy.establishedFrontmost(current: b, observed: b, activatedAt: 20, eventTime: 20.2), b)
        XCTAssertTrue(DockClickDecisionPolicy.suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: true, stillOwned: false))
        XCTAssertFalse(DockClickDecisionPolicy.suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: false, stillOwned: false))
        XCTAssertFalse(DockClickDecisionPolicy.suppressMinimizeAfterLedgerReconcile(hadOwnedWindows: true, stillOwned: true))
    }

    func testHoverPlacementForBottomLeftRightAndNeighboringIcon() {
        let screen = CGRect(x: -1400, y: 0, width: 1400, height: 900)
        let bottom = CGRect(x: -700, y: 2, width: 55, height: 56)
        let bottomVisible = CGRect(x: -1400, y: 62, width: 1400, height: 818)
        let panel = DockHoverLayout.panelFrame(anchor: bottom, screenFrame: screen, visible: bottomVisible, size: CGSize(width: 300, height: 250))
        XCTAssertTrue(bottomVisible.contains(panel)); XCTAssertGreaterThan(panel.minY, bottom.maxY)
        XCTAssertTrue(DockHoverLayout.keepsPanelOpen(point: CGPoint(x: bottom.midX, y: (panel.minY+bottom.maxY)/2), anchor: bottom, panel: panel))
        XCTAssertFalse(DockHoverLayout.keepsPanelOpen(point: CGPoint(x: bottom.maxX+25, y: bottom.midY), anchor: bottom, panel: panel))
        let left = CGRect(x: -1400, y: 300, width: 60, height: 55)
        let leftVisible = screen.insetBy(dx: 64, dy: 10)
        XCTAssertGreaterThan(DockHoverLayout.panelFrame(anchor: left, screenFrame: screen, visible: leftVisible, size: CGSize(width: 300, height: 250)).minX, left.maxX)
        let right = CGRect(x: -60, y: 300, width: 56, height: 55)
        XCTAssertLessThan(DockHoverLayout.panelFrame(anchor: right, screenFrame: screen, visible: leftVisible, size: CGSize(width: 300, height: 250)).maxX, right.minX)
        XCTAssertEqual(DockHoverLayout.cocoaRect(CGRect(x: -100, y: 850, width: 50, height: 50), primaryTop: 900).origin.y, 0)
    }

    func testHoverGraceRechecksActualLocationAndNativeRowTracking() {
        let anchor = CGRect(x: 200, y: 0, width: 50, height: 50)
        let panel = CGRect(x: 75, y: 70, width: 300, height: 220)
        let outside = CGPoint(x: 600, y: 200)
        XCTAssertFalse(DockHoverLayout.shouldDismissAfterGrace(point: CGPoint(x: 250, y: 120), anchor: anchor, panel: panel, rowTracking: false))
        XCTAssertFalse(DockHoverLayout.shouldDismissAfterGrace(point: outside, anchor: anchor, panel: panel, rowTracking: true))
        XCTAssertTrue(DockHoverLayout.shouldDismissAfterGrace(point: outside, anchor: anchor, panel: panel, rowTracking: false))
        XCTAssertFalse(DockHoverLayout.shouldDismissAfterGrace(point: CGPoint(x: 225, y: 60), anchor: anchor, panel: panel, rowTracking: false))
        // A neighboring taller/magnified icon can extend into the old full-width
        // bridge. At the Dock boundary it must switch apps instead of sticking.
        XCTAssertTrue(DockHoverLayout.shouldDismissAfterGrace(point: CGPoint(x: 290, y: 51), anchor: anchor, panel: panel, rowTracking: false))
        XCTAssertFalse(DockHoverLayout.shouldDismissAfterGrace(point: CGPoint(x: 280, y: 61), anchor: anchor, panel: panel, rowTracking: false))
    }

    func testHoverPanelFitsSmallAutoHiddenDockAndKeepsCompleteRows() throws {
        let screen = CGRect(x: 0, y: 0, width: 500, height: 200)
        let visible = CGRect(x: 0, y: 0, width: 500, height: 180)
        let anchor = CGRect(x: 220, y: 0, width: 60, height: 60)
        let available = DockHoverLayout.availablePanelFrame(anchor: anchor, screenFrame: screen, visible: visible)
        let metrics = try XCTUnwrap(DockHoverLayout.listMetrics(rowCount: 8, hasMore: false, maxHeight: available.height))
        XCTAssertEqual(metrics.count, 1)
        XCTAssertTrue(metrics.footer)
        XCTAssertLessThanOrEqual(metrics.height, available.height)
        let panel = DockHoverLayout.panelFrame(anchor: anchor, screenFrame: screen, visible: visible, size: CGSize(width: 300, height: 300))
        XCTAssertTrue(visible.contains(panel))
        XCTAssertGreaterThanOrEqual(panel.minY, anchor.maxY + 8)
        XCTAssertFalse(panel.intersects(anchor))
        XCTAssertNil(DockHoverLayout.listMetrics(rowCount: 8, hasMore: false, maxHeight: 60))

        // Reserved bottom strip wins near a display corner even when the
        // magnified icon's center is geometrically closer to the left edge.
        let cornerScreen = CGRect(x: 0, y: 0, width: 1200, height: 800)
        let cornerVisible = CGRect(x: 0, y: 72, width: 1200, height: 704)
        let cornerIcon = CGRect(x: 0, y: 0, width: 36, height: 68)
        let cornerPanel = DockHoverLayout.panelFrame(anchor: cornerIcon, screenFrame: cornerScreen, visible: cornerVisible, size: CGSize(width: 300, height: 180))
        XCTAssertGreaterThanOrEqual(cornerPanel.minY, cornerIcon.maxY + 8)
        XCTAssertEqual(cornerPanel.minX, cornerVisible.minX)
    }

    func testDockHitRejectsNearbyCardsOrMissingGeometry() {
        let item = DockItemSnapshot(title: "App", bundleURL: nil, resolvedBundleIdentifier: nil, isRunning: true, subrole: "AXApplicationDockItem")
        let icon = CGRect(x: 210, y: 900, width: 60, height: 60)
        let hit = DockAXInspector.Hit(item: item, frame: icon)
        XCTAssertTrue(hit.contains(point: CGPoint(x: 240, y: 910)))
        XCTAssertFalse(hit.contains(point: CGPoint(x: 240, y: 810)), "Hover card not a Dock click")
        XCTAssertFalse(DockAXInspector.Hit(item: item, frame: nil).contains(point: CGPoint(x: 240, y: 910)))
        XCTAssertFalse(DockAXInspector.Hit(item: item, frame: .zero).contains(point: .zero))
    }

}
