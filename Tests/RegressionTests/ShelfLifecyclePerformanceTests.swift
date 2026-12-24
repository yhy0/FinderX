import XCTest
@testable import FinderX

final class ShelfLifecyclePerformanceTests: XCTestCase {
    func testNearestExpiryUsesOldestUnpinnedAndSkipsPinned() {
        let now = Date(timeIntervalSince1970: 1_000)
        let pinned = FileShelfItem(id: UUID(), path: "/fixture/pinned", addedAt: now.addingTimeInterval(-500), isPinned: true)
        let recent = FileShelfItem(id: UUID(), path: "/fixture/new", addedAt: now.addingTimeInterval(-5), isPinned: false)
        let oldest = FileShelfItem(id: UUID(), path: "/fixture/old", addedAt: now.addingTimeInterval(-30), isPinned: false)
        let date = ShelfLifecycleSchedule.oldestUnpinned(in: [pinned, recent, oldest])
        XCTAssertEqual(date, oldest.addedAt)
        XCTAssertEqual(ShelfLifecycleSchedule.deadline(oldest: date, ttl: 60, paused: false), now.addingTimeInterval(30))
        XCTAssertNil(ShelfLifecycleSchedule.deadline(oldest: date, ttl: 60, paused: true))
        XCTAssertNil(ShelfLifecycleSchedule.deadline(oldest: date, ttl: 0, paused: false))
        XCTAssertNil(ShelfLifecycleSchedule.oldestUnpinned(in: [pinned]))
    }

    func testPreviewIdentityChangesOnReplacementOrModificationAtSamePath() {
        let path = "/fixture/a.png"
        let old = ShelfPreviewIdentity(path: path, modificationDate: Date(timeIntervalSince1970: 20), size: 12, fileNumber: 5, volumeNumber: 2)
        let modified = ShelfPreviewIdentity(path: path, modificationDate: Date(timeIntervalSince1970: 21), size: 12, fileNumber: 5, volumeNumber: 2)
        let replaced = ShelfPreviewIdentity(path: path, modificationDate: Date(timeIntervalSince1970: 20), size: 12, fileNumber: 6, volumeNumber: 2)
        XCTAssertNotEqual(old.cacheKey, modified.cacheKey)
        XCTAssertNotEqual(old.cacheKey, replaced.cacheKey)
        XCTAssertEqual(old.cacheKey, old.cacheKey)
    }
}
