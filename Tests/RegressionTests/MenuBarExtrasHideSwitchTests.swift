import XCTest
@testable import FinderX

final class MenuBarExtrasHideSwitchTests: XCTestCase {
    func testHideSwitchDefaultsOffInAppSettingsRegistration() {
        let suite = "FinderX.MenuBarExtrasHideSwitchTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertFalse(settings.menuBarExtrasHideOriginalIcons)
        let registered = defaults.volatileDomain(forName: UserDefaults.registrationDomain)
        XCTAssertEqual(registered[AppSettingsKey.menuBarExtrasHideOriginalIcons.storageKey] as? Bool, false)
    }

    func testLaunchRecoveryPolicyOnlyRecoversWhenSwitchOffAndLedgerNonEmpty() {
        XCTAssertTrue(MenuBarExtrasHidePolicy.shouldRecoverLedgerOnLaunch(hideSwitchEnabled: false, ledger: ["com.bitwarden.desktop"]))
        XCTAssertFalse(MenuBarExtrasHidePolicy.shouldRecoverLedgerOnLaunch(hideSwitchEnabled: false, ledger: []))
        XCTAssertFalse(MenuBarExtrasHidePolicy.shouldRecoverLedgerOnLaunch(hideSwitchEnabled: true, ledger: ["com.bitwarden.desktop"]))
        XCTAssertFalse(MenuBarExtrasHidePolicy.shouldRecoverLedgerOnLaunch(hideSwitchEnabled: true, ledger: []))
    }

    @MainActor
    func testControllerRecoversStaleLedgerOnLaunchWhenSwitchIsOff() {
        let suite = "FinderX.MenuBarExtrasHideRecoveryTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["com.bitwarden.desktop"], forKey: "FinderX.menuBarExtrasHideLedger")

        let controller = MenuBarExtrasHideController(defaults: defaults, selfBundleID: "com.local.FinderX")
        var restoreCalls = 0

        // Switch ON: normal startup sync manages hiding; launch recovery must not restore.
        XCTAssertFalse(controller.recoverLedgerOnLaunchIfNeeded(hideSwitchEnabled: true) {
            restoreCalls += 1
            return true
        })
        XCTAssertEqual(restoreCalls, 0)

        // Switch OFF + non-empty ledger (previous crash/force-quit): must restore.
        XCTAssertTrue(controller.recoverLedgerOnLaunchIfNeeded(hideSwitchEnabled: false) {
            restoreCalls += 1
            return true
        })
        XCTAssertEqual(restoreCalls, 1)

        // Empty ledger: no recovery needed.
        defaults.set([String](), forKey: "FinderX.menuBarExtrasHideLedger")
        XCTAssertFalse(controller.recoverLedgerOnLaunchIfNeeded(hideSwitchEnabled: false) {
            restoreCalls += 1
            return true
        })
        XCTAssertEqual(restoreCalls, 1)
    }

    func testProtectedSystemBundleIDsAreNeverHidable() {
        let samples = [
            "com.apple.controlcenter",
            "com.apple.systemuiserver",
            "com.apple.TextInputMenuAgent",
            "com.apple.Siri",
            "com.apple.Passwords",
            "com.apple.Spotlight"
        ]
        for id in samples {
            XCTAssertTrue(MenuBarExtrasHidePolicy.isProtectedSystemBundleID(id), id)
            XCTAssertFalse(MenuBarExtrasHidePolicy.canHide(bundleID: id, selfBundleID: "com.local.FinderX"), id)
        }
        XCTAssertFalse(MenuBarExtrasHidePolicy.canHide(bundleID: "com.local.FinderX", selfBundleID: "com.local.FinderX"))
        XCTAssertTrue(MenuBarExtrasHidePolicy.canHide(bundleID: "com.bitwarden.desktop", selfBundleID: "com.local.FinderX"))
    }

    func testHideTargetsFiltersAppleAndSelf() {
        let targets = MenuBarExtrasHidePolicy.hideTargets(
            from: [
                "com.apple.controlcenter",
                "com.local.FinderX",
                "com.bitwarden.desktop",
                "com.google.drivefs"
            ],
            selfBundleID: "com.local.FinderX"
        )
        XCTAssertEqual(targets, ["com.bitwarden.desktop", "com.google.drivefs"])
    }

    func testLedgerRestoreNeverReenablesUserHiddenSwitches() {
        let plan = MenuBarExtrasHidePolicy.plannedChanges(
            desiredHidden: [],
            ledger: ["mine"],
            state: [
                "user.hid": false,
                "mine": false,
                "visible": true
            ]
        )
        XCTAssertEqual(plan.changes, ["mine": true])
        XCTAssertFalse(plan.changes.keys.contains("user.hid"))
        XCTAssertEqual(plan.ledgerAfterWrite, ["mine"])
        XCTAssertEqual(plan.ledgerAfterSuccess, [])
    }

    func testLedgerRecordsNewlyHiddenOwnersBeforeWrite() {
        let plan = MenuBarExtrasHidePolicy.plannedChanges(
            desiredHidden: ["a", "b"],
            ledger: ["old"],
            state: [
                "a": true,
                "b": false,
                "old": false,
                "c": true
            ]
        )
        XCTAssertEqual(plan.changes["a"], false)
        XCTAssertNil(plan.changes["b"])
        XCTAssertEqual(plan.changes["old"], true)
        XCTAssertEqual(plan.ledgerAfterWrite, ["a", "old"])
        XCTAssertEqual(plan.ledgerAfterSuccess, ["a"])
    }
}
