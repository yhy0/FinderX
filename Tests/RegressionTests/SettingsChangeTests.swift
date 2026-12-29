import Foundation
import XCTest
@testable import FinderX

final class SettingsChangeTests: XCTestCase {
    func testChromeProfileLabelsAreExplicitOptInAndDockScoped() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = NotificationCenter()
        let settings = AppSettings(defaults: defaults, notificationCenter: center)
        XCTAssertFalse(settings.dockHoverChromeProfileLabelsEnabled)
        final class Events: @unchecked Sendable { var values: [Notification] = [] }
        let events = Events()
        let token = center.addObserver(forName:.appSettingsDidChange,object:nil,queue:nil) { events.values.append($0) }
        defer { center.removeObserver(token) }
        settings.dockHoverChromeProfileLabelsEnabled = true
        XCTAssertTrue(settings.dockHoverChromeProfileLabelsEnabled)
        XCTAssertEqual(events.values.last?.changedSettingsKeys,[.dockHoverChromeProfileLabelsEnabled])
        XCTAssertTrue(events.values.last?.affectsSettingsDomain(.dock) == true)
        settings.dockHoverChromeProfileLabelsEnabled = false
        XCTAssertFalse(settings.dockHoverChromeProfileLabelsEnabled)
    }

    func testExactKeysNoOpAndDomainIsolation() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = NotificationCenter()
        let settings = AppSettings(defaults: defaults, notificationCenter: center)
        final class Events: @unchecked Sendable { var values: [Notification] = [] }
        let events = Events()
        let token = center.addObserver(forName: .appSettingsDidChange, object: nil, queue: nil) { events.values.append($0) }
        defer { center.removeObserver(token) }
        settings.glassTranslucency = settings.glassTranslucency
        XCTAssertTrue(events.values.isEmpty)
        settings.glassTranslucency = 0.73
        XCTAssertEqual(events.values.count, 1)
        let note = try XCTUnwrap(events.values.last)
        XCTAssertEqual(note.changedSettingsKeys, [.glassTranslucency])
        XCTAssertTrue(note.affectsSettingsDomain(.appearance))
        XCTAssertFalse(note.affectsSettings(.appearance))
        XCTAssertFalse(note.affectsSettingsDomain(.fileBrowser, .inputStats, .clipboard, .presence))
        XCTAssertEqual(defaults.double(forKey: "FinderX.glassTranslucency"), 0.73)
        settings.glassTranslucency = 0.73
        XCTAssertEqual(events.values.count, 1)
        settings.fontSize = 18
        XCTAssertTrue(try XCTUnwrap(events.values.last).affectsSettingsDomain(.typography))
        XCTAssertFalse(try XCTUnwrap(events.values.last).affectsSettingsDomain(.appearance))
        let legacy = Notification(name: .appSettingsDidChange)
        XCTAssertTrue(legacy.affectsSettings(.appearance))
        XCTAssertTrue(legacy.affectsSettingsDomain(.shelf))
    }

    func testUnifiedPresenceProtectionAndFontResetPublishOnce() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = NotificationCenter()
        let settings = AppSettings(defaults: defaults, notificationCenter: center)
        final class Events: @unchecked Sendable { var values: [Notification] = [] }
        let events = Events()
        let token = center.addObserver(forName: .appSettingsDidChange, object: nil, queue: nil) { events.values.append($0) }
        defer { center.removeObserver(token) }
        XCTAssertEqual(settings.presenceDepartureProtectionSeconds, 10)
        settings.presenceDepartureProtectionSeconds = 5
        XCTAssertEqual(events.values.count, 1)
        XCTAssertEqual(events.values[0].changedSettingsKeys, [.presenceDepartureProtectionSeconds])
        XCTAssertTrue(events.values[0].affectsSettingsDomain(.presence))
        XCTAssertEqual(settings.presenceDepartureProtectionSeconds, 5)
        settings.presenceDepartureProtectionSeconds = 5
        XCTAssertEqual(events.values.count, 1)
        settings.fontFamilyName = "Menlo"
        settings.fontSize = 18
        settings.fontWeight = .bold
        let count = events.values.count
        settings.resetFontToDefault()
        XCTAssertEqual(events.values.count, count + 1)
        XCTAssertEqual(events.values.last?.changedSettingsKeys, [.fontFamilyName, .fontSize, .fontWeight])
    }
    func testOldThirtySixtySecondPresetIsClampedWithoutIntroducingHiddenChoices() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(60, forKey: "FinderX.presenceDepartureProtectionSeconds")
        defaults.set(true, forKey: "FinderX.presenceProtectionMigrated")
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertEqual(AppSettings.availablePresenceDepartureProtectionSeconds, [5, 10, 15])
        XCTAssertEqual(settings.presenceDepartureProtectionSeconds, 15)
        settings.presenceDepartureProtectionSeconds = 10
        XCTAssertEqual(settings.presenceDepartureProtectionSeconds, 10)
    }

    func testLegacyPresenceTimingMigratesWithoutKeepingTechnicalKnobs() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set(-35, forKey: "FinderX.presenceNearThresholdDBm")
        defaults.set(-95, forKey: "FinderX.presenceAwayThresholdDBm")
        defaults.set(10, forKey: "FinderX.presenceAwayConfirmSeconds")
        defaults.set(45, forKey: "FinderX.presenceSignalLossTimeoutSeconds")
        let settings = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertEqual(settings.presenceDepartureProtectionSeconds, 15)
        XCTAssertEqual(PresenceConfig().nearThresholdDBm, -64)
        XCTAssertEqual(PresenceConfig().awayThresholdDBm, -75)
        settings.presenceDepartureProtectionSeconds = 5
        let reopened = AppSettings(defaults: defaults, notificationCenter: NotificationCenter())
        XCTAssertEqual(reopened.presenceDepartureProtectionSeconds, 5)
    }
}
