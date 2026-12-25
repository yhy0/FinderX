import Foundation
import XCTest
@testable import FinderX

final class SpatialNativeDockVisibilityTests: XCTestCase {
    private typealias Prefs = SpatialNativeDockPreferences

    private final class Fixture {
        var current: Prefs
        var writes: [Prefs] = []
        var reloads = 0
        var failNextWrite = false
        var failNextReload = false
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("FinderX-NativeDock-" + UUID().uuidString)
        init(_ original: Prefs) { current = original }
        deinit { try? FileManager.default.removeItem(at: directory) }
        var lease: SpatialNativeDockLease {
            SpatialNativeDockLease(directory: directory, read: { self.current }, write: { value in
                // Assert write-ahead journal exists even if write fails partway.
                XCTAssertTrue(FileManager.default.fileExists(atPath: self.directory.appendingPathComponent("restore-v1.plist").path))
                self.writes.append(value)
                if self.failNextWrite {
                    self.failNextWrite = false
                    self.current.autohide = value.autohide
                    throw SpatialNativeDockLeaseError.writeFailed
                }
                self.current = value
            }, reload: {
                self.reloads += 1
                if self.failNextReload { self.failNextReload = false; throw SpatialNativeDockLeaseError.restartFailed }
            })
        }
    }

    func testPreservesExactPresenceAndCustomDelay() throws {
        for original in [Prefs(autohide: nil, delay: nil), Prefs(autohide: false, delay: 0.37),
                         Prefs(autohide: true, delay: nil), Prefs(autohide: false, delay: 999)] {
            let fixture = Fixture(original); let lease = fixture.lease
            try lease.withLock {
                try lease.acquire()
                XCTAssertEqual(fixture.current, .suppressed)
                XCTAssertTrue(FileManager.default.fileExists(atPath: lease.journal.path))
                XCTAssertEqual(fixture.reloads, 1)
                try lease.recover()
                XCTAssertEqual(fixture.current, original)
            }
            XCTAssertEqual(fixture.writes, [.suppressed, original])
            XCTAssertEqual(fixture.reloads, 2)
            XCTAssertFalse(FileManager.default.fileExists(atPath: lease.journal.path))
        }
    }

    func testAlreadyHiddenIsNotOwned() throws {
        let fixture = Fixture(.suppressed); let lease = fixture.lease
        try lease.withLock { try lease.acquire(); try lease.recover() }
        XCTAssertEqual(fixture.current, .suppressed)
        XCTAssertEqual(fixture.reloads, 0)
        XCTAssertTrue(fixture.writes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.journal.path))
    }

    func testExternalChangesAreNotClobbered() throws {
        let original = Prefs(autohide: true, delay: 0.47)
        let fixture = Fixture(original); let lease = fixture.lease
        try lease.withLock {
            try lease.acquire()
            fixture.current.autohide = false // User toggles native Dock.
            try lease.recover()
            XCTAssertEqual(fixture.current, Prefs(autohide: false, delay: 0.47))
            try lease.acquire()
            fixture.current.delay = 0.92 // User chooses a new wake delay.
            try lease.recover()
            XCTAssertEqual(fixture.current, Prefs(autohide: true, delay: 0.92))
        }
    }

    func testPartialWriteAndFailedRestartRollBack() throws {
        let original = Prefs(autohide: false, delay: 0.4)
        for writeFailure in [true, false] {
            let fixture = Fixture(original); let lease = fixture.lease
            fixture.failNextWrite = writeFailure
            fixture.failNextReload = !writeFailure
            try lease.withLock { XCTAssertThrowsError(try lease.acquire()) }
            XCTAssertEqual(fixture.current, original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: lease.journal.path))
        }
    }

    func testAbruptExitAndSecondOwnerRecover() throws {
        let original = Prefs(autohide: nil, delay: 0.8)
        let fixture = Fixture(original); let lease = fixture.lease
        try lease.withLock {
            try lease.acquire()
            XCTAssertThrowsError(try lease.withLock { XCTFail("A second owner cannot enter") })
        }
        // Simulate a dead process leaving its write-ahead record.
        try lease.withLock { try lease.recover() }
        XCTAssertEqual(fixture.current, original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.journal.path))
        try lease.withLock { try lease.recover() }
        XCTAssertEqual(fixture.reloads, 2)
    }

    func testFailedRecoveryKeepsJournalAndCanRetry() throws {
        let original = Prefs(autohide: false, delay: 0)
        let fixture = Fixture(original); let lease = fixture.lease
        try lease.withLock {
            try lease.acquire()
            fixture.failNextReload = true
            XCTAssertThrowsError(try lease.recover())
            XCTAssertTrue(FileManager.default.fileExists(atPath: lease.journal.path))
            try lease.recover()
        }
        XCTAssertEqual(fixture.current, original)
        XCTAssertFalse(FileManager.default.fileExists(atPath: lease.journal.path))
    }

    func testScopeDoesNotHideNativeDockForPreviewIncompleteOrUntrusted() {
        typealias Policy = SpatialNativeDockVisibilityPolicy
        XCTAssertFalse(Policy.eligible(enabled: true, mode: .off, displayCount: 1, supported: true, accessibility: true))
        XCTAssertFalse(Policy.eligible(enabled: true, mode: .multipleDisplays, displayCount: 1, supported: true, accessibility: true))
        XCTAssertFalse(Policy.eligible(enabled: true, mode: .allDesktops, displayCount: 1, supported: false, accessibility: true))
        XCTAssertFalse(Policy.eligible(enabled: true, mode: .allDesktops, displayCount: 1, supported: true, accessibility: false))
        XCTAssertTrue(Policy.eligible(enabled: true, mode: .allDesktops, displayCount: 1, supported: true, accessibility: true))
        XCTAssertEqual(Policy.desired(eligible: true, displayCount: 2, displays: [1,2], blocked: [], visible: [1]), false)
        XCTAssertEqual(Policy.desired(eligible: true, displayCount: 2, displays: [1,2], blocked: [2], visible: [1]), true)
        XCTAssertNil(Policy.desired(eligible: true, displayCount: 1, displays: [1], blocked: [1], visible: []))
        XCTAssertEqual(Policy.desired(eligible: false, displayCount: 1, displays: [1], blocked: [1], visible: []), false)
        XCTAssertEqual(Policy.desired(eligible: true, displayCount: 2, displays: [1], blocked: [], visible: [1]), false)
    }

    func testStrictPreferenceTypes() {
        XCTAssertEqual(Prefs.decode(autohide: NSNumber(value: false), delay: NSNumber(value: 0.4)),
                       Prefs(autohide: false, delay: 0.4))
        XCTAssertEqual(Prefs.decode(autohide: nil, delay: nil), Prefs(autohide: nil, delay: nil))
        XCTAssertNil(Prefs.decode(autohide: 1, delay: nil))
        XCTAssertNil(Prefs.decode(autohide: true, delay: true))
        XCTAssertNil(Prefs.decode(autohide: true, delay: Double.infinity))
        XCTAssertNil(Prefs.decode(autohide: true, delay: "999"))
    }
}
