import AppKit
import XCTest
@testable import FinderX

@MainActor
final class HoverStatusPeekTests: XCTestCase {
    private func battery(hasBattery: Bool = true, capacity: Int = 64, onBattery: Bool = true,
                         charging: Bool = false, charged: Bool = false, watts: Int = 0,
                         minutes: Int = -1) -> BatteryGuardStatus {
        BatteryGuardStatus(
            hasBattery: hasBattery, capacity: capacity, isOnBattery: onBattery, isCharging: charging,
            isCharged: charged, adapterWatts: watts, timeRemainingMinutes: minutes,
            isSleepAssertionActive: false, isLowBatteryProtectionActive: false, isSMCChargeInhibited: false,
            smcHelperSupportsChargeControl: false, nativeChargeLimitPercent: nil, chargeLimitSummary: ""
        )
    }

    func testBatteryOnBatteryShowsRemainingTimeAndTopCPUApp() {
        let content = HoverStatusPeekFormatter.battery(
            battery(minutes: 192),
            topApp: .init(name: "Safari", cpuPercent: 23.4)
        )
        XCTAssertEqual(content.kind, .battery)
        XCTAssertTrue(content.primary.contains("3h 12m"), content.primary)
        XCTAssertEqual(content.trailing?.contains("Safari"), true, content.trailing ?? "nil")
        XCTAssertEqual(content.trailing?.contains("23%"), true, content.trailing ?? "nil")
    }

    func testBatteryOnBatteryWithUnknownTimeFallsBackToCapacityWithoutInventingTime() {
        let content = HoverStatusPeekFormatter.battery(battery(capacity: 57, minutes: -1), topApp: nil)
        XCTAssertTrue(content.primary.contains("57%"), content.primary)
        XCTAssertFalse(content.primary.contains("h "), content.primary)
        XCTAssertNil(content.trailing)
    }

    func testBatteryChargingAndACPowerOmitRemainingCountdown() {
        let charging = HoverStatusPeekFormatter.battery(battery(capacity: 40, onBattery: false, charging: true, minutes: 50), topApp: nil)
        XCTAssertTrue(charging.primary.contains("50m"), charging.primary)
        XCTAssertFalse(charging.primary.contains(L("剩余", "left")), charging.primary)

        let ac = HoverStatusPeekFormatter.battery(battery(capacity: 80, onBattery: false, watts: 67, minutes: 120), topApp: nil)
        XCTAssertTrue(ac.primary.contains("67W"), ac.primary)
        XCTAssertFalse(ac.primary.contains("2h"), "AC power must not show a stale remaining-time estimate: \(ac.primary)")

        let full = HoverStatusPeekFormatter.battery(battery(capacity: 100, onBattery: false, charged: true), topApp: nil)
        XCTAssertTrue(full.primary.contains(L("已充满", "Full")), full.primary)
    }

    func testDesktopWithoutBatteryShowsACPower() {
        let content = HoverStatusPeekFormatter.battery(battery(hasBattery: false, onBattery: false), topApp: nil)
        XCTAssertEqual(content.primary, L("交流供电", "AC Power"))
        XCTAssertEqual(content.symbol, "powerplug.fill")
    }

    func testTopAppOmittedWhenMissingOrIdle() {
        XCTAssertNil(HoverStatusPeekFormatter.battery(battery(minutes: 30), topApp: .init(name: "  ", cpuPercent: 40)).trailing)
        XCTAssertNil(HoverStatusPeekFormatter.battery(battery(minutes: 30), topApp: .init(name: "Finder", cpuPercent: 0.2)).trailing)
        XCTAssertNil(HoverStatusPeekFormatter.battery(battery(minutes: 30), topApp: .init(name: "Finder", cpuPercent: .nan)).trailing)
    }

    func testCalendarUpcomingMeetingShowsTitleStartAndCountdown() {
        var comps = DateComponents()
        comps.year = 2026; comps.month = 12; comps.day = 31; comps.hour = 10; comps.minute = 0
        let calendar = Calendar(identifier: .gregorian)
        let now = calendar.date(from: comps)!
        let meeting = SpatialDockUpcomingMeeting(key: "k", title: "设计评审", start: now.addingTimeInterval(25 * 60), meetingURL: nil)
        let content = HoverStatusPeekFormatter.calendar(authorized: true, meeting: meeting, now: now, systemCalendar: calendar)
        XCTAssertEqual(content?.kind, .calendar)
        XCTAssertTrue(content?.primary.contains("设计评审") == true, content?.primary ?? "nil")
        XCTAssertTrue(content?.primary.contains("10:25") == true, content?.primary ?? "nil")
        XCTAssertTrue(content?.trailing?.contains("25") == true, content?.trailing ?? "nil")
    }

