import XCTest
import Darwin
@testable import FinderX

final class RuntimeStabilityTests: XCTestCase {
    func testWatchdogSuppressionHandlesModalTrackingAndSleepWakeGrace() {
        var state = MainThreadWatchdogSuppressionState()
        XCTAssertFalse(state.shouldSuppress(at: 100.0))

        // Modal dialog active (NSAlert / NSOpenPanel runModal)
        state.enterModalMode()
        XCTAssertTrue(state.shouldSuppress(at: 100.0))
        state.enterModalMode()
        state.exitModalMode()
        XCTAssertTrue(state.shouldSuppress(at: 100.0), "Nested modal depth should remain suppressed")
        state.exitModalMode()
        XCTAssertFalse(state.shouldSuppress(at: 100.0))

        // Event tracking (menu open / live drag)
        state.enterTrackingMode()
        XCTAssertTrue(state.shouldSuppress(at: 100.0))
        state.exitTrackingMode()
        XCTAssertFalse(state.shouldSuppress(at: 100.0))

        // Sleep and wake grace window
        state.markSleepOrSessionResigned()
        XCTAssertTrue(state.shouldSuppress(at: 150.0))
        state.markWakeOrSessionActive(at: 200.0, graceSeconds: 6.0)
        XCTAssertTrue(state.shouldSuppress(at: 205.9))
        XCTAssertFalse(state.shouldSuppress(at: 206.0))
    }

    func testWatchdogProbeDetectsTrackingThatBeginsAndEndsBeforeDelivery() {
        var state = MainThreadWatchdogSuppressionState()
        let revision = state.intervalRevision
        XCTAssertTrue(state.shouldReportProbe(startRevision:revision,at:100))
        state.enterTrackingMode()
        state.exitTrackingMode()
        XCTAssertFalse(state.shouldSuppress(at: 105))
        XCTAssertFalse(state.shouldReportProbe(startRevision:revision,at:105))
        XCTAssertTrue(state.shouldReportProbe(startRevision:state.intervalRevision,at:105))
        // Likewise for short modal scopes or sleep/wake between probes.
        let trackingRevision = state.intervalRevision
        state.enterModalMode()
        state.exitModalMode()
        XCTAssertNotEqual(state.intervalRevision, trackingRevision)
        let modalRevision = state.intervalRevision
        state.markSleepOrSessionResigned()
        state.markWakeOrSessionActive(at: 110, graceSeconds: 0)
        XCTAssertNotEqual(state.intervalRevision, modalRevision)
        XCTAssertFalse(state.shouldSuppress(at: 111))
    }

    func testHotThreadTraceStartsOnlyOnHighCPUAndRateLimitsEpisodes() {
        var gate = DebugHotThreadTraceGate()
        XCTAssertEqual(gate.observe(cpuPercent: 17, at: 100), .none)
        XCTAssertEqual(gate.observe(cpuPercent: 110, at: 103), .begin)
        XCTAssertEqual(gate.observe(cpuPercent: 125, at: 106), .finish)
        XCTAssertEqual(gate.observe(cpuPercent: 180, at: 109), .none)
        XCTAssertEqual(gate.observe(cpuPercent: 100, at: 166), .begin)
        XCTAssertEqual(gate.observe(cpuPercent: nil, at: 169), .none, "Discard discontinuous/sleeping interval")
        XCTAssertEqual(gate.observe(cpuPercent: 110, at: 172), .none)
    }

    func testHotThreadCPUAttributionUsesDeltaAndStableID() {
        let before = [
            DebugHotThreadCounter(id: 1, name: "main", cpuNanoseconds: 2_000_000_000),
            DebugHotThreadCounter(id: 2, name: "worker", cpuNanoseconds: 10_000),
            DebugHotThreadCounter(id: 3, name: "reset", cpuNanoseconds: 100),
            DebugHotThreadCounter(id: 5, name: "idle", cpuNanoseconds: 25_000)
        ]
        let after = [
            DebugHotThreadCounter(id: 1, name: "main", cpuNanoseconds: 2_200_000_000),
            DebugHotThreadCounter(id: 2, name: "worker", cpuNanoseconds: 1_500_010_000),
            DebugHotThreadCounter(id: 3, name: "reset", cpuNanoseconds: 50),
            DebugHotThreadCounter(id: 4, name: "new", cpuNanoseconds: 3_000_000_000),
            DebugHotThreadCounter(id: 5, name: "idle", cpuNanoseconds: 25_001)
        ]
        let hottest = DebugHotThreadCounter.hottest(before: before, after: after, seconds: 2)
        XCTAssertEqual(hottest.map(\.id), [2, 1])
        XCTAssertEqual(hottest.map(\.oneCorePercent), [75, 10])
        XCTAssertEqual(DebugHotThreadCounter.hottest(before: before, after: after, seconds: 2, limit: 1).map(\.id), [2])
        XCTAssertTrue(DebugHotThreadCounter.hottest(before: before, after: after, seconds: 0).isEmpty)
        // Actual own-process query: no suspension, external process, or OS
        // hook; use the genuine current thread identifier rather than a PID.
        var own: UInt64 = 0
        pthread_threadid_np(nil, &own)
        XCTAssertTrue(DebugHotThreadCounter.readOwnThreads().contains { $0.id == own })
    }

