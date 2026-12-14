import CoreGraphics
import Foundation
import XCTest
@testable import FinderX

final class SystemEnhancementsTests: XCTestCase {
    private let safariApp = DockRunningAppSnapshot(
        processIdentifier: 4242,
        bundleIdentifier: "com.apple.Safari",
        bundleURL: URL(fileURLWithPath: "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"),
        localizedName: "Safari 浏览器",
        isHidden: false
    )

    private let safariDockItem = DockItemSnapshot(
        title: "Safari 浏览器",
        bundleURL: URL(fileURLWithPath: "/Applications/Safari.app"),
        resolvedBundleIdentifier: "com.apple.Safari",
        isRunning: true,
        subrole: "AXApplicationDockItem"
    )

    func testScreenEdgeFastPath() {
        let display = CGRect(x: 0, y: 0, width: 1920, height: 1080)
        XCTAssertFalse(DockClickDecisionPolicy.isNearAnyScreenEdge(point: CGPoint(x: 960, y: 540), screenBounds: [display]))
        XCTAssertTrue(DockClickDecisionPolicy.isNearAnyScreenEdge(point: CGPoint(x: 960, y: 1050), screenBounds: [display]))
        XCTAssertTrue(DockClickDecisionPolicy.isNearAnyScreenEdge(point: CGPoint(x: 40, y: 540), screenBounds: [display]))
        XCTAssertTrue(DockClickDecisionPolicy.isNearAnyScreenEdge(point: CGPoint(x: 1900, y: 540), screenBounds: [display]))
    }

    func testDockClickPerformAndGuards() {
        var config = DockClickPolicyConfig(isEnabled: true, behavior: .minimizeWindows)
        let downResult = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 100.0,
            clickCount: 1,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: safariApp,
            hasVisibleWindow: true,
            config: config
        )
        guard case .success(let downRecord) = downResult else {
            return XCTFail("Expected valid mouseDown candidate")
        }

        // Normal release triggers perform
        let upPerform = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: downRecord,
            upLocation: CGPoint(x: 503, y: 1062),
            upTimestamp: 100.12,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: nil,
            config: config
        )
        XCTAssertEqual(upPerform, .perform(target: safariApp, behavior: .minimizeWindows))

        // Dragging exceeds threshold -> ignored
        let upDrag = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: downRecord,
            upLocation: CGPoint(x: 540, y: 1060),
            upTimestamp: 100.15,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: nil,
            config: config
        )
        XCTAssertEqual(upDrag, .ignore(.dragExceeded))

        // Long press exceeds threshold -> ignored
        let upLongPress = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: downRecord,
            upLocation: CGPoint(x: 500, y: 1060),
            upTimestamp: 100.8,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: nil,
            config: config
        )
        XCTAssertEqual(upLongPress, .ignore(.longPressExceeded))

        // Cooldown active -> ignored
        let upCooldown = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: downRecord,
            upLocation: CGPoint(x: 500, y: 1060),
            upTimestamp: 100.2,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: 100.05,
            config: config
        )
        XCTAssertEqual(upCooldown, .ignore(.cooldownActive))

        // Excluded app -> rejected on mouseDown
        config.excludedBundleIdentifiers = ["com.apple.safari"]
        let excludedDown = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 101.0,
            clickCount: 1,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: safariApp,
            hasVisibleWindow: true,
            config: config
        )
        XCTAssertEqual(excludedDown, .failure(.excludedApp))
    }

    func testDockClickRestoresMinimizedWindowForFrontmostAndBackgroundApp() {
        let config = DockClickPolicyConfig(isEnabled: true, behavior: .minimizeWindows)
        let otherFrontmostApp = DockRunningAppSnapshot(
            processIdentifier: 9999,
            bundleIdentifier: "com.apple.Terminal",
            bundleURL: URL(fileURLWithPath: "/System/Applications/Utilities/Terminal.app"),
            localizedName: "终端",
            isHidden: false
        )

        // Frontmost app whose windows are all minimized -> restoreMinimized
        let frontmostRestoreDown = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 200.0,
            clickCount: 1,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: safariApp,
            clickedApp: safariApp,
            hasVisibleWindow: false,
            hasMinimizedWindow: true,
            config: config
        )
        guard case .success(let frontmostRestoreRecord) = frontmostRestoreDown else {
            return XCTFail("Expected frontmost minimized app to produce restoreMinimized candidate")
        }
        XCTAssertEqual(frontmostRestoreRecord.intent, .restoreMinimized)

        // Immediately clicking again right after a minimize (opposite intent) is NOT blocked by cooldown
        let immediateRestoreUp = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: frontmostRestoreRecord,
            upLocation: CGPoint(x: 500, y: 1060),
            upTimestamp: 200.08,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: 200.0,
            lastTriggeredIntent: .minimizeOrHide,
            config: config
        )
        XCTAssertEqual(immediateRestoreUp, .restoreMinimized(target: safariApp))

        // Repeated same-intent restore within cooldown IS blocked
        let repeatedRestoreUp = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: frontmostRestoreRecord,
            upLocation: CGPoint(x: 500, y: 1060),
            upTimestamp: 200.08,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: 200.0,
            lastTriggeredIntent: .restoreMinimized,
            config: config
        )
        XCTAssertEqual(repeatedRestoreUp, .ignore(.cooldownActive))

        // Background app whose windows are all minimized -> restoreMinimized
        let backgroundRestoreDown = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 201.0,
            clickCount: 1,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: otherFrontmostApp,
            clickedApp: safariApp,
            hasVisibleWindow: false,
            hasMinimizedWindow: true,
            config: config
        )
        guard case .success(let backgroundRestoreRecord) = backgroundRestoreDown else {
            return XCTFail("Expected background minimized app to produce restoreMinimized candidate")
        }
        XCTAssertEqual(backgroundRestoreRecord.intent, .restoreMinimized)

        let backgroundRestoreUp = DockClickDecisionPolicy.evaluateMouseUp(
            downRecord: backgroundRestoreRecord,
            upLocation: CGPoint(x: 501, y: 1060),
            upTimestamp: 201.09,
            modifiers: [],
            releaseDockItem: safariDockItem,
            lastTriggeredTimestamp: nil,
            config: config
        )
        XCTAssertEqual(backgroundRestoreUp, .restoreMinimized(target: safariApp))
    }

    func testInputSourceShortBadges() {
        XCTAssertEqual(
            SystemInputSource(id: "com.apple.keylayout.ABC", localizedName: "ABC", isASCII: true).shortBadge,
            "EN"
        )
        XCTAssertEqual(
            SystemInputSource(id: "com.apple.inputmethod.SCIM.ITABC", localizedName: "简体拼音", isASCII: false).shortBadge,
            "拼"
        )
    }
}
