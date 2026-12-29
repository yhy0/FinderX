import AppKit
import ApplicationServices
import QuartzCore
import XCTest
@testable import FinderX

#if DEBUG
/// Real-data performance replay: reads the user's existing pin preferences,
/// real running-app inventory, current Quartz windows, native Dock badges,
/// actual media and kernel CPU/RAM/GPU samples. No fabricated apps, images,
/// songs, files, hardware state or external clicks. No saved preferences,
/// native Dock lease, real app activation, transport or file action is changed.
final class SpatialDockRealDataPerformanceTests: XCTestCase {
    @MainActor
    func testRealDataCombinedRailSweep() throws {
        guard ProcessInfo.processInfo.environment["FINDERX_DOCK_REAL_DATA_QA"]=="1" else {
            throw XCTSkip("Opt-in existing-machine Dock data and native panel replay")
        }
        _=NSApplication.shared
        guard #available(macOS 14.0,*),!FinderMotion.shouldReduceMotion else {throw XCTSkip("Requires display-link and enabled motion")}
        let screen=try XCTUnwrap(NSScreen.screens.first)
        let displayID=try XCTUnwrap(SpatialDockController.displayID(screen))
        let defaults=try XCTUnwrap(UserDefaults(suiteName:"com.local.FinderX"))
        guard defaults.data(forKey:SpatialDockPinsStore.key) != nil else {throw XCTSkip("No existing FinderX Dock pin data")}
        let pins=SpatialDockPinsStore(defaults:defaults).loadOrImport(persist:false)
        let inventory=SpatialDockApplicationInventory.read(fallbackTitle:"Application")
        let windows=try XCTUnwrap(SpatialDockWindowIndex.currentWindows(regularPIDs:inventory.pids))
        let display=SpatialDockDisplay(id:displayID,bounds:CGDisplayBounds(displayID))
        let mode=defaults.string(forKey:AppSettingsKey.spatialDockMode.storageKey) ?? SpatialDockMode.unified.rawValue
        let preferences=SpatialDockActivityStore(defaults:defaults).load()
        let fixtureDefaults=UserDefaults.standard, domain=UserDefaults.argumentDomain
        let original=fixtureDefaults.volatileDomain(forName:domain)
        var overrides=original
        overrides[AppSettingsKey.dockHoverWindowListEnabled.storageKey]=true
        fixtureDefaults.removeVolatileDomain(forName:domain);fixtureDefaults.setVolatileDomain(overrides,forName:domain)
        defer{fixtureDefaults.removeVolatileDomain(forName:domain);fixtureDefaults.setVolatileDomain(original,forName:domain)}
        func until(_ seconds:Double,_ finish:()->Bool) {
            let deadline=Date().addingTimeInterval(seconds)
            while !finish(),Date()<deadline {RunLoop.main.run(until:Date().addingTimeInterval(0.02))}
        }
        var nativeSample:SpatialDockNativeTileSample?
        SpatialDockNativeTileReader().sample{sample in DispatchQueue.main.async {nativeSample=sample}}
        until(0.8){nativeSample != nil}
        let native:SpatialDockNativeTileSnapshot
        switch nativeSample {
        case .snapshot(let value),.partial(let value,_,_):native=value
        default:native = .empty
        }
        let base:[SpatialDockRailItem]
        if mode==SpatialDockMode.unified.rawValue {
            base=SpatialDockRailPolicy.composeUnifiedApplications(pins:pins,applications:inventory.applications,identities:inventory.identities,hideNativeFinder:true)
        } else {
            let result=SpatialDockPolicy.groups(windows:windows,displays:[display],previousOwners:[:],previousOrder:[:])
            base=SpatialDockRailPolicy.compose(pins:pins,groups:result.groups[displayID] ?? [],applications:inventory.applications,hideNativeFinder:true)
        }
        let rail=SpatialDockBadgePolicy.project(SpatialDockNativeBackgroundPolicy.project(base,applications:inventory.applications,nativeSnapshot:native),applications:inventory.applications,snapshot:native)
        guard !rail.isEmpty else {throw XCTSkip("No live rail content")}
        var liveTrack:SpatialMediaTrack?
        let mediaToken=SpatialDockMediaService.shared.subscribe(keepsPaused:preferences.pinned.contains(.music)){track,_ in liveTrack=track}
        defer{SpatialDockMediaService.shared.unsubscribe(mediaToken)}
        until(2){liveTrack != nil}
        let samples=SystemMonitorService.probePressureSamplingForTesting(iterations:8,includeResourceUsage:true).map(\.sample)
        let actualPressure=samples.compactMap{SpatialDockPressurePresentation.snapshot($0,signal:nil)}
        var snapshots=actualPressure.last.map{[$0]} ?? []
        if let track=liveTrack {snapshots.append(.playing(track))}
        let activities=SpatialDockActivityPolicy.select(snapshots,preferences:preferences,limit:2,includeAutomatic:true)
        let media=activities.contains(where:{$0.kind == .music}) ? liveTrack:nil

        let folderStacks=SpatialDockFolderStacks();defer{folderStacks.stop()}
        folderStacks.sync(pins:pins)
        var images:[SpatialDockRailID:CGImage]=[:]
        for item in rail {
            let raster:CGImage?
            if item.id == .trash {raster=SpatialDockTrashArtwork.raster(for:SpatialDockTrashProbe.currentState())}
            else if let pin=item.pin {
                raster=(pin.kind == .folder ? folderStacks.preview(pin):nil) ?? SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile:pin.path))
            } else if let pid=item.appPID {raster=NSRunningApplication(processIdentifier:pid)?.icon.flatMap(SpatialDockIconRaster.image)}
            else if let candidate=item.pinCandidate {raster=SpatialDockIconRaster.image(NSWorkspace.shared.icon(forFile:candidate.path))}
            else {raster=nil}
            if let raster {images[item.id]=raster}
        }
        let panel=SpatialDockPanel(displayID:displayID);defer{panel.close()}
        panel.panel.level = .normal
        panel.setNativeDockSuppressed(true)
        var pointer=CGPoint.zero
        let hover=DockHoverWindowListService(pointerLocation:{pointer},installEventMonitors:false,redactWindowTitlesForTesting:true,noninteractivePreviewForTesting:true)
        hover.configure(enabled:true,excluded:[]);defer{hover.stop()}
        panel.bar.useRealDataHoverServiceForTesting(hover)
        panel.renderRail(rail,media:media,on:screen,availableFrame:screen.frame,activities:activities,
                         musicPinned:preferences.prefersDetailedMusic,icon:{images[$0.id]})
        panel.panel.ignoresMouseEvents=true;panel.panel.orderBack(nil)
        until(0.15){false}
        let bar=panel.bar
        XCTAssertTrue(panel.panel.isVisible)
        let targetFPS=screen.maximumFramesPerSecond
        print("REAL_DOCK_DATA pins=\(pins.count) applications=\(inventory.applications.count) windows=\(windows.count) rail=\(bar.visibleTileCount) images=\(images.count) nativeRecords=\(native.records.count) activities=\(bar.visibleActivityOrder.map(\.rawValue)) mode=\(mode) width=\(bar.bounds.width) refresh=\(targetFPS)")
        var samplesMS:[Double]=[],activityTransitions=0,previewFrames=0
        var breakdown:[String:[Double]]=[:]
        var phase="fast"
        var phaseSamples:[String:[Double]]=[:]
        var lastFrameTime:Double?
        bar.qaMotionRecorder={name,ms in breakdown[name,default:[]].append(ms)}
        hover.qaMotionRecorder=bar.qaMotionRecorder
        defer{bar.qaMotionRecorder=nil;hover.qaMotionRecorder=nil}
        let appDwell=rail.filter{$0.appPID != nil}.sorted{first,second in
            windows.filter{$0.pid==first.appPID}.count > windows.filter{$0.pid==second.appPID}.count
        }.prefix(2)
        let resources=rail.filter{$0.section == .resources}
        let dwellIDs=Array(appDwell.map(\.id))+resources.map(\.id)
        var lastExpanded:SpatialDockActivityKind?
        var updateIndex=0, lastUpdate=CACurrentMediaTime()
        var report:MotionLabFrameReport?
        let meter=MotionLabFrameMeter();defer{meter.stop()}
        let started=CACurrentMediaTime()
        func event(_ point:CGPoint) {
            pointer=panel.panel.convertPoint(toScreen:bar.convert(point,to:nil))
            guard let e=NSEvent.mouseEvent(with:.mouseMoved,location:bar.convert(point,to:nil),modifierFlags:[],timestamp:CACurrentMediaTime(),windowNumber:panel.panel.windowNumber,context:nil,eventNumber:0,clickCount:0,pressure:0) else{return}
            let t=CACurrentMediaTime();bar.mouseMoved(with:e);panel.panel.ignoresMouseEvents=true;samplesMS.append((CACurrentMediaTime()-t)*1000)
        }
        guard meter.start(view:bar,requestedFPS:targetFPS,seconds:13,onSample:{now,_,_ in
            let elapsed=now-started
            phase=elapsed<3 ? "fast":elapsed<7 ? "slow":"dwell"
            if let lastFrameTime {phaseSamples[phase,default:[]].append((now-lastFrameTime)*1000)}
            lastFrameTime=now
            // Use the whole actual rail, including document/stack/trash,
            // media and pressure; dwell on each live activity and a real app.
            let glass=bar.visibleGlassFrame
            if elapsed<7 {
                let speed=elapsed<3 ? 0.9:3.8
                let v=(elapsed<3 ? elapsed:elapsed-3).truncatingRemainder(dividingBy:2*speed)/speed
                let fraction=v<1 ? v:2-v
                event(CGPoint(x:glass.minX+10+(glass.width-20)*fraction,y:SpatialDockMagnification.baseHeight/2))
            } else {
                let kinds=bar.visibleActivityOrder
                let stage=min(max(0,kinds.count+dwellIDs.count-1),Int((elapsed-7)/0.85))
                let point:CGPoint
                if stage<kinds.count, let frame=bar.activityFrames[kinds[stage]] {point=CGPoint(x:frame.midX,y:frame.midY)}
                else if stage>=kinds.count, dwellIDs.indices.contains(stage-kinds.count), let rect=bar.membershipFrames[dwellIDs[stage-kinds.count]] {point=CGPoint(x:rect.midX,y:rect.midY)}
                else {point=CGPoint(x:glass.maxX-20,y:SpatialDockMagnification.baseHeight/2)}
                event(point)
            }
            if bar.expandedActivityKind != lastExpanded {activityTransitions+=1;lastExpanded=bar.expandedActivityKind}
            if hover.spatialHoverPanelFrame != nil {previewFrames+=1}
            if now-lastUpdate>0.65,updateIndex<actualPressure.count {
                let new=actualPressure[updateIndex];updateIndex+=1;lastUpdate=now
                let current=activities.map{$0.kind == .pressure ? new:$0}
                _=panel.refreshActivityContent(media:media,activities:current,musicPinned:preferences.prefersDetailedMusic)
                panel.panel.ignoresMouseEvents=true
            }
        },completion:{report=$0}) else {throw XCTSkip("Live display link unavailable")}
        until(16){report != nil}
        let result=try XCTUnwrap(report)
        let times=samplesMS.sorted()
        func pct(_ q:Double)->Double{times.isEmpty ? 0:times[min(times.count-1,Int(Double(times.count-1)*q))]}
        print(String(format:"REAL_DOCK_SWEEP fps=%.1f frames=%d frameP95=%.2fms max=%.2fms dropped=%d pointerN=%d pointerP50=%.3fms pointerP95=%.3fms pointerMax=%.3fms activityTransitions=%d previewFrames=%d pressureUpdates=%d",result.fps,result.frames,result.p95Milliseconds,result.maxMilliseconds,result.droppedFrames,times.count,pct(0.5),pct(0.95),times.last ?? 0,activityTransitions,previewFrames,updateIndex))
        for (stage,values) in breakdown.sorted(by:{$0.key<$1.key}) {
            let a=values.sorted()
            print(String(format:"REAL_DOCK_STAGE %@ n=%d p50=%.3f p95=%.3f max=%.3f",stage,a.count,a[a.count/2],a[min(a.count-1,Int(Double(a.count-1)*0.95))],a.last ?? 0))
        }
        for (stage,values) in phaseSamples.sorted(by:{$0.key<$1.key}) {
            let a=values.sorted()
            print(String(format:"REAL_DOCK_PHASE %@ n=%d p95=%.2f max=%.2f",stage,a.count,a[min(a.count-1,Int(Double(a.count-1)*0.95))],a.last ?? 0))
        }
        XCTAssertGreaterThan(result.frames,10,"Actual native panel must deliver display callbacks")
        XCTAssertGreaterThan(times.count,10)
        XCTAssertFalse(panel.panel.isKeyWindow)
        XCTAssertEqual(bar.visibleTileCount,rail.count)
        if !activities.isEmpty {XCTAssertGreaterThan(activityTransitions,0,"Present activities must expand during the real-data dwell stages")}
        // After the combined replay, settle on an app then cross each
        // actual activity. The transparent top must not resize down/up.
        if !activities.isEmpty,let id=appDwell.first?.id {
            bar.finishRealDataHoverForTesting()
            until(0.35){false}
            let restingHeight=bar.bounds.height
            if let rect=bar.membershipFrames[id] {event(CGPoint(x:rect.midX,y:rect.midY))}
            until(0.85){bar.magnifying}
            if bar.magnifying {
                let expandedHeight=panel.panel.frame.height
                XCTAssertGreaterThan(expandedHeight,restingHeight)
                for kind in bar.visibleActivityOrder {
                    if let frame=bar.activityFrames[kind] {
                        // Avoid compact playback transport buttons; dwell on the activity body.
                        let pt=CGPoint(x:frame.minX+min(frame.width/3,32),y:frame.midY)
                        event(pt)
                        until(0.75){bar.expandedActivityKind==kind}
                        XCTAssertEqual(panel.panel.frame.height,expandedHeight,accuracy:1.0)
                    }
                }
                bar.finishRealDataHoverForTesting()
                until(1.0){abs(bar.bounds.height-restingHeight)<1}
                XCTAssertEqual(bar.bounds.height,restingHeight,accuracy:1.0)
            }
        }
    }
}
#endif
