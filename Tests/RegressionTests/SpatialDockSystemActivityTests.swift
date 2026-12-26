import AppKit
import XCTest
@testable import FinderX

final class SpatialDockSystemActivityTests: XCTestCase {
    private func sample(cpu: Double = 25, memory: MemoryPressureLevel = .normal,
                        thermal: ProcessInfo.ThermalState = .nominal) -> SystemPressureSample {
        .init(cpuPercent: cpu, memoryPressure: memory, thermalState: thermal)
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
