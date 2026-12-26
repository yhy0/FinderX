import AppKit
import XCTest
@testable import FinderX

final class SpatialDockSystemActivityTests: XCTestCase {
    private func sample(cpu: Double = 25, memory: MemoryPressureLevel = .normal,
                        thermal: ProcessInfo.ThermalState = .nominal) -> SystemPressureSample {
        .init(cpuPercent: cpu, memoryPressure: memory, thermalState: thermal)
    }

    func testPressureTrendKeepsOnlyLastEightRealSamplesAndResetsAfterGap() {
        var trend=SpatialDockPressureTrend()
        for i in 0..<12 { trend.ingest(cpu:Double(i*5),at:Double(i*2)) }
        XCTAssertEqual(trend.samples,[0.2,0.25,0.3,0.35,0.4,0.45,0.5,0.55])
        trend.ingest(cpu:44.4,at:40)
        XCTAssertEqual(trend.samples,[0.44])
        trend.ingest(cpu:.nan,at:42)
        XCTAssertTrue(trend.samples.isEmpty)
        trend.ingest(cpu:33,at:44)
        trend.ingest(cpu:130,at:46)
        XCTAssertEqual(trend.samples,[0.33,1])
        trend.ingest(cpu:8,at:45)
        XCTAssertEqual(trend.samples,[0.08])
        let snapshot=SpatialDockPressurePresentation.snapshot(sample(cpu:8),signal:nil,trend:trend.samples)
        XCTAssertEqual(snapshot.pressureTrend,[0.08])
        let oversized=SpatialDockPressurePresentation.snapshot(sample(cpu:8),signal:nil,
            trend:Array(repeating:0.1,count:20)+[.nan,2])
        XCTAssertEqual(oversized.pressureTrend.count,7)
        XCTAssertEqual(oversized.pressureTrend.last,1)
    }

    func testPinnedPressurePresentsFreshQuantizedCPUWithoutPromotingIdleToAlert() throws {
        let first = SpatialDockPressurePresentation.snapshot(sample(cpu: 23.36),signal:nil)
        let next = SpatialDockPressurePresentation.snapshot(sample(cpu: 63.8,memory:.warning,thermal:.fair),signal:nil)
        XCTAssertFalse(first.active);XCTAssertFalse(next.active)
        XCTAssertFalse(first.urgency);XCTAssertFalse(next.urgency)
        XCTAssertEqual(first.compactTitle,"CPU 23%")
        XCTAssertEqual(next.compactTitle,"CPU 64%")
        XCTAssertEqual(try XCTUnwrap(first.progress),0.23,accuracy:0.001)
        XCTAssertEqual(try XCTUnwrap(next.progress),0.64,accuracy:0.001)
        XCTAssertTrue(next.detail.contains(L("内存偏高","RAM High")))
        XCTAssertTrue(next.detail.contains(L("散热偏高","Warm")))
        XCTAssertEqual(first,SpatialDockPressurePresentation.snapshot(sample(cpu:23.42),signal:nil))
        XCTAssertTrue(SpatialDockActivityPolicy.select([next],preferences:.init()).isEmpty)
        var pinned=SpatialDockActivityPreferences()
        XCTAssertTrue(pinned.pin(.pressure))
        XCTAssertEqual(SpatialDockActivityPolicy.select([next],preferences:pinned),[next])
        let alarm=SpatialDockPressurePresentation.snapshot(sample(cpu:98.9,memory:.critical),signal:.memoryCritical)
        XCTAssertTrue(alarm.active);XCTAssertTrue(alarm.urgency)
        XCTAssertEqual(alarm.compactTitle,SpatialDockPressurePolicy.Signal.memoryCritical.shortLabel)
        XCTAssertEqual(try XCTUnwrap(alarm.progress),0.99,accuracy:0.001)
        XCTAssertEqual(SpatialDockActivityPolicy.select([alarm],preferences:.init()),[alarm])
        let missing=SpatialDockPressurePresentation.snapshot(sample(cpu:.nan),signal:nil)
        XCTAssertNil(missing.progress);XCTAssertEqual(missing.compactTitle,"CPU —")
    }

    func testBriefLoadIsNotPressureAndHysteresisPreventsFlicker() {
        var policy = SpatialDockPressurePolicy()
        for t in stride(from: 0.0, through: 10.0, by: 2) {
            XCTAssertNil(policy.ingest(sample(cpu: 95), at: t))
        }
        XCTAssertEqual(policy.ingest(sample(cpu: 95), at: 12), .cpu)
        XCTAssertEqual(policy.ingest(sample(cpu: 85), at: 14), .cpu, "Hysteresis band")
        for t in stride(from: 16.0, through: 22.0, by: 2) {
            XCTAssertEqual(policy.ingest(sample(cpu: 70), at: t), .cpu)
        }
        XCTAssertNil(policy.ingest(sample(cpu: 70), at: 24))
    }

