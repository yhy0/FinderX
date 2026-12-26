import AppKit
import CoreGraphics
import QuartzCore
import XCTest
@testable import FinderX

final class SpatialDockActivityTests:XCTestCase {
    private func state(_ kind:SpatialDockActivityKind,active:Bool=true,urgency:Bool=false)->SpatialDockActivitySnapshot {
        .init(kind:kind,title:kind.title,detail:"Fixture detail",symbol:kind.symbol,progress:kind == .transfer ? 0.62:nil,active:active,urgency:urgency)
    }

    func testAutomaticUsesRealActivitiesAndCapsAtTwo() {
        let list=[state(.music),state(.transfer),state(.shelf),state(.calendar,active:false),state(.agent,active:false)]
        let chosen=SpatialDockActivityPolicy.select(list,preferences:.init())
        XCTAssertEqual(chosen.map(\.kind),[.music,.transfer])
        XCTAssertTrue(SpatialDockActivityPolicy.select([state(.agent,active:false)],preferences:.init()).isEmpty)
        let urgent=SpatialDockActivityPolicy.select(list+[state(.pressure,urgency:true)],preferences:.init())
        XCTAssertEqual(Set(urgent.map(\.kind)),[.transfer,.pressure])
        XCTAssertEqual(SpatialDockActivityPolicy.select(list,preferences:.init(),limit:1).map(\.kind),[.transfer])
    }

