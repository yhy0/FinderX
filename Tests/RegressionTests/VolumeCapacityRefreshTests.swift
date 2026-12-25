import Foundation
import XCTest
@testable import FinderX

final class VolumeCapacityRefreshTests: XCTestCase {
    private let source = URL(fileURLWithPath: "/fixture-volume-a", isDirectory: true)
    private let destination = URL(fileURLWithPath: "/fixture-volume-b", isDirectory: true)
    private let sample = VolumeCapacityInfo(totalBytes: 1000, availableBytes: 250)

    func testCapacityRequestsOnlyWhenVisibleAndThrottlesFrequentUIRefreshes() throws {
        var state = VolumeCapacityRefreshState(minimumInterval: 15)
        XCTAssertNil(state.begin(for: source, active: false, now: 0))
        let initial = try XCTUnwrap(state.begin(for: source, active: true, now: 1))
        XCTAssertNil(state.begin(for: source, active: true, now: 2), "No overlap when scan or section refreshes repeatedly")
        XCTAssertTrue(state.complete(initial, capacity: sample, now: 3))
        XCTAssertEqual(state.capacity, sample)
        XCTAssertTrue(state.hasCompleted)
        for t in [3.0, 4, 10, 17.9] {
            XCTAssertNil(state.begin(for: source, active: true, now: t))
            XCTAssertEqual(state.capacity, sample, "Changing primary section must retain shared capacity")
        }
        XCTAssertNil(state.begin(for: source, active: false, now: 25), "Hidden tab never probes even if stale")
        let next = try XCTUnwrap(state.begin(for: source, active: true, now: 25))
        XCTAssertEqual(state.capacity, sample, "Keep the previous reading while refreshing")
        XCTAssertTrue(state.complete(next, capacity: nil, now: 26))
        XCTAssertTrue(state.hasCompleted)
        XCTAssertNil(state.capacity, "Failed reads are unavailable, not a fictitious zero-used volume")
        XCTAssertNil(state.begin(for: source, active: true, now: 30), "Failure is throttled too")
    }

    func testLateReadForOldDirectoryCannotOverwriteNewSelection() throws {
        var state = VolumeCapacityRefreshState()
        let old = try XCTUnwrap(state.begin(for: source, active: true, now: 0))
        XCTAssertNil(state.begin(for: destination, active: true, now: 1))
        XCTAssertEqual(state.directory, destination.standardizedFileURL)
        XCTAssertFalse(state.complete(old, capacity: sample, now: 2))
        XCTAssertNil(state.capacity)
        let next = try XCTUnwrap(state.begin(for: destination, active: true, now: 2))
        let actual = VolumeCapacityInfo(totalBytes: 5000, availableBytes: 4000)
        XCTAssertFalse(state.complete(old, capacity: sample, now: 3))
        XCTAssertTrue(state.complete(next, capacity: actual, now: 3))
        XCTAssertEqual(state.capacity, actual)
    }

    func testMutationAndUnmountInvalidatePendingAndCachedReadings() throws {
        var state = VolumeCapacityRefreshState()
        let initial = try XCTUnwrap(state.begin(for: source, active: true, now: 0))
        XCTAssertTrue(state.complete(initial, capacity: sample, now: 1))
        state.invalidate()
        XCTAssertEqual(state.capacity, sample)
        let postCleanup = try XCTUnwrap(state.begin(for: source, active: true, now: 2))
        state.invalidate(clear: true)
        XCTAssertNil(state.capacity)
        XCTAssertNil(state.begin(for: source, active: true, now: 3))
        XCTAssertFalse(state.complete(postCleanup, capacity: sample, now: 4))
        XCTAssertNotNil(state.begin(for: source, active: true, now: 4))
    }

    func testNativeRootVolumeCapacityReportsRealBoundedValue() throws {
        let capacity = try XCTUnwrap(VolumeCapacityInfo.read(for: URL(fileURLWithPath: "/")))
        XCTAssertGreaterThan(capacity.totalBytes, 0)
        XCTAssertGreaterThanOrEqual(capacity.availableBytes, 0)
        XCTAssertLessThanOrEqual(capacity.availableBytes, capacity.totalBytes)
        XCTAssertTrue((0...1).contains(capacity.usedFraction))
        XCTAssertFalse(capacity.shortFreeText.isEmpty)
    }
}
