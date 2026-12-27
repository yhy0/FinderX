import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockRailTests: XCTestCase {
    func testNativeFallbackOnlyForCurrentUnsuccessfulPrimaryAppOpen() {
        for result: SpatialDockPinnedHereResult in [.unavailable,.moveUnavailable,.notCreatedHere,.fullscreenOnly] {
            XCTAssertTrue(SpatialDockNativeFallbackPolicy.shouldOpen(for:result,current:true))
            XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for:result,current:false), "Never switch for a superseded interaction")
        }
        for result: SpatialDockPinnedHereResult in [.focused,.movedHere,.createdHere,.contextChanged] {
            XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for:result,current:true), "No duplicate reopen after progress or cancellation")
        }
        let index = SpatialDockWindowIndex()
        let old = index.beginInteraction()
        XCTAssertTrue(SpatialDockNativeFallbackPolicy.shouldOpen(for:.unavailable,current:index.isInteractionCurrent(old)))
        // The controller invalidates before issuing its native open.
        _ = index.beginInteraction()
        XCTAssertFalse(SpatialDockNativeFallbackPolicy.shouldOpen(for:.moveUnavailable,current:index.isInteractionCurrent(old)),
                       "Late completion cannot trigger a second native desktop switch")
    }

    private func app(_ path: String, _ label: String, bundle: String? = nil) -> SpatialDockPin {
        SpatialDockPin.make(url:URL(fileURLWithPath:path),kind:.application,title:label,bundleID:bundle)!
    }
    private func folder(_ path:String)->SpatialDockPin {
        SpatialDockPin.make(url:URL(fileURLWithPath:path,isDirectory:true),kind:.folder)!
    }
    private func group(_ pid:pid_t,_ id:UInt32)->SpatialDockAppGroup {
        SpatialDockAppGroup(pid:pid,windows:[SpatialDockWindow(id:id,pid:pid,bounds:CGRect(x:10,y:10,width:500,height:300))])
    }

    func testNativeImportSeparatesFixedApplicationsAndFoldersRejectsMalformed() {
        func tile(_ url:String,_ type:String="file-tile",_ label:String="Demo")->[String:Any] {
            ["tile-type":type,"tile-data":["file-data":["_CFURLString":url],"file-label":label,"bundle-identifier":"com.example.demo"]]
        }
        let value=SpatialDockNativePins.parse(apps:[
            tile("file:///Applications/Studio%20Demo.app"),tile("/Applications/Studio Demo.app"),
            tile("https://example.com/Fake.app"),tile("/tmp/ordinary.txt"),["tile-type":"spacer-tile"]
        ],others:[tile("file:///Users/sample/Downloads/","directory-tile","Downloads"),
                   tile("file:///Users/sample/project.pdf","file-tile","PDF")],includeFinder:true)
        XCTAssertEqual(value.map(\.kind),[.application,.application,.folder,.file])
        XCTAssertEqual(value[1].path,"/Applications/Studio Demo.app")
        XCTAssertEqual(value[1].bundleID,"com.example.demo")
        XCTAssertEqual(value[2].title,"Downloads")
    }

    func testIndependentPinStoreImportsOnceAndEmptyDoesNotReset() throws {
        let suite="FinderX.SpatialDockPinsFixture.\(UUID())"
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer { defaults.removePersistentDomain(forName:suite) }
        let store=SpatialDockPinsStore(defaults:defaults)
        var imports=0
        func importFixture()->[SpatialDockPin] { imports += 1; return [app("/Applications/A.app","A"),folder("/Users/sample/Downloads")] }
        XCTAssertEqual(store.loadOrImport(persist:false,importer:importFixture).count,2)
        XCTAssertNil(defaults.object(forKey:SpatialDockPinsStore.key))
        XCTAssertEqual(store.loadOrImport(persist:true,importer:importFixture).count,2)
        XCTAssertEqual(store.loadOrImport(persist:true,importer:importFixture).count,2)
        XCTAssertEqual(imports,2)
        store.save([])
        XCTAssertEqual(store.loadOrImport(persist:true,importer:importFixture),[])
        XCTAssertEqual(imports,2)
    }

    func testPinMixedWindowsDedupAndKeepGlobalAnchors() {
        let fixed=app("/Applications/A.app","A",bundle:"app.a")
        let pins=[fixed,app("/Applications/Z.app","Z"),folder("/Users/sample/Downloads")]
        let apps=[SpatialDockAppDescriptor(pid:10,path:"/Applications/A.app",title:"A",bundleID:"app.a"),
                  SpatialDockAppDescriptor(pid:20,path:"/Applications/B.app",title:"B")]
        let screen1=SpatialDockRailPolicy.compose(pins:pins,groups:[group(10,1),group(20,2)],applications:apps)
        let screen2=SpatialDockRailPolicy.compose(pins:pins,groups:[group(10,3)],applications:apps)
        let screen3=SpatialDockRailPolicy.compose(pins:pins,groups:[],applications:apps)
        XCTAssertEqual(screen1.map(\.id),[fixed.id,pins[1].id,.process(20),pins[2].id,.trash])
        XCTAssertEqual(screen1.first?.group?.windows.map(\.id),[1])
        XCTAssertEqual(screen2.first?.group?.windows.map(\.id),[3])
        XCTAssertNil(screen3.first?.group)
        XCTAssertEqual(screen3.first?.indicator,.elsewhere)
        XCTAssertEqual(screen3[1].indicator,.none)
        XCTAssertEqual(screen3.last?.id,.trash)
        let relocated=[SpatialDockAppDescriptor(pid:10,path:"/Applications/Relocated.app",title:"A",bundleID:"app.a")]
        XCTAssertEqual(SpatialDockRailPolicy.compose(pins:[fixed],groups:[group(10,3)],applications:relocated).count,2)
    }

    func testFullscreenSectionIsGlobalDistinctFromNormalAndRetainedInOverflow() {
        let pin = app("/Applications/A.app", "A", bundle: "app.a")
        let apps = [SpatialDockAppDescriptor(pid: 10, path: pin.path, title: "A", bundleID: "app.a"),
                    SpatialDockAppDescriptor(pid: 20, path: nil, title: "B")]
        let fullscreen = [group(10, 100), group(20, 200)]
        let one = SpatialDockRailPolicy.compose(pins: [pin], groups: [group(10, 1), .init(pid: 20, windows: [])], applications: apps, fullscreenGroups: fullscreen)
        let two = SpatialDockRailPolicy.compose(pins: [pin], groups: [], applications: apps, fullscreenGroups: fullscreen)
        XCTAssertEqual(one.map(\.id), [pin.id, .fullscreen(10), .fullscreen(20), .trash])
        XCTAssertEqual(two.map(\.id), one.map(\.id))
        XCTAssertEqual(one.first?.group?.windows.map(\.id), [1])
        XCTAssertNil(two.first?.group)
        XCTAssertEqual(one.filter(\.isFullscreen).map { $0.group?.windows.first?.id }, [100, 200])
        XCTAssertTrue(one.filter(\.isFullscreen).allSatisfy { $0.indicator == .elsewhere })
        XCTAssertTrue(one.filter(\.isFullscreen).allSatisfy { $0.displayTitle != $0.title })
        let bounded = SpatialDockRailPolicy.bounded(one, capacity: 3)
        XCTAssertEqual(Set(bounded.shown.filter { $0.id != .overflow }.map(\.id) + bounded.overflow.map(\.id)), Set(one.map(\.id)))
        XCTAssertTrue(bounded.overflow.contains { $0.isFullscreen })
        let local = SpatialDockRailPolicy.compose(pins: [], groups: [group(20, 2)], applications: apps, fullscreenGroups: fullscreen)
        XCTAssertEqual(local.map(\.id), [.process(20), .fullscreen(10), .fullscreen(20), .trash])
    }

    func testFullscreenRailCountsSpaceNotCompositorAlias() {
        let first = SpatialDockWindow(id: 100, pid: 10, bounds: .zero, scopeDisplay: 1, scopeSpaceID: 98)
        let proxy = SpatialDockWindow(id: 101, pid: 10, bounds: .zero, scopeDisplay: 1, scopeSpaceID: 98)
        let second = SpatialDockWindow(id: 102, pid: 10, bounds: .zero, scopeDisplay: 1, scopeSpaceID: 99)
        let rail = SpatialDockRailPolicy.compose(pins: [], groups: [], applications: [.init(pid: 10, path: nil, title: "App")], fullscreenGroups: [.init(pid: 10, windows: [first, proxy, second])])
        XCTAssertEqual(rail.first?.entryCount, 2)
    }

    func testFullscreenTargetRequiresSameWindowProcessSpaceAndDisplay() {
        let target = SpatialDockWindow(id: 3, pid: 10, bounds: CGRect(x: 0, y: 0, width: 1000, height: 700), scopeDisplay: 1, scopeSpaceID: 98)
        XCTAssertTrue(SpatialDockPolicy.sameFullscreenTarget(target, target))
        var moved = target; moved.scopeSpaceID = 99
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, moved))
        moved = target; moved.scopeDisplay = 2
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, moved))
        moved = target; moved.minimized = true
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, moved))
        moved = target; moved.scopeSpaceID = nil
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, moved))
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, .init(id: 3, pid: 11, bounds: target.bounds, scopeDisplay: 1, scopeSpaceID: 98)))
        XCTAssertFalse(SpatialDockPolicy.sameFullscreenTarget(target, .init(id: 4, pid: 10, bounds: target.bounds, scopeDisplay: 1, scopeSpaceID: 98)))
    }

    func testFullscreenRevealUnifiesRunningAppsAcrossDesktopsWithoutChangingOrdinaryRails() {
        let fixed = app("/Applications/Pinned.app", "Pinned", bundle: "fixture.pinned")
        let notRunning = app("/Applications/NotRunning.app", "Not Running")
        let resource = folder("/tmp/fixture-resources")
        let finder = app("/System/Library/CoreServices/Finder.app", "Finder", bundle: "com.apple.finder")
        let pins = [fixed, notRunning, finder, resource]
        let apps: [SpatialDockAppDescriptor] = [
            .init(pid: 1, path: fixed.path, title: "Pinned"),
            .init(pid: 2, path: "/Applications/FirstDisplay.app", title: "A First display"),
            .init(pid: 3, path: "/Applications/OtherDesktop.app", title: "B Inactive desktop"),
            .init(pid: 4, path: "/Applications/SecondDisplay.app", title: "C Second display"),
            .init(pid: 5, path: "/Applications/FullScreen.app", title: "D Full screen"),
            .init(pid: 6, path: nil, title: "E Windowless regular app"),
            .init(pid: 99, path: finder.path, title: finder.title, bundleID: finder.bundleID)
        ]
        let ordinary1 = SpatialDockRailPolicy.compose(pins: pins, groups: [group(1, 11), group(2, 22)], applications: apps,
                                                     fullscreenGroups: [group(5, 55)], hideNativeFinder: true)
        let ordinary2 = SpatialDockRailPolicy.compose(pins: pins, groups: [group(4, 44)], applications: apps,
                                                     fullscreenGroups: [group(5, 55)], hideNativeFinder: true)
        XCTAssertEqual(ordinary1.map(\.id), [fixed.id, notRunning.id, .process(2), .fullscreen(5), resource.id, .trash])
        XCTAssertEqual(ordinary2.map(\.id), [fixed.id, notRunning.id, .process(4), .fullscreen(5), resource.id, .trash])
        let reveal = SpatialDockRailPolicy.composeFullscreenReveal(pins: pins, applications: apps, hideNativeFinder: true)
        XCTAssertEqual(reveal.map(\.id), [fixed.id, notRunning.id, .process(2), .process(3), .process(4), .process(5), .process(6), resource.id, .trash])
        XCTAssertEqual(reveal, SpatialDockRailPolicy.composeFullscreenReveal(pins: pins, applications: Array(apps.reversed()), hideNativeFinder: true),
                       "Each display and Space sees one stable unified order regardless of running-app enumeration")
        for entry in reveal where entry.isUnifiedApplication {
            XCTAssertNil(entry.group, "A global app icon must not fabricate a current-desktop window group")
            XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: true, forceMenu: false), .nativeOpen)
            XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: true, forceMenu: true), .contextMenu)
            XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(entry, fullscreenReveal: false, forceMenu: false), .ignore)
        }
        XCTAssertEqual(reveal.first?.indicator, .global)
        XCTAssertEqual(reveal[1].indicator, .none)
        XCTAssertTrue(reveal.dropFirst().dropLast(2).dropFirst().allSatisfy { $0.indicator == .global })
        XCTAssertNil(SpatialDockRailPolicy.unifiedSelection(ordinary1[2], fullscreenReveal: false, forceMenu: false))
        XCTAssertNil(SpatialDockRailPolicy.unifiedSelection(reveal[reveal.count - 2], fullscreenReveal: true, forceMenu: false))
        let bounded = SpatialDockRailPolicy.bounded(reveal, capacity: 5)
        XCTAssertEqual(Set(bounded.shown.filter { $0.id != .overflow }.map(\.id) + bounded.overflow.map(\.id)), Set(reveal.map(\.id)))
        XCTAssertTrue(bounded.shown.contains { $0.id == .overflow })
        XCTAssertTrue(bounded.overflow.filter(\.isUnifiedApplication).allSatisfy {
            SpatialDockRailPolicy.unifiedSelection($0, fullscreenReveal: true, forceMenu: false) == .nativeOpen
        })
    }

    func testFullscreenRevealDeduplicatesInstalledCopiesAndRecoversFromAmbiguousOrTerminatedApps() {
        let original = app("/Applications/Original.app", "Original", bundle: "fixture.same")
        let exact = app("/Applications/Moved.app", "Moved", bundle: "fixture.same")
        let apps: [SpatialDockAppDescriptor] = [
            .init(pid: 20, path: exact.path, title: "Moved", bundleID: "fixture.same"),
            .init(pid: 21, path: exact.path, title: "Moved", bundleID: "fixture.same"),
            .init(pid: 22, path: "/tmp/Other Copy.app", title: "Moved", bundleID: "fixture.same"),
            .init(pid: -1, path: nil, title: "Malformed process")
        ]
        let pinned = SpatialDockRailPolicy.composeFullscreenReveal(pins: [original, exact], applications: apps, includeTrash: false)
        XCTAssertEqual(pinned.map(\.id), [original.id, exact.id, .process(22)])
        XCTAssertEqual(pinned[0].unifiedPIDs, [])
        XCTAssertEqual(pinned[1].unifiedPIDs, [20,21]); XCTAssertNil(pinned[1].appPID)
        XCTAssertEqual(pinned[2].appPID, 22)
        let unpinned = SpatialDockRailPolicy.composeFullscreenReveal(pins: [], applications: apps, includeTrash: false)
        XCTAssertEqual(Set(unpinned.map(\.id)), [.process(20), .process(22)])
        XCTAssertNil(unpinned.first(where: { $0.id == .process(20) })?.appPID, "Never pick an arbitrary PID for context actions")
        let identity = SpatialDockProcessIdentity.launch(Date(timeIntervalSince1970: 1))
        let reused = SpatialDockProcessIdentity.launch(Date(timeIntervalSince1970: 2))
        let relocated = SpatialDockRailPolicy.composeFullscreenReveal(pins: [original], applications: [apps[0]],
                                                                       identities: [20: identity], includeTrash: false)
        XCTAssertEqual(relocated.map(\.id), [original.id]); XCTAssertEqual(relocated.first?.appPID, 20)
        XCTAssertTrue(relocated[0].permitsUnifiedPID(20, identity: identity))
        XCTAssertFalse(relocated[0].permitsUnifiedPID(20, identity: reused))
        XCTAssertFalse(relocated[0].permitsUnifiedPID(20, identity: nil))
        XCTAssertFalse(relocated[0].permitsUnifiedPID(22, identity: identity))
        let urlLess = SpatialDockRailPolicy.composeFullscreenReveal(pins: [], applications: [.init(pid: 30, path: nil, title: "URL-less app")],
                                                                     identities: [30: identity], includeTrash: false)
        XCTAssertNil(urlLess[0].pinCandidate)
        XCTAssertTrue(urlLess[0].permitsUnifiedPID(30, identity: identity))
        XCTAssertFalse(urlLess[0].permitsUnifiedPID(30, identity: reused), "No stale or recycled PID activation when no bundle URL is available")
        let exited = SpatialDockRailPolicy.composeFullscreenReveal(pins: [original], applications: [], includeTrash: false)
        XCTAssertEqual(exited.map(\.id), [original.id]); XCTAssertEqual(exited.first?.indicator, SpatialDockIndicator.none)
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(exited[0], fullscreenReveal: true, forceMenu: false), .nativeOpen,
                       "The stopped pin remains an ordinary native launch target")
    }

    @MainActor
    func testFullscreenUnifiedRailNativeControlDispatchAndOverflow() throws {
        _ = NSApplication.shared
        let bar = SpatialDockBarView(frame: CGRect(x: 0, y: 0, width: 900, height: 64))
        defer { bar.releaseResources() }
        let fixed = app("/Applications/Pinned.app", "Pinned")
        let apps: [SpatialDockAppDescriptor] = (1...12).map { number in
            .init(pid: pid_t(number), path: "/Applications/Fixture\(number).app", title: "Fixture \(number)")
        }
        let rail = SpatialDockRailPolicy.composeFullscreenReveal(pins: [fixed], applications: apps)
        bar.setFullscreenLayout(true)
        bar.renderRail(rail, media: nil, availableWidth: 430, icon: { _ in nil }); bar.settle(immediate: true)
        var selected: [SpatialDockRailItem] = [], overflow: [SpatialDockRailItem] = []
        bar.selectItem = { entry, _, _ in selected.append(entry) }
        bar.selectOverflow = { entries, _ in overflow = entries }
        let buttons = bar.subviews.flatMap(\.subviews).compactMap { $0 as? NSButton }
        let pinControl = try XCTUnwrap(buttons.first { $0.accessibilityLabel() == fixed.title })
        pinControl.performClick(nil)
        XCTAssertEqual(selected.map(\.id), [fixed.id])
        XCTAssertEqual(SpatialDockRailPolicy.unifiedSelection(selected[0], fullscreenReveal: true, forceMenu: false), .nativeOpen)
        let more = try XCTUnwrap(buttons.first { $0.accessibilityLabel()?.hasPrefix(L("更多", "More")) == true })
        more.performClick(nil)
        XCTAssertFalse(overflow.isEmpty)
        XCTAssertTrue(overflow.allSatisfy(\.isUnifiedApplication))
        XCTAssertEqual(Set(bar.railItemIDs.filter { $0 != .overflow } + overflow.map(\.id)), Set(rail.map(\.id)))
        XCTAssertTrue(overflow.allSatisfy { SpatialDockRailPolicy.unifiedSelection($0, fullscreenReveal: false, forceMenu: false) == .ignore })
        #if DEBUG
        if let firstVisibleRunning = bar.railItemIDs.first(where: { id in rail.contains { $0.id == id && $0.indicator == .global } }) {
            let style = try XCTUnwrap(bar.indicatorStyleForTesting(firstVisibleRunning))
            XCTAssertTrue(style.label?.contains(L("运行中（全局）", "Running (global)")) == true)
        }
        #endif
    }

    func testMovePinsWithinZoneAndOverflowRetainsEverything() {
        let a=app("/Applications/A.app","A"),b=app("/Applications/B.app","B"),c=app("/Applications/C.app","C")
        let r=folder("/Users/sample/Downloads"),s=folder("/Users/sample/Documents")
        let moved=SpatialDockPinsStore.inserting(c,before:a.id,in:[a,b,r,s,c])
        XCTAssertEqual(moved,[c,a,b,r,s])
        XCTAssertEqual(SpatialDockPinsStore.inserting(s,before:r.id,in:moved),[c,a,b,s,r])
        let rail=SpatialDockRailPolicy.compose(pins:moved,groups:[group(9,9)],applications:[])
        let compact=SpatialDockRailPolicy.bounded(rail,capacity:4)
        XCTAssertEqual(compact.shown.count,4)
        XCTAssertTrue(compact.shown.contains(where:{$0.id == .trash}))
        XCTAssertEqual(Set(compact.shown.filter{$0.id != .overflow}.map(\.id)+compact.overflow.map(\.id)),Set(rail.map(\.id)))
    }

    func testExternalFileDropClassificationWithoutMovingFiles() throws {
        let root=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:root) }
        let appURL=root.appendingPathComponent("Test.app",isDirectory:true)
        try FileManager.default.createDirectory(at:appURL,withIntermediateDirectories:true)
        let file=root.appendingPathComponent("Pinned.txt")
        try Data("fixture".utf8).write(to:file)
        XCTAssertEqual(SpatialDockPin.dropped(appURL)?.kind,.application)
        XCTAssertEqual(SpatialDockPin.dropped(file)?.kind,.file)
        XCTAssertEqual(SpatialDockPin.dropped(root)?.kind,.folder)
        XCTAssertNil(SpatialDockPin.dropped(root.appendingPathComponent("missing")))
        let board=NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        board.writeObjects([file as NSURL])
        let urls=board.readObjects(forClasses:[NSURL.self],options:[.urlReadingFileURLsOnly:true]) as? [URL]
        XCTAssertEqual(urls?.first?.path,file.path)
        XCTAssertEqual(try Data(contentsOf:file),Data("fixture".utf8))
    }

    func testMusicModelActualStatesExpiryAndSafeSeek() {
        let a=SpatialMediaTrack.event(source:.music,title:"Local fixture",artist:"Demo",state:"playing",durationMS:120000,positionMS:20000,now:10)!
        let b=SpatialMediaTrack.event(source:.spotify,title:"Second fixture",artist:"Demo",state:"playing",durationMS:200000,positionMS:nil,now:12)!
        var state=SpatialMediaState()
        state.receive(a,source:.music); state.receive(b,source:.spotify)
        XCTAssertEqual(state.active(now:12)?.source,.spotify)
        XCTAssertEqual(a.estimatedPosition(at:15),25)
        XCTAssertNil(b.estimatedPosition(at:15))
        state.receive(nil,source:.spotify)
        XCTAssertEqual(state.active(now:13)?.source,.music)
        let paused=SpatialMediaTrack.event(source:.music,title:"Local fixture",artist:"Demo",state:"paused",durationMS:120000,positionMS:24000,now:14)!
        state.receive(paused,source:.music)
        XCTAssertNotNil(state.active(now:20)); XCTAssertNil(state.active(now:23))
        XCTAssertEqual(paused.estimatedPosition(at:18),24)
        XCTAssertNil(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"",state:"stopped",durationMS:nil,positionMS:nil,now:0))
        XCTAssertEqual(SpatialDockMediaService.scriptCommand(.toggle),"playpause")
        XCTAssertEqual(SpatialDockMediaService.scriptCommand(.seek(42.5)),"set player position to 42.500")
        XCTAssertNil(SpatialDockMediaService.scriptCommand(.seek(.nan)))
        XCTAssertNil(SpatialDockMediaService.scriptCommand(.seek(-1)))
    }

    func testArtworkIsBoundedAndSameTrackPreservesIt() {
        XCTAssertNil(SpatialMediaArtwork.thumbnail(Data(repeating:0,count:3*1024*1024)))
        XCTAssertNil(SpatialMediaArtwork.thumbnail(Data("not an image".utf8)))
        let fixture=Data([1,2,3])
        let a=SpatialMediaTrack.event(source:.music,title:"A",artist:"B",state:"playing",durationMS:nil,positionMS:nil,now:1,artwork:fixture)!
        let b=SpatialMediaTrack.event(source:.music,title:"A",artist:"B",state:"paused",durationMS:nil,positionMS:nil,now:2)!
        var state=SpatialMediaState()
        state.receive(a,source:.music); state.receive(b,source:.music)
        XCTAssertEqual(state.tracks[.music]?.artwork,fixture)
        let c=SpatialMediaTrack.event(source:.music,title:"New",artist:"B",state:"playing",durationMS:nil,positionMS:nil,now:3)!
        state.receive(c,source:.music); XCTAssertNil(state.tracks[.music]?.artwork)
    }

    func testPausedPinRetainsRealClockAndCanResumeAfterAutomaticExpiry() throws {
        var state = SpatialMediaState()
        let track = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "A", artist: "B", state: "playing",
                                                          durationMS: 120000, positionMS: 10000, now: 1))
        state.receive(track, source: .music)
        state.receive(SpatialMediaTrack.event(source: .music, title: "A", artist: "B", state: "paused",
                                               durationMS: nil, positionMS: nil, now: 4), source: .music)
        XCTAssertNil(state.active(now: 90))
        let retained = try XCTUnwrap(state.active(now: 90, keepsPaused: true))
        XCTAssertEqual(retained.estimatedPosition(at: 90), 13)
        state.receive(SpatialMediaTrack.event(source: .music, title: "A", artist: "B", state: "paused",
                                               durationMS: nil, positionMS: nil, now: 89), source: .music)
        XCTAssertNil(state.active(now: 90), "A duplicate pause must not revive an expired automatic slot")
        state.receive(retained.settingPlayback(true, at: 90), source: .music)
        state.receive(track, source: .music) // A late asynchronous query
        XCTAssertEqual(state.active(now: 92)?.estimatedPosition(at: 92), 15)
        state.receive(SpatialMediaTrack.event(source: .music, title: "C", artist: "B", state: "playing",
                                               durationMS: nil, positionMS: nil, now: 94), source: .music)
        XCTAssertNil(state.active(now: 95)?.estimatedPosition(at: 95))
        state.receive(nil, source: .music)
        XCTAssertNil(state.active(now: 96, keepsPaused: true))
    }

    func testPinnedMediaPollingRepairsUnknownAndPausedWithoutBusyPolling() throws {
        let paused = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "A", artist: "B", state: "paused",
                                                           durationMS: nil, positionMS: nil, now: 10))
        XCTAssertTrue(SpatialMediaPollingPolicy.shouldProbe(.music, track: nil, keepsPaused: true, lastAttempt: 10, now: 20))
        XCTAssertFalse(SpatialMediaPollingPolicy.shouldProbe(.music, track: nil, keepsPaused: true, lastAttempt: 10, now: 12))
        XCTAssertFalse(SpatialMediaPollingPolicy.shouldProbe(.music, track: nil, keepsPaused: false, lastAttempt: 0, now: 100))
        XCTAssertTrue(SpatialMediaPollingPolicy.shouldProbe(.music, track: paused, keepsPaused: true, lastAttempt: 10, now: 20))
        XCTAssertFalse(SpatialMediaPollingPolicy.shouldProbe(.music, track: paused, keepsPaused: false, lastAttempt: 10, now: 20))
        XCTAssertTrue(SpatialMediaPollingPolicy.shouldProbe(.music, track: paused.settingPlayback(true, at: 11), keepsPaused: false, lastAttempt: 10, now: 18))
        XCTAssertFalse(SpatialMediaPollingPolicy.shouldProbe(.qqMusic, track: nil, keepsPaused: true, lastAttempt: 0, now: 100))
    }

    func testClockAndArtworkRefreshDoesNotStealActivePlayer() throws {
        var state = SpatialMediaState()
        let earlier = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Earlier", artist: "A", state: "playing",
                                                            durationMS: 120_000, positionMS: 1000, now: 1))
        let later = try XCTUnwrap(SpatialMediaTrack.event(source: .spotify, title: "Later", artist: "B", state: "playing",
                                                          durationMS: 120_000, positionMS: 1000, now: 2))
        state.receive(earlier, source: .music)
        state.receive(later, source: .spotify)
        let clock = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Earlier", artist: "A", state: "playing",
                                                          durationMS: 120_000, positionMS: 9000, now: 10))
        state.receive(clock, source: .music)
        XCTAssertEqual(state.tracks[.music]?.position, 9)
        XCTAssertEqual(state.active(now: 10)?.source, .spotify)
        let artwork = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Earlier", artist: "A", state: "playing",
                                                            durationMS: 120_000, positionMS: 10_000, now: 11, artwork: Data([1])))
        state.receive(artwork, source: .music)
        XCTAssertEqual(state.tracks[.music]?.artwork, Data([1]))
        XCTAssertEqual(state.active(now: 11)?.source, .spotify)
        let paused = artwork.settingPlayback(false, at: 12)
        state.receive(paused, source: .music)
        XCTAssertEqual(state.tracks[.music]?.playing, false)
        // Applying playing=true to an already-playing old value is a no-op;
        // a stale duplicate signal must not resurrect a paused provider.
        state.receive(artwork.settingPlayback(true, at: 13), source: .music)
        XCTAssertEqual(state.tracks[.music]?.playing, false)
        XCTAssertEqual(state.active(now: 13)?.source, .spotify)
        // A real resume is derived from the latest paused state.
        state.receive(paused.settingPlayback(true, at: 14), source: .music)
        XCTAssertEqual(state.tracks[.music]?.playing, true)
        XCTAssertEqual(state.active(now: 14)?.source, .music)
    }

    func testLateArtistLookupEnrichesWithoutStealingActiveProvider() throws {
        var state = SpatialMediaState()
        let first = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Same song", artist: "", state: "playing",
                                                           durationMS: nil, positionMS: nil, now: 1))
        let second = try XCTUnwrap(SpatialMediaTrack.event(source: .spotify, title: "Second", artist: "B", state: "playing",
                                                            durationMS: nil, positionMS: nil, now: 2))
        state.receive(first, source: .music)
        state.receive(second, source: .spotify)
        let enriched = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Same song", artist: "A", state: "playing",
                                                              durationMS: nil, positionMS: nil, now: 3))
        state.receive(enriched, source: .music)
        XCTAssertEqual(state.tracks[.music]?.artist, "A")
        XCTAssertEqual(state.active(now: 3)?.source, .spotify)
        let metadataGap = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Same song", artist: "", state: "playing",
                                                                 durationMS: nil, positionMS: nil, now: 4))
        state.receive(metadataGap, source: .music)
        XCTAssertEqual(state.tracks[.music]?.artist, "A")
        XCTAssertEqual(state.active(now: 4)?.source, .spotify)
        let differentArtist = try XCTUnwrap(SpatialMediaTrack.event(source: .music, title: "Same song", artist: "Other", state: "playing",
                                                                     durationMS: nil, positionMS: nil, now: 5))
        state.receive(differentArtist, source: .music)
        XCTAssertEqual(state.active(now: 5)?.source, .music)
    }

    func testMixedRailHasFixedGapAndMediaDoesNotMagnify() {
        let slots=[SpatialDockRailSlot(id:.pin("a"),section:.pinnedApps),
                   SpatialDockRailSlot(id:.process(1),section:.windows),
                   SpatialDockRailSlot(id:.process(2),section:.windows),
                   SpatialDockRailSlot(id:.music,section:.activity,width:SpatialDockRailLayout.mediaLarge),
                   SpatialDockRailSlot(id:.trash,section:.resources)]
        let width=SpatialDockRailLayout.width(slots,expanded:true)
        let geometry=SpatialDockRailLayout.placements(slots,width:width,pointer:width/3,reduced:false)
        XCTAssertEqual(geometry[3].scale,1)
        XCTAssertEqual(geometry[3].width,SpatialDockRailLayout.mediaLarge)
        for i in 1..<geometry.count {
            let a=geometry[i-1],b=geometry[i]
            let expected=SpatialDockMagnification.gap+(slots[i-1].section == slots[i].section ? 0:SpatialDockRailLayout.separator)
            XCTAssertEqual(b.center-a.center-(a.width+b.width)/2,expected,accuracy:0.001)
        }
    }

    #if DEBUG
    @MainActor
    func testRunningIndicatorsHaveDistinctShapesAndAccessibleState() throws {
        _=NSApplication.shared
        let bar=SpatialDockBarView(frame:CGRect(x:0,y:0,width:900,height:64))
        defer{bar.releaseResources()}
        let local=SpatialDockRailItem.dynamic(group(91,101),name:"Local fixture")
        var minimizedWindow=SpatialDockWindow(id:102,pid:92,bounds:CGRect(x:0,y:0,width:300,height:250))
        minimizedWindow.minimized=true
        let minimized=SpatialDockRailItem.dynamic(.init(pid:92,windows:[minimizedWindow]),name:"Minimized fixture")
        let remotePin=app("/Applications/RemoteFixture.app","Remote fixture")
        let remote=SpatialDockRailItem(id:remotePin.id,section:.pinnedApps,title:remotePin.title,pin:remotePin,runningElsewhere:true)
        bar.renderRail([local,minimized,remote],media:nil,availableWidth:900,icon:{_ in nil});bar.settle(immediate:true)
        let a=try XCTUnwrap(bar.indicatorStyleForTesting(local.id)),b=try XCTUnwrap(bar.indicatorStyleForTesting(minimized.id)),c=try XCTUnwrap(bar.indicatorStyleForTesting(remote.id))
        XCTAssertEqual(a.radius,2);XCTAssertGreaterThan(a.fillAlpha,0.5)
        XCTAssertLessThan(b.radius,a.radius);XCTAssertGreaterThan(b.fillAlpha,0.5)
        XCTAssertEqual(c.radius,2);XCTAssertEqual(c.fillAlpha,0);XCTAssertGreaterThan(c.borderWidth,a.borderWidth)
        XCTAssertTrue(a.label?.contains(L("当前桌面运行中","Running on this desktop")) == true)
        XCTAssertTrue(b.label?.contains(L("窗口已最小化","Window minimized")) == true)
        XCTAssertTrue(c.label?.contains(L("其他桌面运行中","Running on another desktop")) == true)
        XCTAssertEqual(bar.runningIndicatorFrames.count,3)
    }
    #endif

    @MainActor
    func testNativePinnedAndMediaRailFixture() throws {
        _=NSApplication.shared
        let panel=SpatialDockPanel(displayID:1); defer { panel.close() }
        let pins=[app("/Applications/A.app","A"),folder("/Users/sample/Downloads")]
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[group(20,1)],applications:[])
        let media=SpatialMediaTrack.event(source:.music,title:"Fixture Track",artist:"Fixture Artist",state:"playing",durationMS:100000,positionMS:30000,now:ProcessInfo.processInfo.systemUptime)!
        let image=NSImage(systemSymbolName:"app",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        let w=panel.bar.renderRail(rail,media:media,availableWidth:900,icon:{_ in image})
        panel.bar.frame=CGRect(x:0,y:0,width:w,height:64); panel.bar.layoutSubtreeIfNeeded()
        XCTAssertEqual(panel.bar.railItemIDs,rail.map(\.id))
        XCTAssertNotNil(panel.bar.activityFrame)
        XCTAssertFalse(panel.bar.isActivityExpanded)
        XCTAssertLessThan(w,900)
        XCTAssertEqual(panel.bar.runningIndicatorFrames.count,1)
    }

    @MainActor
    func testLiveRailActivityExpandsAndDispatchesFixtureOnly() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"]=="1" else { throw XCTSkip("Opt-in real native panel with synthetic media; no player commands") }
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer { panel.close() }
        let pins=[app("/Applications/A.app","A"),app("/Applications/B.app","B"),folder("/Users/sample/Downloads")]
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[group(20,1),group(30,2)],applications:[])
        let media=SpatialMediaTrack.event(source:.music,title:"Spatial Dock test",artist:"Fixture",state:"playing",durationMS:120000,positionMS:30000,now:ProcessInfo.processInfo.systemUptime)!
        var actions:[SpatialMediaCommand]=[]
        panel.bar.mediaCommand={ _,command in actions.append(command) }
        let image=NSImage(systemSymbolName:"app",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        panel.renderRail(rail,media:media,on:screen,icon:{_ in image})
        RunLoop.main.run(until:Date().addingTimeInterval(0.18))
        let companionY = panel.panel.convertToScreen(panel.bar.convert(panel.bar.bounds,to:nil)).minY
        panel.setNativeDockSuppressed(true)
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        XCTAssertEqual(panel.panel.convertToScreen(panel.bar.convert(panel.bar.bounds,to:nil)).minY, screen.frame.minY+8, accuracy: 1)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        panel.setNativeDockSuppressed(false)
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        XCTAssertEqual(panel.panel.convertToScreen(panel.bar.convert(panel.bar.bounds,to:nil)).minY, companionY, accuracy: 1)
        XCTAssertFalse(panel.panel.ignoresMouseEvents)
        let compact=try XCTUnwrap(panel.bar.activityFrame)
        func event(_ type:NSEvent.EventType,_ local:CGPoint)throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:panel.bar.convert(local,to:nil),modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:1,pressure:0))
        }
        // Dispatch through NSPanel to cover first-mouse/hitTest, rather than
        // only calling the view handlers directly.
        var selected:[SpatialDockRailID] = []
        panel.bar.selectItem = { item,_,_ in selected.append(item.id) }
        let firstID = pins[0].id
        let firstFrame = try XCTUnwrap(panel.bar.membershipFrames[firstID])
        let firstPoint = CGPoint(x:firstFrame.midX,y:firstFrame.midY)
        panel.panel.sendEvent(try event(.leftMouseDown,firstPoint))
        panel.panel.sendEvent(try event(.leftMouseUp,firstPoint))
        XCTAssertEqual(selected,[firstID])
        panel.bar.mouseMoved(with:try event(.mouseMoved,CGPoint(x:compact.midX,y:compact.midY)))
        RunLoop.main.run(until:Date().addingTimeInterval(0.38))
        XCTAssertTrue(panel.bar.isActivityExpanded)
        let wide=try XCTUnwrap(panel.bar.activityFrame)
        XCTAssertGreaterThan(wide.width,compact.width+80)
        let togglePoint=CGPoint(x:wide.maxX-40,y:wide.minY+26)
        panel.bar.mouseDown(with:try event(.leftMouseDown,togglePoint))
        panel.bar.mouseUp(with:try event(.leftMouseUp,togglePoint))
        XCTAssertEqual(actions,[.toggle])
        print("SPATIAL_RAIL_LIVE pinned=\(pins.count) media=\(compact.width)->\(wide.width) syntheticActions=\(actions.count)")
        // Actual native rail with fixed pins + dynamic items + media. Direct
        // synthetic hover events only, no mouse warp or real player command.
        if #available(macOS 14.0,*), !FinderMotion.shouldReduceMotion {
            let meter=MotionLabFrameMeter()
            var report:MotionLabFrameReport?
            var costs:[Double]=[]
            let start=CACurrentMediaTime()
            if meter.start(view:panel.bar,requestedFPS:min(120,screen.maximumFramesPerSecond),seconds:4,onSample:{ now,_,_ in
                let x=panel.bar.bounds.width*(0.5+0.42*sin((now-start)*Double.pi*1.3))
                if let e=try? event(.mouseMoved,CGPoint(x:x,y:32)) {
                    let a=CACurrentMediaTime()
                    panel.bar.mouseMoved(with:e)
                    costs.append((CACurrentMediaTime()-a)*1000)
                }
            },completion:{report=$0}) {
                defer {meter.stop()}
                let limit=Date().addingTimeInterval(6)
                while report==nil && Date()<limit {autoreleasepool{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}}
                let value=try XCTUnwrap(report)
                XCTAssertGreaterThan(value.frames,1)
                costs.sort()
                let p95=costs.isEmpty ? 0:costs[min(costs.count-1,Int(ceil(Double(costs.count)*0.95))-1)]
                print(String(format:"SPATIAL_RAIL_PERF %.2f callback/s P95 %.2fms, pointer P95 %.3fms, CPU %.2f%%, footprint %.2f->%.2f MiB",
                             value.fps,value.p95Milliseconds,p95,value.resources?.cpuPercent ?? 0,
                             value.resources?.initialFootprintMiB ?? 0,value.resources?.finalFootprintMiB ?? 0))
            }
        }
    }

    func testLiveReadOnlyNativeImport() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_SPATIAL_DOCK_RAIL_LIVE"]=="1" else { throw XCTSkip("Opt-in read-only native pinned metadata") }
        let entries=SpatialDockNativePins.read()
        XCTAssertEqual(Set(entries.map(\.path)).count,entries.count)
        print("SPATIAL_NATIVE_IMPORT apps=\(entries.filter{$0.kind == .application}.count) resources=\(entries.filter{$0.kind != .application}.count)")
    }
}