    func testCalendarHidesWhenUnauthorizedOrNoMeeting() {
        let now = Date()
        let meeting = SpatialDockUpcomingMeeting(key: "k", title: "Private", start: now.addingTimeInterval(600), meetingURL: nil)
        XCTAssertNil(HoverStatusPeekFormatter.calendar(authorized: false, meeting: meeting, now: now))
        XCTAssertNil(HoverStatusPeekFormatter.calendar(authorized: true, meeting: nil, now: now))
    }

    func testCalendarStartedMeetingReadsInProgress() {
        let now = Date()
        let meeting = SpatialDockUpcomingMeeting(key: "k", title: "Standup", start: now.addingTimeInterval(-120), meetingURL: nil)
        let content = HoverStatusPeekFormatter.calendar(authorized: true, meeting: meeting, now: now)
        XCTAssertEqual(content?.trailing, L("进行中", "Now"))
    }

    func testAudioShowsOutputDeviceVolumeAndMuteHint() {
        let content = HoverStatusPeekFormatter.audio(deviceName: "AirPods Pro", symbol: "airpodspro", volume: 0.42,
                                                     isMuted: false, supportsVolumeControl: true)
        XCTAssertEqual(content?.kind, .audio)
        XCTAssertTrue(content?.primary.contains("AirPods Pro") == true)
        XCTAssertTrue(content?.trailing?.contains("42%") == true, content?.trailing ?? "nil")

        let muted = HoverStatusPeekFormatter.audio(deviceName: "MacBook Pro Speakers", symbol: "speaker.wave.2.fill",
                                                   volume: 0.5, isMuted: true, supportsVolumeControl: true)
        XCTAssertTrue(muted?.trailing?.contains(L("已静音", "Muted")) == true, muted?.trailing ?? "nil")
    }

    func testAudioWithoutVolumeControlStillNamesDeviceAndEmptyDeviceIsHidden() {
        let fixed = HoverStatusPeekFormatter.audio(deviceName: "HDMI", symbol: "", volume: nil,
                                                   isMuted: false, supportsVolumeControl: false)
        XCTAssertTrue(fixed?.primary.contains("HDMI") == true)
        XCTAssertFalse(fixed?.trailing?.contains("%") == true)
        XCTAssertEqual(fixed?.symbol, "speaker.wave.2.fill")
        XCTAssertNil(HoverStatusPeekFormatter.audio(deviceName: "  ", symbol: "speaker", volume: 0.3,
                                                    isMuted: false, supportsVolumeControl: true))
    }

    func testStripStaysSingleLineAndUnclippedInBothAppearances() throws {
        let samples: [HoverStatusPeekContent] = [
            HoverStatusPeekFormatter.battery(battery(minutes: 192), topApp: .init(name: "Google Chrome Helper", cpuPercent: 38)),
            HoverStatusPeekFormatter.battery(battery(hasBattery: false, onBattery: false), topApp: nil),
            try XCTUnwrap(HoverStatusPeekFormatter.calendar(
                authorized: true,
                meeting: .init(key: "k", title: "很长的会议标题用于检查单行截断是否越界并且不遮挡倒计时", start: Date().addingTimeInterval(900), meetingURL: nil),
                now: Date())),
            try XCTUnwrap(HoverStatusPeekFormatter.audio(deviceName: "AirPods Max", symbol: "airpodsmax", volume: 0.7,
                                                         isMuted: false, supportsVolumeControl: true))
        ]
        // 控制中心内容宽度：364pt 面板减去两侧 14pt 内边距。
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            for width in [CGFloat(336), 300] {
                for sample in samples {
                    let strip = HoverStatusPeekStripView(frame: CGRect(x: 0, y: 0, width: width, height: HoverStatusPeekStripView.height))
                    strip.appearance = NSAppearance(named: appearance)
                    strip.apply(sample)
                    strip.layoutSubtreeIfNeeded()
                    XCTAssertTrue(strip.layoutFitsForTesting, "\(appearance.rawValue) width \(width): \(sample.accessibilityText)")
                    XCTAssertEqual(strip.content, sample)
                    let rep = try XCTUnwrap(strip.bitmapImageRepForCachingDisplay(in: strip.bounds))
                    strip.cacheDisplay(in: strip.bounds, to: rep)
                    XCTAssertGreaterThan(rep.pixelsWide, 0)
                }
            }
        }
    }

    func testHoverSensorDoesNotInterceptClicks() {
        let sensor = HoverStatusPeekSensorView(frame: CGRect(x: 0, y: 0, width: 100, height: 30))
        XCTAssertNil(sensor.hitTest(CGPoint(x: 10, y: 10)))
    }
}
