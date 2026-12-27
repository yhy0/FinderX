import AppKit
import ApplicationServices
import XCTest
@testable import FinderX

final class SpatialQQMusicTests: XCTestCase {
    func testVerifiedProviderAndMenuCommands() {
        XCTAssertEqual(SpatialMediaSource.qqMusic.bundleID,"com.tencent.QQMusicMac")
        XCTAssertEqual(SpatialMediaSource.qqMusic.title,"QQ 音乐")
        XCTAssertEqual(SpatialQQMusicPolicy.toggle(for:"播放"),.play)
        XCTAssertEqual(SpatialQQMusicPolicy.toggle(for:"暂停"),.pause)
        XCTAssertEqual(SpatialQQMusicPolicy.toggle(for:"暫停"),.pause)
        XCTAssertNil(SpatialQQMusicPolicy.toggle(for:"播放/暂停"))
        XCTAssertNil(SpatialQQMusicPolicy.toggle(for:"Play/Pause"))
        XCTAssertTrue(SpatialQQMusicPolicy.commandMatches(.toggle,title:"播放"))
        XCTAssertTrue(SpatialQQMusicPolicy.commandMatches(.toggle,title:"暂停"))
        XCTAssertTrue(SpatialQQMusicPolicy.commandMatches(.previous,title:"上一首"))
        XCTAssertTrue(SpatialQQMusicPolicy.commandMatches(.next,title:"下一首"))
        XCTAssertFalse(SpatialQQMusicPolicy.commandMatches(.next,title:"关闭窗口"))
        XCTAssertFalse(SpatialQQMusicPolicy.commandMatches(.seek(30),title:"播放"))
    }

    func testOnlyCorroboratedPlayingProducesGenericActivity() throws {
        XCTAssertNil(SpatialQQMusicPolicy.track(output:nil,action:.pause,previous:nil,now:10))
        XCTAssertNil(SpatialQQMusicPolicy.track(output:false,action:.pause,previous:nil,now:10))
        XCTAssertNil(SpatialQQMusicPolicy.track(output:true,action:nil,previous:nil,now:10))
        XCTAssertNil(SpatialQQMusicPolicy.track(output:true,action:.play,previous:nil,now:10))
        XCTAssertNil(SpatialQQMusicPolicy.track(output:false,action:.play,previous:nil,now:10))
        let playing=try XCTUnwrap(SpatialQQMusicPolicy.track(output:true,action:.pause,previous:nil,now:10))
        XCTAssertTrue(playing.playing)
        XCTAssertEqual(playing.title,SpatialMediaSource.qqMusic.title)
        XCTAssertTrue(playing.artist.isEmpty)
        XCTAssertNil(playing.artwork)
        XCTAssertNil(playing.duration);XCTAssertNil(playing.position)
        XCTAssertNil(playing.estimatedPosition(at:12))
        let same=SpatialQQMusicPolicy.track(output:true,action:.pause,previous:playing,now:50)
        XCTAssertEqual(same,playing,"Redundant signals cannot jump source priority")
        let paused=try XCTUnwrap(SpatialQQMusicPolicy.track(output:false,action:.play,previous:playing,now:13))
        XCTAssertFalse(paused.playing);XCTAssertEqual(paused.updatedAt,13)
        XCTAssertEqual(SpatialQQMusicPolicy.track(output:false,action:.play,previous:paused,now:100),paused,
                       "Activation cannot extend paused activity indefinitely")
        var state=SpatialMediaState();state.receive(paused,source:.qqMusic)
        XCTAssertEqual(state.active(now:19),paused)
        XCTAssertNil(state.active(now:22))
    }

    func testPreviousVerifiedSongSurvivesAudioDeviceTransition() throws {
        let song = SpatialQQMusicPolicy.Song(title: "Known song", artist: "Artist")
        let old = try XCTUnwrap(SpatialQQMusicPolicy.track(output: true, action: .pause, previous: nil, now: 1, song: song))
        let paused = old.settingPlayback(false, at: 2)
        let resumed = try XCTUnwrap(SpatialQQMusicPolicy.track(output: false, action: .pause, previous: paused, now: 3))
        XCTAssertTrue(resumed.playing)
        XCTAssertEqual(resumed.title, song.title)
        XCTAssertEqual(resumed.artist, song.artist)
        XCTAssertNil(SpatialQQMusicPolicy.track(output: false, action: .pause, previous: nil, now: 3), "Never invent unknown initial playback")
    }

