import AppKit
import ApplicationServices
import QuartzCore
import XCTest
@testable import FinderX

#if DEBUG
/// Opt-in native panel stress test. Uses only our test-process window, temporary
/// folder contents and synthetic media/activity metadata. Never posts events,
/// records audio, opens user files, alters the system Dock or changes real Spaces.
final class SpatialDockExpandedPerformanceTests: XCTestCase {
    private func p(_ samples:[Double],_ percentile:Double)->Double {
        let sorted=samples.sorted()
        guard !sorted.isEmpty else{return 0}
        return sorted[min(sorted.count-1,max(0,Int(ceil(Double(sorted.count)*percentile))-1))]
    }

    @MainActor
    func testNativeCombinedHoverStackActivityAndScopePerformance() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"]=="1" else {throw XCTSkip("Opt-in native expanded Dock performance")}
        guard #available(macOS 14.0,*),!FinderMotion.shouldReduceMotion,AXIsProcessTrusted() else {
            throw XCTSkip("Requires native display link, motion and already-granted Accessibility")
        }
        _=NSApplication.shared
        let screen=try XCTUnwrap(NSScreen.main ?? NSScreen.screens.first)
        let displayID=try XCTUnwrap(SpatialDockController.displayID(screen))
        guard screen.visibleFrame.width >= 850,screen.visibleFrame.height >= 520 else {
            throw XCTSkip("Need usable native desktop for full fixture")
        }
        let displays=NSScreen.screens.compactMap{value->SpatialDockDisplay? in
            guard let id=SpatialDockController.displayID(value) else{return nil}
            return SpatialDockDisplay(id:id,bounds:CGDisplayBounds(id))
        }
        let scope=SpatialDockSpaceScope.topology(displays:displays)?.first(where:{$0.display==displayID})
        if let scope,!scope.isOrdinary {throw XCTSkip("Current display is native fullscreen; no real Space switch is performed")}

        // Temporary process-scoped settings overrides; no saved preferences.
        let defaults=UserDefaults.standard,domain=UserDefaults.argumentDomain
        let original=defaults.volatileDomain(forName:domain)
        var overrides=original
        overrides[AppSettingsKey.dockHoverWindowListEnabled.storageKey]=true
        overrides[AppSettingsKey.spatialDockMode.storageKey]=SpatialDockMode.off.rawValue
        overrides[AppSettingsKey.spatialDockHidesNativeDock.storageKey]=false
        defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(overrides,forName:domain)
        defer{defaults.removeVolatileDomain(forName:domain);defaults.setVolatileDomain(original,forName:domain)}

        let fixture=NSWindow(contentRect:CGRect(x:screen.visibleFrame.midX-180,y:screen.visibleFrame.midY-100,width:360,height:200),
                             styleMask:[.titled,.closable,.miniaturizable],backing:.buffered,defer:false)
        fixture.title="Owned hover performance fixture";fixture.isReleasedWhenClosed=false
        fixture.orderFrontRegardless();defer{fixture.close()}
        RunLoop.main.run(until:Date().addingTimeInterval(0.12))
        guard fixture.windowNumber>0 else{throw XCTSkip("Fixture was not assigned a native window ID")}
        let pid=getpid()
        let own=SpatialDockWindow(id:CGWindowID(fixture.windowNumber),pid:pid,
                                  bounds:CGRect(x:CGDisplayBounds(displayID).midX-180,y:CGDisplayBounds(displayID).midY-100,width:360,height:200),
                                  scopeDisplay:displayID,scopeSpaceID:scope?.currentID)
        let ownGroup=SpatialDockAppGroup(pid:pid,windows:[own],scopeDisplay:displayID,scopeSpaceID:scope?.currentID)

        let root=FileManager.default.temporaryDirectory.appendingPathComponent("FinderXDockPerf-"+UUID().uuidString,isDirectory:true)
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true)
        defer{try? FileManager.default.removeItem(at:root)}
        for i in 0..<24 {try Data("disposable performance fixture".utf8).write(to:root.appendingPathComponent("Fixture-\(i).txt"))}
        let pin=try XCTUnwrap(SpatialDockPin.make(url:root,kind:.folder))
        let stack=SpatialDockFolderStacks();defer{stack.stop()}
        let stackStart=CACurrentMediaTime()
        stack.sync(pins:[pin])
        let until=Date().addingTimeInterval(3)
        while stack.items(pin)==nil && Date()<until {RunLoop.main.run(until:Date().addingTimeInterval(0.025))}
        let items=try XCTUnwrap(stack.items(pin))
        XCTAssertEqual(items.count,24)
        let stackRaster=try XCTUnwrap(stack.preview(pin))
        let stackReadyMS=(CACurrentMediaTime()-stackStart)*1000
        let raster=NSImage(systemSymbolName:"app",accessibilityDescription:nil).flatMap(SpatialDockIconRaster.image)

        func rail(_ alternate:Bool)->[SpatialDockRailItem] {
            var groups=[ownGroup]
            for n in 0..<(alternate ? 9:8) {
                let testPID=pid_t(91_000+n+(alternate ? 40:0))
                let w=SpatialDockWindow(id:CGWindowID(testPID),pid:testPID,bounds:CGRect(x:100,y:100,width:380,height:240))
                groups.append(SpatialDockAppGroup(pid:testPID,windows:[w]))
            }
            return SpatialDockRailPolicy.compose(pins:[pin],groups:groups,applications:[])
        }
        let panel=SpatialDockPanel(displayID:displayID);defer{panel.close()}
        let media=try XCTUnwrap(SpatialMediaTrack.event(source:.music,title:"Synthetic media fixture",artist:"No playback",state:"playing",
                                                       durationMS:120000,positionMS:16000,now:ProcessInfo.processInfo.systemUptime))
        var alternate=false
        var mediaActions:[SpatialMediaCommand]=[],genericActions:[SpatialDockActivityKind]=[]
        panel.bar.mediaCommand={_,action in mediaActions.append(action)} // Never call real media service.
        panel.bar.activityOpen={kind in genericActions.append(kind)} // Never invoke real feature.
        func render(progress:Double,transition:Bool=false) {
            let transfer=SpatialDockActivitySnapshot(kind:.transfer,title:"Fixture copy",detail:"\(Int(progress*100))%",symbol:"arrow.left.arrow.right",progress:progress)
            panel.renderRail(rail(alternate),media:media,on:screen,activities:[.playing(media),transfer],icon:{entry in
                entry.id==pin.id ? (stack.preview(pin) ?? stackRaster) : raster
            },animatedMembership:transition)
        }
        render(progress:0.1)
        RunLoop.main.run(until:Date().addingTimeInterval(0.2))
        XCTAssertTrue(panel.panel.isVisible)
        let ownEntry=try XCTUnwrap(rail(false).first(where:{$0.group?.pid==pid}))
        XCTAssertNotNil(panel.bar.membershipFrames[ownEntry.id])
        let grid=SpatialDockFolderGrid();defer{grid.close()}
        var pointer=CGPoint.zero
        let hover=DockHoverWindowListService(pointerLocation:{pointer},installEventMonitors:false)
        hover.configure(enabled:true,excluded:[]);defer{hover.stop()}
        func appAnchor()->CGRect? {
            panel.bar.membershipFrames[ownEntry.id].map{panel.panel.convertToScreen(panel.bar.convert($0,to:nil))}
        }
        func fixtureEvent(_ type:NSEvent.EventType,_ at:CGPoint)->NSEvent? {
            NSEvent.mouseEvent(with:type,location:panel.bar.convert(at,to:nil),modifierFlags:[],
                               timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,
                               context:nil,eventNumber:0,clickCount:1,pressure:0)
        }
        func move(_ at:CGPoint) {if let event=fixtureEvent(.mouseMoved,at){panel.bar.mouseMoved(with:event)}}
        func click(_ at:CGPoint) {
            if let event=fixtureEvent(.leftMouseDown,at){panel.bar.mouseDown(with:event)}
            if let event=fixtureEvent(.leftMouseUp,at){panel.bar.mouseUp(with:event)}
        }

        // Sequential handoff with deliberate overlap of native hover and
        // popover while activity render updates and animation callbacks occur.
        // No delayed synthetic mouse events are posted to the OS event stream.
        enum Step {case hoverStart, hoverWait, gridStart, gridWait, musicStart, musicWait, transferStart, transferWait, scopeStart, scopeWait, sweep, done}
        var step=Step.hoverStart,stepAt=CACurrentMediaTime(),cycles=0
        var hoverMS:[Double]=[],gridOpenMS:[Double]=[],gridCloseMS:[Double]=[],activityExpandMS:[Double]=[]
        var commandDispatchMS:[Double]=[],scopeRenderMS:[Double]=[],scopeReadyMS:[Double]=[],progressUpdateMS:[Double]=[],pointerMS:[Double]=[]
        var failures:[String]=[]
        var fallback=false,gridClosed=false,overlapFrames=0,scopeShieldVerified=0,earlyGridDismissals=0
        let start=CACurrentMediaTime()
        var lastProgress=start
        let meter=MotionLabFrameMeter()
        var report:MotionLabFrameReport?
        func advance(_ next:Step,_ now:Double) {step=next;stepAt=now}
        let targetFPS=min(120,screen.maximumFramesPerSecond)
        guard meter.start(view:panel.bar,requestedFPS:targetFPS,seconds:9,onSample:{now,_,_ in
            let age=now-stepAt
            if hover.spatialHoverPanelFrame != nil,grid.isPresented {overlapFrames += 1}
            // Coalesced analogue of live publisher changes: not a per-frame
            // model update. Tests no real file transfer or playback.
            if now-lastProgress >= 0.25,step != .scopeWait,step != .scopeStart,step != .done {
                let t=CACurrentMediaTime()
                render(progress:min(0.99,0.10+(now-start)*0.09))
                progressUpdateMS.append((CACurrentMediaTime()-t)*1000);lastProgress=now
            }
            if step != .done,age>1.6 {
                failures.append("Timed out \(String(describing:step))")
                advance(.done,now);return
            }
            switch step {
            case .hoverStart:
                guard let anchor=appAnchor() else{failures.append("No real anchor");advance(.done,now);return}
                pointer=CGPoint(x:anchor.midX,y:anchor.midY)
                fallback=false
                let accepted=hover.offerSpatialHover(owner:panel.bar,entry:ownEntry,displayID:displayID,anchor:appAnchor,fallbackName:{fallback=true})
                guard accepted else{failures.append("Shared hover service refused fixture");advance(.done,now);return}
                advance(.hoverWait,now)
            case .hoverWait:
                if fallback{failures.append("Scoped own-window hover fell back");advance(.done,now)}
                else if hover.spatialHoverPanelFrame != nil {
                    hoverMS.append(age*1000);advance(.gridStart,now)
                }
            case .gridStart:
                guard let frame=panel.bar.membershipFrames[pin.id] else{failures.append("Folder tile missing");advance(.done,now);return}
                gridClosed=false
                grid.present(pin:pin,items:items,from:panel.bar,anchor:frame,artwork:{_ in nil},onClose:{gridClosed=true})
                advance(.gridWait,now)
            case .gridWait:
                if grid.isPresented {gridOpenMS.append(age*1000);advance(.musicStart,now)}
            case .musicStart:
                guard let frame=panel.bar.activityFrames[.music] else{failures.append("Music activity missing");advance(.done,now);return}
                move(CGPoint(x:frame.midX,y:frame.midY));advance(.musicWait,now)
            case .musicWait:
                if panel.bar.isActivityExpanded,age>0.25,let wide=panel.bar.activityFrames[.music],wide.width>180 {
                    activityExpandMS.append(age*1000)
                    let before=mediaActions.count, t=CACurrentMediaTime()
                    click(CGPoint(x:wide.maxX-40,y:wide.minY+26))
                    commandDispatchMS.append((CACurrentMediaTime()-t)*1000)
                    if mediaActions.count != before+1 || mediaActions.last != .toggle {failures.append("Synthetic media toggle not routed")}
                    advance(.transferStart,now)
                }
            case .transferStart:
                guard let frame=panel.bar.activityFrames[.transfer] else{failures.append("Transfer activity missing");advance(.done,now);return}
                move(CGPoint(x:frame.midX,y:frame.midY));advance(.transferWait,now)
            case .transferWait:
                if age>0.28,let rect=panel.bar.activityFrames[.transfer],rect.width>145 {
                    let before=genericActions.count,t=CACurrentMediaTime()
                    click(CGPoint(x:rect.midX,y:rect.midY))
                    commandDispatchMS.append((CACurrentMediaTime()-t)*1000)
                    if genericActions.count != before+1 || genericActions.last != .transfer {failures.append("Synthetic transfer action not routed")}
                    advance(.scopeStart,now)
                }
            case .scopeStart:
                if grid.isPresented {
                    let closeTime=CACurrentMediaTime()
                    grid.close()
                    if !grid.isPresented && gridClosed {gridCloseMS.append((CACurrentMediaTime()-closeTime)*1000)}
                    else {failures.append("Native grid did not close")}
                } else if gridClosed {
                    // A transient NSPopover may dismiss itself while its host
                    // is resized. Do not count an already-closed popup as a
                    // near-zero programmatic close latency.
                    earlyGridDismissals+=1
                } else {failures.append("Grid disappeared without dismissal callback")}
                hover.endSpatialHover(owner:panel.bar,immediately:true)
                if hover.spatialHoverPanelFrame != nil {failures.append("Stale hover still visible")}
                panel.setScopeInteractionEnabled(false)
                if panel.panel.ignoresMouseEvents {scopeShieldVerified += 1}
                let t=CACurrentMediaTime()
                alternate.toggle();render(progress:0.5,transition:true)
                scopeRenderMS.append((CACurrentMediaTime()-t)*1000)
                panel.setScopeInteractionEnabled(true)
                advance(.scopeWait,now)
            case .scopeWait:
                if !panel.panel.ignoresMouseEvents {
                    scopeReadyMS.append(age*1000);advance(.sweep,now)
                }
            case .sweep:
                if age>=0.33 {
                    cycles+=1
                    advance(cycles>=3 ? .done:.hoverStart,now)
                } else {
                    let point=CGPoint(x:panel.bar.bounds.width*(0.5+0.24*sin(age*11)),y:32)
                    let t=CACurrentMediaTime();move(point);pointerMS.append((CACurrentMediaTime()-t)*1000)
                }
            case .done:break
            }
        },completion:{report=$0}) else{throw XCTSkip("Native display link unavailable")}
        defer{meter.stop()}
        let deadline=Date().addingTimeInterval(11)
        while report==nil && Date()<deadline {autoreleasepool{RunLoop.main.run(until:Date().addingTimeInterval(0.02))}}
        let result=try XCTUnwrap(report)
        guard result.frames>1 else{throw XCTSkip("No actual CADisplayLink callbacks; desktop may be locked or occluded")}
        let r=try XCTUnwrap(result.resources)
        print(String(format:"SPATIAL_DOCK_EXPANDED native=%dHz callbacks %.2f/s P95 %.2fms max %.2fms drops %d CPU %.2f%% footprint %.2f->%.2f peak %.2f MiB RSS %.2f MiB cycles %d overlapFrames %d earlyGridDismissals %d",
                     targetFPS,result.fps,result.p95Milliseconds,result.maxMilliseconds,result.droppedFrames,r.cpuPercent,r.initialFootprintMiB,r.finalFootprintMiB,r.peakFootprintMiB,r.finalRSSMiB,cycles,overlapFrames,earlyGridDismissals))
        func log(_ label:String,_ samples:[Double]) {
            print(String(format:"SPATIAL_DOCK_EXPANDED_OP %@ n=%d P50 %.2fms P95 %.2fms max %.2fms",label,samples.count,p(samples,0.5),p(samples,0.95),samples.max() ?? 0))
        }
        log("stack-cache-ready",[stackReadyMS]);log("shared-hover-ready",hoverMS);log("folder-grid-open",gridOpenMS)
        log("folder-grid-close",gridCloseMS);log("activity-expanded",activityExpandMS);log("synthetic-action-dispatch",commandDispatchMS)
        log("simulated-space-render",scopeRenderMS);log("simulated-space-input-ready",scopeReadyMS)
        log("activity-progress-update",progressUpdateMS);log("pointer-sweep",pointerMS)
        XCTAssertEqual(cycles,3,failures.joined(separator:"; "))
        XCTAssertTrue(failures.isEmpty,failures.joined(separator:"; "))
        XCTAssertEqual(scopeShieldVerified,cycles)
        XCTAssertEqual(gridCloseMS.count+earlyGridDismissals,cycles)
        XCTAssertGreaterThan(overlapFrames,0,"Both real transient windows must coexist in at least one sampled frame")
        XCTAssertEqual(mediaActions.count,cycles);XCTAssertEqual(genericActions.count,cycles)
        XCTAssertFalse(panel.panel.ignoresMouseEvents);XCTAssertFalse(grid.isPresented);XCTAssertNil(hover.spatialHoverPanelFrame)
    }

    func testModelOnlyThreeDisplayWindowGroupingThroughput() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_EXTENDED_PERF"]=="1" else {throw XCTSkip("Opt-in synthetic multi-display model benchmark")}
        // Model-only coordinates/IDs, never actual display configuration.
        let displays=(0..<3).map {i in SpatialDockDisplay(id:CGDirectDisplayID(i+1),bounds:CGRect(x:CGFloat(i)*1728,y:0,width:1728,height:1117))}
        let total=360,samples=250
        var windows=(0..<total).map {i -> SpatialDockWindow in
            let d=displays[i%3]
            return SpatialDockWindow(id:CGWindowID(i+1),pid:pid_t(51_000+i/2),
                     bounds:CGRect(x:d.bounds.minX+CGFloat((i*41)%1000),y:CGFloat((i*29)%700),width:640,height:360),
                     minimized:i%13==0,scopeDisplay:d.id,scopeSpaceID:UInt64(100+d.id))
        }
        let before=try XCTUnwrap(MotionLabResourceSample.read())
        var owners:[CGWindowID:CGDirectDisplayID]=[:],order:[CGDirectDisplayID:[pid_t]]=[:]
        var timings:[Double]=[],count=0
        for iteration in 0..<samples {
            autoreleasepool {
                let i=iteration%total,d=displays[(iteration+1)%3]
                let old=windows[i]
                windows[i]=SpatialDockWindow(id:old.id,pid:old.pid,bounds:CGRect(x:d.bounds.minX+180,y:120,width:640,height:360),
                                             minimized:old.minimized,scopeDisplay:d.id,scopeSpaceID:UInt64(100+d.id))
                let t=CACurrentMediaTime()
                let result=SpatialDockPolicy.groups(windows:windows,displays:displays,previousOwners:owners,previousOrder:order,
                                                    activeSpaceIDs:Dictionary(uniqueKeysWithValues:displays.map{($0.id,UInt64(100+$0.id))}))
                owners=result.owners;order=result.groups.mapValues{$0.map(\.pid)}
                count=result.groups.values.reduce(0){$0+$1.count}
                timings.append((CACurrentMediaTime()-t)*1000)
            }
        }
        let after=try XCTUnwrap(MotionLabResourceSample.read())
        let resources=try XCTUnwrap(MotionLabResourceReport.calculate(start:before,end:after,sampledPeak:max(before.footprintMiB,after.footprintMiB)))
        XCTAssertEqual(owners.count,total)
        for window in windows {XCTAssertEqual(owners[window.id],window.scopeDisplay)}
        print(String(format:"SPATIAL_DOCK_MODEL_ONLY virtualDisplays %d windows %d perDisplayGroupsTotal %d iterations %d model P50 %.3fms P95 %.3fms max %.3fms CPU %.2f%% footprint %.2f->%.2f MiB",
                     displays.count,total,count,samples,p(timings,0.5),p(timings,0.95),timings.max() ?? 0,resources.cpuPercent,before.footprintMiB,after.footprintMiB))
    }
}
#endif
