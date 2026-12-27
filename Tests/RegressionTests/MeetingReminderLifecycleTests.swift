import AppKit
import XCTest
@testable import FinderX

final class MeetingReminderLifecycleTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func meeting(_ key: String, in seconds: TimeInterval, joinable: Bool = false) -> SpatialDockUpcomingMeeting {
        .init(key: key, title: key, start: now.addingTimeInterval(seconds),
              meetingURL: joinable ? URL(string: "https://meet.google.com/fixture-test") : nil)
    }

    func testBusyHUDDoesNotMarkOrReplacePendingReminder() {
        let join = meeting("joinable", in: 180, joinable: true)
        let plain = meeting("plain", in: 120)
        var notified: [String: Date] = [:]
        var presented: [String] = []
        let candidates = [plain, join]
        func tick(_ elapsed: TimeInterval, available: Bool) -> String? {
            SpatialDockUpcomingMeetingPolicy.nextReminder(from: candidates,
                now: now.addingTimeInterval(elapsed), notified: &notified,
                present: { candidate in
                    guard available else { return false }
                    presented.append(candidate.key)
                    return true
                })?.key
        }

        XCTAssertNil(tick(0, available: false))
        XCTAssertTrue(notified.isEmpty)
        XCTAssertEqual(tick(1, available: true), join.key)
        XCTAssertNil(tick(3, available: false), "The next normal 2s tick cannot steal the six-second slot")
        XCTAssertNil(tick(5, available: false))
        XCTAssertNil(tick(12, available: false), "A hovered meeting may remain expanded beyond six seconds")
        XCTAssertNil(notified[plain.key], "A rejected presentation must stay pending")
        XCTAssertEqual(tick(13, available: true), plain.key)
        XCTAssertEqual(presented, [join.key, plain.key])
        XCTAssertNil(tick(15, available: true))
    }

    func testLiveDedupEntriesAreNeverEvictedEvenAtCapacity() {
        let join = meeting("already-delivered", in: 60, joinable: true)
        var notified = Dictionary(uniqueKeysWithValues: (0..<64).map {
            ("prior-\($0)", now.addingTimeInterval(120 + Double($0)))
        })
        notified[join.key] = join.start
        XCTAssertEqual(notified.count, 65)
        XCTAssertNil(SpatialDockUpcomingMeetingPolicy.nextReminder(from: [join], now: now, notified: &notified))
        XCTAssertEqual(notified.count, 65)
        XCTAssertEqual(notified[join.key], join.start)

        // Even a pathological full ledger may not replay live entries.
        let max = SpatialDockUpcomingMeetingPolicy.maxNotifiedEntries
        notified = Dictionary(uniqueKeysWithValues: (0..<max).map {
            ("live-\($0)", now.addingTimeInterval(90))
        })
        let fresh = meeting("fresh", in: 200, joinable: true)
        XCTAssertNil(SpatialDockUpcomingMeetingPolicy.nextReminder(from: [fresh], now: now, notified: &notified))
        XCTAssertEqual(notified.count, max)

        // Natural time expiry restores capacity; it never clears active entries.
        let later = now.addingTimeInterval(701)
        let active = SpatialDockUpcomingMeeting(key: "still-valid", title: "Current",
            start: later.addingTimeInterval(100), meetingURL: nil)
        notified[active.key] = active.start
        let laterFresh = SpatialDockUpcomingMeeting(key: "later-fresh", title: "Later",
            start: later.addingTimeInterval(120), meetingURL: nil)
        XCTAssertEqual(SpatialDockUpcomingMeetingPolicy.nextReminder(from: [active, laterFresh],
            now: later, notified: &notified)?.key, laterFresh.key)
        XCTAssertEqual(Set(notified.keys), Set([active.key, laterFresh.key]))
    }

    func testDensePlainCalendarCannotHideJoinableCandidate() {
        let plain = (0..<300).map { meeting("plain-\($0)", in: 60 + Double($0 % 20)) }
        let join = meeting("joinable", in: 240, joinable: true)
        let bounded = SpatialDockUpcomingMeetingPolicy.boundedCandidates(plain + [join])
        XCTAssertLessThanOrEqual(bounded.count, SpatialDockUpcomingMeetingPolicy.maxCandidatesPerPriority + 1)
        XCTAssertTrue(bounded.contains(join))
        var notified: [String: Date] = [:]
        XCTAssertEqual(SpatialDockUpcomingMeetingPolicy.nextReminder(from: bounded, now: now, notified: &notified)?.key, join.key)
    }

    @MainActor
    func testRealMeetingHUDRejectsReplacementAndRevocationRestoresTransfer() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MEETING_HUD_QA"] == "1" else {
            throw XCTSkip("Opt-in isolated nonactivating HUD fixture")
        }
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires an AppKit screen") }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        let url = URL(string: "https://meet.google.com/fixture-test")!
        func wait(_ seconds: Double) { RunLoop.main.run(until: Date().addingTimeInterval(seconds)) }

        fixture.presentNotchProgressFixture()
        XCTAssertFalse(fixture.tryPresentMeetingFixture(title: "Disabled", meetingURL: url, enabled: false))
        XCTAssertTrue(fixture.tryPresentMeetingFixture(title: "Joinable", meetingURL: url))
        wait(2.1)
        XCTAssertFalse(fixture.tryPresentMeetingFixture(title: "Plain", meetingURL: nil))
        XCTAssertEqual(fixture.motionFixtureMeetingTitle, "Joinable")
        XCTAssertTrue(fixture.motionFixtureMeetingHasURL)
        fixture.motionFixtureMeetingHover(true)
        XCTAssertTrue(fixture.motionFixtureMeetingHovered)
        wait(0.25)
        XCTAssertFalse(fixture.tryPresentMeetingFixture(title: "Another", meetingURL: nil))
        XCTAssertEqual(fixture.motionFixtureMeetingTitle, "Joinable")

        fixture.clearMeetingReminder()
        XCTAssertNil(fixture.motionFixtureMeetingTitle)
        XCTAssertFalse(fixture.motionFixtureMeetingHasURL)
        XCTAssertFalse(fixture.motionFixtureMeetingHovered)
        XCTAssertEqual(fixture.motionFixtureMode, "progress")
        XCTAssertTrue(fixture.motionFixturePanel?.isVisible == true)

        // Hover also protects beyond the original display deadline. Use a
        // short controlled duration to test the actual timer deterministically.
        XCTAssertTrue(fixture.tryPresentMeetingFixture(title: "Timed", meetingURL: url, duration: 0.4))
        fixture.motionFixtureMeetingHover(true)
        wait(0.65)
        XCTAssertFalse(fixture.tryPresentMeetingFixture(title: "Early replacement", meetingURL: nil))
        XCTAssertEqual(fixture.motionFixtureMeetingTitle, "Timed")
        fixture.clearMeetingReminder()
        XCTAssertEqual(fixture.motionFixtureMode, "progress")
        XCTAssertEqual(NSWorkspace.shared.frontmostApplication?.processIdentifier, front)
    }

    @MainActor
    func testRealMeetingHUDRevocationWithoutProgressHidesAndPreservesOtherHUD() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_MEETING_HUD_QA"] == "1" else {
            throw XCTSkip("Opt-in isolated nonactivating HUD fixture")
        }
        _ = NSApplication.shared
        guard NSScreen.main != nil else { throw XCTSkip("Requires an AppKit screen") }
        let fixture = DynamicIslandHUD.motionFixture(useAttachedNotch: false)
        defer { fixture.dismissMotionFixture() }
        XCTAssertTrue(fixture.tryPresentMeetingFixture(title: "Private synthetic title", meetingURL: URL(string: "https://zoom.us/j/123456789")))
        fixture.motionFixtureMeetingHover(true)
        let panel = try XCTUnwrap(fixture.motionFixturePanel)
        fixture.clearMeetingReminder()
        XCTAssertFalse(panel.isVisible)
        XCTAssertTrue(panel.ignoresMouseEvents)
        XCTAssertNil(fixture.motionFixtureMeetingTitle)
        XCTAssertFalse(fixture.motionFixtureMeetingHasURL)

        fixture.presentNotchMediaFixture()
        XCTAssertEqual(fixture.motionFixtureMode, "media")
        fixture.clearMeetingReminder()
        XCTAssertEqual(fixture.motionFixtureMode, "media")
        XCTAssertTrue(panel.isVisible)
    }
}
