import AppKit
import XCTest
@testable import FinderX

final class SpatialDockUnifiedInventoryTests: XCTestCase {
    #if DEBUG
    @MainActor
    func testInvalidatedQueuedUnifiedInventoryDoesNotPublishState() async throws {
        let index = SpatialDockWindowIndex()
        let release = DispatchSemaphore(value: 0)
        let started = DispatchSemaphore(value: 0)
        index.holdUnifiedQueueForTesting(release, started: started)
        guard started.wait(timeout: .now() + 2) == .success else {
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
