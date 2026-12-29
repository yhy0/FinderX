import AppKit
import XCTest
@testable import FinderX

final class SpatialDockUnifiedInventoryTests: XCTestCase {
    #if DEBUG
    @MainActor
    func testLiveIdentityWaveDoesNotWaitForUnifiedGeometryQueue() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_NATIVE"] == "1"
            else { throw XCTSkip("Opt-in read-only native identity probe") }
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        guard !displays.isEmpty else { throw XCTSkip("No display") }
        let index = SpatialDockWindowIndex()
        let release = DispatchSemaphore(value: 0), started = DispatchSemaphore(value: 0)
        index.holdUnifiedQueueForTesting(release, started: started)
        let didStart: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: started.wait(timeout: .now() + 2) == .success)
            }
        }
        defer { release.signal() }
        XCTAssertTrue(didStart)
        let start = ProcessInfo.processInfo.systemUptime
        let result: SpatialDockSnapshot? = await withCheckedContinuation { continuation in
            index.unifiedIdentitySnapshot(displays: displays) { continuation.resume(returning: $0) }
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        guard let result else { throw XCTSkip("Native topology is not stable ordinary desktop on all displays") }
        XCTAssertTrue(result.unifiedTopology)
        XCTAssertTrue(result.unifiedGeometryPending)
        XCTAssertFalse(result.authoritativeSpace)
        XCTAssertTrue(result.windows.isEmpty)
        XCTAssertEqual(result.fullscreenDisplays.subtracting(result.blockedDisplays), [])
        XCTAssertEqual(Set(result.activeSpaceIDs.keys), Set(displays.map(\.id)))
        XCTAssertLessThan(elapsed, 2.5, "Identity must not wait for the 3s geometry-queue hold")
        print(String(format: "UNIFIED_IDENTITY_WHILE_GEOMETRY_HELD %.2fms screens=%d", elapsed * 1000, displays.count))
    }

    @MainActor
    func testInvalidatedQueuedUnifiedInventoryDoesNotPublishState() async throws {
        let index = SpatialDockWindowIndex()
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        index.holdUnifiedQueueForTesting(release, started: started)
        let didStart: Bool = await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: started.wait(timeout: .now() + 2) == .success)
            }
        }
        guard didStart else {
            release.signal()
            return XCTFail("Worker did not enter fixture hold")
        }
        var timing: SpatialDockUnifiedProbeTiming?
        let outcome: (SpatialDockSnapshot?, SpatialDockApplicationInventory?) = await withCheckedContinuation { continuation in
            index.unifiedSnapshot(displays: [], fallbackTitle: "Application", diagnostic: { timing = $0 }) { snapshot, inventory in
                continuation.resume(returning: (snapshot, inventory))
            }
            index.invalidate()
            release.signal()
        }
        XCTAssertNil(outcome.0); XCTAssertNil(outcome.1)
        let evidence = try XCTUnwrap(timing)
        XCTAssertTrue(evidence.stale)
        XCTAssertNil(evidence.applicationInventory)
        XCTAssertNil(evidence.topology)
        XCTAssertEqual(evidence.result, "staleBeforeTopology")
    }
    #endif

    @MainActor
    func testLiveUnifiedWorkerFiltersWindowsWithSameFreshInventory() async throws {
        guard ProcessInfo.processInfo.environment["FINDERX_UNIFIED_DOCK_LIVE"] == "1" else {
            throw XCTSkip("Opt-in read-only WindowServer / running application inventory")
        }
        _ = NSApplication.shared
        let displays = NSScreen.screens.compactMap { SpatialDockController.displayGeometry($0) }
        guard !displays.isEmpty else { throw XCTSkip("No display") }
        let index = SpatialDockWindowIndex()
        var successful = 0
        for _ in 0..<5 {
            var timing: SpatialDockUnifiedProbeTiming?
            let outcome: (SpatialDockSnapshot?, SpatialDockApplicationInventory?) = await withCheckedContinuation { continuation in
                index.unifiedSnapshot(displays: displays, fallbackTitle: "Application", diagnostic: { timing = $0 }) { snapshot, inventory in
                    continuation.resume(returning: (snapshot, inventory))
                }
            }
            guard let sample = outcome.0, let inventory = outcome.1 else { continue }
            let evidence = try XCTUnwrap(timing)
            XCTAssertFalse(evidence.stale)
            XCTAssertNotNil(evidence.applicationInventory)
            XCTAssertEqual(evidence.result, "ready")
            XCTAssertTrue(Set(inventory.identities.keys).isSubset(of: inventory.pids))
            XCTAssertTrue(sample.windows.allSatisfy { inventory.pids.contains($0.pid) })
            XCTAssertTrue(sample.unifiedTopology)
            XCTAssertFalse(sample.authoritativeSpace)
            successful += 1
            print("UNIFIED_FRESH_INVENTORY \(evidence.stages)")
        }
        guard successful > 0 else { throw XCTSkip("No stable native topology sample") }
    }
}
