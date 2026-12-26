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

    func testLiveQQReadOnlyPlaybackMenuAndCoreAudioListener() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_QQ_MUSIC_READONLY"]=="1",
              #available(macOS 14.2,*), AXIsProcessTrusted() else {throw XCTSkip("Opt-in read-only QQ Music fixture")}
        guard let app=NSRunningApplication.runningApplications(withBundleIdentifier:SpatialMediaSource.qqMusic.bundleID).first else {
            throw XCTSkip("QQ Music not running")
        }
        let state=SpatialQQMusicMenu.readToggle(pid:app.processIdentifier)
        XCTAssertNotNil(state,"Installed app exposes an exact state-specific play/pause action")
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
        print("SPATIAL_QQ_READONLY ax_toggle=\(String(describing:state)) stopped_listener=true")
    }
}