    func testCompactContentShowsActualMeaningfulDetail() {
        let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"文件传输",detail:"当前文件 62%",symbol:"arrow.up.arrow.down",progress:0.62)
        let shelf=SpatialDockActivitySnapshot(kind:.shelf,title:"文件暂存架",detail:"3 项",symbol:"tray")
        let calendar=SpatialDockActivitySnapshot(kind:.calendar,title:"日程",detail:"5 分钟后",symbol:"calendar")
        XCTAssertEqual(transfer.compactTitle,transfer.detail)
        XCTAssertTrue(shelf.compactTitle.contains(shelf.detail))
        XCTAssertEqual(calendar.compactTitle,calendar.detail)
        XCTAssertEqual(SpatialDockActivitySnapshot.idle(.calendar).compactTitle,SpatialDockActivityKind.calendar.title)
    }

    func testPinIdleHideReplaceAndOrder() {
        var prefs=SpatialDockActivityPreferences()
        XCTAssertTrue(prefs.pin(.calendar));XCTAssertTrue(prefs.pin(.shelf));XCTAssertFalse(prefs.pin(.agent))
        var chosen=SpatialDockActivityPolicy.select([state(.transfer),state(.shelf)],preferences:prefs)
        XCTAssertEqual(chosen.map(\.kind),[.shelf,.calendar])
        XCTAssertFalse(chosen.first(where:{$0.kind == .calendar})!.active)
        XCTAssertTrue(prefs.pin(.agent,replacing:.calendar))
        prefs.move(.agent,before:.shelf)
        chosen=SpatialDockActivityPolicy.select([state(.shelf),state(.agent,active:false),state(.music)],preferences:prefs)
        XCTAssertEqual(chosen.map(\.kind),[.agent,.shelf])
        prefs.hide(.shelf)
        chosen=SpatialDockActivityPolicy.select([state(.shelf),state(.transfer)],preferences:prefs)
        XCTAssertEqual(Set(chosen.map(\.kind)),[.agent,.transfer])
        prefs.show(.shelf);prefs.unpin(.agent)
        XCTAssertEqual(Set(SpatialDockActivityPolicy.select([state(.shelf),state(.transfer)],preferences:prefs).map(\.kind)),[.transfer,.shelf])
    }

    @MainActor
    func testPreferencesRoundTripAndMalformedData() throws {
        let suite="FinderX.SpatialDockActivityTests."+UUID().uuidString
        let defaults=try XCTUnwrap(UserDefaults(suiteName:suite))
        defer{defaults.removePersistentDomain(forName:suite)}
        let store=SpatialDockActivityStore(defaults:defaults)
        var prefs=store.load();XCTAssertTrue(prefs.pin(.music));prefs.hide(.pressure);prefs.move(.music,before:.transfer)
        store.save(prefs)
        XCTAssertEqual(store.load(),prefs.normalized())
        defaults.set(Data("invalid".utf8),forKey:SpatialDockActivityStore.key)
        XCTAssertEqual(store.load(),SpatialDockActivityPreferences())
    }

    @MainActor
    func testNativeDualActivityGeometryAndInteraction() throws {
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let groups=(1...4).map{SpatialDockAppGroup(pid:pid_t($0+9000),windows:[])}
        let items=groups.map{SpatialDockRailItem.dynamic($0,name:"Fixture")}
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture track",artist:"Demo",state:"playing",durationMS:200000,positionMS:5000,now:ProcessInfo.processInfo.systemUptime))
        let snapshots=[SpatialDockActivitySnapshot.playing(track),state(.transfer)]
        panel.renderRail(items,media:track,on:screen,activities:snapshots,icon:{_ in nil})
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        XCTAssertEqual(panel.bar.visibleActivityOrder,[.music,.transfer])
        let first=try XCTUnwrap(panel.bar.activityFrames[.music]),second=try XCTUnwrap(panel.bar.activityFrames[.transfer])
        XCTAssertGreaterThanOrEqual(second.minX-first.maxX,7)
        XCTAssertEqual(first.width,108,accuracy:1);XCTAssertEqual(second.width,108,accuracy:1)
        let point=panel.bar.convert(NSPoint(x:second.midX,y:second.midY),to:nil)
        func event(_ type:NSEvent.EventType,point:NSPoint,click:Int=0)throws->NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with:type,location:point,modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:1,clickCount:click,pressure:1))
        }
        var opened:SpatialDockActivityKind?,menuKind:SpatialDockActivityKind?
        panel.bar.activityOpen={opened=$0};panel.bar.activityMenu={kind,_ in menuKind=kind}
        panel.bar.mouseMoved(with:try event(.mouseMoved,point:point))
        RunLoop.main.run(until:Date().addingTimeInterval(0.35))
        let expanded=try XCTUnwrap(panel.bar.activityFrames[.transfer]),other=try XCTUnwrap(panel.bar.activityFrames[.music])
        XCTAssertEqual(expanded.width,196,accuracy:3)
        XCTAssertEqual(other.width,108,accuracy:3)
        XCTAssertGreaterThanOrEqual(expanded.minX-other.maxX,6)
        let selected=panel.bar.convert(NSPoint(x:expanded.midX,y:expanded.midY),to:nil)
        panel.bar.mouseDown(with:try event(.leftMouseDown,point:selected,click:1))
        panel.bar.mouseUp(with:try event(.leftMouseUp,point:selected,click:1))
        XCTAssertEqual(opened,.transfer)
        panel.bar.rightMouseDown(with:try event(.rightMouseDown,point:selected,click:1))
        XCTAssertEqual(menuKind,.transfer)
        panel.renderRail(items,media:nil,on:screen,activities:[state(.shelf)],icon:{_ in nil})
        XCTAssertEqual(panel.bar.visibleActivityKinds,[.shelf])
        XCTAssertFalse(panel.bar.isActivityExpanded)
    }

    @MainActor
    func testLiveDualActivityPerformance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_PERF"]=="1",
              #available(macOS 14.0,*),!FinderMotion.shouldReduceMotion else{throw XCTSkip("Opt-in native callback / activity progress benchmark")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        defer{panel.close()}
        let items=(1...12).map{SpatialDockRailItem.dynamic(.init(pid:pid_t($0+10000),windows:[]),name:"Fixture")}
        let image=NSImage(systemSymbolName:"app.fill",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Fixture",artist:"Demo",state:"playing",durationMS:180000,positionMS:10000,now:ProcessInfo.processInfo.systemUptime))
        func render(_ percent:Double){
            let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"文件传输",detail:"当前文件 \(Int(percent*100))%",symbol:"arrow.left.arrow.right",progress:percent)
            panel.renderRail(items,media:track,on:screen,activities:[.playing(track),transfer],icon:{_ in image})
        }
        render(0.2)
        let start=CACurrentMediaTime(),meter=MotionLabFrameMeter()
        var report:MotionLabFrameReport?,costs:[Double]=[],lastTick = -1
        guard meter.start(view:panel.bar,requestedFPS:min(120,screen.maximumFramesPerSecond),seconds:4,onSample:{now,_,_ in
            let tick=Int((now-start)*8)
            if tick != lastTick {lastTick=tick;render(min(0.9,0.2+Double(tick)*0.02))}
            let point=CGPoint(x:panel.bar.bounds.width*(0.5+0.42*sin((now-start)*Double.pi*1.3)),y:32)
            if let event=NSEvent.mouseEvent(with:.mouseMoved,location:panel.bar.convert(point,to:nil),modifierFlags:[],timestamp:now,windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0){
                let t=CACurrentMediaTime();panel.bar.mouseMoved(with:event);costs.append((CACurrentMediaTime()-t)*1000)
            }
        },completion:{report=$0}) else{throw XCTSkip("Native display link unavailable")}
        defer{meter.stop()}
        let limit=Date().addingTimeInterval(6)
        while report==nil,Date()<limit{autoreleasepool{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}}
        let value=try XCTUnwrap(report);XCTAssertGreaterThan(value.frames,1)
        costs.sort();let p95=costs.isEmpty ? 0:costs[min(costs.count-1,Int(ceil(Double(costs.count)*0.95))-1)]
        print(String(format:"SPATIAL_DUAL_ACTIVITY_PERF %.2f callback/s P95 %.2fms pointer P95 %.3fms CPU %.2f%% footprint %.2f->%.2f MiB updates %d",
            value.fps,value.p95Milliseconds,p95,value.resources?.cpuPercent ?? 0,value.resources?.initialFootprintMiB ?? 0,value.resources?.finalFootprintMiB ?? 0,lastTick))
    }

    /// Opt-in real native panel screenshot over a controlled backdrop; no
    /// user content or actual music/transfer commands.
    @MainActor
    func testLiveDualActivityAppearance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_ACTIVITY_LIVE"]=="1",CGPreflightScreenCaptureAccess() else{throw XCTSkip("Opt-in controlled native screenshot")}
        let session=CGSessionCopyCurrentDictionary() as? [String:Any] ?? [:]
        guard (session["CGSSessionScreenIsLocked"] as? NSNumber)?.boolValue != true else{throw XCTSkip("Mac display is locked; no capture attempted")}
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main)
        let backdrop=NSPanel(contentRect:screen.frame.insetBy(dx:70,dy:100),styleMask:[.borderless,.nonactivatingPanel],backing:.buffered,defer:false)
        backdrop.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+3);backdrop.backgroundColor=NSColor(calibratedRed:0.14,green:0.21,blue:0.29,alpha:1)
        backdrop.isOpaque=true;backdrop.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary];backdrop.ignoresMouseEvents=true;backdrop.hasShadow=false
        let panel=SpatialDockPanel(displayID:try XCTUnwrap(SpatialDockController.displayID(screen)))
        panel.panel.level=NSWindow.Level(rawValue:NSWindow.Level.floating.rawValue+4);panel.panel.collectionBehavior=[.canJoinAllSpaces,.fullScreenAuxiliary,.stationary]
        panel.panel.appearance=NSAppearance(named:.darkAqua)
        defer{panel.close();backdrop.orderOut(nil);backdrop.close()}
        let paths=["/System/Applications/App Store.app","/System/Applications/Notes.app","/System/Applications/System Settings.app","/System/Applications/Messages.app"]
        let pins=paths.compactMap{SpatialDockPin.make(url:URL(fileURLWithPath:$0),kind:.application)}
        let rail=SpatialDockRailPolicy.compose(pins:pins,groups:[],applications:[],includeTrash:true)
        let track=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Demo track",artist:"Fixture artist",state:"playing",durationMS:180000,positionMS:10000,now:ProcessInfo.processInfo.systemUptime))
        let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"正在传输 2 项",detail:"当前文件 62%",symbol:"arrow.left.arrow.right",progress:0.62)
        panel.renderRail(rail,media:track,on:screen,activities:[.playing(track),transfer],icon: { item in
            (item.pin.map{NSWorkspace.shared.icon(forFile:$0.path)} ?? NSImage(named:NSImage.trashEmptyName)).flatMap(SpatialDockIconRaster.image)
        })
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        let w=panel.panel.frame.width,h=panel.panel.frame.height
        panel.panel.setFrameOrigin(CGPoint(x:round(screen.frame.midX-w/2),y:round(screen.frame.midY-h/2)))
        backdrop.orderFrontRegardless();panel.panel.orderFrontRegardless()
        RunLoop.main.run(until:Date().addingTimeInterval(0.25))
        let crop=panel.panel.frame.insetBy(dx:-12,dy:-12)
        let region="\(Int(crop.minX)),\(Int(screen.frame.maxY-crop.maxY)),\(Int(crop.width)),\(Int(crop.height))"
        let capture=Process();capture.executableURL=URL(fileURLWithPath:"/usr/sbin/screencapture")
        capture.arguments=["-x","-R",region,"/tmp/finderx-dock-dual-activity-native.png"]
        try capture.run();capture.waitUntilExit()
        guard capture.terminationStatus==0 else{throw XCTSkip("WindowServer screen capture unavailable in this session; native panel layout is tested separately")}
        print("SPATIAL_DOCK_DUAL_ACTIVITY_QA slots=\(panel.bar.visibleActivityOrder.map(\.rawValue))")
    }
}
