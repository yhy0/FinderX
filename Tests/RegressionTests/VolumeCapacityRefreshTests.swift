import AppKit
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

    func testImportantAndPhysicalFreeSpaceAreDistinctInOneSnapshot() {
        let capacity = VolumeCapacityInfo(totalBytes: 1_000_000_000_000, availableBytes: 145_000_000_000,
            immediatelyAvailableBytes: 15_000_000_000)
        XCTAssertEqual(capacity.usedBytes, 855_000_000_000)
        XCTAssertTrue(capacity.shortFreeText.contains(FileItem.formattedSize(145_000_000_000)))
        XCTAssertTrue(capacity.summaryText.contains(FileItem.formattedSize(145_000_000_000)))
        XCTAssertTrue(capacity.summaryText.contains(FileItem.formattedSize(15_000_000_000)))
        XCTAssertFalse(capacity.immediateFreeText?.contains(FileItem.formattedSize(145_000_000_000)) ?? true)
    }

    func testVolumeCapacityFallsBackToBasicAvailableWhenImportantIsZeroOnSMB() throws {
        let smb = try XCTUnwrap(VolumeCapacityInfo.resolve(
            totalBytes: 14_000_000_000_000,
            importantAvailable: 0,
            basicAvailable: 867_720_000_000
        ))
        XCTAssertEqual(smb.availableBytes, 867_720_000_000)
        XCTAssertEqual(smb.immediatelyAvailableBytes, 867_720_000_000)

        let genuinelyFull = try XCTUnwrap(VolumeCapacityInfo.resolve(
            totalBytes: 1_000_000_000,
            importantAvailable: 0,
            basicAvailable: 0
        ))
        XCTAssertEqual(genuinelyFull.availableBytes, 0)

        let apfs = try XCTUnwrap(VolumeCapacityInfo.resolve(
            totalBytes: 1_000_000_000_000,
            importantAvailable: 145_000_000_000,
            basicAvailable: 15_000_000_000
        ))
        XCTAssertEqual(apfs.availableBytes, 145_000_000_000)
        XCTAssertEqual(apfs.immediatelyAvailableBytes, 15_000_000_000)
    }

    #if DEBUG
    @MainActor
    func testMaintenanceJunkHeaderAndCardShareOneHomeVolumeEstimate() throws {
        _ = NSApplication.shared
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-Capacity-" + UUID().uuidString, isDirectory: true)
        let next = root.appendingPathComponent("subfolder", isDirectory: true)
        try FileManager.default.createDirectory(at: next, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = UserDefaults.standard, domain = UserDefaults.argumentDomain
        let original = defaults.volatileDomain(forName: domain)
        var overrides = original
        overrides["FinderX.SpaceCleanupSectionIndex"] = 1
        defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(overrides, forName: domain)
        defer { defaults.removeVolatileDomain(forName: domain); defaults.setVolatileDomain(original, forName: domain) }
        let page = SpaceCleanupTabViewController(initialURL: root)
        _ = page.view
        page.openSettingsMaintenance(.cleanup)
        page.setTabActive(true)
        defer { page.setTabActive(false) }
        let deadline = Date().addingTimeInterval(8)
        while page.testVolumeCapacityInfo == nil && Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        }
        let sample = try XCTUnwrap(page.testVolumeCapacityInfo)
        let expected = FileItem.formattedSize(sample.availableBytes)
        XCTAssertEqual(page.testVolumeCapacityDirectory, FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL)
        XCTAssertEqual(page.testJunkCapacityValue, expected)
        XCTAssertEqual(page.testVolumeCapacityHeader, sample.shortFreeText)
        let raw = try XCTUnwrap(sample.immediatelyAvailableBytes)
        XCTAssertTrue(page.testJunkCapacityFootnote?.contains(FileItem.formattedSize(raw)) == true)
        page.openDirectory(next)
        XCTAssertEqual(page.testVolumeCapacityDirectory, FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL)
        XCTAssertEqual(page.testJunkCapacityValue, expected)
        XCTAssertEqual(page.testVolumeCapacityHeader, sample.shortFreeText)
    }
    #endif

    func testNativeRootVolumeCapacityReportsRealBoundedValue() throws {
        let capacity = try XCTUnwrap(VolumeCapacityInfo.read(for: URL(fileURLWithPath: "/")))
        XCTAssertGreaterThan(capacity.totalBytes, 0)
        XCTAssertGreaterThanOrEqual(capacity.availableBytes, 0)
        XCTAssertLessThanOrEqual(capacity.availableBytes, capacity.totalBytes)
        XCTAssertTrue((0...1).contains(capacity.usedFraction))
        XCTAssertFalse(capacity.shortFreeText.isEmpty)
        if let free = capacity.immediatelyAvailableBytes {
            XCTAssertGreaterThanOrEqual(free, 0); XCTAssertLessThanOrEqual(free, capacity.totalBytes)
        }
    }
}
