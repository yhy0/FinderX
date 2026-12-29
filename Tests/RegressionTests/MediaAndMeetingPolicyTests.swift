import AppKit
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
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: playing, consecutiveEmptyProbes: 0), 1.5)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: paused, consecutiveEmptyProbes: 0), 12.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 0), 4.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 1), 10.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 2), 20.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 3), 30.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 20), 30.0)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for: nil, consecutiveEmptyProbes: 20, hasAudioWake: false), 10.0)
    }

    func testMediaRecoveryClockIsFastOnlyWithActiveDemandAndKnownProvidersKeepSlowBridge() {
        XCTAssertEqual(SpatialMediaRecoveryPolicy.tick(qqOutput: true, qqPlaying: false, remotePlaying: false), 0.5)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.tick(qqOutput: nil, qqPlaying: true, remotePlaying: false), 0.5)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.tick(qqOutput: false, qqPlaying: false, remotePlaying: true), 0.5)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.tick(qqOutput: false, qqPlaying: false, remotePlaying: false), 2)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.qqInterval(playing: true, output: true, hasVisiblePausedTrack: false), 0.45)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.qqInterval(playing: false, output: false, hasVisiblePausedTrack: true), 1.4)
        XCTAssertEqual(SpatialMediaRecoveryPolicy.qqInterval(playing: false, output: nil, hasVisiblePausedTrack: false), 9)
        let native = MediaRemoteSnapshot(title:"Synthetic", artist:"Fixture", playing:true, duration:nil,
                                         position:nil, bundleIdentifier:"COM.TENCENT.QQMUSICMAC", appName:nil,
                                         artworkData:nil, updatedAt:1)
        XCTAssertEqual(MediaRemotePollingPolicy.interval(for:native, consecutiveEmptyProbes:0),4)
    }

    func testMediaRemoteAcceptedSkipWaitsForAuthoritativeMetadataAndStopsBoundedly() {
        func song(_ name: String, bundle: String = "com.google.Chrome", now: Double) -> MediaRemoteSnapshot {
            .init(title:name, artist:"Fixture", playing:true, duration:180, position:1, bundleIdentifier:bundle,
                  appName:nil, artworkData:nil, updatedAt:now)
        }
        var confirmation = MediaRemoteSkipConfirmation()
        let old = song("First",now:1)
        confirmation.accepted(previous:old,at:2)
        XCTAssertTrue(confirmation.shouldRetry(snapshot:nil,at:2.1))
        XCTAssertTrue(confirmation.shouldRetry(snapshot:song("First",now:2.3),at:2.3))
        XCTAssertFalse(confirmation.shouldRetry(snapshot:song("Next",now:2.5),at:2.5))
        XCTAssertFalse(confirmation.shouldRetry(snapshot:nil,at:2.6))
        confirmation.accepted(previous:old,at:4)
        XCTAssertFalse(confirmation.shouldRetry(snapshot:song("First",bundle:"org.mozilla.firefox",now:4.1),at:4.1))
        confirmation.accepted(previous:old,at:6)
        for step in 1...3 { XCTAssertTrue(confirmation.shouldRetry(snapshot:old,at:6 + Double(step)*0.1)) }
        XCTAssertFalse(confirmation.shouldRetry(snapshot:old,at:6.4))
        confirmation.accepted(previous:old,at:8)
        XCTAssertFalse(confirmation.shouldRetry(snapshot:nil,at:9))
    }

    #if DEBUG
    @MainActor
    func testRecoveredQQGaplessSwitchUpdatesRealDockPillAndHUDEventWithoutAudioTransition() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame:CGRect(x:0,y:0,width:900,height:64))
        defer { bar.releaseResources() }
        var received:[SpatialMediaTrack] = [], events:[SpatialMediaTrack] = []
        let service = SpatialDockMediaService.recoveryFixture({ track,_ in
            guard let track else { return }
            received.append(track)
            if bar.hasMediaControls { bar.updatePlayback(track) }
            else {
                bar.renderRail([],media:track,availableWidth:900,activities:[.playing(track)],
                               musicPinned:true,icon:{_ in nil})
                bar.settle(immediate:true)
            }
        },event:{ events.append($0) })
        func playback(_ title: String, _ action: SpatialQQMusicPolicy.Toggle) -> SpatialQQMusicPolicy.Playback {
            .init(action:action,song:.init(title:title,artist:"Synthetic artist"))
        }
        let now = ProcessInfo.processInfo.systemUptime
        service.recoveryFixtureReceiveQQ(playback("First",.pause),output:true,at:now)
        let pill = try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockMediaPill}.first)
        XCTAssertEqual(pill.toolTip,"First\nSynthetic artist")
        // No AX or CoreAudio change event: the shared recovery result is the
        // only input. It must still deliver to both real Dock view and HUD.
        let start = ProcessInfo.processInfo.systemUptime
        service.recoveryFixtureReceiveQQ(playback("Next",.pause),output:true,at:now+0.5)
        XCTAssertEqual(pill.toolTip,"Next\nSynthetic artist")
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime-start,0.1)
        service.recoveryFixtureReceiveQQ(playback("Next",.pause),output:true,at:now+1)
        XCTAssertEqual(received.map(\.title),["First","Next"])
        XCTAssertEqual(events.map(\.title),["First","Next"])
        service.recoveryFixtureReceiveQQ(playback("Next",.play),output:false,at:now+1.5)
        XCTAssertEqual(events.last?.playing,false)
        XCTAssertEqual(received.last?.playing,false)
    }
    #endif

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