    func testHeavyScanCoordinatorSerializesConcurrentScansAndTracksActiveNames() {
        let coordinator = HeavyScanCoordinator(maxConcurrentScans: 1)
        let enteredFirst = expectation(description: "First scan entered")
        let allowFirstFinish = DispatchSemaphore(value: 0)
        let secondFinished = expectation(description: "Second scan finished")

        let lock = NSLock()
        var activeCount = 0
        var maxConcurrent = 0
        var observedActiveName: [String] = []

        DispatchQueue.global(qos: .utility).async {
            let control = FileOperationCancellation()
            coordinator.run(name: "ScanA", control: control) {
                lock.lock()
                activeCount += 1
                maxConcurrent = max(maxConcurrent, activeCount)
                observedActiveName = coordinator.activeScanDescriptions
                lock.unlock()
                enteredFirst.fulfill()
                allowFirstFinish.wait()
                lock.lock()
                activeCount -= 1
                lock.unlock()
            }
        }

        wait(for: [enteredFirst], timeout: 2.0)
        XCTAssertEqual(observedActiveName, ["ScanA"])

        DispatchQueue.global(qos: .utility).async {
            let control = FileOperationCancellation()
            coordinator.run(name: "ScanB", control: control) {
                lock.lock()
                activeCount += 1
                maxConcurrent = max(maxConcurrent, activeCount)
                lock.unlock()
                Thread.sleep(forTimeInterval: 0.05)
                lock.lock()
                activeCount -= 1
                lock.unlock()
            }
            secondFinished.fulfill()
        }

        Thread.sleep(forTimeInterval: 0.08)
        allowFirstFinish.signal()
        wait(for: [secondFinished], timeout: 2.0)

        XCTAssertEqual(maxConcurrent, 1)
        XCTAssertTrue(coordinator.activeScanDescriptions.isEmpty)
    }

    func testHeavyScanCoordinatorCancelsQueuedScanWithoutRunning() {
        let coordinator = HeavyScanCoordinator(maxConcurrentScans: 1)
        let enteredFirst = expectation(description: "First scan entered")
        let releaseFirst = DispatchSemaphore(value: 0)
        let queuedExited = expectation(description: "Queued scan exited on cancel")

        DispatchQueue.global(qos: .utility).async {
            coordinator.run(name: "BlockerScan", control: FileOperationCancellation()) {
                enteredFirst.fulfill()
                releaseFirst.wait()
            }
        }

        wait(for: [enteredFirst], timeout: 2.0)

        let queuedControl = FileOperationCancellation()
        var queuedRan = false
        DispatchQueue.global(qos: .utility).async {
            let result: Int? = coordinator.run(name: "QueuedScan", control: queuedControl) {
                queuedRan = true
                return 42
            }
            XCTAssertNil(result)
            queuedExited.fulfill()
        }

        Thread.sleep(forTimeInterval: 0.05)
        queuedControl.cancel()
        wait(for: [queuedExited], timeout: 2.0)
        releaseFirst.signal()

        XCTAssertFalse(queuedRan)
    }

    func testRecommendedWorkerCountIsBounded() {
        XCTAssertEqual(HeavyScanCoordinator.recommendedWorkerCount(itemCount: 0), 0)
        XCTAssertEqual(HeavyScanCoordinator.recommendedWorkerCount(itemCount: 1), 1)
        let cap = HeavyScanCoordinator.recommendedWorkerCount(itemCount: 100, maxWorkers: 4)
        XCTAssertGreaterThanOrEqual(cap, 2)
        XCTAssertLessThanOrEqual(cap, 4)
    }
}
