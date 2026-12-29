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

    func testRuntimeBreadcrumbsAreBoundedPrivateAndTimeScoped() {
        var history = DebugRuntimeBreadcrumbHistory(capacity: 4)
        let allowed = "com.local.FinderX.spatialDock.unified"
        history.record(threadID: 3, uptime: 0, category: "Render", queue: allowed)
        history.record(threadID: 3, uptime: 1, category: "SpatialDock", queue: allowed)
        history.record(threadID: 3, uptime: 2, category: "Clipboard", queue: "private-document-name")
        history.record(threadID: 9, uptime: 2, category: "SpaceScan", queue: allowed)
        history.record(threadID: 3, uptime: 3, category: "SpatialDock", queue: allowed)
        history.record(threadID: 3, uptime: 4, category: "private-category-name", queue: allowed)
        history.record(threadID: 3, uptime: 4, category: "SelfPerf", queue: allowed)
        XCTAssertEqual(history.entries.count, 4)
        XCTAssertEqual(history.labels(threadID: 3, from: 0, through: 3),
                       ["SpatialDock@\(allowed)", "Clipboard"])
        XCTAssertEqual(history.labels(threadID: 3, from: 1.5, through: 2.5), ["Clipboard"])
        XCTAssertEqual(history.labels(threadID: 9, from: 0, through: 3), ["SpaceScan@\(allowed)"])
        XCTAssertTrue(history.labels(threadID: 3, from: 5, through: 7).isEmpty)
        XCTAssertTrue(history.labels(threadID: 3, from: 7, through: 5).isEmpty)
        XCTAssertFalse(history.entries.contains { $0.label.contains("private") })
    }

    func testRuntimeBreadcrumbUsesActualCurrentWorkerQueueAndThread() {
        let queueName = "com.local.FinderX.spatialDock.unified"
        let queue = DispatchQueue(label: queueName)
        let trail = DebugRuntimeBreadcrumbs()
        let caller = DispatchSemaphore(value: 0)
        let finished = expectation(description: "Caller-local dispatch queue")
        queue.async {
            defer { caller.signal(); finished.fulfill() }
            var own: UInt64 = 0
            XCTAssertEqual(pthread_threadid_np(nil, &own), 0)
            let begin = ProcessInfo.processInfo.systemUptime
            trail.recordCurrent(category: "SpatialDock")
            let end = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(DebugRuntimeBreadcrumbPolicy.currentQueueLabel(), queueName)
            XCTAssertEqual(trail.labels(threadID: own, from: begin, through: end), ["SpatialDock@\(queueName)"])
            XCTAssertNotNil(DebugHotThreadCounter.readOwnThread(id: own))
            trail.reset()
            XCTAssertTrue(trail.labels(threadID: own, from: begin, through: end).isEmpty)
        }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(caller.wait(timeout: .now()), .success)
        XCTAssertNil(DebugHotThreadCounter.readOwnThread(id: 0))
    }

    func testRuntimeWorkScopeCoversHotWindowAcrossEntryAndExitAndResetsSafely() {
        let queueName = "com.quadfinder.foldersize"
        let queue = OperationQueue()
        queue.name = queueName
        queue.qualityOfService = .utility
        queue.maxConcurrentOperationCount = 1
        let trail = DebugRuntimeBreadcrumbs()
        let finished = expectation(description: "Actual operation queue worker")
        queue.addOperation {
            defer { finished.fulfill() }
            var own: UInt64 = 0
            XCTAssertEqual(pthread_threadid_np(nil, &own), 0)
            let work = trail.beginCurrent(category: "FolderSize")
            XCTAssertNotNil(work)
            let within = ProcessInfo.processInfo.systemUptime
            let expected = "work:FolderSize@\(queueName)"
            XCTAssertEqual(trail.labels(threadID: own, from: within, through: within), [expected])
            if let work { trail.end(work) }
            XCTAssertEqual(trail.labels(threadID: own, from: within, through: within), [expected],
                           "A job started before the CPU baseline and completed during/after it is still identified")
            XCTAssertTrue(trail.labels(threadID: own, from: within + 1, through: within + 2).isEmpty)
            let old = trail.beginCurrent(category: "FolderSize")
            trail.reset()
            let next = trail.beginCurrent(category: "FolderSize")
            XCTAssertNotEqual(old, next)
            if let old { trail.end(old) }
            let later = ProcessInfo.processInfo.systemUptime
            XCTAssertEqual(trail.labels(threadID: own, from: later, through: later), [expected])
            if let next { trail.end(next) }
            trail.reset()
            XCTAssertTrue(trail.labels(threadID: own, from: within, through: later).isEmpty)
        }
        wait(for: [finished], timeout: 2)
        XCTAssertEqual(DebugRuntimeBreadcrumbPolicy.label(category: "ShelfThumbnail", queue: "FinderX.ShelfThumbnailDecode (QOS: USER_INITIATED)"),
                       "ShelfThumbnail@FinderX.ShelfThumbnailDecode")
        XCTAssertEqual(DebugRuntimeBreadcrumbPolicy.label(category: "FolderSize", queue: "com.quadfinder.foldersize/private (QOS: UTILITY)"), "FolderSize")
    }

    func testRuntimeWorkScopeHasBoundedOpenRegistry() {
        let trail = DebugRuntimeBreadcrumbs()
        let tokens = (0..<128).compactMap { _ in trail.beginCurrent(category: "FolderSize") }
        XCTAssertEqual(tokens.count, 128)
        XCTAssertNil(trail.beginCurrent(category: "FolderSize"))
        if let first = tokens.first { trail.end(first) }
        XCTAssertNotNil(trail.beginCurrent(category: "FolderSize"))
        trail.reset()
    }

    func testWatchdogMeasuresActualDeliveryNotLateObserverWake() {
        let stamp = DebugMainThreadProbeStamp()
        let pending = stamp.timing(enqueuedAt: 10, observerAt: 11)
        XCTAssertEqual(pending?.stallMs, 1000)
        XCTAssertEqual(pending?.recovered, false)
        stamp.deliver(at: 10.25)
        stamp.deliver(at: 11) // only the first callback timestamp is evidence
        let recovered = stamp.timing(enqueuedAt: 10, observerAt: 12)
        XCTAssertEqual(recovered?.stallMs, 250)
        XCTAssertEqual(recovered?.observerDelayMs, 1750)
        XCTAssertEqual(recovered?.recovered, true)
        XCTAssertEqual(stamp.deliveryUptime, 10.25)
        // A callback arriving after the watchdog's deadline was still blocked
        // when observed, even if a second read finds it has now completed.
        let raced = stamp.timing(enqueuedAt: 10, observerAt: 10.125)
        XCTAssertEqual(raced?.stallMs, 125)
        XCTAssertEqual(raced?.recovered, false)
        XCTAssertNil(stamp.timing(enqueuedAt: 12, observerAt: 11))
        XCTAssertNil(stamp.timing(enqueuedAt: -.greatestFiniteMagnitude, observerAt: .greatestFiniteMagnitude))
    }

    func testWatchdogMainCPUObservationRejectsPostDeliveryAndMismatchedSamples() {
        func sample(at time: TimeInterval, id: UInt64 = 1, cpu: UInt64) -> DebugHotThreadCounter.TimedSample {
            .init(uptime: time, counter: .init(id: id, name: "main", cpuNanoseconds: cpu))
        }
        let before = sample(at: 10, cpu: 1_000_000_000)
        let after = sample(at: 10.5, cpu: 1_250_000_000)
        let running = DebugHotThreadCounter.stallCPU(before: before, after: after, actualDeliveryAt: 10.5)
        XCTAssertEqual(running?.observedMs, 500)
        XCTAssertEqual(running?.percent, 50)
        XCTAssertEqual(DebugHotThreadCounter.stallCPU(before: before, after: after, actualDeliveryAt: 11)?.percent, 50,
                       "A CPU sample completed while the main ping was still pending is valid")
        let idle = DebugHotThreadCounter.stallCPU(before: before, after: sample(at: 10.5, cpu: 1_000_000_000), actualDeliveryAt: nil)
        XCTAssertEqual(idle?.percent, 0)
        XCTAssertNil(DebugHotThreadCounter.stallCPU(before: before, after: after, actualDeliveryAt: 10.125),
                     "Do not misattribute substantial work after the main ping was delivered")
        XCTAssertNil(DebugHotThreadCounter.stallCPU(before: before, after: sample(at: 10.5, id: 2, cpu: 1_250_000_000), actualDeliveryAt: nil))
        XCTAssertNil(DebugHotThreadCounter.stallCPU(before: before, after: sample(at: 10.5, cpu: 999), actualDeliveryAt: nil))
        XCTAssertNil(DebugHotThreadCounter.stallCPU(before: before, after: sample(at: 10.01, cpu: 1_000_000_000), actualDeliveryAt: nil))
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