    func testCriticalPressureConfirmsAndPrioritizesThermal() {
        var policy = SpatialDockPressurePolicy()
        XCTAssertNil(policy.ingest(sample(memory: .critical), at: 0))
        XCTAssertNil(policy.ingest(sample(memory: .critical), at: 2))
        XCTAssertEqual(policy.ingest(sample(memory: .critical), at: 4), .memoryCritical)
        XCTAssertEqual(policy.ingest(sample(memory: .critical, thermal: .critical), at: 6), .memoryCritical)
        XCTAssertEqual(policy.ingest(sample(memory: .critical, thermal: .critical), at: 8), .thermalCritical)
        for t in stride(from: 10.0, through: 16.0, by: 2) {
            XCTAssertEqual(policy.ingest(sample(memory: .critical), at: t), .thermalCritical)
        }
        XCTAssertEqual(policy.ingest(sample(memory: .critical), at: 18), .memoryCritical)
        XCTAssertTrue(SpatialDockPressurePolicy.Signal.memoryCritical.urgent)
        XCTAssertFalse(SpatialDockPressurePolicy.Signal.cpu.urgent)
    }

    func testIndependentMetricsAndPauseNeverAccumulateFalseDwell() {
        var policy = SpatialDockPressurePolicy()
        XCTAssertNil(policy.ingest(sample(cpu: 99), at: 0))
        XCTAssertNil(policy.ingest(sample(memory: .warning), at: 2))
        XCTAssertNil(policy.ingest(sample(cpu: 99), at: 4))
        // A paused screen cannot contribute twenty stale seconds.
        XCTAssertNil(policy.ingest(sample(cpu: 99), at: 24))
        for t in stride(from: 26.0, through: 34.0, by: 2) {
            XCTAssertNil(policy.ingest(sample(cpu: 99), at: t))
        }
        XCTAssertEqual(policy.ingest(sample(cpu: 99), at: 36), .cpu)
        XCTAssertNil(policy.ingest(sample(), at: 80), "Resume does not linger on obsolete alarm")
    }

    func testPinnedCalendarDateNeedsNoEventPermissionAndRollsOverWithLocalClock() throws {
        var utc=Calendar(identifier:.gregorian)
        utc.timeZone=try XCTUnwrap(TimeZone(secondsFromGMT:0))
        let midnight=try XCTUnwrap(utc.date(from:DateComponents(year:2026,month:12,day:26)))
        let before=midnight.addingTimeInterval(-1)
        let chineseBefore=SpatialDockCalendarPresentation.snapshot(now:before,event:nil,calendar:utc,language:.zhHans)
        let chineseToday=SpatialDockCalendarPresentation.snapshot(now:midnight,event:nil,calendar:utc,language:.zhHans)
        XCTAssertEqual(chineseBefore.compactTitle,"12月25日");XCTAssertEqual(chineseBefore.compactDetail,"周五")
        XCTAssertEqual(chineseToday.compactTitle,"12月26日");XCTAssertEqual(chineseToday.compactDetail,"周六")
        XCTAssertFalse(chineseBefore.active);XCTAssertFalse(chineseToday.active)
        XCTAssertFalse(chineseToday.urgency)
        XCTAssertTrue(SpatialDockActivityPolicy.select([chineseToday],preferences:.init()).isEmpty)
        var pinned=SpatialDockActivityPreferences()
        XCTAssertTrue(pinned.pin(.calendar))
        XCTAssertEqual(SpatialDockActivityPolicy.select([chineseToday],preferences:pinned),[chineseToday])
        let english=SpatialDockCalendarPresentation.snapshot(now:midnight,event:nil,calendar:utc,language:.en)
        XCTAssertEqual(english.compactTitle,"Dec 26");XCTAssertEqual(english.compactDetail,"Sat")
        XCTAssertEqual(english.title,"Dec 26 · Sat")
        var west=utc;west.timeZone=try XCTUnwrap(TimeZone(secondsFromGMT:-8*3600))
        let afterZone=SpatialDockCalendarPresentation.snapshot(now:midnight,event:nil,calendar:west,language:.en)
        XCTAssertEqual(afterZone.compactTitle,"Dec 25");XCTAssertEqual(afterZone.compactDetail,"Fri")
        let active=SpatialDockCalendarPresentation.snapshot(now:midnight,event:.upcoming(minutes:15),calendar:utc,language:.en)
        XCTAssertEqual(active.compactTitle,"Dec 26");XCTAssertEqual(active.compactDetail,"Sat · 15m")
        XCTAssertEqual(active.detail,"In 15 min");XCTAssertTrue(active.active);XCTAssertFalse(active.urgency)
        let urgent=SpatialDockCalendarPresentation.snapshot(now:midnight,event:.upcoming(minutes:1),calendar:utc,language:.zhHans)
        XCTAssertEqual(urgent.compactTitle,"12月26日");XCTAssertEqual(urgent.compactDetail,"周六·即将")
        XCTAssertEqual(urgent.detail,"即将开始");XCTAssertTrue(urgent.urgency)
        let underway=SpatialDockCalendarPresentation.snapshot(now:midnight,event:.underway,calendar:utc,language:.en)
        XCTAssertEqual(underway.compactDetail,"Sat · Now");XCTAssertEqual(underway.detail,"In progress")
    }

