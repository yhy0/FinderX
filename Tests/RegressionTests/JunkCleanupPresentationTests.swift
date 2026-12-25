import XCTest
@testable import FinderX

final class JunkCleanupPresentationTests: XCTestCase {
    private func result(completed: Int = 1, partial: Int = 0, skipped: Int = 0, failed: Int = 0,
                        interrupted: Int = 0, noChange: Int = 0, verificationLimited: Int = 0,
                        cancelled: Bool = false, attempted: Int = 1, total: Int = 1,
                        before: Int64? = 1000, after: Int64? = 1000) -> JunkCleanupPresentationResult {
        JunkCleanupPresentationResult(total: total, completed: completed, partial: partial,
            skipped: skipped, failed: failed, interrupted: interrupted, noChange: noChange,
            verificationLimited: verificationLimited, attempted: attempted, cancelled: cancelled,
            trashedBytes: 4096, removedBytes: 80, cliCompleted: 0,
            beforeAvailable: before, afterAvailable: after)
    }
    func testCapacityIsObservedRatherThanInflatedByProcessedBytes() {
        XCTAssertEqual(result().observedDelta, 0)
        XCTAssertEqual(result(before: 1000, after: 900).observedDelta, -100)
        XCTAssertEqual(result(before: 1000, after: 1100).observedDelta, 100)
        XCTAssertNil(result(before: nil, after: 4000).observedDelta)
        XCTAssertNil(result(before: 4000, after: nil).observedDelta)
        XCTAssertEqual(result(before: 0, after: 1).observedDelta, 1)
    }
    func testOnlyEveryConfirmedTargetSucceeds() {
        XCTAssertTrue(result().allSucceeded)
        XCTAssertFalse(result(completed: 0, partial: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, skipped: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, failed: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, noChange: 1).allSucceeded)
        XCTAssertFalse(result(completed: 0, partial: 1, verificationLimited: 1).allSucceeded)
        XCTAssertFalse(result(cancelled: true).allSucceeded)
        XCTAssertFalse(result(completed: 0, interrupted: 1, cancelled: true, total: 2).allSucceeded)
        XCTAssertEqual(result(completed: 0, interrupted: 1, cancelled: true, total: 2).unattempted, 1)
    }
}
