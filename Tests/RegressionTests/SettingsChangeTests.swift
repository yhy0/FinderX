import Foundation
import XCTest
@testable import FinderX

final class SettingsChangeTests: XCTestCase {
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

    func testThresholdTransactionAndFontResetPublishOnce() throws {
        let name = "FinderX.SettingsFixture.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let center = NotificationCenter()
        let settings = AppSettings(defaults: defaults, notificationCenter: center)
        final class Events: @unchecked Sendable { var values: [Notification] = []; var valid = true }
        let events = Events()
        let token = center.addObserver(forName: .appSettingsDidChange, object: nil, queue: nil) { note in
            events.values.append(note)
            if note.affectsSettingsDomain(.presence) {
                events.valid = events.valid && settings.presenceNearThresholdDBm - settings.presenceAwayThresholdDBm >= 6
            }
        }
        defer { center.removeObserver(token) }
        settings.setPresenceThresholds(near: -80, away: -50)
        XCTAssertEqual(events.values.count, 1)
        XCTAssertEqual(events.values[0].changedSettingsKeys, [.presenceNearThresholdDBm, .presenceAwayThresholdDBm])
        XCTAssertEqual(settings.presenceNearThresholdDBm, -80)
        XCTAssertEqual(settings.presenceAwayThresholdDBm, -86)
        XCTAssertTrue(events.valid)
        settings.setPresenceThresholds(near: -80, away: -86)
        XCTAssertEqual(events.values.count, 1)
        settings.fontFamilyName = "Menlo"
        settings.fontSize = 18
        settings.fontWeight = .bold
        let count = events.values.count
        settings.resetFontToDefault()
        XCTAssertEqual(events.values.count, count + 1)
        XCTAssertEqual(events.values.last?.changedSettingsKeys, [.fontFamilyName, .fontSize, .fontWeight])
    }
}