    func testCalendarSkipsEmptyTicksAndRevalidatesVisibleTiming() {
        typealias Policy = SpatialDockCalendarPolicy
        XCTAssertEqual(Policy.refresh(at: 10, last: nil, dirty: false, hasTimings: false), .query)
        XCTAssertEqual(Policy.refresh(at: 12, last: 10, dirty: false, hasTimings: false), .wait)
        XCTAssertEqual(Policy.refresh(at: 12, last: 10, dirty: false, hasTimings: true), .validate)
        XCTAssertEqual(Policy.refresh(at: 11, last: 10, dirty: true, hasTimings: true), .validate)
        XCTAssertEqual(Policy.refresh(at: 11, last: 10, dirty: true, hasTimings: false), .wait)
        XCTAssertEqual(Policy.refresh(at: 12, last: 10, dirty: true, hasTimings: false), .query)
        XCTAssertEqual(Policy.refresh(at: 70, last: 10, dirty: false, hasTimings: false), .query)
    }

    func testCalendarOnlyUsesTimingAndHorizon() {
        let now = Date(timeIntervalSince1970: 10000)
        func timing(_ start: TimeInterval, _ end: TimeInterval) -> SpatialDockCalendarTiming {
            .init(start: now.addingTimeInterval(start), end: now.addingTimeInterval(end))
        }
        XCTAssertNil(SpatialDockCalendarPolicy.select([timing(901, 1000), timing(-100, -1)], now: now))
        XCTAssertEqual(SpatialDockCalendarPolicy.select([timing(800, 1200), timing(125, 180), timing(-10, 100)], now: now), .upcoming(minutes: 3))
        XCTAssertEqual(SpatialDockCalendarPolicy.select([timing(-120, 90)], now: now), .underway)
        XCTAssertEqual(SpatialDockCalendarPolicy.select([timing(20, 100)], now: now), .upcoming(minutes: 1))
        XCTAssertTrue(SpatialDockCalendarPolicy.Presentation.upcoming(minutes: 1).urgent)
        XCTAssertFalse(SpatialDockCalendarPolicy.Presentation.underway.urgent)
        XCTAssertNil(SpatialDockCalendarPolicy.select([timing(10, 5)], now: now), "Corrupt ranges excluded")
    }

    /// No EventKit query or permission prompt is part of this live sampler fixture.
    @MainActor
    func testLivePressureOnlySamplingDoesNotPublishDashboard() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_PRESSURE_LIVE"] == "1",
              AppStorage.fanControlModeRaw == FanControlMode.auto.rawValue else {
            throw XCTSkip("Opt-in native pressure sampler with saved fan mode Auto")
        }
        let service = SystemMonitorService.shared
        guard service.latest == nil else { throw XCTSkip("Requires no active dashboard subscriber") }
        let done = expectation(description: "one lightweight sample")
        done.assertForOverFulfill = false
        var results: [SystemPressureSample] = []
        let begin = ProcessInfo.processInfo.systemUptime
        let token = service.subscribePressure { sample in
            results.append(sample)
            if results.count >= 2 { done.fulfill() }
        }
        defer { service.unsubscribePressure(token) }
        wait(for: [done], timeout: 5)
        XCTAssertGreaterThanOrEqual(results.count, 2)
        XCTAssertNil(service.latest, "Pressure subscriber must not create a full dashboard snapshot")
        XCTAssertTrue(results.allSatisfy { (0...100).contains($0.cpuPercent) })
        print("SPATIAL_PRESSURE_LIVE samples=\(results.count) seconds=\(ProcessInfo.processInfo.systemUptime-begin) dashboard=\(service.latest != nil)")
    }
}
