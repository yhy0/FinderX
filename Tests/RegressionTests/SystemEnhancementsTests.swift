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

        // Rapid second click (clickCount == 2) on a minimized frontmost app should still restore
        let rapidSecondClickDown = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 202.0,
            clickCount: 2,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: safariApp,
            clickedApp: safariApp,
            hasVisibleWindow: false,
            hasMinimizedWindow: true,
            config: config
        )
        guard case .success(let rapidSecondRecord) = rapidSecondClickDown else {
            return XCTFail("Expected clickCount == 2 to still allow restoring minimized windows")
        }
        XCTAssertEqual(rapidSecondRecord.intent, .restoreMinimized)

        // Hidden app that also has minimized windows should still restore
        let hiddenSafariApp = DockRunningAppSnapshot(
            processIdentifier: 4242,
            bundleIdentifier: "com.apple.Safari",
            bundleURL: safariApp.bundleURL,
            localizedName: "Safari 浏览器",
            isHidden: true
        )
        let hiddenMinimizedDown = DockClickDecisionPolicy.evaluateMouseDown(
            location: CGPoint(x: 500, y: 1060),
            timestamp: 203.0,
            clickCount: 1,
            modifiers: [],
            dockItem: safariDockItem,
            frontmostApp: otherFrontmostApp,
            clickedApp: hiddenSafariApp,
            hasVisibleWindow: false,
            hasMinimizedWindow: true,
            config: config
        )
        guard case .success(let hiddenMinimizedRecord) = hiddenMinimizedDown else {
            return XCTFail("Expected hidden app with minimized windows to restore")
        }
        XCTAssertEqual(hiddenMinimizedRecord.intent, .restoreMinimized)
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

    func testBuiltInDefaultInputSourceRules() {
        let abc = SystemInputSource(id: "com.apple.keylayout.ABC", localizedName: "ABC", isASCII: true)
        let pinyin = SystemInputSource(id: "com.apple.inputmethod.SCIM.ITABC", localizedName: "简体拼音", isASCII: false)
        let installed: [String: (name: String, path: String?)] = [
            "com.apple.terminal": (name: "终端", path: "/System/Applications/Utilities/Terminal.app"),
            "com.microsoft.vscode": (name: "Visual Studio Code", path: "/Applications/Visual Studio Code.app"),
            "com.tencent.xinwechat": (name: "微信", path: "/Applications/WeChat.app"),
            "com.apple.notes": (name: "备忘录", path: "/System/Applications/Notes.app")
        ]

        let rules = AppInputSourceService.buildDefaultRules(
            availableSources: [pinyin, abc],
            installedApps: installed
        )
        XCTAssertEqual(rules.count, 4)
        XCTAssertEqual(rules.first(where: { $0.id == "com.apple.terminal" })?.inputSourceID, abc.id)
        XCTAssertEqual(rules.first(where: { $0.id == "com.microsoft.vscode" })?.inputSourceID, abc.id)
        XCTAssertEqual(rules.first(where: { $0.id == "com.tencent.xinwechat" })?.inputSourceID, pinyin.id)
        XCTAssertEqual(rules.first(where: { $0.id == "com.apple.notes" })?.inputSourceID, pinyin.id)

        // When only ASCII input sources exist, Chinese-preferred apps are skipped
        let asciiOnlyRules = AppInputSourceService.buildDefaultRules(
            availableSources: [abc],
            installedApps: installed
        )
        XCTAssertEqual(asciiOnlyRules.count, 2)
        XCTAssertTrue(asciiOnlyRules.allSatisfy { $0.inputSourceID == abc.id })
    }

    func testPetCursorAvoidanceFastSweepTriggersEvade() {
        let engine = PetCursorAvoidanceEngine()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 830)
        let petFrame = CGRect(x: 1200, y: 46, width: 96, height: 96)

        // Simulate a fast cursor sweep heading straight toward the pet
        let t0: TimeInterval = 1000.0
        engine.recordCursorSample(point: CGPoint(x: 820, y: 94), timestamp: t0, screenFrame: screen)
        engine.recordCursorSample(point: CGPoint(x: 960, y: 94), timestamp: t0 + 0.15, screenFrame: screen)
        engine.recordCursorSample(point: CGPoint(x: 1110, y: 94), timestamp: t0 + 0.30, screenFrame: screen)

        let eval = engine.evaluateAvoidance(
            petFrame: petFrame,
            currentEdge: .bottom,
            visibleFrame: visible,
            screenFrame: screen,
            now: t0 + 0.32,
            isPinnedInterior: false
        )

        if case .evade(let targetOrigin, _, _) = eval.action {
            let oldDist = hypot(petFrame.midX - 1110, petFrame.midY - 94)
            let newDist = hypot((targetOrigin.x + petFrame.width * 0.5) - 1110, (targetOrigin.y + petFrame.height * 0.5) - 94)
            XCTAssertGreaterThan(newDist, oldDist)
        } else {
            XCTFail("Expected fast cursor sweep toward pet to trigger perimeter evasion, got \(eval.action)")
        }
    }

    func testPetCursorAvoidanceSlowHoverDoesNotFlee() {
        let engine = PetCursorAvoidanceEngine()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let visible = CGRect(x: 0, y: 40, width: 1440, height: 830)
        let petFrame = CGRect(x: 1200, y: 46, width: 96, height: 96)

        // Simulate deliberate slow hover directly over the pet (user wants to pet/drag/right-click)
        let t0: TimeInterval = 2000.0
        engine.recordCursorSample(point: CGPoint(x: 1244, y: 92), timestamp: t0, screenFrame: screen)
        engine.recordCursorSample(point: CGPoint(x: 1246, y: 93), timestamp: t0 + 0.15, screenFrame: screen)
        engine.recordCursorSample(point: CGPoint(x: 1248, y: 94), timestamp: t0 + 0.30, screenFrame: screen)

        let eval = engine.evaluateAvoidance(
            petFrame: petFrame,
            currentEdge: .bottom,
            visibleFrame: visible,
            screenFrame: screen,
            now: t0 + 0.35,
            isPinnedInterior: false
        )

        XCTAssertEqual(eval.action, .none)
    }

    func testPetCursorAvoidanceHeatmapSteersCandidatesAway() {
        let engine = PetCursorAvoidanceEngine()
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let petSize = CGSize(width: 96, height: 96)
        let t0: TimeInterval = 3000.0

        // Concentrate clicks and cursor activity in the bottom-right corner
        for i in 0..<12 {
            let ts = t0 + Double(i) * 0.2
            let pt = CGPoint(x: 1320, y: 80)
            engine.recordCursorSample(point: pt, timestamp: ts, screenFrame: screen)
            engine.recordClickOrScroll(point: pt, timestamp: ts, screenFrame: screen, isClick: true)
        }

        let hotOrigin = CGPoint(x: 1280, y: 46)
        let coolOrigin = CGPoint(x: 40, y: 760)
        let now = t0 + 3.0

        let hotScore = engine.scorePerimeterCandidate(origin: hotOrigin, petSize: petSize, screenFrame: screen, now: now)
        let coolScore = engine.scorePerimeterCandidate(origin: coolOrigin, petSize: petSize, screenFrame: screen, now: now)

        XCTAssertLessThan(coolScore, hotScore)
    }

    func testBatteryGuardLowBatteryReleasesKeepAwake() {
        let safe = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: true,
            capacity: 45,
            keepAwakeEnabled: true,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: false,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: false
        )
        XCTAssertTrue(safe.shouldHoldSleepAssertion)
        XCTAssertFalse(safe.isLowBatteryProtectionActive)

        let low = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: true,
            capacity: 18,
            keepAwakeEnabled: true,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: false,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: false
        )
        XCTAssertFalse(low.shouldHoldSleepAssertion)
        XCTAssertTrue(low.isLowBatteryProtectionActive)

        let restored = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: false,
            capacity: 18,
            keepAwakeEnabled: true,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: false,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: false
        )
        XCTAssertTrue(restored.shouldHoldSleepAssertion)
        XCTAssertFalse(restored.isLowBatteryProtectionActive)
    }

    func testBatteryGuardChargeLimitSailingDeadband() {
        let atLimit = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: false,
            capacity: 80,
            keepAwakeEnabled: false,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: true,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: false
        )
        XCTAssertEqual(atLimit.nextChargeInhibit, true)

        let inDeadband = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: false,
            capacity: 77,
            keepAwakeEnabled: false,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: true,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: true
        )
        XCTAssertNil(inDeadband.nextChargeInhibit)

        let resume = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: false,
            capacity: 75,
            keepAwakeEnabled: false,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: true,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: true
        )
        XCTAssertEqual(resume.nextChargeInhibit, false)

        let unplugged = BatteryGuardPolicy.evaluate(
            hasBattery: true,
            onBattery: true,
            capacity: 79,
            keepAwakeEnabled: false,
            lowProtectionEnabled: true,
            lowProtectionThreshold: 20,
            chargeLimitEnabled: true,
            chargeLimitPercent: 80,
            currentlyInhibitingCharge: true
        )
        XCTAssertEqual(unplugged.nextChargeInhibit, false)
    }

    func testBatteryGuardSMCRetryPolicyBackoffCircuitBreakerAndLogDedup() {
        var policy = BatteryGuardSMCRetryPolicy()
        XCTAssertTrue(policy.canAttempt(target: true, now: 100))

        // Failure 1 -> 60s backoff, logged once
        let f1 = policy.recordFailure(target: true, now: 100)
        XCTAssertEqual(f1.consecutiveFailures, 1)
        XCTAssertEqual(f1.nextRetryDelay, 60)
        XCTAssertFalse(f1.circuitOpened)
        XCTAssertTrue(f1.shouldLog)
        XCTAssertFalse(policy.canAttempt(target: true, now: 115))
        XCTAssertFalse(policy.canAttempt(target: true, now: 159.9))
        XCTAssertTrue(policy.canAttempt(target: true, now: 160))

        // Failure 2 -> 300s backoff, log deduplicated
        let f2 = policy.recordFailure(target: true, now: 160)
        XCTAssertEqual(f2.consecutiveFailures, 2)
        XCTAssertEqual(f2.nextRetryDelay, 300)
        XCTAssertFalse(f2.circuitOpened)
        XCTAssertFalse(f2.shouldLog)
        XCTAssertFalse(policy.canAttempt(target: true, now: 459))
        XCTAssertTrue(policy.canAttempt(target: true, now: 460))

        // Failure 3 -> 900s backoff, log deduplicated
        let f3 = policy.recordFailure(target: true, now: 460)
        XCTAssertEqual(f3.consecutiveFailures, 3)
        XCTAssertEqual(f3.nextRetryDelay, 900)
        XCTAssertFalse(f3.circuitOpened)
        XCTAssertFalse(f3.shouldLog)

        // Failure 4 -> circuit breaker opens and logs once
        let f4 = policy.recordFailure(target: true, now: 1360)
        XCTAssertEqual(f4.consecutiveFailures, 4)
        XCTAssertNil(f4.nextRetryDelay)
        XCTAssertTrue(f4.circuitOpened)
        XCTAssertTrue(f4.shouldLog)
        XCTAssertFalse(policy.canAttempt(target: true, now: 999_999))

        // Different target polarity immediately allowed
        XCTAssertTrue(policy.canAttempt(target: false, now: 1365))

        // Explicit reset (e.g. power change / helper update / settings change) recovers cleanly
        policy.reset()
        XCTAssertTrue(policy.canAttempt(target: true, now: 1365))
        let fAfterReset = policy.recordFailure(target: true, now: 1365)
        XCTAssertEqual(fAfterReset.consecutiveFailures, 1)
        XCTAssertTrue(fAfterReset.shouldLog)

        // Success clears all failure state
        policy.recordSuccess()
        XCTAssertEqual(policy.consecutiveFailures, 0)
        XCTAssertFalse(policy.circuitOpen)
        XCTAssertTrue(policy.canAttempt(target: true, now: 1366))
    }

    func testSpatialDockParkedNativeFocusFreshInventoryReusePolicy() {
        XCTAssertTrue(
            SpatialDockParkedNativeFocusPolicy.canReuseFreshInventory(
                collectedAt: 10.0, now: 10.05, topologyMatches: true
            )
        )
        XCTAssertFalse(
            SpatialDockParkedNativeFocusPolicy.canReuseFreshInventory(
                collectedAt: 10.0, now: 10.13, topologyMatches: true
            )
        )
        XCTAssertFalse(
            SpatialDockParkedNativeFocusPolicy.canReuseFreshInventory(
                collectedAt: 10.0, now: 10.05, topologyMatches: false
            )
        )
        XCTAssertFalse(
            SpatialDockParkedNativeFocusPolicy.canReuseFreshInventory(
                collectedAt: 10.0, now: 9.99, topologyMatches: true
            )
        )
    }

    func testSpatialDockIconRasterBackgroundImageProduces256pxCGImage() {
        let img = SpatialDockIconRaster.backgroundImage(forFile: "/System/Applications/Finder.app")
        XCTAssertNotNil(img)
        XCTAssertEqual(img?.width, SpatialDockIconRaster.pixelSide)
        XCTAssertEqual(img?.height, SpatialDockIconRaster.pixelSide)
    }

    func testFileDialogCompanionDetectsXPCAndSelectFolderButtons() {
        XCTAssertTrue(FileDialogCompanionService.isXPCFileDialogOwnerName("OpenAndSavePanelService"))
        XCTAssertTrue(FileDialogCompanionService.isXPCFileDialogOwnerName("com.apple.appkit.xpc.openAndSavePanelService"))
        XCTAssertFalse(FileDialogCompanionService.isXPCFileDialogOwnerName("Finder"))

        XCTAssertTrue(FileDialogCompanionService.isDialogActionButtonTitle("Select Folder"))
        XCTAssertTrue(FileDialogCompanionService.isDialogActionButtonTitle("New Folder"))
        XCTAssertTrue(FileDialogCompanionService.isDialogActionButtonTitle("Cancel"))
        XCTAssertTrue(FileDialogCompanionService.isDialogActionButtonTitle("打开"))
        XCTAssertFalse(FileDialogCompanionService.isDialogActionButtonTitle("Settings"))
    }
}