    func testLabelledNativePlaybackStripDoesNotGuessFromOtherText() {
        let song = SpatialQQMusicPolicy.song(from: "歌曲名：夜色：序章 - Live - 歌手名：示例甲 / 示例乙")
        XCTAssertEqual(song?.title, "夜色：序章 - Live")
        XCTAssertEqual(song?.artist, "示例甲 / 示例乙")
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: "Song: North - South - Artist: Test")?.title, "North - South")
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: "Title: E - Artist: The Artist")?.artist, "The Artist")
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: "歌名：某某 - 歌手: 流浪歌手")?.artist, "流浪歌手")
        XCTAssertEqual(SpatialQQMusicPolicy.toggle(for: "暂停播放"), .pause)
        XCTAssertEqual(SpatialQQMusicPolicy.toggle(for: "继续播放"), .play)
        for other in ["精选歌单", "歌名 - 歌手", "播放控制栏", "歌曲名： - 歌手名：", "歌曲名：片段\n广告 - 歌手名：未知"] {
            XCTAssertNil(SpatialQQMusicPolicy.song(from: other))
        }
        XCTAssertNil(SpatialQQMusicPolicy.song(from: "歌曲名：" + String(repeating: "a", count: 4096) + " - 歌手名：b"))
    }

    func testQQ1112WebCardRequiresCorroboratedTitleAndArtist() {
        let title = "North - South: Live"
        let artist = "Example - Artist"
        let song = SpatialQQMusicPolicy.webSong(title: title, artist: artist, help: "\(title) - \(artist)")
        XCTAssertEqual(song, .init(title: title, artist: artist))
        XCTAssertNil(SpatialQQMusicPolicy.webSong(title: title, artist: "", help: title))
        XCTAssertNil(SpatialQQMusicPolicy.webSong(title: title, artist: artist, help: "Different - Artist"))
        XCTAssertNil(SpatialQQMusicPolicy.webSong(title: "", artist: artist, help: " - \(artist)"))
        XCTAssertNil(SpatialQQMusicPolicy.webSong(title: "A\nB", artist: artist, help: "A\nB - \(artist)"))
        XCTAssertNil(SpatialQQMusicPolicy.webSong(title: String(repeating: "x", count: 1025), artist: artist, help: "oversized"))
        XCTAssertTrue(SpatialQQMusicPolicy.webCardName("当前播放"))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardName("当前播放列表"))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardName("推荐歌曲"))
        XCTAssertTrue(SpatialQQMusicPolicy.webProgressName("播放进度"))
        XCTAssertFalse(SpatialQQMusicPolicy.webProgressName("进度"))
    }

    func testQQ1112WebCardRejectsAmbiguousOrIncompleteControlProof() {
        let song = SpatialQQMusicPolicy.Song(title: "A", artist: "B")
        let result = SpatialQQMusicPolicy.webPlayback(songs: [song], actions: [.pause], hasNext: true, hasProgress: true)
        XCTAssertEqual(result, .init(action: .pause, song: song))
        XCTAssertNil(SpatialQQMusicPolicy.webPlayback(songs: [], actions: [.pause], hasNext: true, hasProgress: true))
        XCTAssertNil(SpatialQQMusicPolicy.webPlayback(songs: [song, song], actions: [.pause], hasNext: true, hasProgress: true))
        XCTAssertNil(SpatialQQMusicPolicy.webPlayback(songs: [song], actions: [.play, .pause], hasNext: true, hasProgress: true))
        XCTAssertNil(SpatialQQMusicPolicy.webPlayback(songs: [song], actions: [.pause], hasNext: false, hasProgress: true))
        XCTAssertNil(SpatialQQMusicPolicy.webPlayback(songs: [song], actions: [.pause], hasNext: true, hasProgress: false))
    }

    func testQQ1112WebCardSearchIsBoundedToBottomStructuralContainers() {
        let window = CGRect(x: 284, y: 108, width: 1301, height: 798)
        XCTAssertTrue(SpatialQQMusicPolicy.webCardBounds(CGRect(x: 536, y: 743, width: 404, height: 131), window: window))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardBounds(CGRect(x: 536, y: 200, width: 404, height: 131), window: window))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardBounds(window, window: window))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardBounds(CGRect(x: 20, y: 743, width: 404, height: 131), window: window))
        XCTAssertFalse(SpatialQQMusicPolicy.webCardBounds(CGRect(x: 536, y: 743, width: 52, height: 52), window: window))
        for role in ["AXGroup", "AXWebArea", "AXScrollArea"] { XCTAssertTrue(SpatialQQMusicPolicy.webTraversalRole(role)) }
        for role in ["AXList", "AXOutline", "AXTable", "AXRow", "AXStaticText", "AXTextArea", "AXButton", "AXUnknown"] {
            XCTAssertFalse(SpatialQQMusicPolicy.webTraversalRole(role))
        }
    }

    func testQQ1112LateVerifiedMetadataReplacesPlaceholderAndStaleNativeSong() throws {
        var continuity = SpatialQQMusicPolicy.Continuity()
        let placeholder = try XCTUnwrap(continuity.resolve(.init(action: .pause), output: true, previous: nil, now: 1, keepsPaused: true))
        XCTAssertEqual(placeholder.title, SpatialMediaSource.qqMusic.title)
        XCTAssertTrue(placeholder.artist.isEmpty)
        let first = try XCTUnwrap(SpatialQQMusicPolicy.webSong(title: "First", artist: "Example", help: "First - Example"))
        let verified = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: first), output: true, previous: placeholder, now: 2, keepsPaused: true))
        XCTAssertEqual(verified.title, first.title)
        XCTAssertEqual(verified.artist, first.artist)
        // A torn/recreated card must not publish mixed metadata. Once the
        // matching help string arrives, it must replace the old native song.
        let torn = SpatialQQMusicPolicy.webSong(title: "Second", artist: "Example", help: "First - Example")
        XCTAssertNil(torn)
        XCTAssertEqual(continuity.resolve(.init(action: .pause, song: torn), output: true, previous: verified, now: 3, keepsPaused: true), verified)
        let next = try XCTUnwrap(SpatialQQMusicPolicy.webSong(title: "Second", artist: "New artist", help: "Second - New artist"))
        let recovered = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: next), output: true, previous: verified, now: 4, keepsPaused: true))
        XCTAssertEqual(recovered.title, next.title)
        XCTAssertEqual(recovered.artist, next.artist)
        XCTAssertTrue(recovered.playing)
    }

    func testNativeSingleAttributeTextAcceptsAttributedLabels() {
        let attributed = NSAttributedString(string: "歌曲名：测试 - 歌手名：示例")
        XCTAssertEqual(SpatialQQMusicControls.attributeText(attributed), attributed.string)
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: SpatialQQMusicControls.attributeText(attributed) ?? "")?.artist, "示例")
        XCTAssertEqual(SpatialQQMusicControls.attributeText("播放控制栏"), "播放控制栏")
        XCTAssertNil(SpatialQQMusicControls.attributeText(123))
    }

    func testPlaybackStripDiscoveryPrefersEdgesAndRestrictsNestedContent() {
        XCTAssertEqual(SpatialQQMusicPolicy.edgeOrder(count: 7, limit: 4), [6, 0, 5, 1])
        XCTAssertEqual(SpatialQQMusicPolicy.edgeOrder(count: 3, limit: 8), [2, 0, 1])
        XCTAssertEqual(SpatialQQMusicPolicy.edgeOrder(count: 1, limit: 8), [0])
        XCTAssertEqual(SpatialQQMusicPolicy.edgeOrder(count: 0, limit: 8), [])
        XCTAssertEqual(Array(SpatialQQMusicPolicy.playbackPanelOrder(count: 11, limit: 4)), [7, 6, 8, 5])
        XCTAssertEqual(SpatialQQMusicPolicy.playbackControlOrder(count: 9, limit: 5), [4, 1, 0, 2, 3])
        XCTAssertEqual(Set(SpatialQQMusicPolicy.playbackControlOrder(count: 9, limit: 32)), Set(0..<9))
        XCTAssertEqual(Set(SpatialQQMusicPolicy.playbackPanelOrder(count: 11, limit: 32)), Set(0..<11))
        XCTAssertTrue(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXLayoutArea", names: ["播放控制栏"]))
        XCTAssertTrue(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXPane", names: ["播放控制栏"]))
        XCTAssertTrue(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXGroup", names: ["播放控制栏"]))
        XCTAssertTrue(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXToolbar", names: [" Playback Controls "]))
        XCTAssertFalse(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXWebArea", names: ["Playback Controls"]))
        XCTAssertFalse(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXGroup", names: ["用户歌单"]))
        XCTAssertFalse(SpatialQQMusicPolicy.isPlaybackStrip(role: "AXGroup", names: ["其它播放控制栏"]))
        XCTAssertTrue(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: "AXPanel", names: ["播放控制栏"], verifiedMain: true))
        XCTAssertTrue(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: "AXUnknown", names: ["播放控制栏"], verifiedMain: true))
        XCTAssertTrue(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: nil, names: ["播放控制栏"], verifiedMain: true))
        XCTAssertFalse(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: "AXUnknown", names: ["播放控制栏"], verifiedMain: false))
        XCTAssertFalse(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: "AXWebArea", names: ["播放控制栏"], verifiedMain: true))
        XCTAssertFalse(SpatialQQMusicPolicy.isCompatiblePlaybackStrip(role: "AXUnknown", names: ["用户歌单"], verifiedMain: true))
        for role in ["AXGroup", "AXToolbar"] {
            XCTAssertTrue(SpatialQQMusicPolicy.allowsPlaybackWrapper(role: role))
        }
        for role in ["AXWebArea", "AXList", "AXTable", "AXOutline", "AXScrollArea", "AXButton"] {
            XCTAssertFalse(SpatialQQMusicPolicy.allowsPlaybackWrapper(role: role))
        }
        XCTAssertTrue(SpatialQQMusicPolicy.allowsSongLabel(role: "AXGroup"))
        XCTAssertTrue(SpatialQQMusicPolicy.allowsSongLabel(role: "AXStaticText"))
        XCTAssertTrue(SpatialQQMusicPolicy.allowsSongLabel(role: "AXButton"))
        XCTAssertFalse(SpatialQQMusicPolicy.allowsSongLabel(role: "AXList"))
        XCTAssertFalse(SpatialQQMusicPolicy.allowsSongLabel(role: "AXWebArea"))
        XCTAssertTrue(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: "AXUnknown"))
        XCTAssertTrue(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: nil))
        XCTAssertTrue(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: "AXText"))
        XCTAssertFalse(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: "AXWebArea"))
        XCTAssertFalse(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: "AXList"))
        XCTAssertFalse(SpatialQQMusicPolicy.allowsDirectPlaybackControl(role: "AXTable"))
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: "歌曲名称：测试一 - 歌手名称：甲")?.title, "测试一")
        XCTAssertEqual(SpatialQQMusicPolicy.song(from: "歌曲名稱：測試二 - 歌手名稱：乙")?.artist, "乙")
        XCTAssertNil(SpatialQQMusicPolicy.song(from: "测试一 - 甲"))
    }

    func testGaplessTrackChangeAndPlayPauseWithContinuousOutput() throws {
        var continuity = SpatialQQMusicPolicy.Continuity()
        let a = SpatialQQMusicPolicy.Song(title: "A", artist: "Artist")
        let b = SpatialQQMusicPolicy.Song(title: "B", artist: "Artist")
        let first = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: a), output: true, previous: nil, now: 1, keepsPaused: true))
        XCTAssertTrue(first.playing)
        let titleOnly = SpatialQQMusicPolicy.Playback(action: nil, song: b)
        XCTAssertNil(continuity.resolve(titleOnly, output: true, previous: nil, now: 1.2, keepsPaused: true))
        XCTAssertEqual(continuity.resolve(titleOnly, output: true, previous: first, now: 1.5, keepsPaused: true)?.title, "B")
        let next = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: b), output: true, previous: first, now: 2, keepsPaused: true))
        XCTAssertEqual(next.title, "B")
        XCTAssertNil(next.position)
        XCTAssertNil(next.duration)
        let paused = try XCTUnwrap(continuity.resolve(.init(action: .play, song: b), output: true, previous: next, now: 3, keepsPaused: true))
        XCTAssertFalse(paused.playing)
        XCTAssertEqual(continuity.resolve(.init(action: .play), output: false, previous: paused, now: 20, keepsPaused: true), paused)
        let resumed = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: b), output: nil, previous: paused, now: 21, keepsPaused: true))
        XCTAssertTrue(resumed.playing)
        XCTAssertEqual(resumed.artist, b.artist)
    }

    func testAcceptedCommandWaitsForLateButtonThenReconciles() throws {
        var continuity = SpatialQQMusicPolicy.Continuity()
        let song = SpatialQQMusicPolicy.Song(title: "A", artist: "B")
        let playing = SpatialQQMusicPolicy.Playback(action: .pause, song: song)
        let paused = SpatialQQMusicPolicy.Playback(action: .play, song: song)
        let initial = try XCTUnwrap(continuity.resolve(playing, output: true, previous: nil, now: 1, keepsPaused: true))
        continuity.accepted(.pause, at: 2)
        let optimistic = initial.settingPlayback(false, at: 2)
        XCTAssertTrue(continuity.awaitingConfirmation(playing.action, at: 2.1))
        XCTAssertEqual(continuity.resolve(playing, output: true, previous: optimistic, now: 2.1, keepsPaused: true), optimistic)
        XCTAssertFalse(continuity.awaitingConfirmation(paused.action, at: 2.2))
        XCTAssertEqual(continuity.resolve(paused, output: true, previous: optimistic, now: 2.2, keepsPaused: true), optimistic)
        // A failed resume must be corrected even if the audio object stays active.
        continuity.accepted(.play, at: 4)
        let resumed = optimistic.settingPlayback(true, at: 4)
        XCTAssertEqual(continuity.resolve(paused, output: true, previous: resumed, now: 4.6, keepsPaused: true)?.playing, false)
    }

    func testTransientAXAndAudioLossDoesNotRemoveOrPromotePlayer() throws {
        var continuity = SpatialQQMusicPolicy.Continuity()
        let a = SpatialQQMusicPolicy.Song(title: "First", artist: "Artist")
        let playing = try XCTUnwrap(continuity.resolve(.init(action: .pause, song: a), output: true, previous: nil, now: 1, keepsPaused: false))
        for (time, output) in [(2.0, false), (3, true), (5, false), (7, false)] {
            XCTAssertEqual(continuity.resolve(.init(), output: output, previous: playing, now: time, keepsPaused: false), playing)
        }
        let paused = try XCTUnwrap(continuity.resolve(.init(), output: false, previous: playing, now: 9, keepsPaused: false))
        XCTAssertFalse(paused.playing)
        XCTAssertEqual(paused.title, a.title)
        XCTAssertNil(continuity.resolve(.init(action: .play, song: a), output: false, previous: nil, now: 30, keepsPaused: false))
        XCTAssertEqual(continuity.resolve(.init(action: .play, song: a), output: false, previous: nil, now: 31, keepsPaused: true)?.playing, false)
    }

    func testAcceptedSkipRetriesLateMetadataOnlyUntilItChangesOrTimesOut() {
        let old = SpatialMediaTrack(source: .qqMusic, title: "A", artist: "B", playing: false,
                                    duration: nil, position: nil, updatedAt: 1)
        let same = SpatialQQMusicPolicy.Song(title: old.title, artist: old.artist)
        let next = SpatialQQMusicPolicy.Song(title: "New", artist: old.artist)
        var confirmation = SpatialQQMusicPolicy.TrackChangeConfirmation()
        XCTAssertFalse(confirmation.shouldRetry(song: nil, at: 1))
        confirmation.accepted(previous: old, at: 2)
        XCTAssertTrue(confirmation.shouldRetry(song: nil, at: 2.1))
        XCTAssertTrue(confirmation.shouldRetry(song: same, at: 2.4))
        XCTAssertTrue(confirmation.shouldRetry(song: same, at: 2.7))
        XCTAssertFalse(confirmation.shouldRetry(song: next, at: 2.8))
        XCTAssertFalse(confirmation.shouldRetry(song: nil, at: 2.9))
        confirmation.accepted(previous: old, at: 4)
        XCTAssertTrue(confirmation.shouldRetry(song: same, at: 4.9))
        XCTAssertFalse(confirmation.shouldRetry(song: same, at: 5))
        XCTAssertFalse(confirmation.shouldRetry(song: nil, at: 5.1))
    }

    func testLiveQQReadOnlyPlaybackMenuAndStrip() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_QQ_MUSIC_READONLY"] == "1" else {
            throw XCTSkip("Set FINDERX_QQ_MUSIC_READONLY=1 for the read-only QQ Music fixture")
        }
        guard AXIsProcessTrusted() else {
            throw XCTSkip("Accessibility trust is missing for the process running this fixture; no action was attempted")
        }
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:SpatialMediaSource.qqMusic.bundleID).first else {
            throw XCTSkip("QQ Music not running")
        }
        let state=SpatialQQMusicMenu.readToggle(pid:app.processIdentifier)
        XCTAssertNotNil(state,"Installed app exposes an exact state-specific play/pause action")
        let controls = SpatialQQMusicControls()
        let observation = controls.read(pid: app.processIdentifier)
        XCTAssertNotNil(observation.action)
        let previous = SpatialQQMusicMenu.isCommandAvailable(.previous, pid: app.processIdentifier)
        let next = SpatialQQMusicMenu.isCommandAvailable(.next, pid: app.processIdentifier)
        print("SPATIAL_QQ_READONLY labelled_song=\(observation.song != nil) ax_toggle=\(String(describing:state)) previous_enabled=\(previous) next_enabled=\(next)")
        controls.reset()
    }

    func testLiveQQReadOnlyMetadataRecovery() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_QQ_MUSIC_METADATA_READONLY"] == "1" else {
            throw XCTSkip("Opt-in read-only QQ Music metadata fixture")
        }
        guard AXIsProcessTrusted() else { throw XCTSkip("Accessibility trust missing; no action attempted") }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: SpatialMediaSource.qqMusic.bundleID).first else {
            throw XCTSkip("QQ Music not running")
        }
        let controls = SpatialQQMusicControls()
        defer { controls.reset() }
        // Actual production reader; never activate QQ, send a transport
        // command, record audio or print the user's track metadata.
        for attempt in 0..<2 {
            let start = ProcessInfo.processInfo.systemUptime
            let observation = controls.read(pid: app.processIdentifier)
            let elapsed = (ProcessInfo.processInfo.systemUptime - start) * 1000
            let hasTitle = observation.song.map { !$0.title.isEmpty } ?? false
            let hasArtist = observation.song.map { !$0.artist.isEmpty } ?? false
            print("SPATIAL_QQ_METADATA_READONLY attempt=\(attempt) title=\(hasTitle) artist=\(hasArtist) toggle=\(observation.action != nil) elapsedMs=\(elapsed)")
            XCTAssertTrue(hasTitle && hasArtist && observation.action != nil, "A live, exposed playback card must provide both verified metadata fields and state")
        }
    }

    func testLiveQQReadOnlyCoreAudioListener() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_QQ_MUSIC_READONLY"]=="1",
              #available(macOS 14.2,*) else { throw XCTSkip("Opt-in read-only CoreAudio listener") }
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:SpatialMediaSource.qqMusic.bundleID).first else {
            throw XCTSkip("QQ Music not running")
        }
        let queue=DispatchQueue(label:"qqmusic.live.readonly")
        let monitor=SpatialQQMusicAudioMonitor(queue:queue)
        let first=expectation(description:"Public process output listener initial callback")
        first.assertForOverFulfill=false
        // Nothing is played or controlled; only read the output property and
        // install/remove its notification listener on the real app's PID.
        monitor.start(pid:app.processIdentifier){output in
            print("SPATIAL_QQ_READONLY audio_output=\(String(describing:output))")
            first.fulfill()
        }
        wait(for:[first],timeout:2)
        monitor.stop();queue.sync{}
        print("SPATIAL_QQ_READONLY stopped_listener=true")
    }
}
