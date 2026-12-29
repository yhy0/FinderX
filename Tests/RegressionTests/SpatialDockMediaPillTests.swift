import AppKit
import QuartzCore
import XCTest
@testable import FinderX

/// Only synthetic records and local input. These tests never send a player
/// command, publish a media event, change the pointer or read a music library.
final class SpatialDockMediaPillTests: XCTestCase {
    func testMusicOpenTargetPriorityAndRecovery() {
        let running: [SpatialMediaSource] = [.music, .spotify]
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: .qqMusic, recent: .music, running: running,
                                                       frontmostBundleID: SpatialMediaSource.spotify.bundleID), .qqMusic)
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: nil, recent: .music, running: running,
                                                       frontmostBundleID: SpatialMediaSource.spotify.bundleID), .music)
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: nil, recent: .qqMusic, running: running,
                                                       frontmostBundleID: SpatialMediaSource.spotify.bundleID), .spotify)
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: nil, recent: .qqMusic, running: running,
                                                       frontmostBundleID: "unrelated.app"), .music)
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: nil, recent: .qqMusic, running: [], frontmostBundleID: nil), .qqMusic)
        XCTAssertEqual(SpatialMediaSource.openTarget(displayed: nil, recent: nil, running: [], frontmostBundleID: nil), .music)
    }

    private func song(_ title: String = "示例乐曲", source: SpatialMediaSource = .qqMusic) -> SpatialMediaTrack {
        SpatialMediaTrack(source: source, title: title, artist: "示例歌手", playing: true,
                          duration: source == .qqMusic ? nil : 180, position: source == .qqMusic ? nil : 45,
                          updatedAt: ProcessInfo.processInfo.systemUptime)
    }

    @MainActor
    private func player(in bar: SpatialDockBarView) -> SpatialDockMediaPill? {
        bar.subviews.flatMap(\.subviews).compactMap { $0 as? SpatialDockMediaPill }.first
    }

    @MainActor
    func testAccessibleMusicOpenAndActivityPressNeverTogglePlayback() throws {
        _=NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:1000,height:64))
        var released=false
        defer { if !released {bar.releaseResources()} }
        let longTitle="一首很长的音乐标题 — A long live performance recording"
        let longArtist="示例艺术家与合作者 — A long recording artist"
        let track=SpatialMediaTrack(source:.qqMusic,title:longTitle,artist:longArtist,playing:false,duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        bar.renderRail([],media:track,availableWidth:1000,activities:[.playing(track),.idle(.calendar)],musicPinned:true,icon:{_ in nil})
        bar.settle(immediate:true)
        var opens:[SpatialDockActivityKind]=[],commands:[SpatialMediaCommand]=[]
        bar.activityOpen={opens.append($0)};bar.mediaCommand={_,command in commands.append(command)}
        let pill=try XCTUnwrap(player(in:bar))
        let calendar=try XCTUnwrap(bar.subviews.flatMap(\.subviews).compactMap{$0 as? SpatialDockActivityPill}.first)
        XCTAssertEqual(pill.toolTip,"\(longTitle)\n\(longArtist)")
        XCTAssertEqual(pill.accessibilityLabel(),"\(longTitle), \(longArtist)")
        let open=try XCTUnwrap(pill.accessibilityCustomActions()?.first)
        XCTAssertTrue(pill.isAccessibilityElement())
        XCTAssertTrue(open.handler?() ?? false)
        XCTAssertTrue(calendar.isAccessibilityElement())
        XCTAssertTrue(calendar.accessibilityPerformPress())
        XCTAssertEqual(opens,[.music,.calendar]);XCTAssertTrue(commands.isEmpty)
        // A discarded view must no longer launch stale activities.
        bar.releaseResources();released=true
        XCTAssertFalse(open.handler?() ?? false);XCTAssertFalse(calendar.accessibilityPerformPress())
    }

    @MainActor
    func testUniversalUnknownPlayerIsReadOnlyAndKnownTargetTravelsWithControl() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: CGRect(x:0,y:0,width:230,height:46))
        defer { pill.releaseResources() }
        func track(_ bundle: String?) -> SpatialMediaTrack {
            .init(source:.system,title:"Fixture",artist:"Synthetic",playing:true,duration:120,
                  position:30,updatedAt:ProcessInfo.processInfo.systemUptime,appBundleID:bundle)
        }
        var sent: [(SpatialMediaTrack, SpatialMediaCommand)] = []
        pill.onCommand = { sent.append(($0,$1)) }
        pill.apply(track(nil),expanded:true)
        let buttons = pill.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 3)
        XCTAssertTrue(buttons.allSatisfy { !$0.isEnabled })
        buttons[0].performClick(nil)
        XCTAssertTrue(sent.isEmpty)
        let known = track("com.fixture.player")
        pill.apply(known,expanded:true)
        XCTAssertTrue(buttons.allSatisfy { $0.isEnabled })
        buttons[0].performClick(nil)
        XCTAssertEqual(sent.count,1)
        XCTAssertEqual(sent.first?.0.resolvedBundleID,known.resolvedBundleID)
        XCTAssertEqual(sent.first?.1,.previous)
    }

    /// Native, controlled, nonactivating fixture. No track or artist is read
    /// from a real player; only production pill geometry and typography render.
    @MainActor
    func testLiveLongMusicMetadataInBothAppearances() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_LIVE"]=="1",CGPreflightScreenCaptureAccess(),let screen=NSScreen.main else{throw XCTSkip("Opt-in controlled music fixture")}
        _=NSApplication.shared
        let size=CGSize(width:560,height:110),rect=CGRect(x:round(screen.frame.midX-280),y:round(screen.frame.midY-55),width:size.width,height:size.height)
        let panel=NSPanel(contentRect:rect,styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4);panel.hasShadow=false;panel.isOpaque=true;panel.ignoresMouseEvents=true
        panel.collectionBehavior=[.canJoinAllSpaces,.stationary]
        let root=NSView(frame:CGRect(origin:.zero,size:size));panel.contentView=root
        var pills:[SpatialDockMediaPill]=[]
        let title="一首很长的歌名 · A long live performance recording",artist="示例艺术家及合作者 · Record artist and guests"
        let track=SpatialMediaTrack(source:.qqMusic,title:title,artist:artist,playing:false,duration:nil,position:nil,updatedAt:ProcessInfo.processInfo.systemUptime)
        for (width,center,expanded,pinned) in [(CGFloat(108),CGFloat(70),false,false),(172,224,false,true),(230,437,true,false)] {
            let pill=SpatialDockMediaPill(frame:.zero);root.addSubview(pill);pills.append(pill)
            pill.apply(track,expanded:expanded,pinned:pinned)
            pill.place(baseCenter:center,center:center,width:width,immediate:true)
            XCTAssertEqual(pill.toolTip,"\(title)\n\(artist)")
        }
        defer {for pill in pills {pill.releaseResources()};panel.orderOut(nil);panel.close()}
        panel.orderFrontRegardless()
        for (name,appearance,bg) in [("light",NSAppearance.Name.aqua,CGFloat(0.95)),("dark",.darkAqua,CGFloat(0.15))] {
            panel.appearance=NSAppearance(named:appearance);panel.backgroundColor=NSColor(calibratedWhite:bg,alpha:1)
            RunLoop.main.run(until:Date().addingTimeInterval(0.25))
            let region="\(Int(rect.minX)),\(Int(screen.frame.maxY-rect.maxY)),\(Int(rect.width)),\(Int(rect.height))"
            let task=Process();task.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture");task.arguments=["-x","-R",region,"/tmp/finderx-music-long-metadata-\(name).png"]
            try task.run();task.waitUntilExit();XCTAssertEqual(task.terminationStatus,0)
        }
        print("SPATIAL_DOCK_LONG_METADATA_QA compact/detail/expanded full tooltip, light/dark")
    }

    @MainActor
    func testMusicStyleChangesRealRailWidthIndependentlyOfPinning() throws {
        _ = NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:1000,height:64))
        defer { bar.releaseResources() }
        let track=song()
        var preferences=SpatialDockActivityPreferences()
        func render(width:CGFloat=1000) throws -> CGFloat {
            let selected=SpatialDockActivityPolicy.select([.playing(track)],preferences:preferences)
            bar.renderRail([],media:track,availableWidth:width,activities:selected,musicPinned:preferences.prefersDetailedMusic,icon:{_ in nil})
            bar.settle(immediate:true)
            XCTAssertEqual(bar.displayedMediaSource,.qqMusic)
            return try XCTUnwrap(player(in:bar)).frame.width
        }
        XCTAssertEqual(try render(),SpatialDockRailLayout.mediaSmall)
        preferences.musicStyle = .detailed
        XCTAssertEqual(try render(),SpatialDockRailLayout.mediaPinned)
        XCTAssertTrue(preferences.pinned.isEmpty)
        XCTAssertEqual(try render(width:420),SpatialDockRailLayout.mediaSmall)
        XCTAssertTrue(preferences.pin(.music))
        preferences.musicStyle = .compact
        XCTAssertEqual(try render(),SpatialDockRailLayout.mediaSmall)
        preferences.musicStyle = .automatic
        XCTAssertEqual(try render(),SpatialDockRailLayout.mediaPinned)
    }

    @MainActor
    func testPinnedPlayerKeepsOneViewAndCorrectlyCentersAllControls() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 1000, height: 64))
        defer { bar.releaseResources() }
        func render(_ track: SpatialMediaTrack?, width: CGFloat = 1000) {
            bar.renderRail([], media: track, availableWidth: width, activities: [track.map(SpatialDockActivitySnapshot.playing) ?? .idle(.music)],
                           musicPinned: true, icon: { _ in nil })
            bar.settle(immediate: true)
        }
        render(nil)
        XCTAssertNil(player(in: bar))
        let first = song()
        render(first)
        let pill = try XCTUnwrap(player(in: bar))
        XCTAssertEqual(pill.frame.width, SpatialDockRailLayout.mediaPinned)
        XCTAssertEqual(pill.frame.midY, SpatialDockMagnification.baseHeight / 2)
        let buttons = pill.subviews.compactMap { $0 as? NSButton }
        XCTAssertEqual(buttons.count, 3)
        let labels = pill.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }
        XCTAssertEqual(labels.map(\.stringValue), [first.title, first.artist])
        XCTAssertEqual(labels.first?.superview?.alphaValue, 1)
        let toggle = try XCTUnwrap(buttons.dropFirst().first)
        XCTAssertFalse(toggle.isHidden)
        XCTAssertEqual(toggle.frame.midY, pill.bounds.midY)
        let frame = pill.frame
        let wave = pill.layer?.sublayers?.filter { $0.animation(forKey: "spatialDock.playing") != nil } ?? []
        if !FinderMotion.shouldReduceMotion {
            XCTAssertEqual(wave.count, 5)
            XCTAssertTrue(pill.layer?.sublayers?.contains { $0.animation(forKey: "dock.vinyl") != nil } == true)
        }
        bar.updatePlayback(first.settingPlayback(false, at: first.updatedAt + 3))
        XCTAssertEqual(toggle.accessibilityLabel(), L("播放", "Play"))
        XCTAssertTrue(wave.allSatisfy { $0.animation(forKey: "spatialDock.playing") == nil })
        XCTAssertFalse(pill.layer?.sublayers?.contains { $0.animation(forKey: "dock.vinyl") != nil } == true)
        let next = song("Updated without a sound-device transition")
        bar.updatePlayback(next)
        XCTAssertEqual(labels.first?.stringValue, next.title)
        XCTAssertEqual(toggle.accessibilityLabel(), L("暂停", "Pause"))
        XCTAssertEqual(pill.frame, frame)
        XCTAssertTrue(player(in: bar) === pill)
        render(nil)
        XCTAssertNil(player(in: bar))
        XCTAssertNil(pill.superview)
        XCTAssertNil(bar.displayedMediaSource)
        render(next, width: 420)
        let resumed = try XCTUnwrap(player(in: bar))
        XCTAssertFalse(resumed === pill)
        XCTAssertEqual(resumed.frame.width, SpatialDockRailLayout.mediaSmall)
        render(next, width: 300)
        XCTAssertNil(player(in: bar))
        XCTAssertTrue(wave.allSatisfy { $0.animationKeys()?.isEmpty ?? true })
    }

    @MainActor
    func testPinnedMusicWithoutTrackReleasesSlotAndReturnsWhenMetadataArrives() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 1000, height: 64))
        defer { bar.releaseResources() }
        var prefs=SpatialDockActivityPreferences()
        XCTAssertTrue(prefs.pin(.music))
        XCTAssertTrue(prefs.pin(.pressure))
        let pressure=SpatialDockActivitySnapshot.idle(.pressure)
        let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"Transfer",detail:"1 file",symbol:"arrow.right")
        let hint=SpatialDockActivitySnapshot(kind:.music,title:SpatialMediaSource.system.title,detail:"Waiting",symbol:"music.note",active:false)
        let track=song()
        for limit in [1,2] {
            let chosen=SpatialDockActivityPolicy.select([hint,pressure,transfer],preferences:prefs,limit:limit)
            XCTAssertFalse(chosen.contains(where:{$0.kind == .music}))
            XCTAssertEqual(SpatialDockActivityPolicy.select([hint,pressure],preferences:prefs,limit:limit,includeAutomatic:false).map(\.kind),[.pressure])
            XCTAssertTrue(prefs.pinned.contains(.music), "Hide presentation, not the user's preference")
        }
        XCTAssertEqual(Set(SpatialDockActivityPolicy.select([hint,pressure,transfer],preferences:prefs).map(\.kind)),[.pressure,.transfer])
        XCTAssertEqual(Set(SpatialDockActivityPolicy.select([.playing(track),pressure,transfer],preferences:prefs).map(\.kind)),[.music,.pressure])
        // A paused verified track remains available to its pin; a running
        // source hint and a title-less waiting placeholder do not.
        let paused=track.settingPlayback(false,at:track.updatedAt+1)
        XCTAssertTrue(SpatialDockActivityPolicy.select([.playing(paused),pressure],preferences:prefs).contains(where:{$0.kind == .music}))
        bar.renderRail([],media:nil,availableWidth:1000,activities:[hint,pressure,transfer],musicPinned:true,icon:{_ in nil})
        bar.settle(immediate:true)
        XCTAssertNil(player(in:bar));XCTAssertFalse(bar.visibleActivityKinds.contains(.music))
        XCTAssertEqual(bar.visibleActivityKinds,[.pressure,.transfer])
        let idleWidth=bar.activityDesiredWidth
        bar.renderRail([],media:track,availableWidth:1000,activities:[.playing(track),pressure],musicPinned:true,icon:{_ in nil})
        bar.settle(immediate:true)
        let pill=try XCTUnwrap(player(in:bar))
        XCTAssertTrue(bar.visibleActivityKinds.contains(.music))
        XCTAssertEqual(try XCTUnwrap(bar.activityFrames[.music]).width,SpatialDockRailLayout.mediaPinned,accuracy:1)
        bar.updatePlayback(paused)
        XCTAssertTrue(player(in:bar) === pill)
        XCTAssertFalse(bar.updateExistingActivityContent(media:nil,availableWidth:1000,requestedActivities:[hint,pressure,transfer],musicPinned:true),
                       "Membership change cannot be swallowed by content-only updates")
        bar.renderRail([],media:nil,availableWidth:1000,activities:[hint,pressure,transfer],musicPinned:true,icon:{_ in nil})
        bar.settle(immediate:true)
        XCTAssertNil(player(in:bar));XCTAssertNil(pill.superview)
        XCTAssertFalse(bar.hasMediaControls)
        XCTAssertEqual(bar.activityDesiredWidth,idleWidth)
        XCTAssertEqual(bar.visibleActivityKinds,[.pressure,.transfer])
        // A stale tick must not recreate the removed pill.
        bar.updatePlayback(track)
        XCTAssertNil(player(in:bar))
        bar.renderRail([],media:track,availableWidth:1000,activities:[.playing(track),pressure],musicPinned:true,icon:{_ in nil})
        bar.settle(immediate:true)
        XCTAssertNotNil(player(in:bar))
        XCTAssertTrue(prefs.pinned.contains(.music))
    }

    @MainActor
    func testPinnedLongTitleGentlyRevealsAndClearsWhenPlaybackPauses() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: .zero)
        defer { pill.releaseResources() }
        let track = song("A very long verified local track title with many distinct words")
        pill.apply(track, expanded: false, pinned: true)
        pill.place(baseCenter: 100, center: 100, width: SpatialDockRailLayout.mediaPinned, immediate: true)
        let title = try XCTUnwrap(pill.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(title.stringValue, track.title)
        if !FinderMotion.shouldReduceMotion {
            XCTAssertNotNil(title.layer?.animation(forKey: "dock.titleReveal"))
        }
        pill.apply(track.settingPlayback(false, at: track.updatedAt + 1), expanded: false, pinned: true)
        XCTAssertNil(title.layer?.animation(forKey: "dock.titleReveal"))
        XCTAssertEqual(title.stringValue, track.title)
        pill.apply(nil, expanded: false, pinned: true)
        XCTAssertEqual(title.stringValue, L("播放器", "Music"))
        XCTAssertFalse(pill.layer?.sublayers?.contains { $0.animation(forKey: "spatialDock.playing") != nil } ?? true)
    }

    @MainActor
    func testSeekCommitsOnceWhileUnknownQQTimelineNeverSeeks() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: .zero)
        defer { pill.releaseResources() }
        var sent: [SpatialMediaCommand] = []
        pill.onCommand = { _, command in sent.append(command) }
        pill.apply(song(), expanded: true)
        pill.place(baseCenter: 115, center: 115, width: 230, immediate: true)
        for button in pill.subviews.compactMap({ $0 as? NSButton }) {
            XCTAssertEqual(button.frame.midY, pill.bounds.midY)
        }
        let start = CGPoint(x: pill.frame.minX + 54, y: pill.frame.minY + 5)
        let end = CGPoint(x: pill.frame.maxX + 10, y: start.y)
        pill.beginPress(at: start)
        XCTAssertFalse(pill.isScrubbing)
        XCTAssertFalse(pill.endPress(at: start))
        pill.apply(song(source: .music), expanded: true)
        pill.beginPress(at: start)
        XCTAssertTrue(pill.isScrubbing)
        for _ in 0..<10 { pill.updateScrub(at: end) }
        XCTAssertTrue(sent.isEmpty)
        XCTAssertTrue(pill.endPress(at: end))
        XCTAssertFalse(pill.endPress(at: end))
        XCTAssertEqual(sent, [.seek(180)])
        pill.beginPress(at: start)
        pill.apply(song("Another Track", source: .music), expanded: true)
        XCTAssertFalse(pill.endPress(at: end))
        XCTAssertEqual(sent, [.seek(180)])
    }

    @MainActor
    func testPendingSeekSurvivesCapsuleResizeUntilPlayerAcknowledges() throws {
        _ = NSApplication.shared
        let pill = SpatialDockMediaPill(frame: .zero)
        defer { pill.releaseResources() }
        let track = song(source: .music).settingPlayback(false, at: ProcessInfo.processInfo.systemUptime)
        pill.apply(track, expanded: true)
        pill.place(baseCenter: 115, center: 115, width: 230, immediate: true)
        let progress = try XCTUnwrap(pill.layer?.sublayers?.first { $0.name == "dock.mediaTimeline" })
        let fill = try XCTUnwrap(progress.sublayers?.first { $0.name == "dock.mediaElapsed" })
        func fraction() -> CGFloat { fill.bounds.width / progress.bounds.width }
        func point(_ fraction: CGFloat) -> CGPoint {
            CGPoint(x: pill.frame.minX + progress.frame.minX + progress.frame.width * fraction,
                    y: pill.frame.minY + progress.frame.midY)
        }
        var sent: [SpatialMediaCommand] = []
        pill.onCommand = { _, command in sent.append(command) }
        pill.beginPress(at: point(0.7))
        XCTAssertTrue(pill.endPress(at: point(0.7)))
        XCTAssertEqual(fraction(), 0.7, accuracy: 0.005)
        XCTAssertEqual(sent.count, 1)
        pill.apply(track, expanded: false, pinned: true)
        pill.place(baseCenter: 100, center: 100, width: 172, immediate: true)
        XCTAssertEqual(fraction(), 0.7, accuracy: 0.005, "Hover collapse must not restore a stale position while waiting for the player")
        let confirmed = SpatialMediaTrack(source: .music, title: track.title, artist: track.artist, playing: false,
                                         duration: 180, position: 135, updatedAt: track.updatedAt + 1)
        pill.apply(confirmed, expanded: false, pinned: true)
        XCTAssertEqual(fraction(), 0.75, accuracy: 0.005)
        XCTAssertEqual(sent.count, 1)
    }

    @MainActor
    func testLivePlayerBodyOpensDisplayedQQSourceWithoutTransportCommand() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native nonactivating rail fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let bar = panel.bar
        var opened: [SpatialMediaSource?] = [], commands: [SpatialMediaCommand] = []
        bar.activityOpen = { kind in if kind == .music { opened.append(bar.displayedMediaSource) } }
        bar.mediaCommand = { _,command in commands.append(command) }
        func clickBody() throws {
            RunLoop.main.run(until: Date().addingTimeInterval(0.28))
            let frame = try XCTUnwrap(bar.activityFrame)
            let point = CGPoint(x:frame.minX+18,y:frame.midY)
            for type in [NSEvent.EventType.leftMouseDown,.leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with:type,location:bar.convert(point,to:nil),modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0))
                panel.panel.sendEvent(event)
            }
        }
        panel.renderRail([],media:song(),on:screen,musicPinned:true,icon:{_ in nil})
        try clickBody()
        let hint=SpatialDockActivitySnapshot(kind:.music,title:SpatialMediaSource.qqMusic.title,detail:"Waiting",symbol:"music.note",active:false)
        panel.renderRail([],media:nil,on:screen,activities:[hint],musicPinned:true,icon:{_ in nil})
        XCTAssertNil(bar.activityFrames[.music])
        XCTAssertNil(player(in:bar))
        XCTAssertFalse(panel.panel.isVisible)
        panel.renderRail([],media:song(),on:screen,musicPinned:true,icon:{_ in nil})
        try clickBody()
        XCTAssertEqual(opened,[.qqMusic,.qqMusic])
        XCTAssertTrue(commands.isEmpty)
    }

    @MainActor
    func testLivePlayerClicksDuringHoverAndRailAlignment() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"] == "1" else {
            throw XCTSkip("Opt-in native nonactivating rail fixture")
        }
        _ = NSApplication.shared
        let screen = try XCTUnwrap(NSScreen.main)
        let panel = SpatialDockPanel(displayID: try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let bar = panel.bar
        let app = SpatialDockRailItem.dynamic(.init(pid: 90001, windows: []), name: "Fixture")
        let trash = SpatialDockRailItem(id: .trash, section: .resources, title: "Trash")
        var actions: [SpatialMediaCommand] = [], opens: [SpatialDockActivityKind] = []
        bar.mediaCommand = { _, action in actions.append(action) }
        bar.activityOpen = { opens.append($0) }
        let track = song()
        panel.renderRail([app, trash], media: track, on: screen, musicPinned: true, icon: { _ in nil })
        RunLoop.main.run(until: Date().addingTimeInterval(0.26))
        let pill = try XCTUnwrap(player(in: bar))
        let controls = pill.subviews.compactMap { $0 as? NSButton }
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: bar.convert(point, to: nil), modifierFlags: [],
                timestamp: CACurrentMediaTime(), windowNumber: panel.panel.windowNumber, context: nil,
                eventNumber: 0, clickCount: 1, pressure: 0))
        }
        func click(_ point: CGPoint) throws {
            panel.panel.sendEvent(try event(.leftMouseDown, point))
            panel.panel.sendEvent(try event(.leftMouseUp, point))
        }
        func checkFrames(_ expected: CGFloat, movingFrom point: CGPoint? = nil) throws {
            let start = CACurrentMediaTime()
            let deadline = Date().addingTimeInterval(0.8)
            repeat {
                RunLoop.main.run(until: Date().addingTimeInterval(0.015))
                if let point {
                    let dx = min(60, (CACurrentMediaTime() - start) * 400)
                    bar.mouseMoved(with: try event(.mouseMoved, CGPoint(x: point.x + dx, y: point.y)))
                }
                let frame = try XCTUnwrap(bar.activityFrame)
                let icons = bar.presentationIconFrames
                let left = try XCTUnwrap(icons.first), right = try XCTUnwrap(icons.last)
                XCTAssertGreaterThan(frame.minX - left.maxX, 4)
                XCTAssertGreaterThan(right.minX - frame.maxX, 4)
                XCTAssertEqual(frame.midY, SpatialDockMagnification.baseHeight / 2, accuracy: 1)
                if abs(frame.width - expected) < 0.2 { break }
            } while Date() < deadline
            XCTAssertEqual(pill.visibleFrame.width, expected, accuracy: 1)
        }
        let rest = try XCTUnwrap(bar.activityFrame)
        let toggle = CGPoint(x: rest.maxX - 20, y: rest.midY)
        bar.mouseMoved(with: try event(.mouseMoved, toggle))
        RunLoop.main.run(until: Date().addingTimeInterval(0.22))
        XCTAssertFalse(bar.isActivityExpanded)
        try click(toggle)
        XCTAssertEqual(actions, [.toggle])
        bar.updatePlayback(track.settingPlayback(false, at: track.updatedAt + 1))
        XCTAssertTrue(player(in: bar) === pill)
        bar.mouseMoved(with: try event(.mouseMoved, CGPoint(x: rest.midX, y: rest.midY)))
        try checkFrames(SpatialDockRailLayout.mediaLarge)
        RunLoop.main.run(until: Date().addingTimeInterval(0.08))
        let wide = try XCTUnwrap(bar.activityFrame)
        for button in controls {
            let p = CGPoint(x: wide.minX + button.frame.midX, y: wide.midY)
            try click(p)
        }
        XCTAssertEqual(actions, [.toggle, .previous, .toggle, .next])
        XCTAssertTrue(opens.isEmpty)
        let neighbor = try XCTUnwrap(bar.presentationIconFrames.last)
        let crossing = CGPoint(x: neighbor.midX, y: neighbor.midY)
        bar.mouseMoved(with: try event(.mouseMoved, crossing))
        try checkFrames(SpatialDockRailLayout.mediaPinned, movingFrom: crossing)
        RunLoop.main.run(until: Date().addingTimeInterval(0.18))
        bar.prepareForScopeChange()
        try checkFrames(SpatialDockRailLayout.mediaPinned)
        if !FinderMotion.shouldReduceMotion {
            let appFrame = try XCTUnwrap(bar.presentationIconFrames.first)
            bar.mouseMoved(with: try event(.mouseMoved, CGPoint(x: appFrame.midX, y: appFrame.midY)))
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))
            XCTAssertTrue(bar.magnifying)
            let displaced = try XCTUnwrap(bar.activityFrame)
            let button = CGPoint(x: displaced.maxX - 20, y: displaced.midY)
            let hit = panel.panel.convertPoint(toScreen: bar.convert(button, to: nil))
            bar.mouseMoved(with: try event(.mouseMoved, button))
            RunLoop.main.run(until: Date().addingTimeInterval(0.25))
            XCTAssertFalse(bar.magnifying)
            XCTAssertFalse(bar.isActivityExpanded)
            let target = bar.convert(panel.panel.convertPoint(fromScreen: hit), from: nil)
            let settled = try XCTUnwrap(bar.activityFrame)
            XCTAssertEqual(settled.maxX - 20, target.x, accuracy: 1)
            for rect in bar.presentationIconFrames { XCTAssertEqual(rect.width, SpatialDockMagnification.iconSide, accuracy: 1) }
            try click(target)
            XCTAssertEqual(actions, [.toggle, .previous, .toggle, .next, .toggle])
            bar.prepareForScopeChange()
        }
        let commandCount = actions.count
        let beforeHide=try XCTUnwrap(bar.activityFrames[.music])
        let press=CGPoint(x:beforeHide.minX+18,y:beforeHide.midY)
        panel.panel.sendEvent(try event(.leftMouseDown,press))
        panel.renderRail([app, trash], media: nil, on: screen, activities: [.idle(.music)], musicPinned: true, icon: { _ in nil })
        RunLoop.main.run(until: Date().addingTimeInterval(0.26))
        panel.panel.sendEvent(try event(.leftMouseUp,press))
        XCTAssertNil(bar.activityFrames[.music])
        XCTAssertNil(player(in:bar))
        XCTAssertTrue(opens.isEmpty)
        XCTAssertEqual(actions.count, commandCount)
    }

    #if DEBUG
    @MainActor
    func testPlaybackUpdatesAndViewRelease() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_PERF"] == "1" else {
            throw XCTSkip("Opt-in local playback update and release benchmark")
        }
        _ = NSApplication.shared
        var costs: [Double] = []
        let app = SpatialDockRailItem.dynamic(.init(pid: 90001, windows: []), name: "Fixture")
        let start = try XCTUnwrap(MotionLabResourceSample.read())
        for cycle in 0..<24 {
            weak var released: SpatialDockMediaPill?
            autoreleasepool {
                let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 1000, height: 64))
                let initial = song()
                bar.renderRail([app], media: initial, availableWidth: 1000, activities: [.playing(initial), .idle(.calendar)],
                               musicPinned: true, icon: { _ in nil })
                bar.settle(immediate: true)
                released = player(in: bar)
                XCTAssertNotNil(released)
                for i in 0..<20 {
                    let track = song("Track \(i/4)", source: cycle.isMultiple(of: 2) ? .qqMusic : .music)
                        .settingPlayback(i % 4 != 1, at: ProcessInfo.processInfo.systemUptime)
                    let t = CACurrentMediaTime()
                    bar.updatePlayback(track)
                    costs.append((CACurrentMediaTime() - t) * 1000)
                }
                XCTAssertTrue(released === player(in: bar))
                bar.releaseResources()
                bar.settle(immediate: true)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
            XCTAssertNil(released, "An old player survived a full rail teardown")
        }
        let end = try XCTUnwrap(MotionLabResourceSample.read())
        costs.sort()
        print(String(format: "SPATIAL_MEDIA_PERF local updates %d P50 %.3fms P95 %.3fms max %.3fms footprint %.2f->%.2f MiB",
                     costs.count, costs[costs.count/2], costs[costs.count*95/100], costs.last ?? 0,
                     start.footprintMiB, end.footprintMiB))
    }
    #endif
}
