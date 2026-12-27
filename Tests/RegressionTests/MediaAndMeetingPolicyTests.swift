import Foundation
import XCTest
@testable import FinderX

final class MediaAndMeetingPolicyTests: XCTestCase {
    func testMediaRemotePollingPolicyBacksOffWhenPausedOrIdle() {
        let playing = MediaRemoteSnapshot(
            title: "Song", artist: "Artist", playing: true,
            duration: 180, position: 10, bundleIdentifier: "com.netease.163music",
            appName: "NetEaseMusic", artworkData: nil, updatedAt: 100
        )
        let paused = MediaRemoteSnapshot(
            title: "Song", artist: "Artist", playing: false,
            duration: 180, position: 10, bundleIdentifier: "com.netease.163music",
            appName: "NetEaseMusic", artworkData: nil, updatedAt: 100
        )
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: playing, consecutiveEmptyProbes: 0), 4.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: paused, consecutiveEmptyProbes: 0), 12.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 0), 4.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 1), 10.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 2), 20.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 3), 30.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 20), 30.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 20, hasAudioWake: false), 10.0)
    }

    func testMediaRemoteCommandJXAEmbedsLiveTargetVerification() throws {
        let script = try XCTUnwrap(MediaRemoteAdapterService.buildCommandJXA(.toggle, expectedBundleID: "com.google.Chrome"))
        XCTAssertTrue(script.contains("\"com.google.Chrome\""))
        XCTAssertTrue(script.contains("localNowPlayingPlayerPath"))
        XCTAssertTrue(script.contains("\"mismatch\""))
        XCTAssertTrue(script.contains("MRMediaRemoteSendCommand(2, null)"))

        let seekScript = try XCTUnwrap(MediaRemoteAdapterService.buildCommandJXA(.seek(42.5), expectedBundleID: "com.google.Chrome"))
        XCTAssertTrue(seekScript.contains("const expectedBID = \"com.google.Chrome\";"))
        XCTAssertTrue(seekScript.contains("MRMediaRemoteSetElapsedTime(42.500)"))
        XCTAssertNil(MediaRemoteAdapterService.buildCommandJXA(.seek(-1), expectedBundleID: "com.google.Chrome"))
        XCTAssertNil(MediaRemoteAdapterService.buildCommandJXA(.seek(42), expectedBundleID: nil))
        XCTAssertNil(MediaRemoteAdapterService.buildCommandJXA(.toggle, expectedBundleID: "   "))
    }

    func testOutputWakeCoalescesUnchangedStateAndDetectsPlaybackTransitions() {
        XCTAssertFalse(MediaRemoteAudioWakeMonitor.shouldWake(previous: nil, current: [1]))
        XCTAssertFalse(MediaRemoteAudioWakeMonitor.shouldWake(previous: [1], current: [1]))
        XCTAssertTrue(MediaRemoteAudioWakeMonitor.shouldWake(previous: [], current: [1]))
        XCTAssertTrue(MediaRemoteAudioWakeMonitor.shouldWake(previous: [1], current: [2]))
        XCTAssertTrue(MediaRemoteAudioWakeMonitor.shouldWake(previous: [1], current: []))
    }

    func testUniversalTransportRejectsUnknownOrChangedPlayerIdentity() {
        func track(_ bundle: String?, title: String = "Song") -> SpatialMediaTrack {
            .init(source: .system, title: title, artist: "Artist", playing: true,
                  duration: 180, position: 30, updatedAt: 20, appBundleID: bundle)
        }
        let unknown = track(nil)
        XCTAssertFalse(unknown.hasVerifiedTransport)
        XCTAssertFalse(unknown.canPerform(.toggle))
        XCTAssertFalse(unknown.canPerform(.seek(15)))
        let chrome = track("com.google.Chrome")
        XCTAssertTrue(chrome.canPerform(.toggle))
        XCTAssertTrue(chrome.canPerform(.seek(15)))
        XCTAssertFalse(chrome.canPerform(.seek(300)))
        XCTAssertFalse(chrome.targetsSamePlayer(as: unknown))
        XCTAssertFalse(chrome.matchesTransportTrack(track("org.mozilla.firefox")))
        XCTAssertFalse(chrome.matchesTransportTrack(track("com.google.Chrome", title: "Another song")))
        XCTAssertTrue(chrome.matchesTransportTrack(track("COM.GOOGLE.CHROME")))
    }

    func testNormalLargeOutputAndInheritedWriterTimeout() {
        let large = MediaRemoteAdapterService.runProcess(executable: "/usr/bin/head",
            arguments: ["-c", "5000000", "/dev/zero"], timeout: 2)
        XCTAssertEqual(large?.count, 4 * 1024 * 1024)
        // A child outlives its parent holding stdout open. EOF must time out,
        // without closing a reader that is concurrently blocking or hanging.
        let before = ProcessInfo.processInfo.systemUptime
        let inherited = MediaRemoteAdapterService.runProcess(executable: "/bin/sh",
            arguments: ["-c", "(sleep 1) & exit 0"], timeout: 1)
        XCTAssertNil(inherited)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - before, 1.8)
    }

    func testRunProcessHandlesNormalOutputAndTimeoutCleanly() {
        let ok = MediaRemoteAdapterService.runProcess(
            executable: "/bin/echo",
            arguments: ["hello-media"],
            timeout: 2.0
        )
        XCTAssertEqual(ok.flatMap { String(data: $0, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) }, "hello-media")

        let timedOut = MediaRemoteAdapterService.runProcess(
            executable: "/bin/sleep",
            arguments: ["5"],
            timeout: 0.15
        )
        XCTAssertNil(timedOut)
    }

    func testUpcomingMeetingPrefersJoinableLinkOverEarlierPlainEvent() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let plainEarlier = SpatialDockUpcomingMeeting(
            key: "plain|1",
            title: "Focus Block",
            start: now.addingTimeInterval(120),
            meetingURL: nil
        )
        let zoomLater = SpatialDockUpcomingMeeting(
            key: "zoom|2",
            title: "Weekly Sync",
            start: now.addingTimeInterval(180),
            meetingURL: URL(string: "https://zoom.us/j/123456789")
        )
        var notified: [String: Date] = [:]

        let first = SpatialDockUpcomingMeetingPolicy.nextReminder(
            from: [plainEarlier, zoomLater],
            now: now,
            notified: &notified
        )
        XCTAssertEqual(first?.key, zoomLater.key)

        // Second tick: zoom already notified, plain event can still surface if eligible.
        let second = SpatialDockUpcomingMeetingPolicy.nextReminder(
            from: [plainEarlier, zoomLater],
            now: now.addingTimeInterval(1),
            notified: &notified
        )
        XCTAssertEqual(second?.key, plainEarlier.key)
    }

    func testUpcomingMeetingPrunesExpiredKeysWithoutWipingActiveWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var notified: [String: Date] = [:]
        // Seed 65 expired entries + 1 active entry.
        for i in 0..<65 {
            notified["old-\(i)"] = now.addingTimeInterval(-900 - Double(i))
        }
        let activeMeeting = SpatialDockUpcomingMeeting(
            key: "active|1",
            title: "Standup",
            start: now.addingTimeInterval(120),
            meetingURL: URL(string: "https://meet.google.com/abc-defg-hij")
        )
        notified[activeMeeting.key] = activeMeeting.start

        // Must prune expired keys while retaining activeMeeting so it does not re-fire.
        let result = SpatialDockUpcomingMeetingPolicy.nextReminder(
            from: [activeMeeting],
            now: now,
            notified: &notified
        )
        XCTAssertNil(result)
        XCTAssertNotNil(notified[activeMeeting.key])
        XCTAssertEqual(notified.count, 1)
    }
}
