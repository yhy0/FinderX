import AppKit
import XCTest
@testable import FinderX

/// QQ Music paused while the Dock music pill still showed playing.
/// Live probe (QQ Music 11.12.0, paused): MediaRemote playbackRate == 1,
/// elapsedTime == 0, while MRNowPlayingRequest.localIsPlaying == false and
/// the QQ process CoreAudio output was not running.
final class QQMusicPausedPlaybackStateTests: XCTestCase {
    private func payload(rate: Double?, playing: Bool?, applicationIsPlaying: Any?,
                         bundle: String = "com.tencent.QQMusicMac") -> [String: Any] {
        var dict: [String: Any] = ["title": "哪里来的好人", "artist": "张靓颖",
                                   "duration": 208, "elapsedTime": 0, "bundleIdentifier": bundle]
        if let rate { dict["playbackRate"] = rate }
        if let playing { dict["playing"] = playing }
        if let applicationIsPlaying { dict["applicationIsPlaying"] = applicationIsPlaying }
        return dict
    }

    func testNowPlayingApplicationStateOverridesStaleQQPlaybackRate() throws {
        let paused = try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 1, playing: true, applicationIsPlaying: false)))
        XCTAssertFalse(paused.playing, "QQ paused: localIsPlaying=false must beat playbackRate=1")
        XCTAssertEqual(paused.bundleIdentifier, "com.tencent.QQMusicMac")

        let playing = try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 1, playing: true, applicationIsPlaying: true)))
        XCTAssertTrue(playing.playing)

        let resumedAfterRateLag = try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 0, playing: false, applicationIsPlaying: true)))
        XCTAssertTrue(resumedAfterRateLag.playing)
    }

    func testMissingApplicationStateKeepsLegacyRateAndFlagParsing() throws {
        XCTAssertTrue(try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 1, playing: true, applicationIsPlaying: nil))).playing)
        XCTAssertFalse(try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 0, playing: false, applicationIsPlaying: nil))).playing)
        XCTAssertFalse(try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 1, playing: true, applicationIsPlaying: NSNull()))).playing == false,
            "A null application state falls back to the bridge's own playing flag")
        XCTAssertTrue(try XCTUnwrap(MediaRemoteSnapshot.parsePayload(
            payload(rate: 1, playing: nil, applicationIsPlaying: nil))).playing)
    }

    func testRemotePausedOnlyCorrectsPlayingQQTrack() throws {
        let playing = SpatialMediaTrack(source: .qqMusic, title: "哪里来的好人", artist: "张靓颖",
                                        playing: true, duration: nil, position: nil, updatedAt: 10)
        let corrected = try XCTUnwrap(SpatialQQRemotePlaybackPolicy.reconcile(playing, remotePlaying: false))
        XCTAssertFalse(corrected.playing)
        XCTAssertEqual(corrected.title, playing.title)
        XCTAssertEqual(corrected.artist, playing.artist)
        XCTAssertEqual(SpatialQQRemotePlaybackPolicy.reconcile(playing, remotePlaying: true), playing)
        XCTAssertEqual(SpatialQQRemotePlaybackPolicy.reconcile(playing, remotePlaying: nil), playing)
        let paused = playing.settingPlayback(false, at: 11)
        XCTAssertEqual(SpatialQQRemotePlaybackPolicy.reconcile(paused, remotePlaying: true), paused,
                       "Remote playing must not promote a QQ track the AX state reports paused")
        let other = SpatialMediaTrack(source: .music, title: "A", artist: "B", playing: true,
                                      duration: nil, position: nil, updatedAt: 1)
        XCTAssertEqual(SpatialQQRemotePlaybackPolicy.reconcile(other, remotePlaying: false), other)
    }

    #if DEBUG
    @MainActor
    func testPausedQQMusicShowsPlayButtonAndStoppedEqualizerOnDockPill() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 900, height: 64))
        defer { bar.releaseResources() }
        var received: [SpatialMediaTrack] = []
        let service = SpatialDockMediaService.recoveryFixture({ track, _ in
            guard let track else { return }
            received.append(track)
            if bar.hasMediaControls { bar.updatePlayback(track) }
            else {
                bar.renderRail([], media: track, availableWidth: 900, activities: [.playing(track)],
                               musicPinned: true, icon: { _ in nil })
                bar.settle(immediate: true)
            }
        }, event: { _ in })
        func remote(_ playing: Bool, bundle: String = "com.tencent.QQMusicMac") -> MediaRemoteSnapshot {
            .init(title: "哪里来的好人", artist: "张靓颖", playing: playing, duration: 208, position: 31,
                  bundleIdentifier: bundle, appName: "QQ音乐", artworkData: nil,
                  updatedAt: ProcessInfo.processInfo.systemUptime)
        }
        let song = SpatialQQMusicPolicy.Playback(action: .pause, song: .init(title: "哪里来的好人", artist: "张靓颖"))
        let now = ProcessInfo.processInfo.systemUptime

        // QQ is playing: AX pause button, remote playing.
        service.recoveryFixtureReceiveRemote(remote(true))
        service.recoveryFixtureReceiveQQ(song, output: true, at: now)
        let pill = try XCTUnwrap(bar.subviews.flatMap { $0.subviews }.compactMap { $0 as? SpatialDockMediaPill }.first)
        let toggle = try XCTUnwrap(pill.subviews.compactMap { $0 as? NSButton }.dropFirst().first)
        XCTAssertEqual(service.recoveryFixtureQQTrack?.playing, true)
        XCTAssertEqual(toggle.accessibilityLabel(), L("暂停", "Pause"))

        // QQ pauses, but its AX strip still exposes the pause action.
        service.recoveryFixtureReceiveQQ(song, output: false, at: now + 1)
        service.recoveryFixtureReceiveRemote(remote(false))
        XCTAssertEqual(service.recoveryFixtureQQTrack?.playing, false)
        XCTAssertNil(service.recoveryFixtureSystemTrack, "QQ must not be duplicated as a system track")
        XCTAssertEqual(received.last?.playing, false)
        XCTAssertEqual(toggle.accessibilityLabel(), L("播放", "Play"))
        let animating = pill.layer?.sublayers?.filter { $0.animation(forKey: "spatialDock.playing") != nil } ?? []
        XCTAssertTrue(animating.isEmpty, "Paused equalizer must not keep animating")

        // Later AX reads that still claim playing stay corrected.
        service.recoveryFixtureReceiveQQ(song, output: false, at: now + 2)
        XCTAssertEqual(service.recoveryFixtureQQTrack?.playing, false)
        XCTAssertEqual(toggle.accessibilityLabel(), L("播放", "Play"))

        // QQ resumes: remote reports playing again and the AX pause action is honoured.
        service.recoveryFixtureReceiveRemote(remote(true))
        service.recoveryFixtureReceiveQQ(song, output: true, at: now + 3)
        XCTAssertEqual(service.recoveryFixtureQQTrack?.playing, true)
        XCTAssertEqual(toggle.accessibilityLabel(), L("暂停", "Pause"))

        // Another player's paused state must not pause QQ.
        service.recoveryFixtureReceiveRemote(remote(false, bundle: "com.google.Chrome"))
        service.recoveryFixtureReceiveQQ(song, output: true, at: now + 4)
        XCTAssertEqual(service.recoveryFixtureQQTrack?.playing, true)
    }
    #endif
}
