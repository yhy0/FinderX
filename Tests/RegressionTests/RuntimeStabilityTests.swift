import XCTest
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
