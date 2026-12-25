import AppKit
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockRailTests: XCTestCase {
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
